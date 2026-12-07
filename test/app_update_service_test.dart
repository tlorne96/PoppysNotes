import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notebook_pro/services/app_update_service.dart';

final String _digest = List.filled(64, 'a').join();

Map<String, Object?> _release(
  String version, {
  String? tag,
  bool preview = false,
  bool draft = false,
  int size = 4,
}) {
  final releaseTag = tag ?? 'v$version';
  final name = 'PoppysNotes-$version-arm64-release.apk';
  return {
    'tag_name': releaseTag,
    'name': 'Poppy’s Notes $version',
    'body': 'Plain release notes.\nNo notebook data is sent.',
    'draft': draft,
    'prerelease': preview,
    'html_url': Uri(
      scheme: 'https',
      host: 'github.com',
      pathSegments: ['tlorne96', 'PoppysNotes', 'releases', 'tag', releaseTag],
    ).toString(),
    'assets': <Object?>[
      <String, Object?>{
        'name': name,
        'state': 'uploaded',
        'size': size,
        'digest': 'sha256:$_digest',
        'browser_download_url': Uri(
          scheme: 'https',
          host: 'github.com',
          pathSegments: [
            'tlorne96',
            'PoppysNotes',
            'releases',
            'download',
            releaseTag,
            name,
          ],
        ).toString(),
      },
    ],
  };
}

Map<String, Object?> _asset(Map<String, Object?> release) =>
    (release['assets'] as List<Object?>).first as Map<String, Object?>;

AppUpdate _update({int size = 4}) => selectAppUpdate([
  _release('1.3.0', preview: true, size: size),
], installedVersion: '1.2.1')!;

AppUpdate _copyUpdate(
  AppUpdate source, {
  String? version,
  String? tag,
  Uri? releaseUrl,
  Uri? downloadUri,
  String? assetName,
  String? sha256,
  int? bytes,
}) => AppUpdate(
  version: version ?? source.version,
  tag: tag ?? source.tag,
  title: source.title,
  notes: source.notes,
  releaseUrl: releaseUrl ?? source.releaseUrl,
  downloadUri: downloadUri ?? source.downloadUri,
  assetName: assetName ?? source.assetName,
  sha256: sha256 ?? source.sha256,
  bytes: bytes ?? source.bytes,
  prerelease: source.prerelease,
);

UpdateResponse _body(
  List<List<int>> chunks, {
  int length = -1,
  int status = 200,
  Map<String, String> headers = const {},
  void Function()? abort,
}) => UpdateResponse(
  statusCode: status,
  body: Stream<List<int>>.fromIterable(chunks),
  contentLength: length,
  headers: headers,
  abort: abort,
);

UpdateResponse _json(Object? value) {
  final bytes = utf8.encode(jsonEncode(value));
  return _body([bytes], length: bytes.length);
}

UpdateResponse _redirect(String location, {void Function()? abort}) =>
    _body([], status: 302, headers: {'Location': location}, abort: abort);

class _FakeTransport implements UpdateTransport {
  final List<Uri> requests = [];
  final List<Duration> timeouts = [];
  final List<UpdateCancellation> cancellations = [];
  final List<UpdateResponse> responses = [];
  FutureOr<UpdateResponse> Function(Uri, UpdateCancellation)? handler;
  bool disposed = false;

  @override
  Future<UpdateResponse> get(
    Uri uri, {
    required UpdateCancellation cancellation,
    required Duration timeout,
  }) async {
    requests.add(uri);
    timeouts.add(timeout);
    cancellations.add(cancellation);
    if (handler != null) return await handler!(uri, cancellation);
    if (responses.isEmpty) throw StateError('Unexpected transport request.');
    return responses.removeAt(0);
  }

  @override
  void dispose() => disposed = true;
}

class _NativeCall {
  _NativeCall(this.method, this.arguments);
  final String method;
  final Map<String, Object?>? arguments;
}

class _FakePlatform implements UpdatePlatform {
  _FakePlatform(this.directory);

  final Directory directory;
  @override
  bool isSupported = true;
  String version = '1.2.1';
  int code = 5;
  String abi = 'arm64-v8a';
  bool permission = true;
  Object? verification;
  Object? installedOverride;
  final List<_NativeCall> calls = [];
  final Map<String, Object> errors = {};
  FutureOr<Object?> Function(String, Map<String, Object?>?)? handler;

  @override
  Future<Object?> invoke(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    calls.add(_NativeCall(method, arguments));
    if (errors.containsKey(method)) throw errors[method]!;
    if (handler != null) return await handler!(method, arguments);
    switch (method) {
      case 'getInstalledInfo':
        return installedOverride ??
            {
              'versionName': version,
              'versionCode': code,
              'abi': abi,
              'updateDirectory': directory.path,
            };
      case 'verifyApk':
        return verification ??
            {'versionName': arguments!['versionName'], 'versionCode': code + 1};
      case 'canInstallUpdates':
        return permission;
      case 'requestInstallPermission':
      case 'installApk':
        return null;
      default:
        throw StateError('Unexpected native method: $method');
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('pure release selection', () {
    test('compares numeric versions rather than dates or lexical order', () {
      final result = selectAppUpdate([
        _release('1.9.9')..['published_at'] = '2099-01-01',
        _release('1.10.0')..['published_at'] = '2000-01-01',
        _release('1.3.0'),
      ], installedVersion: '1.2.1');
      expect(result!.version, '1.10.0');
      expect(result.tag, 'v1.10.0');
      expect(result.sha256, _digest);
    });

    test('includes GitHub previews even when tag is a stable SemVer', () {
      final result = selectAppUpdate([
        _release('1.3.0', preview: true),
      ], installedVersion: '1.2.1');
      expect(result!.prerelease, isTrue);
      expect(
        selectAppUpdate(
          [_release('1.3.0', preview: true)],
          installedVersion: '1.2.1',
          includePrereleases: false,
        ),
        isNull,
      );
    });

    test('orders numeric and alphanumeric SemVer prereleases correctly', () {
      final versions = [
        '2.0.0-alpha',
        '2.0.0-alpha.1',
        '2.0.0-alpha.beta',
        '2.0.0-beta',
        '2.0.0-beta.2',
        '2.0.0-beta.11',
        '2.0.0-rc.1',
        '2.0.0',
      ];
      for (var index = 1; index < versions.length; index++) {
        final result = selectAppUpdate([
          _release(versions[index - 1]),
          _release(versions[index]),
        ], installedVersion: versions[index - 1]);
        expect(result!.version, versions[index]);
      }
      expect(
        selectAppUpdate([
          _release('2.0.0-beta.2'),
          _release('2.0.0-beta.11'),
        ], installedVersion: '1.2.1')!.version,
        '2.0.0-beta.11',
      );
    });

    test('hyphenated identifiers are nonnumeric and previews are labelled', () {
      final result = selectAppUpdate([
        _release('2.0.0-9'),
        _release('2.0.0--1'),
      ], installedVersion: '1.2.1');
      expect(result!.version, '2.0.0--1');
      expect(result.prerelease, isTrue);
    });

    test('build metadata does not make an equal version newer', () {
      expect(
        selectAppUpdate([
          _release('1.2.1+other'),
          _release('1.2.0'),
          _release('1.2.1'),
        ], installedVersion: '1.2.1+installed'),
        isNull,
      );
      expect(
        selectAppUpdate([
          _release('1.3.0+build.8'),
        ], installedVersion: '1.2.1')!.version,
        '1.3.0+build.8',
      );
    });

    test('uses arbitrary precision numeric comparison', () {
      final version = '999999999999999999999999999999.0.0';
      expect(
        selectAppUpdate([
          _release('999999999999999999999999999998.0.0'),
          _release(version),
        ], installedVersion: '1.2.1')!.version,
        version,
      );
    });

    test('supports tags without v and normalizes upper-case digest hex', () {
      final release = _release('1.3.0', tag: '1.3.0');
      _asset(release)['digest'] = 'sha256:${_digest.toUpperCase()}';
      final selected = selectAppUpdate([release], installedVersion: '1.2.1')!;
      expect(selected.version, '1.3.0');
      expect(selected.sha256, _digest);
      expect(selected.notes, contains('Plain release notes.'));
    });

    test('null title and notes have safe plain-text defaults', () {
      final release = _release('1.3.0')..['name'] = null;
      release['body'] = null;
      final result = selectAppUpdate([release], installedVersion: '1.2.1')!;
      expect(result.title, 'v1.3.0');
      expect(result.notes, '');
    });

    test('drafts, unsupported ABI, malformed root and installed version fail closed', () {
      expect(
        selectAppUpdate([
          _release('1.3.0', draft: true),
        ], installedVersion: '1.2.1'),
        isNull,
      );
      expect(
        selectAppUpdate(
          [_release('1.3.0')],
          installedVersion: '1.2.1',
          abi: 'armeabi-v7a',
        ),
        isNull,
      );
      expect(
        selectAppUpdate({
          'releases': [_release('1.3.0')],
        }, installedVersion: '1.2.1'),
        isNull,
      );
      expect(
        selectAppUpdate([_release('1.3.0')], installedVersion: 'not-a-version'),
        isNull,
      );
    });

    for (final invalid in [
      '01.3.0',
      '1.03.0',
      '1.3.00',
      '1.3',
      'V1.3.0',
      '1.3.0-01',
      '1.3.0-alpha..1',
      '1.3.0+',
      '1.3.0-0.01',
      '1.3.0\n',
      '1.3.0/../../outside',
      '1.3.0 beta',
    ]) {
      test('rejects malformed SemVer ${jsonEncode(invalid)}', () {
        expect(
          selectAppUpdate([_release(invalid)], installedVersion: '1.2.1'),
          isNull,
        );
      });
    }

    final invalidReleases = <String, void Function(Map<String, Object?>)>{
      'missing draft flag': (r) => r.remove('draft'),
      'nonboolean preview flag': (r) => r['prerelease'] = 'true',
      'nonstring tag': (r) => r['tag_name'] = 130,
      'structured title': (r) => r['name'] = {'text': 'title'},
      'structured notes': (r) => r['body'] = ['notes'],
      'nonlist assets': (r) => r['assets'] = 'asset',
      'other architecture': (r) =>
          _asset(r)['name'] = 'PoppysNotes-1.3.0-x86-release.apk',
      'non APK': (r) =>
          _asset(r)['name'] = 'PoppysNotes-1.3.0-arm64-release.zip',
      'path in asset name': (r) =>
          _asset(r)['name'] = '../PoppysNotes-1.3.0-arm64-release.apk',
      'not uploaded': (r) => _asset(r)['state'] = 'new',
      'zero size': (r) => _asset(r)['size'] = 0,
      'negative size': (r) => _asset(r)['size'] = -1,
      'over maximum size': (r) => _asset(r)['size'] = maxUpdateBytes + 1,
      'fractional size': (r) => _asset(r)['size'] = 4.0,
      'string size': (r) => _asset(r)['size'] = '4',
      'missing digest': (r) => _asset(r).remove('digest'),
      'wrong digest algorithm': (r) => _asset(r)['digest'] = 'sha512:$_digest',
      'short digest': (r) => _asset(r)['digest'] = 'sha256:abcd',
      'nonhex digest': (r) =>
          _asset(r)['digest'] = 'sha256:${List.filled(64, 'g').join()}',
      'newline digest': (r) => _asset(r)['digest'] = 'sha256:$_digest\n',
      'insecure release page': (r) => r['html_url'] =
          'http://github.com/tlorne96/PoppysNotes/releases/tag/v1.3.0',
      'different release tag': (r) => r['html_url'] =
          'https://github.com/tlorne96/PoppysNotes/releases/tag/v9.0.0',
      'different repository': (r) => r['html_url'] =
          'https://github.com/attacker/PoppysNotes/releases/tag/v1.3.0',
      'credentials in page URL': (r) => r['html_url'] =
          'https://token@github.com/tlorne96/PoppysNotes/releases/tag/v1.3.0',
      'query in page URL': (r) =>
          r['html_url'] = '${r['html_url']}?token=secret',
      'fragment in page URL': (r) =>
          r['html_url'] = '${r['html_url']}#fragment',
      'nonstandard port': (r) => r['html_url'] =
          'https://github.com:8443/tlorne96/PoppysNotes/releases/tag/v1.3.0',
      'untrusted initial asset host': (r) =>
          _asset(r)['browser_download_url'] = 'https://evil.example/update.apk',
      'lookalike asset host': (r) => _asset(r)['browser_download_url'] = 'https://github.com.evil.example/tlorne96/PoppysNotes/releases/download/v1.3.0/PoppysNotes-1.3.0-arm64-release.apk',
      'wrong asset tag': (r) => _asset(r)['browser_download_url'] = 'https://github.com/tlorne96/PoppysNotes/releases/download/v9.0.0/PoppysNotes-1.3.0-arm64-release.apk',
      'insecure asset URL': (r) => _asset(r)['browser_download_url'] =
          (_asset(r)['browser_download_url'] as String).replaceFirst(
            'https:',
            'http:',
          ),
      'query in initial asset URL': (r) => _asset(r)['browser_download_url'] =
          '${_asset(r)['browser_download_url']}?secret=token',
      'credentials in asset URL': (r) => _asset(r)['browser_download_url'] =
          (_asset(r)['browser_download_url'] as String).replaceFirst(
            'https://',
            'https://user:pass@',
          ),
      'encoded slash in asset URL': (r) => _asset(r)['browser_download_url'] =
          (_asset(r)['browser_download_url'] as String).replaceFirst(
            'v1.3.0/',
            'v1.3.0%2f/',
          ),
    };
    for (final entry in invalidReleases.entries) {
      test('ignores ${entry.key} but still selects a lower valid release', () {
        final malformed = _release('1.3.0');
        entry.value(malformed);
        final result = selectAppUpdate([
          null,
          'junk',
          malformed,
          _release('1.2.2'),
        ], installedVersion: '1.2.1');
        expect(result!.version, '1.2.2');
      });
    }

    test('accepts the exact asset size boundary', () {
      expect(
        selectAppUpdate([
          _release('1.3.0', size: maxUpdateBytes),
        ], installedVersion: '1.2.1')!.bytes,
        maxUpdateBytes,
      );
    });
  });

  group('client with fake transport and platform', () {
    late Directory directory;
    late _FakePlatform platform;
    late _FakeTransport transport;
    late GitHubUpdateClient client;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('poppys-updater-test-');
      platform = _FakePlatform(directory);
      transport = _FakeTransport();
      client = GitHubUpdateClient(platform: platform, transport: transport);
    });

    tearDown(() async {
      client.dispose();
      if (await directory.exists()) await directory.delete(recursive: true);
    });

    Future<PreparedUpdate> download({
      AppUpdate? update,
      UpdateCancellation? cancellation,
      void Function(int, int)? onProgress,
    }) => client.download(
      update ?? _update(),
      onProgress: onProgress ?? (_, _) {},
      cancellation: cancellation ?? UpdateCancellation(),
    );

    Future<void> expectEmptyDirectory() async {
      expect(await directory.list().toList(), isEmpty);
    }

    test('construction is inert and installed info uses the exact channel contract', () async {
      expect(transport.requests, isEmpty);
      expect(platform.calls, isEmpty);
      expect(client.isSupported, isTrue);
      final installed = await client.installedApp();
      expect(installed.versionName, '1.2.1');
      expect(installed.versionCode, 5);
      expect(installed.abi, 'arm64-v8a');
      expect(installed.updateDirectory, directory.path);
      expect(platform.calls.single.method, 'getInstalledInfo');
      expect(platform.calls.single.arguments, isNull);
      expect(transport.requests, isEmpty);
    });

    test(
      'checks the fixed public releases list and includes previews',
      () async {
        transport.responses.add(_json([_release('1.3.0', preview: true)]));
        final update = await client.check();
        expect(update!.version, '1.3.0');
        expect(update.prerelease, isTrue);
        expect(transport.requests, [
          Uri.parse(
            'https://api.github.com/repos/tlorne96/PoppysNotes/releases?per_page=30',
          ),
        ]);
        expect(
          transport.timeouts.single,
          lessThanOrEqualTo(client.requestTimeout),
        );
        expect(platform.calls.map((c) => c.method), ['getInstalledInfo']);
        await expectEmptyDirectory();
      },
    );

    test('up-to-date check returns null without downloads', () async {
      transport.responses.add(_json([_release('1.2.1'), _release('1.2.0')]));
      expect(await client.check(), isNull);
      expect(transport.requests.length, 1);
    });

    test('unsupported platform and ABI make no network requests', () async {
      platform.isSupported = false;
      expect(client.isSupported, isFalse);
      await expectLater(client.check(), throwsA(isA<UnsupportedError>()));
      expect(platform.calls, isEmpty);
      platform.isSupported = true;
      platform.abi = 'x86_64';
      expect(await client.check(), isNull);
      await expectLater(download(), throwsA(isA<UpdateException>()));
      expect(transport.requests, isEmpty);
    });

    test(
      'malformed native installed info fails before network or file access',
      () async {
        final valid = <String, Object?>{
          'versionName': '1.2.1',
          'versionCode': 5,
          'abi': 'arm64-v8a',
          'updateDirectory': directory.path,
        };
        for (final invalid in [
          false,
          {...valid, 'versionName': 'bad-version'},
          {...valid, 'versionCode': '5'},
          {...valid, 'versionCode': 0},
          {...valid, 'abi': null},
          {...valid, 'updateDirectory': '../outside'},
          {...valid, 'updateDirectory': ''},
          {...valid, 'updateDirectory': '${directory.path}\u0000'},
        ]) {
          platform.installedOverride = invalid;
          await expectLater(client.check(), throwsA(isA<UpdateException>()));
        }
        expect(transport.requests, isEmpty);
        await expectEmptyDirectory();
      },
    );

    test('bounds metadata by declared Content-Length before reading', () async {
      var aborted = false;
      transport.responses.add(
        _body(
          [],
          length: maxUpdateMetadataBytes + 1,
          abort: () => aborted = true,
        ),
      );
      await expectLater(client.check(), throwsA(isA<UpdateException>()));
      expect(aborted, isTrue);
    });

    test('bounds streamed metadata even with missing length', () async {
      transport.responses.add(
        _body([
          List<int>.filled(maxUpdateMetadataBytes, 32),
          [32],
        ]),
      );
      await expectLater(client.check(), throwsA(isA<UpdateException>()));
    });

    test(
      'metadata accepts exact 2 MiB and rejects incomplete responses',
      () async {
        final exact = List<int>.filled(maxUpdateMetadataBytes, 32);
        exact[0] = 91;
        exact[1] = 93;
        transport.responses.add(_body([exact], length: maxUpdateMetadataBytes));
        expect(await client.check(), isNull);
        transport.responses.add(_body([utf8.encode('[]')], length: 3));
        await expectLater(client.check(), throwsA(isA<UpdateException>()));
      },
    );

    test(
      'rejects malformed JSON, nonlist JSON, invalid UTF-8 and compression',
      () async {
        for (final response in [
          _body([utf8.encode('{')]),
          _json({'message': 'not releases'}),
          _body([
            [255],
          ]),
          _body([utf8.encode('[]')], headers: {'Content-Encoding': 'gzip'}),
        ]) {
          transport.responses.add(response);
          await expectLater(client.check(), throwsA(isA<UpdateException>()));
        }
      },
    );

    test(
      'server failures retain only status, not signed URL secrets',
      () async {
        transport.responses.add(
          _redirect(
            'https://release-assets.githubusercontent.com/signed.apk?token=SECRET',
          ),
        );
        transport.responses.add(_body([], status: 403));
        await expectLater(
          download(),
          throwsA(
            predicate<Object>(
              (error) =>
                  error is UpdateException &&
                  error.toString().contains('403') &&
                  !error.toString().contains('SECRET'),
            ),
          ),
        );
        await expectEmptyDirectory();
      },
    );

    test(
      'network errors become safe connection diagnostics and leave no files',
      () async {
        transport.handler = (_, _) => throw const SocketException('offline');
        await expectLater(client.check(), throwsA(isA<UpdateException>()));
        await expectLater(download(), throwsA(isA<UpdateException>()));
        await expectEmptyDirectory();
      },
    );

    test(
      'transport and body HttpExceptions never expose signed query credentials',
      () async {
        final signed = Uri.parse(
          'https://objects.githubusercontent.com/apk?token=SECRET',
        );
        transport.handler = (_, _) =>
            throw HttpException('connection closed', uri: signed);
        await expectLater(
          client.check(),
          throwsA(
            predicate<Object>(
              (error) =>
                  error is UpdateException &&
                  !error.toString().contains('SECRET'),
            ),
          ),
        );
        transport.handler = null;
        transport.responses.add(
          UpdateResponse(
            statusCode: 200,
            body: Stream<List<int>>.error(
              HttpException('connection closed', uri: signed),
            ),
          ),
        );
        await expectLater(
          download(),
          throwsA(
            predicate<Object>(
              (error) =>
                  error is UpdateException &&
                  !error.toString().contains('SECRET'),
            ),
          ),
        );
        await expectEmptyDirectory();
      },
    );

    test('metadata redirects cannot change host, repo, endpoint or query', () async {
      for (final location in [
        'https://evil.example/releases',
        'https://github.com/tlorne96/PoppysNotes/releases',
        'https://api.github.com/repos/attacker/PoppysNotes/releases?per_page=30',
        'https://api.github.com/repos/tlorne96/PoppysNotes/releases/latest',
        'https://api.github.com/repos/tlorne96/PoppysNotes/releases?per_page=100',
        'http://api.github.com/repos/tlorne96/PoppysNotes/releases?per_page=30',
      ]) {
        transport.responses.add(_redirect(location));
        final before = transport.requests.length;
        await expectLater(client.check(), throwsA(isA<UpdateException>()));
        expect(transport.requests.length, before + 1);
      }
    });

    test('allows five download redirects but rejects a sixth', () async {
      for (var index = 0; index < 5; index++) {
        transport.responses.add(
          _redirect(
            'https://release-assets.githubusercontent.com/asset-$index?sig=test',
          ),
        );
      }
      transport.responses.add(
        _body([
          [1, 2, 3, 4],
        ], length: 4),
      );
      final prepared = await download();
      expect(transport.requests.length, 6);
      await prepared.file.delete();
      transport.requests.clear();
      for (var index = 0; index < 6; index++) {
        transport.responses.add(
          _redirect(
            'https://objects.githubusercontent.com/asset-$index?sig=test',
          ),
        );
      }
      await expectLater(download(), throwsA(isA<UpdateException>()));
      expect(transport.requests.length, 6);
      await expectEmptyDirectory();
    });

    test(
      'allows both GitHub asset CDN hosts without copying queries across hops',
      () async {
        var firstAborted = false;
        transport.responses.add(
          _redirect(
            'https://release-assets.githubusercontent.com/one?sig=SECRET',
            abort: () => firstAborted = true,
          ),
        );
        transport.responses.add(
          _redirect('https://objects.githubusercontent.com/two'),
        );
        transport.responses.add(
          _body([
            [1, 2, 3, 4],
          ]),
        );
        await download();
        expect(firstAborted, isTrue);
        expect(transport.requests[1].query, 'sig=SECRET');
        expect(transport.requests[2].hasQuery, isFalse);
      },
    );

    test(
      'rejects unsafe redirects before contacting their destinations',
      () async {
        for (final location in [
          'http://release-assets.githubusercontent.com/apk',
          'https://evil.example/apk',
          'https://github.com.evil.example/apk',
          'https://release-assets.githubusercontent.com.evil.example/apk',
          'https://user:password@objects.githubusercontent.com/apk',
          'https://objects.githubusercontent.com:444/apk',
          'https://objects.githubusercontent.com/apk#fragment',
          'https://objects.githubusercontent.com/a%2fb',
          'file:///tmp/update.apk',
          'https://github.com/attacker/PoppysNotes/releases/download/v1.3.0/PoppysNotes-1.3.0-arm64-release.apk',
          'https://github.com/tlorne96/PoppysNotes/releases/download/v9.0.0/PoppysNotes-9.0.0-arm64-release.apk',
          '${_update().downloadUri}?token=secret',
        ]) {
          transport.responses.add(_redirect(location));
          final before = transport.requests.length;
          await expectLater(download(), throwsA(isA<UpdateException>()));
          expect(transport.requests.length, before + 1);
          await expectEmptyDirectory();
        }
      },
    );

    test('missing redirect Location fails closed', () async {
      transport.responses.add(_body([], status: 302));
      await expectLater(download(), throwsA(isA<UpdateException>()));
      expect(transport.requests.length, 1);
    });

    test(
      'writes a private part file, reports progress and verifies complete APK',
      () async {
        transport.responses.add(
          _body([
            [1, 2],
            [3, 4],
          ], length: 4),
        );
        final progress = <List<int>>[];
        var sawPartial = false;
        final prepared = await download(
          onProgress: (received, total) {
            progress.add([received, total]);
            if (received == 2) {
              sawPartial = directory.listSync().any(
                (f) => f.path.endsWith('.apk.part'),
              );
              expect(
                platform.calls.where((c) => c.method == 'verifyApk'),
                isEmpty,
              );
            }
          },
        );
        expect(sawPartial, isTrue);
        expect(progress, [
          [0, 4],
          [2, 4],
          [4, 4],
        ]);
        expect(await prepared.file.readAsBytes(), [1, 2, 3, 4]);
        expect(prepared.file.path.endsWith('.apk'), isTrue);
        expect(
          prepared.file.parent.path,
          await directory.resolveSymbolicLinks(),
        );
        expect(await directory.list().toList(), hasLength(1));
        final call = platform.calls.singleWhere((c) => c.method == 'verifyApk');
        expect(call.arguments, {
          'path': prepared.file.path,
          'sha256': _digest,
          'versionName': '1.3.0',
          'size': 4,
        });
        expect(platform.calls.where((c) => c.method == 'installApk'), isEmpty);
      },
    );

    test(
      'declared length mismatch, short and oversized streams remove files',
      () async {
        for (final response in [
          _body([
            [1, 2, 3, 4],
          ], length: 5),
          _body([
            [1, 2, 3],
          ], length: 4),
          _body([
            [1, 2],
            [3, 4, 5],
          ]),
          _body(
            [
              [1, 2, 3, 4],
            ],
            headers: {'Content-Encoding': 'br'},
          ),
        ]) {
          transport.responses.add(response);
          await expectLater(download(), throwsA(isA<UpdateException>()));
          await expectEmptyDirectory();
        }
        expect(platform.calls.where((c) => c.method == 'verifyApk'), isEmpty);
      },
    );

    test(
      'stream errors and progress callback errors clean up partial files',
      () async {
        transport.responses.add(
          UpdateResponse(
            statusCode: 200,
            body: Stream<List<int>>.error(
              const SocketException('connection lost'),
            ),
          ),
        );
        await expectLater(download(), throwsA(isA<UpdateException>()));
        await expectEmptyDirectory();
        transport.responses.add(
          _body([
            [1, 2, 3, 4],
          ]),
        );
        await expectLater(
          download(onProgress: (_, _) => throw StateError('UI error')),
          throwsA(isA<StateError>()),
        );
        await expectEmptyDirectory();
      },
    );

    test(
      'checksum/size/signer native failures remove completed APKs',
      () async {
        for (final code in [
          'checksum_mismatch',
          'size_mismatch',
          'signer_mismatch',
        ]) {
          platform.errors['verifyApk'] = PlatformException(code: code);
          transport.responses.add(
            _body([
              [1, 2, 3, 4],
            ], length: 4),
          );
          await expectLater(
            download(),
            throwsA(
              isA<PlatformException>().having((e) => e.code, 'code', code),
            ),
          );
          await expectEmptyDirectory();
        }
      },
    );

    test(
      'invalid native verification result cannot become PreparedUpdate',
      () async {
        for (final verification in [
          <String, Object?>{},
          {'versionName': '9.0.0', 'versionCode': 6},
          {'versionName': '1.3.0', 'versionCode': 5},
          {'versionName': '1.3.0', 'versionCode': '6'},
          false,
        ]) {
          platform.verification = verification;
          transport.responses.add(
            _body([
              [1, 2, 3, 4],
            ]),
          );
          await expectLater(download(), throwsA(isA<UpdateException>()));
          await expectEmptyDirectory();
        }
      },
    );

    test(
      'revalidates forged AppUpdate before network or file creation',
      () async {
        final update = _update();
        for (final forged in [
          _copyUpdate(
            update,
            downloadUri: Uri.parse('https://evil.example/apk'),
          ),
          _copyUpdate(
            update,
            releaseUrl: Uri.parse('https://github.com/other/repo'),
          ),
          _copyUpdate(update, assetName: '../outside.apk'),
          _copyUpdate(update, version: 'v1.3.0'),
          _copyUpdate(update, tag: 'v9.0.0'),
          _copyUpdate(update, bytes: 0),
          _copyUpdate(update, bytes: maxUpdateBytes + 1),
          _copyUpdate(update, sha256: 'short'),
          _copyUpdate(update, sha256: '$_digest\n'),
        ]) {
          await expectLater(
            download(update: forged),
            throwsA(isA<UpdateException>()),
          );
          await expectEmptyDirectory();
        }
        expect(transport.requests, isEmpty);
        platform.version = '1.3.0';
        await expectLater(download(), throwsA(isA<UpdateException>()));
        expect(transport.requests, isEmpty);
      },
    );

    test(
      'pre-cancelled token performs no native, network or disk work',
      () async {
        final cancellation = UpdateCancellation()..cancel();
        cancellation.cancel();
        expect(cancellation.isCancelled, isTrue);
        await expectLater(
          download(cancellation: cancellation),
          throwsA(isA<UpdateCancelled>()),
        );
        expect(platform.calls, isEmpty);
        expect(transport.requests, isEmpty);
        await expectEmptyDirectory();
      },
    );

    test(
      'cancel stops an idle download stream promptly and removes partial file',
      () async {
        final started = Completer<void>();
        final stream = StreamController<List<int>>(
          onListen: () => started.complete(),
        );
        var aborted = false;
        transport.responses.add(
          UpdateResponse(
            statusCode: 200,
            body: stream.stream,
            abort: () => aborted = true,
          ),
        );
        final token = UpdateCancellation();
        final pending = expectLater(
          download(cancellation: token),
          throwsA(isA<UpdateCancelled>()),
        );
        await started.future;
        token.cancel();
        await pending;
        expect(aborted, isTrue);
        await expectEmptyDirectory();
        await stream.close();
      },
    );

    test('cancellation from progress stops before verification', () async {
      transport.responses.add(
        _body([
          [1, 2],
          [3, 4],
        ]),
      );
      final token = UpdateCancellation();
      await expectLater(
        download(
          cancellation: token,
          onProgress: (received, _) {
            if (received == 2) token.cancel();
          },
        ),
        throwsA(isA<UpdateCancelled>()),
      );
      expect(platform.calls.where((c) => c.method == 'verifyApk'), isEmpty);
      await expectEmptyDirectory();
    });

    test(
      'cancel while request headers are pending aborts a late response',
      () async {
        final started = Completer<void>();
        final response = Completer<UpdateResponse>();
        transport.handler = (_, _) {
          started.complete();
          return response.future;
        };
        final token = UpdateCancellation();
        final pending = expectLater(
          download(cancellation: token),
          throwsA(isA<UpdateCancelled>()),
        );
        await started.future;
        token.cancel();
        await pending;
        var aborted = false;
        response.complete(_body([], abort: () => aborted = true));
        await Future<void>.delayed(Duration.zero);
        expect(aborted, isTrue);
        await expectEmptyDirectory();
      },
    );

    test(
      'cancellation while native verification is pending deletes complete APK',
      () async {
        final started = Completer<void>();
        final verification = Completer<Object?>();
        platform.handler = (method, arguments) {
          if (method == 'getInstalledInfo') {
            return {
              'versionName': '1.2.1',
              'versionCode': 5,
              'abi': 'arm64-v8a',
              'updateDirectory': directory.path,
            };
          }
          if (method == 'verifyApk') {
            expect(File(arguments!['path'] as String).existsSync(), isTrue);
            started.complete();
            return verification.future;
          }
          throw StateError('Unexpected method');
        };
        transport.responses.add(
          _body([
            [1, 2, 3, 4],
          ]),
        );
        final token = UpdateCancellation();
        final pending = expectLater(
          download(cancellation: token),
          throwsA(isA<UpdateCancelled>()),
        );
        await started.future;
        token.cancel();
        await pending;
        await expectEmptyDirectory();
        verification.complete({'versionName': '1.3.0', 'versionCode': 6});
      },
    );

    test(
      'dispose cancels a live check and rejects subsequent operations',
      () async {
        final started = Completer<void>();
        final stream = StreamController<List<int>>(
          onListen: () => started.complete(),
        );
        var aborted = false;
        transport.responses.add(
          UpdateResponse(
            statusCode: 200,
            body: stream.stream,
            abort: () => aborted = true,
          ),
        );
        final pending = expectLater(
          client.check(),
          throwsA(isA<UpdateCancelled>()),
        );
        await started.future;
        client.dispose();
        client.dispose();
        await pending;
        expect(aborted, isTrue);
        expect(transport.disposed, isTrue);
        await expectLater(client.check(), throwsA(isA<StateError>()));
        await stream.close();
      },
    );

    test(
      'request timeout is bounded even if transport never resolves',
      () async {
        client.dispose();
        transport = _FakeTransport();
        final stalled = Completer<UpdateResponse>();
        transport.handler = (_, _) => stalled.future;
        client = GitHubUpdateClient(
          platform: platform,
          transport: transport,
          requestTimeout: const Duration(milliseconds: 40),
        );
        await expectLater(client.check(), throwsA(isA<TimeoutException>()));
        expect(transport.cancellations.single.isCancelled, isTrue);
        stalled.complete(_body([]));
      },
    );

    test('idle body timeout cleans partial files', () async {
      client.dispose();
      transport = _FakeTransport();
      client = GitHubUpdateClient(
        platform: platform,
        transport: transport,
        requestTimeout: const Duration(milliseconds: 100),
      );
      final stream = StreamController<List<int>>();
      transport.responses.add(
        UpdateResponse(statusCode: 200, body: stream.stream),
      );
      await expectLater(download(), throwsA(isA<TimeoutException>()));
      await expectEmptyDirectory();
      await stream.close();
    });

    test(
      'overall download deadline is independent of individual chunk activity',
      () async {
        client.dispose();
        transport = _FakeTransport();
        client = GitHubUpdateClient(
          platform: platform,
          transport: transport,
          requestTimeout: const Duration(seconds: 2),
          downloadTimeout: const Duration(milliseconds: 100),
        );
        final stream = StreamController<List<int>>();
        transport.responses.add(
          UpdateResponse(statusCode: 200, body: stream.stream),
        );
        final timer = Timer.periodic(
          const Duration(milliseconds: 10),
          (_) => stream.add([]),
        );
        try {
          await expectLater(download(), throwsA(isA<TimeoutException>()));
        } finally {
          timer.cancel();
          await stream.close();
        }
        await expectEmptyDirectory();
      },
    );

    test(
      'concurrent download fails without deleting the active download',
      () async {
        final started = Completer<void>();
        final stream = StreamController<List<int>>(
          onListen: () => started.complete(),
        );
        transport.responses.add(
          UpdateResponse(statusCode: 200, body: stream.stream),
        );
        final token = UpdateCancellation();
        final pending = expectLater(
          download(cancellation: token),
          throwsA(isA<UpdateCancelled>()),
        );
        await started.future;
        await expectLater(download(), throwsA(isA<StateError>()));
        expect(transport.requests.length, 1);
        token.cancel();
        await pending;
        await stream.close();
        await expectEmptyDirectory();
      },
    );

    test(
      'permission methods are explicit and never trigger installation',
      () async {
        platform.permission = false;
        expect(await client.canInstallUpdates(), isFalse);
        await client.requestInstallPermission();
        platform.permission = true;
        expect(await client.canInstallUpdates(), isTrue);
        expect(platform.calls.map((c) => c.method), [
          'canInstallUpdates',
          'requestInstallPermission',
          'canInstallUpdates',
        ]);
        expect(transport.requests, isEmpty);
      },
    );

    test(
      'permission and installer PlatformException codes are preserved',
      () async {
        platform.errors['requestInstallPermission'] = PlatformException(
          code: 'settings_unavailable',
        );
        await expectLater(
          client.requestInstallPermission(),
          throwsA(
            isA<PlatformException>().having(
              (e) => e.code,
              'code',
              'settings_unavailable',
            ),
          ),
        );
        transport.responses.add(
          _body([
            [1, 2, 3, 4],
          ]),
        );
        final prepared = await download();
        platform.errors['installApk'] = PlatformException(
          code: 'install_permission_required',
        );
        await expectLater(
          client.install(prepared),
          throwsA(
            isA<PlatformException>().having(
              (e) => e.code,
              'code',
              'install_permission_required',
            ),
          ),
        );
        expect(await prepared.file.exists(), isTrue);
      },
    );

    test('install sends only the native APK validation contract', () async {
      transport.responses.add(
        _body([
          [1, 2, 3, 4],
        ]),
      );
      final prepared = await download();
      await client.install(prepared);
      final call = platform.calls.singleWhere((c) => c.method == 'installApk');
      expect(call.arguments, {
        'path': await prepared.file.resolveSymbolicLinks(),
        'sha256': _digest,
        'versionName': '1.3.0',
        'size': 4,
      });
      expect(transport.requests.length, 1);
    });

    test(
      'install rejects outside-directory, partial, missing and changed files',
      () async {
        final outside = await Directory.systemTemp.createTemp(
          'poppys-updater-outside-',
        );
        try {
          final outsideFile = await File(
            '${outside.path}${Platform.pathSeparator}outside.apk',
          ).writeAsBytes([1, 2, 3, 4]);
          final partial = await File(
            '${directory.path}${Platform.pathSeparator}partial.apk.part',
          ).writeAsBytes([1, 2, 3, 4]);
          final changed = await File(
            '${directory.path}${Platform.pathSeparator}changed.apk',
          ).writeAsBytes([1]);
          final missing = File(
            '${directory.path}${Platform.pathSeparator}missing.apk',
          );
          for (final file in [outsideFile, partial, changed, missing]) {
            await expectLater(
              client.install(PreparedUpdate(update: _update(), file: file)),
              throwsA(isA<UpdateException>()),
            );
          }
          expect(
            platform.calls.where((c) => c.method == 'installApk'),
            isEmpty,
          );
          expect(await outsideFile.readAsBytes(), [1, 2, 3, 4]);
        } finally {
          await outside.delete(recursive: true);
        }
      },
    );

    test('already installed candidate cannot be installed again', () async {
      transport.responses.add(
        _body([
          [1, 2, 3, 4],
        ]),
      );
      final prepared = await download();
      platform.version = '1.3.0';
      platform.code = 6;
      await expectLater(
        client.install(prepared),
        throwsA(isA<UpdateException>()),
      );
      expect(platform.calls.where((c) => c.method == 'installApk'), isEmpty);
    });

    test(
      'invalid permission response and native missing plugin fail closed',
      () async {
        platform.handler = (_, _) => 'true';
        await expectLater(
          client.canInstallUpdates(),
          throwsA(isA<UpdateException>()),
        );
        platform.handler = null;
        platform.errors['getInstalledInfo'] = MissingPluginException(
          'not available',
        );
        await expectLater(
          client.installedApp(),
          throwsA(isA<MissingPluginException>()),
        );
        expect(transport.requests, isEmpty);
      },
    );
  });

  test(
    'default platform is unsupported outside Android and construction is inert',
    () {
      final client = GitHubUpdateClient();
      if (!Platform.isAndroid) expect(client.isSupported, isFalse);
      client.dispose();
    },
  );

  test(
    'MethodChannel platform forwards the documented channel and argument names',
    () async {
      const channel = MethodChannel('com.example.notebook_pro/updates');
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return {'versionName': '1.3.0', 'versionCode': 6};
      });
      try {
        final platform = MethodChannelUpdatePlatform(channel: channel);
        final result = await platform.invoke('verifyApk', {
          'path': '/private/poppys-updates/example.apk',
          'sha256': _digest,
          'versionName': '1.3.0',
          'size': 4,
        });
        expect(result, {'versionName': '1.3.0', 'versionCode': 6});
        expect(calls.single.method, 'verifyApk');
        expect(calls.single.arguments, {
          'path': '/private/poppys-updates/example.apk',
          'sha256': _digest,
          'versionName': '1.3.0',
          'size': 4,
        });
      } finally {
        messenger.setMockMethodCallHandler(channel, null);
      }
    },
  );
}
