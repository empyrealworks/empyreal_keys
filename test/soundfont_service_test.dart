import 'dart:io';

import 'package:dio/dio.dart';
import 'package:empyrealkeys/services/soundfont.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test('concurrent requests share a staged copy of a bundled SoundFont',
      () async {
    final directory = await Directory.systemTemp.createTemp('soundfont-test-');
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    const asset = 'assets/sounds/soundfonts/Test.SF2';
    var assetReads = 0;

    messenger.setMockMethodCallHandler(
        pathProvider, (_) async => directory.path);
    messenger.setMockMessageHandler('flutter/assets', (message) async {
      switch (const StringCodec().decodeMessage(message)) {
        case 'AssetManifest.bin':
          return const StandardMessageCodec().encodeMessage({
            asset: [
              {'asset': asset},
            ],
          });
        case asset:
          assetReads++;
          return ByteData.sublistView(
              Uint8List.fromList([0, 1, 2, 3, 0]), 1, 4);
        default:
          return null;
      }
    });
    addTearDown(() async {
      rootBundle.evict('AssetManifest.bin');
      messenger.setMockMessageHandler('flutter/assets', null);
      messenger.setMockMethodCallHandler(pathProvider, null);
      await directory.delete(recursive: true);
    });

    final soundfonts = SoundfontService();
    final first = soundfonts.getSoundfontPath('Test.SF2');
    final second = soundfonts.getSoundfontPath('Test.SF2');
    expect(second, same(first));

    final path = await first.timeout(const Duration(seconds: 5));
    expect(await File(path).readAsBytes(), [1, 2, 3]);
    expect(await File('$path.part').exists(), isFalse);
    expect(assetReads, 1);
  });

  group('downloads', () {
    late Directory directory;
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    final soundfont = Uint8List.fromList([
      ...'RIFF'.codeUnits, 4, 0, 0, 0, ...'sfbk'.codeUnits, 9, 9, //
    ]);

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('soundfont-dl-');
      messenger.setMockMethodCallHandler(
          pathProvider, (_) async => directory.path);
      // An empty asset manifest: nothing but Default.SF2 is bundled.
      messenger.setMockMessageHandler('flutter/assets', (message) async {
        if (const StringCodec().decodeMessage(message) == 'AssetManifest.bin') {
          return const StandardMessageCodec().encodeMessage(<String, Object>{});
        }
        return null;
      });
    });

    tearDown(() async {
      rootBundle.evict('AssetManifest.bin');
      messenger.setMockMessageHandler('flutter/assets', null);
      messenger.setMockMethodCallHandler(pathProvider, null);
      await directory.delete(recursive: true);
    });

    SoundfontService service(_FakeAdapter adapter) => SoundfontService(
          dio: Dio()..httpClientAdapter = adapter,
          baseUrl: 'https://api.test/soundfonts/',
          fallbackUrl: (name) async => 'https://old.test/$name',
        );

    test('fetch from the Empyreal API, file names URL-encoded', () async {
      final adapter = _FakeAdapter((uri) => (200, soundfont));
      const name = 'Guitar Acoustic (963KB).sf2';

      final path = await service(adapter).getSoundfontPath(name);

      expect(path, '${directory.path}/$name');
      expect(await File(path).readAsBytes(), soundfont);
      expect(adapter.requested.single.toString(),
          'https://api.test/soundfonts/Guitar%20Acoustic%20(963KB).sf2');
    });

    test('a file already downloaded is not fetched again', () async {
      final adapter = _FakeAdapter((uri) => (200, soundfont));
      await File('${directory.path}/Boychoir.sf2').writeAsBytes(soundfont);

      await service(adapter).getSoundfontPath('Boychoir.sf2');

      expect(adapter.requested, isEmpty);
    });

    test('fall back to the old storage when the API fails', () async {
      final adapter = _FakeAdapter((uri) =>
          uri.host == 'api.test' ? (404, Uint8List(0)) : (200, soundfont));

      final path = await service(adapter).getSoundfontPath('Boychoir.sf2');

      expect(await File(path).readAsBytes(), soundfont);
      expect(
          adapter.requested.map((uri) => uri.host), ['api.test', 'old.test']);
    });

    test('never keep something that is not a SoundFont', () async {
      final page = Uint8List.fromList('<html>oops</html>'.codeUnits);
      final adapter = _FakeAdapter(
          (uri) => uri.host == 'api.test' ? (200, page) : (402, Uint8List(0)));

      await expectLater(
        service(adapter).getSoundfontPath('Boychoir.sf2'),
        throwsFormatException,
      );
      final left =
          await directory.list().map((e) => e.uri.pathSegments.last).toList();
      expect(left, isEmpty);
    });
  });
}

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.respond);

  final (int, Uint8List) Function(Uri uri) respond;
  final requested = <Uri>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requested.add(options.uri);
    final (status, body) = respond(options.uri);
    return ResponseBody.fromBytes(body, status, headers: {
      Headers.contentLengthHeader: ['${body.length}'],
    });
  }

  @override
  void close({bool force = false}) {}
}
