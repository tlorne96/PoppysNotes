import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/notebook.dart';

class LoadResult {
  LoadResult({required this.workspace, List<String> warnings = const []})
    : warnings = List<String>.unmodifiable(warnings);

  final Workspace workspace;
  final List<String> warnings;
}

/// Existing notes could not safely be opened or migrated. The caller must show
/// a recovery error, not substitute a starter workspace and autosave over them.
class WorkspaceRecoveryException implements Exception {
  WorkspaceRecoveryException(this.message, {List<String> issues = const []})
    : issues = List<String>.unmodifiable(issues);

  final String message;
  final List<String> issues;

  @override
  String toString() => <String>[message, ...issues].join('\n');
}

/// A single application's store. Reuse this instance for all loads and saves;
/// the queue orders both operations, and captures each save before its first
/// asynchronous step. Files contain the model's schema-v4 JSON, including image
/// bytes, not paths to external photos. No network or external image lookup is
/// involved after migration.
class WorkspaceStore {
  WorkspaceStore({required this.directory, this._preferences});

  static const String legacyPreferenceKey = 'notebook_pro.workspace.v3';
  static const int maxBackupBytes = 64 * 1024 * 1024;
  static const int _maxJsonDepth = 100;

  final Directory directory;
  final SharedPreferences? _preferences;
  Future<void> _pending = Future<void>.value();
  int _evidenceSequence = 0;

  File _file(String name) =>
      File('${directory.path}${Platform.pathSeparator}$name');

  File get _primary => _file('workspace.json');
  File get _backup => _file('workspace.backup.json');
  File get _temporary => _file('workspace.tmp.json');

  Future<T> _enqueue<T>(Future<T> Function() operation) {
    final Future<T> result = _pending.then((_) => operation());
    // The returned future still reports failure to its caller. Only the queue's
    // tail absorbs it, so one failed write cannot poison all subsequent saves.
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<LoadResult> load() => _enqueue(_load);

  Future<void> save(Workspace workspace) {
    // Do not move serialization into the queued callback: mutable ink points,
    // text and selections may change before this operation reaches the disk.
    try {
      final Uint8List snapshot = _snapshot(workspace);
      return _enqueue(() => _writeSnapshot(snapshot));
    } on Object catch (error, stack) {
      return Future<void>.error(error, stack);
    }
  }

  Uint8List _snapshot(Workspace workspace) {
    final Uint8List bytes = Uint8List.fromList(
      utf8.encode(jsonEncode(workspace.toJson())),
    );
    // Mutable models can be invalid even when their constructors were valid.
    // Never rotate a good on-disk copy for an invalid snapshot.
    _workspaceFromBytes(bytes);
    return bytes;
  }

  /// Portable UTF-8 JSON. Images are embedded by Workspace.toJson().
  Uint8List exportBackup(Workspace workspace) {
    final Map<String, dynamic> validated = _jsonObject(_snapshot(workspace));
    final Uint8List bytes = Uint8List.fromList(
      utf8.encode(
        jsonEncode(<String, dynamic>{
          'format': 'poppys-notes',
          'version': 1,
          'workspace': validated,
        }),
      ),
    );
    _checkSize(bytes.length);
    return bytes;
  }

  /// Validates without touching preferences or the filesystem. Fresh IDs make
  /// the returned notebooks safe to append to an existing workspace.
  Workspace importBackup(Uint8List bytes) {
    final Map<String, dynamic> envelope = _jsonObject(bytes);
    if (envelope.length != 3 ||
        envelope['format'] != 'poppys-notes' ||
        envelope['version'] is! int ||
        envelope['version'] != 1 ||
        envelope['workspace'] is! Map<String, dynamic>) {
      throw const FormatException(
        'Unsupported or malformed Poppy\'s Notes backup envelope.',
      );
    }
    return Workspace.fromJson(envelope['workspace'] as Map<String, dynamic>)
        .fork();
  }

  Future<LoadResult> _load() async {
    final List<_StoredCopy> copies = await _readCopies();
    final List<String> warnings = <String>[
      for (final _StoredCopy copy in copies)
        if (copy.exists && !copy.valid)
          '${copy.file.path} could not be read: ${copy.error}. '
              'The original has been left untouched.',
    ];
    for (final _StoredCopy copy in copies) {
      if (!copy.valid) continue;
      if (copy.file.path != _primary.path) {
        warnings.add(
          'Recovered notes from ${copy.file.path}. '
          'The primary was missing or unreadable; existing files have not been changed.',
        );
      }
      return LoadResult(workspace: copy.workspace!, warnings: warnings);
    }
    if (copies.any((copy) => copy.exists) || await _hasArchivedEvidence()) {
      throw WorkspaceRecoveryException(
        'No valid saved workspace could be recovered. Keep these files and '
        'restore a portable backup or repair the storage location before saving.',
        issues: warnings,
      );
    }

    final SharedPreferences preferences =
        _preferences ?? await SharedPreferences.getInstance();
    final Object? legacy = preferences.get(legacyPreferenceKey);
    if (legacy == null) return LoadResult(workspace: Workspace.starter());
    try {
      if (legacy is! String) {
        throw const FormatException(
          'The legacy workspace preference must be JSON text.',
        );
      }
      final Map<String, dynamic> json = _jsonObject(
        Uint8List.fromList(utf8.encode(legacy)),
      );
      // Validate the legacy hierarchy before reading referenced files. Missing
      // bytes are permitted by the migration API, and reported below.
      Workspace.fromLegacy(json);
      final Map<String, Uint8List> photos = <String, Uint8List>{};
      for (final String path in _legacyPhotoPaths(json)) {
        try {
          final File photo = File(path);
          final int length = await photo.length();
          _checkSize(length);
          final Uint8List bytes = await photo.readAsBytes();
          _checkSize(bytes.length);
          if (bytes.isEmpty) {
            throw const FormatException('The photo file is empty.');
          }
          photos[path] = bytes;
        } on FileSystemException catch (error) {
          warnings.add(
            'Missing or unreadable legacy photo "$path": ${error.message}. '
            'The original legacy preference is retained so it can be recovered later.',
          );
        } on FormatException catch (error) {
          // Oversized photos must not be silently dropped from a migration.
          if (error.message != 'The photo file is empty.') rethrow;
          warnings.add(
            'Unreadable legacy photo "$path": ${error.message} '
            'The original legacy preference is retained.',
          );
        }
      }
      final Workspace workspace = Workspace.fromLegacy(
        json,
        legacyImages: photos,
      );
      await _writeSnapshot(_snapshot(workspace), migratingLegacy: true);
      warnings.add(
        'Legacy notes were migrated to offline storage. '
        'The original legacy preference has been retained.',
      );
      return LoadResult(workspace: workspace, warnings: warnings);
    } on Object catch (error) {
      throw WorkspaceRecoveryException(
        'The legacy workspace could not be safely migrated. '
        'The original preference has not been changed.',
        issues: <String>[...warnings, error.toString()],
      );
    }
  }

  Set<String> _legacyPhotoPaths(Map<String, dynamic> json) {
    final Set<String> paths = <String>{};
    final Object? pages = json['pages'];
    if (pages is! Map<String, dynamic>) {
      throw const FormatException('Legacy pages must be an object.');
    }
    for (final Object? notebookPages in pages.values) {
      if (notebookPages is! List) {
        throw const FormatException('Legacy notebook pages must be a list.');
      }
      for (final Object? value in notebookPages) {
        if (value is! Map<String, dynamic>) {
          throw const FormatException('Legacy page must be an object.');
        }
        final Object? path = value['photo'];
        if (path != null && (path is! String || path.isEmpty)) {
          throw const FormatException(
            'Legacy photo must be a nonempty path or null.',
          );
        }
        if (path is String) paths.add(path);
      }
    }
    return paths;
  }

  Future<List<_StoredCopy>> _readCopies() async => <_StoredCopy>[
    await _readCopy(_primary),
    await _readCopy(_backup),
    await _readCopy(_temporary),
  ];

  Future<_StoredCopy> _readCopy(File file) async {
    try {
      final FileSystemEntityType type = await FileSystemEntity.type(
        file.path,
        followLinks: false,
      );
      if (type == FileSystemEntityType.notFound) {
        return _StoredCopy.absent(file);
      }
      if (type != FileSystemEntityType.file) {
        return _StoredCopy.invalid(
          file,
          'Expected a regular file, found $type.',
        );
      }
      _checkSize(await file.length());
      final Uint8List bytes = await file.readAsBytes();
      return _StoredCopy.valid(file, bytes, _workspaceFromBytes(bytes));
    } on Object catch (error) {
      // Read/access errors count as existing data too. Never treat permission
      // failures as an empty workspace and overwrite the user's notes.
      return _StoredCopy.invalid(file, error.toString());
    }
  }

  Future<bool> _hasArchivedEvidence() async {
    if (!await directory.exists()) return false;
    await for (final FileSystemEntity entry in directory.list()) {
      final String name = entry.path.split(Platform.pathSeparator).last;
      if (<String>[
        'workspace.json',
        'workspace.backup.json',
        'workspace.tmp.json',
      ].any((reserved) => name.startsWith('$reserved.corrupt-'))) {
        return true;
      }
    }
    return false;
  }

  Future<void> _writeSnapshot(
    Uint8List bytes, {
    bool migratingLegacy = false,
  }) async {
    await directory.create(recursive: true);
    final List<_StoredCopy> copies = await _readCopies();
    final _StoredCopy primary = copies[0];
    final _StoredCopy backup = copies[1];
    final _StoredCopy temporary = copies[2];
    if (!copies.any((copy) => copy.valid) &&
        (copies.any((copy) => copy.exists) || await _hasArchivedEvidence())) {
      throw WorkspaceRecoveryException(
        'Refusing to overwrite existing notes: no valid saved copy is available.',
        issues: <String>[
          for (final _StoredCopy copy in copies)
            if (copy.exists) '${copy.file.path}: ${copy.error}',
        ],
      );
    }
    if (!migratingLegacy && !copies.any((copy) => copy.exists)) {
      final SharedPreferences preferences =
          _preferences ?? await SharedPreferences.getInstance();
      if (preferences.containsKey(legacyPreferenceKey)) {
        throw WorkspaceRecoveryException(
          'Legacy notes must be loaded and safely migrated before saving. '
          'The original preference has not been changed.',
        );
      }
    }
    // A directory, link, or inaccessible file at a reserved filename is not
    // something this store may remove. Fail before changing any other copy.
    for (final _StoredCopy copy in copies) {
      if (!copy.exists || copy.valid) continue;
      if (await FileSystemEntity.type(copy.file.path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw FileSystemException(
          'Reserved workspace path is not a regular file.',
          copy.file.path,
        );
      }
    }
    // Move corrupt originals aside byte-for-byte, including corrupt temporary
    // and backup files. Recovery itself is read-only; archival happens on save.
    for (final _StoredCopy copy in copies) {
      if (copy.exists && !copy.valid) await _preserveEvidence(copy.file);
    }
    if (primary.valid) {
      // If this fails midway, the old primary is still intact. Do not rotate a
      // corrupt primary onto a valid backup after loading from recovery.
      await _backup.writeAsBytes(primary.bytes!, flush: true);
    } else if (!backup.valid && temporary.valid) {
      // Interrupted first save: retain the validated temporary before reusing it.
      await _backup.writeAsBytes(temporary.bytes!, flush: true);
    }
    await _temporary.writeAsBytes(bytes, flush: true);
    final _StoredCopy staged = await _readCopy(_temporary);
    if (!staged.valid || !_sameBytes(bytes, staged.bytes!)) {
      throw WorkspaceRecoveryException(
        'The staged workspace could not be verified; the previous saved copy is retained.',
        issues: <String>[
          staged.error ?? 'Staged bytes differ from the requested snapshot.',
        ],
      );
    }
    if (!primary.valid && !backup.valid && !temporary.valid) {
      // Also keep a recovery copy on the first save, before promoting the file.
      await _backup.writeAsBytes(bytes, flush: true);
    }
    // Same-directory rename promotes only a flushed, validated snapshot. A
    // platform rename failure leaves the backup (and usually temp) recoverable.
    await _temporary.rename(_primary.path);
  }

  Future<void> _preserveEvidence(File file) async {
    String path;
    do {
      path =
          '${file.path}.corrupt-${DateTime.now().toUtc().microsecondsSinceEpoch}-${_evidenceSequence++}';
    } while (await FileSystemEntity.type(path, followLinks: false) !=
        FileSystemEntityType.notFound);
    await file.rename(path);
  }

  Workspace _workspaceFromBytes(Uint8List bytes) =>
      Workspace.fromJson(_jsonObject(bytes));

  Map<String, dynamic> _jsonObject(Uint8List bytes) {
    _checkSize(bytes.length);
    final String text = utf8.decode(bytes, allowMalformed: false);
    // Bound nesting before jsonDecode/fromJson can recurse into hostile input.
    int depth = 0;
    bool quoted = false;
    bool escaped = false;
    for (final int character in text.codeUnits) {
      if (quoted) {
        if (escaped) {
          escaped = false;
        } else if (character == 92) {
          escaped = true;
        } else if (character == 34) {
          quoted = false;
        }
      } else if (character == 34) {
        quoted = true;
      } else if (character == 123 || character == 91) {
        if (++depth > _maxJsonDepth) {
          throw const FormatException(
            'JSON nesting exceeds the supported limit.',
          );
        }
      } else if (character == 125 || character == 93) {
        depth--;
      }
    }
    final Object? json = jsonDecode(text);
    if (json is! Map<String, dynamic>) {
      throw const FormatException('Expected a JSON object.');
    }
    return json;
  }

  void _checkSize(int length) {
    if (length > maxBackupBytes) {
      throw const FormatException(
        'Workspace or backup exceeds the 64 MiB limit.',
      );
    }
  }

  bool _sameBytes(Uint8List expected, Uint8List actual) {
    if (expected.length != actual.length) return false;
    for (int index = 0; index < expected.length; index++) {
      if (expected[index] != actual[index]) return false;
    }
    return true;
  }
}

class _StoredCopy {
  _StoredCopy.absent(this.file)
    : exists = false,
      bytes = null,
      workspace = null,
      error = null;

  _StoredCopy.invalid(this.file, this.error)
    : exists = true,
      bytes = null,
      workspace = null;

  _StoredCopy.valid(this.file, this.bytes, this.workspace)
    : exists = true,
      error = null;

  final File file;
  final bool exists;
  final Uint8List? bytes;
  final Workspace? workspace;
  final String? error;
  bool get valid => workspace != null;
}
