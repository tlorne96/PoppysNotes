import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const int maxUpdateBytes = 200 * 1024 * 1024;
const int maxUpdateMetadataBytes = 2 * 1024 * 1024;
const int _maxRedirects = 5;
const String _owner = 'tlorne96';
const String _repository = 'PoppysNotes';

class InstalledApp {
  const InstalledApp({
    required this.versionName,
    required this.versionCode,
    required this.abi,
    required this.updateDirectory,
  });

  final String versionName;
  final int versionCode;
  final String abi;
  final String updateDirectory;
}

class AppUpdate {
  const AppUpdate({
    required this.version,
    required this.tag,
    required this.title,
    required this.notes,
    required this.releaseUrl,
    required this.downloadUri,
    required this.assetName,
    required this.sha256,
    required this.bytes,
    required this.prerelease,
  });

  final String version;
  final String tag;
  final String title;
  final String notes;
  final Uri releaseUrl;
  final Uri downloadUri;
  final String assetName;
  final String sha256;
  final int bytes;
  final bool prerelease;
}

class PreparedUpdate {
  const PreparedUpdate({required this.update, required this.file});

  final AppUpdate update;
  final File file;
}

class UpdateCancelled implements Exception {
  const UpdateCancelled();

  @override
  String toString() => 'Update cancelled.';
}

class UpdateException implements Exception {
  const UpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}

class UpdateCancellation {
  bool _cancelled = false;
  final Set<void Function()> _listeners = {};

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final listener in _listeners.toList()) {
      try {
        listener();
      } catch (_) {
        // A faulty abort hook must not prevent the other operations cancelling.
      }
    }
    _listeners.clear();
  }

  void _check() {
    if (_cancelled) throw const UpdateCancelled();
  }

  void Function() _listen(void Function() listener) {
    if (_cancelled) {
      listener();
      return () {};
    }
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }
}

abstract class UpdateClient {
  bool get isSupported;
  Future<InstalledApp> installedApp();
  Future<AppUpdate?> check();
  Future<PreparedUpdate> download(
    AppUpdate update, {
    required void Function(int received, int total) onProgress,
    required UpdateCancellation cancellation,
  });
  Future<bool> canInstallUpdates();
  Future<void> requestInstallPermission();
  Future<void> install(PreparedUpdate update);
  void dispose();
}

/// Minimal native-channel seam. Inject a fake to test without Android.
abstract class UpdatePlatform {
  bool get isSupported;
  Future<Object?> invoke(String method, [Map<String, Object?>? arguments]);
}

class MethodChannelUpdatePlatform implements UpdatePlatform {
  const MethodChannelUpdatePlatform({
    this.channel = const MethodChannel('com.example.notebook_pro/updates'),
  });

  final MethodChannel channel;

  @override
  bool get isSupported => !kIsWeb && Platform.isAndroid;

  @override
  Future<Object?> invoke(String method, [Map<String, Object?>? arguments]) =>
      channel.invokeMethod<Object?>(method, arguments);
}

/// A single response, with redirects deliberately NOT followed by transport.
/// [abort] must stop the response/request, including an idle body stream.
class UpdateResponse {
  UpdateResponse({
    required this.statusCode,
    required this.body,
    this.contentLength = -1,
    Map<String, String> headers = const {},
    void Function()? abort,
  }) : headers = Map.unmodifiable({
         for (final entry in headers.entries)
           entry.key.toLowerCase(): entry.value,
       }),
       // Keep a public named argument while owning the callback privately.
       // ignore: prefer_initializing_formals
       _abort = abort;

  final int statusCode;
  final int contentLength;
  final Stream<List<int>> body;
  final Map<String, String> headers;
  final void Function()? _abort;
  bool _closed = false;

  void abort() {
    if (_closed) return;
    _closed = true;
    try {
      _abort?.call();
    } catch (_) {
      // Abort is best-effort cleanup and must not hide the original failure.
    }
  }
}

/// Implementations must not follow redirects, attach credentials, or weaken TLS.
/// Ownership transfers to the client, which disposes the transport.
abstract class UpdateTransport {
  Future<UpdateResponse> get(
    Uri uri, {
    required UpdateCancellation cancellation,
    required Duration timeout,
  });
  void dispose();
}

class IoUpdateTransport implements UpdateTransport {
  HttpClient? _client;
  bool _disposed = false;

  @override
  Future<UpdateResponse> get(
    Uri uri, {
    required UpdateCancellation cancellation,
    required Duration timeout,
  }) async {
    if (_disposed) throw StateError('Update transport is disposed.');
    cancellation._check();
    final client = _client ??= HttpClient()..autoUncompress = false;
    client.connectionTimeout = timeout;
    // No auth, cookies, referrer, or incoming query is forwarded to another URL.
    HttpClientRequest? request;
    final pending = client.getUrl(uri).then((value) {
      request = value;
      if (_disposed || cancellation.isCancelled) value.abort();
      return value;
    });
    final opened = await _wait(
      pending,
      cancellation,
      timeout,
      onAbort: () => request?.abort(),
    );
    opened.followRedirects = false;
    opened.maxRedirects = 0;
    opened.headers.set(HttpHeaders.userAgentHeader, 'PoppysNotes-Updater');
    opened.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    opened.headers.set(
      HttpHeaders.acceptHeader,
      uri.host == 'api.github.com'
          ? 'application/vnd.github+json'
          : 'application/octet-stream',
    );
    final unlisten = cancellation._listen(opened.abort);
    try {
      final response = await _wait(
        opened.close(),
        cancellation,
        timeout,
        onAbort: opened.abort,
      );
      final headers = <String, String>{};
      response.headers.forEach((name, values) {
        headers[name.toLowerCase()] = values.join(',');
      });
      final body = _AbortableBody(response);
      return UpdateResponse(
        statusCode: response.statusCode,
        contentLength: response.contentLength,
        headers: headers,
        body: body,
        abort: () {
          unlisten();
          opened.abort();
          body.abort();
        },
      );
    } catch (_) {
      unlisten();
      opened.abort();
      rethrow;
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _client?.close(force: true);
    _client = null;
  }
}

/// Cancels even a response that has not been listened to (e.g. a redirect).
/// Aborting only HttpClientRequest is insufficient after headers have arrived.
class _AbortableBody extends Stream<List<int>> {
  _AbortableBody(this._source);
  final Stream<List<int>> _source;
  StreamSubscription<List<int>>? _subscription;
  bool _listened = false;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    if (_listened) throw StateError('Update response already listened to.');
    _listened = true;
    return _subscription = _source.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  void abort() {
    if (!_listened) {
      _listened = true;
      _subscription = _source.listen(null, onError: (Object _) {});
    }
    final subscription = _subscription;
    if (subscription != null) {
      unawaited(subscription.cancel().catchError((Object _) {}));
    }
  }
}

/// Selects the highest strictly newer valid SemVer, independent of dates and
/// response order. GitHub preview releases are included by default. Invalid
/// releases/assets are ignored; invalid installed versions fail closed.
AppUpdate? selectAppUpdate(
  Object? releases, {
  required String installedVersion,
  String abi = 'arm64-v8a',
  bool includePrereleases = true,
}) {
  final installed = _SemanticVersion.parse(installedVersion);
  if (installed == null || releases is! List || abi != 'arm64-v8a') {
    return null;
  }
  AppUpdate? selected;
  _SemanticVersion? selectedVersion;
  for (final item in releases) {
    if (item is! Map || item['draft'] != false) continue;
    final tag = item['tag_name'];
    final preview = item['prerelease'];
    if (tag is! String || preview is! bool) continue;
    final version = _SemanticVersion.parse(tag);
    if (version == null || version.compareTo(installed) <= 0) continue;
    final isPreview = preview || version.prerelease.isNotEmpty;
    if (!includePrereleases && isPreview) continue;
    final releaseUrl = _parseUri(item['html_url']);
    if (releaseUrl == null || !_releaseUri(releaseUrl, tag)) continue;
    final title = item['name'];
    final notes = item['body'];
    if (title != null && title is! String) continue;
    if (notes != null && notes is! String) continue;
    final assets = item['assets'];
    if (assets is! List) continue;
    final name = 'PoppysNotes-${version.normalized}-arm64-release.apk';
    for (final asset in assets) {
      if (asset is! Map ||
          asset['name'] != name ||
          asset['state'] != 'uploaded') {
        continue;
      }
      final size = asset['size'];
      final digest = asset['digest'];
      final downloadUri = _parseUri(asset['browser_download_url']);
      if (size is! int ||
          size < 1 ||
          size > maxUpdateBytes ||
          digest is! String ||
          digest.length != 'sha256:'.length + 64 ||
          !RegExp(r'^sha256:[a-fA-F0-9]{64}$').hasMatch(digest) ||
          downloadUri == null ||
          !_assetUri(downloadUri, tag, name)) {
        continue;
      }
      if (selectedVersion == null || version.compareTo(selectedVersion) > 0) {
        selectedVersion = version;
        selected = AppUpdate(
          version: version.normalized,
          tag: tag,
          title: title is String && title.isNotEmpty ? title : tag,
          notes: notes is String ? notes : '',
          releaseUrl: releaseUrl,
          downloadUri: downloadUri,
          assetName: name,
          sha256: digest.substring(7).toLowerCase(),
          bytes: size,
          prerelease: isPreview,
        );
      }
    }
  }
  return selected;
}

class GitHubUpdateClient implements UpdateClient {
  GitHubUpdateClient({
    UpdatePlatform? platform,
    UpdateTransport? transport,
    this.requestTimeout = const Duration(seconds: 30),
    this.downloadTimeout = const Duration(minutes: 15),
  }) : _platform = platform ?? const MethodChannelUpdatePlatform(),
       _transport = transport ?? IoUpdateTransport() {
    if (requestTimeout <= Duration.zero || downloadTimeout <= Duration.zero) {
      throw ArgumentError('Update timeouts must be positive.');
    }
  }

  static final Uri releasesUri = Uri.parse(
    'https://api.github.com/repos/$_owner/$_repository/releases?per_page=30',
  );

  final UpdatePlatform _platform;
  final UpdateTransport _transport;
  final Duration requestTimeout;
  final Duration downloadTimeout;
  final Set<UpdateCancellation> _active = {};
  bool _disposed = false;
  bool _downloading = false;
  static int _fileSequence = 0;

  @override
  bool get isSupported => _platform.isSupported;

  void _ensureAvailable() {
    if (_disposed) throw StateError('Update client is disposed.');
    if (!isSupported) throw UnsupportedError('Updates require Android.');
  }

  Future<T> _run<T>(
    Future<T> Function(UpdateCancellation) action, {
    UpdateCancellation? cancellation,
  }) async {
    _ensureAvailable();
    final token = UpdateCancellation();
    final unlink = cancellation?._listen(token.cancel);
    try {
      token._check();
      _active.add(token);
      return await action(token);
    } finally {
      unlink?.call();
      _active.remove(token);
    }
  }

  Future<Object?> _invoke(
    String method,
    UpdateCancellation token, [
    Map<String, Object?>? arguments,
  ]) {
    token._check();
    return _wait(_platform.invoke(method, arguments), token, requestTimeout);
  }

  Future<InstalledApp> _installed(UpdateCancellation token) async {
    final data = await _invoke('getInstalledInfo', token);
    if (data is! Map) {
      throw const UpdateException('Invalid installed app information.');
    }
    final version = data['versionName'];
    final code = data['versionCode'];
    final abi = data['abi'];
    final directory = data['updateDirectory'];
    if (version is! String ||
        _SemanticVersion.parse(version) == null ||
        code is! int ||
        code < 1 ||
        abi is! String ||
        directory is! String ||
        directory.isEmpty ||
        directory.contains('\u0000') ||
        !Directory(directory).isAbsolute) {
      throw const UpdateException('Invalid installed app information.');
    }
    return InstalledApp(
      versionName: version,
      versionCode: code,
      abi: abi,
      updateDirectory: directory,
    );
  }

  @override
  Future<InstalledApp> installedApp() => _run(_installed);

  @override
  Future<AppUpdate?> check() => _run((token) async {
    final installed = await _installed(token);
    if (installed.abi != 'arm64-v8a') return null;
    final deadline = _Deadline(requestTimeout);
    final response = await _get(releasesUri, token, deadline, metadata: true);
    try {
      _checkEncoding(response);
      if (response.contentLength > maxUpdateMetadataBytes) {
        throw const UpdateException('Release metadata is too large.');
      }
      final bytes = BytesBuilder(copy: false);
      var received = 0;
      await _consume(response, token, deadline, requestTimeout, (chunk) async {
        received += chunk.length;
        if (received > maxUpdateMetadataBytes) {
          throw const UpdateException('Release metadata is too large.');
        }
        bytes.add(chunk);
      });
      if (response.contentLength >= 0 && received != response.contentLength) {
        throw const UpdateException('Incomplete release metadata.');
      }
      Object? decoded;
      try {
        decoded = jsonDecode(utf8.decode(bytes.takeBytes()));
      } on FormatException {
        throw const UpdateException('Invalid release metadata.');
      }
      if (decoded is! List) {
        throw const UpdateException('Invalid release metadata.');
      }
      token._check();
      return selectAppUpdate(
        decoded,
        installedVersion: installed.versionName,
        abi: installed.abi,
      );
    } finally {
      response.abort();
    }
  });

  Future<UpdateResponse> _get(
    Uri initial,
    UpdateCancellation token,
    _Deadline deadline, {
    required bool metadata,
  }) async {
    var uri = initial;
    for (var redirects = 0; ; redirects++) {
      token._check();
      final timeout = deadline.remaining(requestTimeout);
      var accepting = true;
      final pending = _request(uri, token, timeout).then((response) {
        if (!accepting || token.isCancelled) response.abort();
        return response;
      });
      final UpdateResponse response;
      try {
        response = await _wait(
          pending,
          token,
          timeout,
          onAbort: () {
            accepting = false;
            token.cancel();
          },
        );
      } finally {
        accepting = false;
      }
      if ([301, 302, 303, 307, 308].contains(response.statusCode)) {
        try {
          if (redirects >= _maxRedirects) {
            throw const UpdateException('Too many update redirects.');
          }
          final location = response.headers['location'];
          if (location == null || location.isEmpty) {
            throw const UpdateException('Invalid update redirect.');
          }
          final Uri next;
          try {
            next = uri.resolve(location);
          } on FormatException {
            throw const UpdateException('Invalid update redirect.');
          }
          if (!_allowedRedirect(next, metadata: metadata, initial: initial)) {
            throw const UpdateException('Unsafe update redirect.');
          }
          uri = next;
        } finally {
          response.abort();
        }
        continue;
      }
      if (response.statusCode != HttpStatus.ok) {
        response.abort();
        // Do not include signed redirect URLs/query strings in diagnostics.
        throw UpdateException(
          'Update server returned HTTP ${response.statusCode}.',
        );
      }
      return response;
    }
  }

  Future<UpdateResponse> _request(
    Uri uri,
    UpdateCancellation token,
    Duration timeout,
  ) async {
    try {
      return await _transport.get(uri, cancellation: token, timeout: timeout);
    } on IOException {
      // HttpException.toString() can contain a signed asset URI. Never expose
      // the transport exception (or its URI) to the update dialog.
      throw const UpdateException(
        'Unable to contact the update server. Check your connection and try again.',
      );
    }
  }

  void _validateUpdate(AppUpdate update, InstalledApp installed) {
    final version = _SemanticVersion.parse(update.version);
    final tag = _SemanticVersion.parse(update.tag);
    final current = _SemanticVersion.parse(installed.versionName);
    if (installed.abi != 'arm64-v8a' ||
        version == null ||
        tag == null ||
        current == null ||
        version.normalized != update.version ||
        tag.normalized != update.version ||
        version.compareTo(current) <= 0 ||
        update.assetName != 'PoppysNotes-${update.version}-arm64-release.apk' ||
        update.bytes < 1 ||
        update.bytes > maxUpdateBytes ||
        update.sha256.length != 64 ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(update.sha256) ||
        !_releaseUri(update.releaseUrl, update.tag) ||
        !_assetUri(update.downloadUri, update.tag, update.assetName)) {
      throw const UpdateException('Invalid or outdated update.');
    }
  }

  @override
  Future<PreparedUpdate> download(
    AppUpdate update, {
    required void Function(int received, int total) onProgress,
    required UpdateCancellation cancellation,
  }) => _run((token) async {
    if (_downloading) {
      throw StateError('An update download is already running.');
    }
    _downloading = true;
    File? partial;
    File? complete;
    RandomAccessFile? output;
    UpdateResponse? response;
    var success = false;
    var ownsPartial = false;
    var ownsComplete = false;
    try {
      final installed = await _installed(token);
      _validateUpdate(update, installed);
      token._check();
      final directory = Directory(installed.updateDirectory);
      await directory.create(recursive: true);
      final root = await directory.resolveSymbolicLinks();
      token._check();
      final random = Random.secure();
      final suffix = List.generate(
        4,
        (_) => random.nextInt(65536).toRadixString(16).padLeft(4, '0'),
      ).join();
      final stem =
          '$root${Platform.pathSeparator}poppys-'
          '${DateTime.now().microsecondsSinceEpoch}-${_fileSequence++}-$suffix.apk';
      partial = File('$stem.part');
      complete = File(stem);
      if (await partial.exists() || await complete.exists()) {
        throw const UpdateException('Cannot create a unique update file.');
      }
      final deadline = _Deadline(downloadTimeout);
      response = await _get(
        update.downloadUri,
        token,
        deadline,
        metadata: false,
      );
      _checkEncoding(response);
      if (response.contentLength >= 0 &&
          response.contentLength != update.bytes) {
        throw const UpdateException('Update size does not match the release.');
      }
      ownsPartial = true;
      output = await partial.open(mode: FileMode.writeOnly);
      token._check();
      onProgress(0, update.bytes);
      var received = 0;
      await _consume(response, token, deadline, requestTimeout, (chunk) async {
        if (chunk.length > update.bytes - received) {
          throw const UpdateException('Update exceeds its declared size.');
        }
        await output!.writeFrom(chunk);
        token._check();
        received += chunk.length;
        onProgress(received, update.bytes);
      });
      if (received != update.bytes) {
        throw const UpdateException('Incomplete update download.');
      }
      await output.flush();
      await output.close();
      output = null;
      token._check();
      // Native validation accepts only complete .apk files, never .part files.
      complete = await partial.rename(complete.path);
      ownsComplete = true;
      ownsPartial = false;
      partial = null;
      token._check();
      final verified = await _invoke(
        'verifyApk',
        token,
        _apkArguments(update, complete),
      );
      if (verified is! Map ||
          verified['versionName'] != update.version ||
          verified['versionCode'] is! int ||
          (verified['versionCode'] as int) <= installed.versionCode) {
        throw const UpdateException('Native update verification failed.');
      }
      token._check();
      success = true;
      return PreparedUpdate(update: update, file: complete);
    } finally {
      response?.abort();
      try {
        await output?.close();
      } finally {
        try {
          if (ownsPartial && partial != null && await partial.exists()) {
            await partial.delete();
          }
          if (!success &&
              ownsComplete &&
              complete != null &&
              await complete.exists()) {
            await complete.delete();
          }
        } finally {
          _downloading = false;
        }
      }
    }
  }, cancellation: cancellation);

  @override
  Future<bool> canInstallUpdates() => _run((token) async {
    final allowed = await _invoke('canInstallUpdates', token);
    if (allowed is! bool) {
      throw const UpdateException('Invalid installation permission response.');
    }
    return allowed;
  });

  @override
  Future<void> requestInstallPermission() => _run((token) async {
    await _invoke('requestInstallPermission', token);
  });

  @override
  Future<void> install(PreparedUpdate prepared) => _run((token) async {
    final installed = await _installed(token);
    _validateUpdate(prepared.update, installed);
    final root = await Directory(installed.updateDirectory)
        .resolveSymbolicLinks();
    final file = prepared.file;
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type != FileSystemEntityType.file || !file.path.endsWith('.apk')) {
      throw const UpdateException('Invalid prepared update file.');
    }
    final canonical = await file.resolveSymbolicLinks();
    // Require a direct child of the native-provided, private update directory.
    if (File(canonical).parent.path != root ||
        await file.length() != prepared.update.bytes) {
      throw const UpdateException('Invalid prepared update file.');
    }
    token._check();
    // The native method rechecks hash, package, signer, ABI, SDK and version code
    // and requires user action. Permission errors remain PlatformExceptions.
    await _invoke(
      'installApk',
      token,
      _apkArguments(prepared.update, File(canonical)),
    );
  });

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final token in _active.toList()) {
      token.cancel();
    }
    _transport.dispose();
  }
}

Map<String, Object?> _apkArguments(AppUpdate update, File file) => {
  'path': file.path,
  'sha256': update.sha256,
  'versionName': update.version,
  'size': update.bytes,
};

void _checkEncoding(UpdateResponse response) {
  final encoding = response.headers['content-encoding'];
  if (encoding != null && encoding.toLowerCase() != 'identity') {
    throw const UpdateException('Encoded update responses are not supported.');
  }
}

Future<void> _consume(
  UpdateResponse response,
  UpdateCancellation token,
  _Deadline deadline,
  Duration idleTimeout,
  Future<void> Function(List<int>) consume,
) async {
  final iterator = StreamIterator<List<int>>(response.body);
  try {
    while (await _wait(
      iterator.moveNext(),
      token,
      deadline.remaining(idleTimeout),
      onAbort: () {
        response.abort();
        unawaited(iterator.cancel());
      },
    )) {
      token._check();
      // Empty chunks do not extend the overall download deadline.
      deadline.remaining();
      await consume(iterator.current);
    }
    token._check();
  } on IOException {
    throw const UpdateException(
      'Update transfer failed. Check your connection and try again.',
    );
  } finally {
    response.abort();
    await iterator.cancel();
  }
}

/// Races both stalled futures and streams against cancellation/deadlines.
/// The losing future is always observed, so late errors are not unhandled.
Future<T> _wait<T>(
  Future<T> future,
  UpdateCancellation token,
  Duration timeout, {
  void Function()? onAbort,
}) async {
  final result = Completer<T>();
  void stop(Object error) {
    if (result.isCompleted) return;
    result.completeError(error);
    try {
      onAbort?.call();
    } catch (_) {
      // The error/cancellation still wins if a transport's abort hook fails.
    }
  }

  final unlisten = token._listen(() => stop(const UpdateCancelled()));
  final timer = Timer(
    timeout,
    () => stop(TimeoutException('Update operation timed out.')),
  );
  future.then(
    (value) {
      if (!result.isCompleted) result.complete(value);
    },
    onError: (Object error, StackTrace stack) {
      if (!result.isCompleted) result.completeError(error, stack);
    },
  );
  try {
    return await result.future;
  } finally {
    timer.cancel();
    unlisten();
  }
}

class _Deadline {
  _Deadline(this._duration);
  final Duration _duration;
  final Stopwatch _clock = Stopwatch()..start();

  Duration remaining([Duration? maximum]) {
    final duration = _duration - _clock.elapsed;
    if (duration <= Duration.zero) {
      throw TimeoutException('Update operation timed out.');
    }
    return maximum != null && duration > maximum ? maximum : duration;
  }
}

Uri? _parseUri(Object? value) {
  if (value is! String || value.length > 2048) return null;
  return Uri.tryParse(value);
}

bool _releaseUri(Uri uri, String tag) =>
    uri ==
    Uri(
      scheme: 'https',
      host: 'github.com',
      pathSegments: [_owner, _repository, 'releases', 'tag', tag],
    );

bool _assetUri(Uri uri, String tag, String name) =>
    uri ==
    Uri(
      scheme: 'https',
      host: 'github.com',
      pathSegments: [_owner, _repository, 'releases', 'download', tag, name],
    );

bool _allowedRedirect(Uri uri, {required bool metadata, required Uri initial}) {
  if (uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment ||
      uri.port != 443 ||
      uri.path.contains('\\') ||
      uri.pathSegments.any(
        (part) =>
            part.contains('/') ||
            part.contains('\\') ||
            RegExp(r'[\x00-\x1f\x7f]').hasMatch(part),
      )) {
    return false;
  }
  if (metadata) {
    // Metadata redirects may not change repository, endpoint or fixed query.
    return uri == GitHubUpdateClient.releasesUri;
  }
  if (uri.host == 'github.com') {
    // A GitHub hop cannot change the selected repository, tag or asset.
    return uri == initial;
  }
  // GitHub's signed asset URLs require their query. It is used only at the URL
  // supplied by GitHub, never copied to another host or exposed in diagnostics.
  return (uri.host == 'release-assets.githubusercontent.com' ||
          uri.host == 'objects.githubusercontent.com') &&
      uri.path.isNotEmpty;
}

class _SemanticVersion implements Comparable<_SemanticVersion> {
  _SemanticVersion(this.normalized, this.core, this.prerelease);

  final String normalized;
  final List<BigInt> core;
  final List<String> prerelease;

  static _SemanticVersion? parse(String input) {
    if (input.length > 128) return null;
    final normalized = input.startsWith('v') ? input.substring(1) : input;
    final match = RegExp(
      r'^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)'
      r'(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?'
      r'(?:\+([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$',
    ).firstMatch(normalized);
    if (match == null || match.end != normalized.length) return null;
    final prerelease = match.group(4)?.split('.') ?? <String>[];
    for (final identifier in prerelease) {
      if (RegExp(r'^[0-9]+$').hasMatch(identifier) &&
          identifier.length > 1 &&
          identifier.startsWith('0')) {
        return null;
      }
    }
    return _SemanticVersion(normalized, [
      for (var i = 1; i <= 3; i++) BigInt.parse(match.group(i)!),
    ], prerelease);
  }

  @override
  int compareTo(_SemanticVersion other) {
    for (var i = 0; i < 3; i++) {
      final comparison = core[i].compareTo(other.core[i]);
      if (comparison != 0) return comparison;
    }
    if (prerelease.isEmpty && other.prerelease.isEmpty) return 0;
    if (prerelease.isEmpty) return 1;
    if (other.prerelease.isEmpty) return -1;
    for (var i = 0; i < min(prerelease.length, other.prerelease.length); i++) {
      final left = prerelease[i];
      final right = other.prerelease[i];
      final leftNumber = RegExp(r'^[0-9]+$').hasMatch(left)
          ? BigInt.parse(left)
          : null;
      final rightNumber = RegExp(r'^[0-9]+$').hasMatch(right)
          ? BigInt.parse(right)
          : null;
      final int comparison;
      if (leftNumber != null && rightNumber != null) {
        comparison = leftNumber.compareTo(rightNumber);
      } else if (leftNumber != null) {
        comparison = -1;
      } else if (rightNumber != null) {
        comparison = 1;
      } else {
        comparison = left.compareTo(right);
      }
      if (comparison != 0) return comparison;
    }
    return prerelease.length.compareTo(other.prerelease.length);
  }
}
