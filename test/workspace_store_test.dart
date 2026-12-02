import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notebook_pro/models/notebook.dart';
import 'package:notebook_pro/services/workspace_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late SharedPreferences preferences;
  late WorkspaceStore store;

  File file(String name) =>
      File('${directory.path}${Platform.pathSeparator}$name');

  Workspace workspace(String title) => Workspace.starter()..page.title = title;

  Future<Workspace> readWorkspace(String name) async => Workspace.fromJson(
    jsonDecode(await file(name).readAsString()) as Map<String, dynamic>,
  );

  Future<void> writeWorkspace(String name, Workspace value) async {
    await file(name).writeAsString(jsonEncode(value.toJson()), flush: true);
  }

  Map<String, dynamic> legacy({String? photo, String? otherPhoto}) =>
      <String, dynamic>{
        'notebooks': <String>['Field Notes', 'Ideas'],
        'currentNotebook': 'Field Notes',
        'currentPage': 0,
        'pages': <String, dynamic>{
          'Field Notes': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'Survey drawing',
              'photo': photo,
              'photoOffset': <String, double>{'x': 0.5, 'y': 0.48},
              'photoScale': 0.72,
              'photoAspectRatio': 1.48,
              'canvasPan': <String, double>{'x': 0, 'y': 0},
              'canvasZoom': 1.0,
              'canvasRotation': 0.0,
              'strokes': <Map<String, dynamic>>[
                <String, dynamic>{
                  'points': <Map<String, double>>[
                    <String, double>{'x': 0.25, 'y': 0.5},
                    <String, double>{'x': 0.6, 'y': 0.8},
                  ],
                  'type': 0,
                  'color': 0xff263f52,
                  'width': 2.4,
                  'opacity': 0.95,
                },
              ],
            },
          ],
          'Ideas': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'Future ideas',
              'photo': otherPhoto,
              'strokes': <dynamic>[],
            },
          ],
        },
      };

  Uint8List envelope(
    Object? value, {
    Object? format = 'poppys-notes',
    Object? version = 1,
  }) => Uint8List.fromList(
    utf8.encode(
      jsonEncode(<String, dynamic>{
        'format': format,
        'version': version,
        'workspace': value,
      }),
    ),
  );

  setUp(() async {
    directory = await Directory.systemTemp.createTemp(
      'poppys_workspace_store_',
    );
    SharedPreferences.setMockInitialValues(<String, Object>{});
    preferences = await SharedPreferences.getInstance();
    store = WorkspaceStore(directory: directory, preferences: preferences);
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  group('offline snapshots', () {
    test(
      'an empty store returns a starter without creating storage files',
      () async {
        final LoadResult result = await store.load();
        expect(result.workspace.notebooks, isNotEmpty);
        expect(result.workspace.page, isA<NotePage>());
        expect(result.warnings, isEmpty);
        expect(await directory.list().toList(), isEmpty);
        expect(preferences.get(WorkspaceStore.legacyPreferenceKey), isNull);
      },
    );

    test(
      'first save is durable with a recovery copy and embedded photos',
      () async {
        final Workspace value = workspace('Offline page');
        final Uint8List imageBytes = Uint8List.fromList(<int>[
          137,
          80,
          78,
          71,
          13,
          10,
          26,
          10,
        ]);
        value.page.images.add(NoteImage(bytes: imageBytes));
        value.page.texts.add(NoteText(text: 'Available without a connection'));
        await store.save(value);
        expect(await file('workspace.json').exists(), isTrue);
        expect(await file('workspace.backup.json').exists(), isTrue);
        expect(await file('workspace.tmp.json').exists(), isFalse);

        final WorkspaceStore reopened = WorkspaceStore(
          directory: directory,
          preferences: preferences,
        );
        final LoadResult loaded = await reopened.load();
        expect(loaded.warnings, isEmpty);
        expect(loaded.workspace.page.title, 'Offline page');
        expect(
          loaded.workspace.page.images.single.bytes,
          orderedEquals(imageBytes),
        );
        expect(
          loaded.workspace.page.texts.single.text,
          'Available without a connection',
        );
        expect(
          (await readWorkspace('workspace.backup.json')).page.title,
          'Offline page',
        );
      },
    );

    test('saves capture mutable data immediately and execute in call order', () async {
      final Workspace value = workspace('Snapshot 0');
      final Uint8List imageBytes = Uint8List.fromList(<int>[1, 2, 3]);
      value.page.images.add(NoteImage(bytes: imageBytes));
      value.page.texts.add(NoteText(text: 'Original'));
      final List<int> completed = <int>[];
      final List<Future<void>> saves = <Future<void>>[];
      for (int index = 0; index < 12; index++) {
        value.page.title = 'Snapshot $index';
        value.page.texts.single.text = 'Text $index';
        imageBytes[0] = index;
        saves.add(store.save(value).then((_) => completed.add(index)));
      }
      value.page.title = 'Not requested';
      value.page.texts.single.text = 'Not requested';
      imageBytes[0] = 99;
      // A load participates in the same queue and sees the last requested save.
      final Future<LoadResult> queuedLoad = store.load();
      await Future.wait(saves);
      expect(
        completed,
        orderedEquals(List<int>.generate(12, (index) => index)),
      );
      final Workspace primary = (await queuedLoad).workspace;
      final Workspace backup = await readWorkspace('workspace.backup.json');
      expect(primary.page.title, 'Snapshot 11');
      expect(primary.page.texts.single.text, 'Text 11');
      expect(primary.page.images.single.bytes.first, 11);
      expect(backup.page.title, 'Snapshot 10');
      expect(backup.page.images.single.bytes.first, 10);
    });

    test(
      'invalid mutable snapshot does not rotate a good saved copy',
      () async {
        await store.save(workspace('Keep this'));
        final String original = await file('workspace.json').readAsString();
        final Workspace invalid = workspace('');
        await expectLater(store.save(invalid), throwsFormatException);
        expect(await file('workspace.json').readAsString(), original);
        await store.save(workspace('Queue still works'));
        expect((await store.load()).workspace.page.title, 'Queue still works');
      },
    );

    test('a filesystem write failure retains prior copies and does not poison queue', () async {
      await store.save(workspace('Prior version'));
      final String primaryBefore = await file('workspace.json').readAsString();
      final String backupBefore = await file('workspace.backup.json')
          .readAsString();
      // A deterministic portable failure, without permissions tricks or mocks.
      final Directory blockedTemporary = Directory(
        file('workspace.tmp.json').path,
      );
      await blockedTemporary.create();
      await expectLater(
        store.save(workspace('Failed version')),
        throwsA(isA<FileSystemException>()),
      );
      expect(await file('workspace.json').readAsString(), primaryBefore);
      expect(await file('workspace.backup.json').readAsString(), backupBefore);
      expect((await store.load()).workspace.page.title, 'Prior version');
      await blockedTemporary.delete();
      await store.save(workspace('Successful retry'));
      expect((await store.load()).workspace.page.title, 'Successful retry');
      expect(
        (await readWorkspace('workspace.backup.json')).page.title,
        'Prior version',
      );
    });
  });

  group('recovery and evidence', () {
    test(
      'corrupt primary falls back to validated backup without modifying either',
      () async {
        await writeWorkspace('workspace.backup.json', workspace('Recovered'));
        const String corrupt = '{"schemaVersion":4,"truncated":';
        await file('workspace.json').writeAsString(corrupt, flush: true);
        final String backupBefore = await file('workspace.backup.json')
            .readAsString();
        final LoadResult result = await store.load();
        expect(result.workspace.page.title, 'Recovered');
        expect(result.warnings.join(' '), contains('Recovered'));
        expect(result.warnings.join(' '), contains('workspace.json'));
        expect(await file('workspace.json').readAsString(), corrupt);
        expect(
          await file('workspace.backup.json').readAsString(),
          backupBefore,
        );
        expect(await directory.list().length, 2);
      },
    );

    test(
      'save after recovery preserves corrupt primary evidence and valid backup',
      () async {
        await writeWorkspace('workspace.backup.json', workspace('Recovered'));
        final Uint8List corrupt = Uint8List.fromList(<int>[255, 0, 7, 123]);
        await file('workspace.json').writeAsBytes(corrupt, flush: true);
        final Workspace recovered = (await store.load()).workspace
          ..page.title = 'Repaired';
        await store.save(recovered);
        expect((await readWorkspace('workspace.json')).page.title, 'Repaired');
        expect(
          (await readWorkspace('workspace.backup.json')).page.title,
          'Recovered',
        );
        final List<File> evidence = await directory
            .list()
            .where(
              (entry) =>
                  entry is File &&
                  entry.path.contains('workspace.json.corrupt-'),
            )
            .cast<File>()
            .toList();
        expect(evidence, hasLength(1));
        expect(await evidence.single.readAsBytes(), orderedEquals(corrupt));
      },
    );

    test('missing primary recovers from backup, not a starter', () async {
      await writeWorkspace('workspace.backup.json', workspace('Backup only'));
      final LoadResult result = await store.load();
      expect(result.workspace.page.title, 'Backup only');
      expect(result.warnings.join(' '), contains('Recovered'));
      expect(await file('workspace.json').exists(), isFalse);
    });

    test('validated temporary recovers an interrupted first save', () async {
      await writeWorkspace('workspace.tmp.json', workspace('Staged notes'));
      final LoadResult recovered = await store.load();
      expect(recovered.workspace.page.title, 'Staged notes');
      expect(recovered.warnings.join(' '), contains('workspace.tmp.json'));
      recovered.workspace.page.title = 'After recovery';
      await store.save(recovered.workspace);
      expect(
        (await readWorkspace('workspace.json')).page.title,
        'After recovery',
      );
      expect(
        (await readWorkspace('workspace.backup.json')).page.title,
        'Staged notes',
      );
    });

    test('valid primary wins over backup and uncommitted temporary', () async {
      await writeWorkspace('workspace.json', workspace('Committed primary'));
      await writeWorkspace('workspace.backup.json', workspace('Older backup'));
      await writeWorkspace(
        'workspace.tmp.json',
        workspace('Uncommitted temporary'),
      );
      expect((await store.load()).workspace.page.title, 'Committed primary');
    });

    test(
      'corrupt backup is validated, skipped, and preserved on next save',
      () async {
        await file('workspace.json').writeAsString('broken primary');
        await file('workspace.backup.json').writeAsString('broken backup');
        await writeWorkspace(
          'workspace.tmp.json',
          workspace('Valid staged copy'),
        );
        final LoadResult result = await store.load();
        expect(result.workspace.page.title, 'Valid staged copy');
        expect(result.warnings.join(' '), contains('workspace.backup.json'));
        await store.save(result.workspace);
        final List<File> evidence = await directory
            .list()
            .where((entry) => entry is File && entry.path.contains('.corrupt-'))
            .cast<File>()
            .toList();
        expect(evidence, hasLength(2));
        expect(
          await Future.wait(evidence.map((entry) => entry.readAsString())),
          unorderedEquals(<String>['broken primary', 'broken backup']),
        );
        expect(
          (await readWorkspace('workspace.backup.json')).page.title,
          'Valid staged copy',
        );
      },
    );

    test(
      'corrupt temporary evidence is archived rather than truncated by save',
      () async {
        await writeWorkspace('workspace.json', workspace('Valid notes'));
        await file('workspace.tmp.json').writeAsString('partial staged write');
        await store.save(workspace('New notes'));
        final List<File> evidence = await directory
            .list()
            .where(
              (entry) =>
                  entry is File &&
                  entry.path.contains('workspace.tmp.json.corrupt-'),
            )
            .cast<File>()
            .toList();
        expect(evidence, hasLength(1));
        expect(await evidence.single.readAsString(), 'partial staged write');
      },
    );

    test('all corrupt copies throw recoverable error; load and save never reset them', () async {
      final Map<String, String> originals = <String, String>{
        'workspace.json': '{bad primary',
        'workspace.backup.json': '{"schemaVersion":999}',
        'workspace.tmp.json': '[]',
      };
      for (final MapEntry<String, String> entry in originals.entries) {
        await file(entry.key).writeAsString(entry.value);
      }
      // A retained legacy preference is not used to silently resurrect stale
      // data when newer workspace files exist but cannot be recovered.
      await preferences.setString(
        WorkspaceStore.legacyPreferenceKey,
        jsonEncode(legacy()),
      );
      await expectLater(
        store.load(),
        throwsA(isA<WorkspaceRecoveryException>()),
      );
      await expectLater(
        store.save(Workspace.starter()),
        throwsA(isA<WorkspaceRecoveryException>()),
      );
      for (final MapEntry<String, String> entry in originals.entries) {
        expect(await file(entry.key).readAsString(), entry.value);
      }
      expect(await directory.list().length, originals.length);
    });

    test(
      'wrongly typed reserved path is not mistaken for absent data',
      () async {
        await Directory(file('workspace.json').path).create();
        await expectLater(
          store.load(),
          throwsA(isA<WorkspaceRecoveryException>()),
        );
        await expectLater(
          store.save(Workspace.starter()),
          throwsA(isA<WorkspaceRecoveryException>()),
        );
        expect(await Directory(file('workspace.json').path).exists(), isTrue);
        expect(await file('workspace.backup.json').exists(), isFalse);
      },
    );

    test(
      'unwritable primary path recovers backup and refuses destructive save',
      () async {
        final Directory blockedPrimary = Directory(file('workspace.json').path);
        await blockedPrimary.create();
        await writeWorkspace(
          'workspace.backup.json',
          workspace('Safe recovery copy'),
        );
        final String backupBefore = await file('workspace.backup.json')
            .readAsString();
        final LoadResult recovered = await store.load();
        expect(recovered.workspace.page.title, 'Safe recovery copy');
        expect(recovered.warnings.join(' '), contains('workspace.json'));
        recovered.workspace.page.title = 'Cannot promote yet';
        await expectLater(
          store.save(recovered.workspace),
          throwsA(isA<FileSystemException>()),
        );
        expect(await blockedPrimary.exists(), isTrue);
        expect(
          await file('workspace.backup.json').readAsString(),
          backupBefore,
        );
        expect((await store.load()).workspace.page.title, 'Safe recovery copy');
      },
    );

    test(
      'orphaned corrupt evidence is not treated as a brand-new store',
      () async {
        final File evidence = file('workspace.json.corrupt-previous-failure');
        await evidence.writeAsString('Original damaged notes');
        await expectLater(
          store.load(),
          throwsA(isA<WorkspaceRecoveryException>()),
        );
        await expectLater(
          store.save(Workspace.starter()),
          throwsA(isA<WorkspaceRecoveryException>()),
        );
        expect(await evidence.readAsString(), 'Original damaged notes');
        expect(await file('workspace.json').exists(), isFalse);
      },
    );

    test('syntactically valid but malformed primary does not defeat backup recovery', () async {
      await file('workspace.json').writeAsString(
        jsonEncode(<String, dynamic>{
          'schemaVersion': 4,
          'notebooks': <dynamic>[],
        }),
      );
      await writeWorkspace(
        'workspace.backup.json',
        workspace('Structurally valid'),
      );
      final LoadResult loaded = await store.load();
      expect(loaded.workspace.page.title, 'Structurally valid');
      expect(loaded.warnings, isNotEmpty);
    });
  });

  group('legacy migration', () {
    test(
      'migrates names, ink and every available photo to durable embedded bytes',
      () async {
        final File firstPhoto = file('source-photo.bin');
        final File secondPhoto = file('other-source-photo.bin');
        final Uint8List firstBytes = Uint8List.fromList(<int>[1, 2, 3, 4]);
        final Uint8List secondBytes = Uint8List.fromList(<int>[5, 6, 7, 8]);
        await firstPhoto.writeAsBytes(firstBytes);
        await secondPhoto.writeAsBytes(secondBytes);
        final String original = jsonEncode(
          legacy(photo: firstPhoto.path, otherPhoto: secondPhoto.path),
        );
        await preferences.setString(
          WorkspaceStore.legacyPreferenceKey,
          original,
        );

        final LoadResult result = await store.load();
        expect(
          result.workspace.notebooks.map((value) => value.name),
          orderedEquals(<String>['Field Notes', 'Ideas']),
        );
        expect(result.workspace.page.title, 'Survey drawing');
        expect(
          result.workspace.page.strokes.single.points.first.x,
          pageWidth * 0.25,
        );
        expect(
          result.workspace.page.strokes.single.points.first.y,
          pageHeight * 0.5,
        );
        expect(
          result.workspace.page.images.single.bytes,
          orderedEquals(firstBytes),
        );
        expect(
          result
              .workspace
              .notebooks
              .last
              .sections
              .first
              .pages
              .first
              .images
              .single
              .bytes,
          orderedEquals(secondBytes),
        );
        expect(result.warnings.join(' '), contains('migrated'));
        expect(
          preferences.getString(WorkspaceStore.legacyPreferenceKey),
          original,
        );
        expect(await file('workspace.json').exists(), isTrue);

        // Removing all original photos must not break reloading or portable export.
        await firstPhoto.delete();
        await secondPhoto.delete();
        final Workspace reopened = (await WorkspaceStore(
          directory: directory,
          preferences: preferences,
        ).load()).workspace;
        expect(reopened.page.images.single.bytes, orderedEquals(firstBytes));
        final Workspace imported = store.importBackup(
          store.exportBackup(reopened),
        );
        expect(
          imported
              .notebooks
              .last
              .sections
              .first
              .pages
              .first
              .images
              .single
              .bytes,
          orderedEquals(secondBytes),
        );
        expect(
          preferences.getString(WorkspaceStore.legacyPreferenceKey),
          original,
        );
      },
    );

    test('missing legacy photo produces visible warning, keeps notes and preference', () async {
      final String missingPath = file('missing-photo.jpg').path;
      final String original = jsonEncode(legacy(photo: missingPath));
      await preferences.setString(WorkspaceStore.legacyPreferenceKey, original);
      final LoadResult result = await store.load();
      expect(result.workspace.page.title, 'Survey drawing');
      expect(result.workspace.page.strokes, hasLength(1));
      expect(result.workspace.page.images, isEmpty);
      expect(result.warnings.join(' '), contains(missingPath));
      expect(result.warnings.join(' '), contains('legacy photo'));
      expect(
        preferences.getString(WorkspaceStore.legacyPreferenceKey),
        original,
      );
    });

    test(
      'empty legacy photo warns instead of aborting valid note migration',
      () async {
        final File empty = file('empty-photo.jpg');
        await empty.writeAsBytes(<int>[]);
        await preferences.setString(
          WorkspaceStore.legacyPreferenceKey,
          jsonEncode(legacy(photo: empty.path)),
        );
        final LoadResult result = await store.load();
        expect(result.workspace.page.title, 'Survey drawing');
        expect(result.workspace.page.images, isEmpty);
        expect(result.warnings.join(' '), contains('empty'));
      },
    );

    test('corrupt legacy JSON is not silently replaced or removed', () async {
      const String corrupt = '{incomplete legacy';
      await preferences.setString(WorkspaceStore.legacyPreferenceKey, corrupt);
      await expectLater(
        store.load(),
        throwsA(isA<WorkspaceRecoveryException>()),
      );
      await expectLater(
        store.save(Workspace.starter()),
        throwsA(isA<WorkspaceRecoveryException>()),
      );
      expect(
        preferences.getString(WorkspaceStore.legacyPreferenceKey),
        corrupt,
      );
      expect(await directory.list().toList(), isEmpty);
    });

    test(
      'saving before loading cannot bypass a valid legacy workspace',
      () async {
        final String original = jsonEncode(legacy());
        await preferences.setString(
          WorkspaceStore.legacyPreferenceKey,
          original,
        );
        await expectLater(
          store.save(Workspace.starter()),
          throwsA(isA<WorkspaceRecoveryException>()),
        );
        expect(
          preferences.getString(WorkspaceStore.legacyPreferenceKey),
          original,
        );
        expect(await file('workspace.json').exists(), isFalse);
        expect((await store.load()).workspace.page.title, 'Survey drawing');
        await store.save(workspace('Edit after migration'));
        expect(
          (await store.load()).workspace.page.title,
          'Edit after migration',
        );
        expect(
          preferences.getString(WorkspaceStore.legacyPreferenceKey),
          original,
        );
      },
    );

    test('malformed legacy hierarchy is not a new empty workspace', () async {
      final String corrupt = jsonEncode(<String, dynamic>{
        'notebooks': <String>[],
        'pages': <String, dynamic>{},
      });
      await preferences.setString(WorkspaceStore.legacyPreferenceKey, corrupt);
      await expectLater(
        store.load(),
        throwsA(isA<WorkspaceRecoveryException>()),
      );
      expect(
        preferences.getString(WorkspaceStore.legacyPreferenceKey),
        corrupt,
      );
      expect(await file('workspace.json').exists(), isFalse);
    });

    test('wrong preference type is preserved and reported', () async {
      await preferences.setInt(WorkspaceStore.legacyPreferenceKey, 42);
      await expectLater(
        store.load(),
        throwsA(isA<WorkspaceRecoveryException>()),
      );
      expect(preferences.getInt(WorkspaceStore.legacyPreferenceKey), 42);
      expect(await directory.list().toList(), isEmpty);
    });
  });

  group('portable backups', () {
    test('round trips content and photos with new IDs without writing or replacing notes', () async {
      final Workspace original = workspace('Portable notes');
      original.page.texts.add(NoteText(text: 'A portable annotation'));
      original.page.images.add(
        NoteImage(bytes: Uint8List.fromList(<int>[9, 8, 7])),
      );
      original.page.strokes.add(
        InkStroke(
          points: <InkPoint>[InkPoint(x: 20, y: 30), InkPoint(x: 40, y: 50)],
        ),
      );
      await store.save(workspace('Current local notebook'));
      final String localBefore = await file('workspace.json').readAsString();
      final Uint8List bytes = store.exportBackup(original);
      final Map<String, dynamic> json =
          jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      expect(json['format'], 'poppys-notes');
      expect(json['version'], 1);
      expect((json['workspace'] as Map<String, dynamic>)['schemaVersion'], 4);
      final Workspace imported = store.importBackup(bytes);
      expect(imported.page.title, 'Portable notes');
      expect(imported.page.texts.single.text, 'A portable annotation');
      expect(imported.page.images.single.bytes, orderedEquals(<int>[9, 8, 7]));
      expect(imported.page.strokes.single.points.last.x, 40);
      expect(imported.notebook.id, isNot(original.notebook.id));
      expect(imported.section.id, isNot(original.section.id));
      expect(imported.page.id, isNot(original.page.id));
      expect(
        imported.page.images.single.id,
        isNot(original.page.images.single.id),
      );
      expect(
        imported.page.texts.single.id,
        isNot(original.page.texts.single.id),
      );
      expect(
        imported.page.strokes.single.id,
        isNot(original.page.strokes.single.id),
      );
      expect(original.page.title, 'Portable notes');
      expect(await file('workspace.json').readAsString(), localBefore);
      expect(preferences.get(WorkspaceStore.legacyPreferenceKey), isNull);
    });

    test('rejects unsupported, incomplete and wrongly typed envelopes', () {
      final Map<String, dynamic> valid = Workspace.starter().toJson();
      for (final Uint8List bytes in <Uint8List>[
        envelope(valid, format: 'another-app'),
        envelope(valid, version: 2),
        envelope(valid, version: 1.0),
        envelope(valid, version: '1'),
        envelope(null),
        envelope(<dynamic>[]),
        Uint8List.fromList(utf8.encode('{}')),
        Uint8List.fromList(utf8.encode(jsonEncode(valid))),
        Uint8List.fromList(
          utf8.encode(
            jsonEncode(<String, dynamic>{
              'format': 'poppys-notes',
              'version': 1,
              'workspace': valid,
              'unexpected': true,
            }),
          ),
        ),
      ]) {
        expect(() => store.importBackup(bytes), throwsFormatException);
      }
    });

    test('rejects invalid UTF-8, malformed JSON and non-object roots', () {
      for (final Uint8List bytes in <Uint8List>[
        Uint8List.fromList(<int>[255, 254]),
        Uint8List.fromList(utf8.encode('{broken')),
        Uint8List.fromList(utf8.encode('[]')),
        Uint8List.fromList(utf8.encode('null')),
      ]) {
        expect(() => store.importBackup(bytes), throwsFormatException);
      }
    });

    test('validates the contained model, image data and schema', () {
      final Map<String, dynamic> wrongSchema = Workspace.starter().toJson()
        ..['schemaVersion'] = 999;
      expect(
        () => store.importBackup(envelope(wrongSchema)),
        throwsFormatException,
      );
      expect(
        () => store.importBackup(
          envelope(<String, dynamic>{
            'schemaVersion': 4,
            'notebooks': <dynamic>[],
          }),
        ),
        throwsFormatException,
      );

      final Workspace withImage = workspace('Image validation')
        ..page.images.add(NoteImage(bytes: Uint8List.fromList(<int>[1])));
      final Map<String, dynamic> badImage = withImage.toJson();
      final Map<String, dynamic> notebook =
          (badImage['notebooks'] as List).first as Map<String, dynamic>;
      final Map<String, dynamic> section =
          (notebook['sections'] as List).first as Map<String, dynamic>;
      final Map<String, dynamic> page =
          (section['pages'] as List).first as Map<String, dynamic>;
      final Map<String, dynamic> image =
          (page['images'] as List).first as Map<String, dynamic>;
      // Contract models serialize their embedded byte field as base64. Locate
      // that string without coupling this regression to its JSON key name.
      final String byteKey = image.keys.firstWhere(
        (key) => image[key] == base64Encode(<int>[1]),
      );
      image[byteKey] = 'not valid base64!!!';
      expect(
        () => store.importBackup(envelope(badImage)),
        throwsFormatException,
      );
    });

    test('rejects oversized input before decoding', () {
      final Uint8List oversized = Uint8List(WorkspaceStore.maxBackupBytes + 1);
      expect(() => store.importBackup(oversized), throwsFormatException);
    });

    test('rejects excessive JSON nesting before recursive decoding', () {
      final String nested =
          '${List<String>.filled(101, '[').join()}0'
          '${List<String>.filled(101, ']').join()}';
      expect(
        () => store.importBackup(Uint8List.fromList(utf8.encode(nested))),
        throwsFormatException,
      );
    });

    test(
      'JSON bracket characters inside text are not mistaken for nesting',
      () {
        final Workspace original = workspace('Text delimiters');
        original.page.texts.add(
          NoteText(text: '${List<String>.filled(120, '[{"').join()}\\end'),
        );
        final Workspace imported = store.importBackup(
          store.exportBackup(original),
        );
        expect(
          imported.page.texts.single.text,
          original.page.texts.single.text,
        );
      },
    );
  });
}
