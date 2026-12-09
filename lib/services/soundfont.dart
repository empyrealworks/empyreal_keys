import 'dart:io';

import 'package:dio/dio.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Instrument SoundFonts are served by the shared Empyreal API from
/// Cloudflare R2 (empyreal-files/empyreal_keys/soundfonts/).
const soundfontBaseUrl =
    'https://empyreal-api.empyrealworks.com/v1/empyreal_keys/public/soundfonts/';

class SoundfontService {
  SoundfontService({
    Dio? dio,
    String baseUrl = soundfontBaseUrl,
    Future<String> Function(String filename)? fallbackUrl,
  })  : _dio = dio ?? Dio(),
        _baseUrl = baseUrl,
        _fallbackUrl = fallbackUrl ?? _firebaseStorageUrl;

  final Dio _dio;
  final String _baseUrl;
  final Future<String> Function(String filename) _fallbackUrl;
  final _preparing = <String, Future<String>>{};
  late final Future<Set<String>> _assetPaths =
      AssetManifest.loadFromAssetBundle(
    rootBundle,
  ).then((manifest) => manifest.listAssets().toSet());

  /// The old home of the SoundFonts. The Firebase project lost its billing,
  /// so this only works again if Blaze comes back; kept as a fallback.
  static Future<String> _firebaseStorageUrl(String filename) {
    return FirebaseStorage.instance
        .ref()
        .child('soundfonts/$filename')
        .getDownloadURL();
  }

  String soundfontUrl(String filename) =>
      '$_baseUrl${Uri.encodeComponent(filename)}';

  Future<List<String>> getListOfLocalSoundfonts() async {
    final directory = await getApplicationDocumentsDirectory();
    return directory
        .list()
        .where((entry) => entry is File)
        .map((file) => file.uri.pathSegments.last)
        .where((name) => name.toLowerCase().endsWith('.sf2'))
        .toList();
  }

  Future<String> getSoundfontPath(String filename) {
    return _preparing.putIfAbsent(
      filename,
      () => _prepareSoundfont(filename).whenComplete(() {
        _preparing.remove(filename);
      }),
    );
  }

  Future<String> _prepareSoundfont(String filename) async {
    final assetPath = 'assets/sounds/soundfonts/$filename';
    if ((await _assetPaths).contains(assetPath)) {
      final data = await rootBundle.load(assetPath);
      final directory = await getTemporaryDirectory();
      return _stageFile('${directory.path}/$filename', (file) async {
        await file.writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
      });
    }

    final directory = await getApplicationDocumentsDirectory();
    final path = '${directory.path}/$filename';
    if (await File(path).exists()) return path;

    return _stageFile(path, (file) async {
      try {
        await _download(soundfontUrl(filename), file);
      } catch (error, stack) {
        try {
          await _download(await _fallbackUrl(filename), file);
        } catch (_) {
          // The fallback is expected to fail while Firebase has no billing;
          // the first error is the one worth seeing.
          Error.throwWithStackTrace(error, stack);
        }
      }
    });
  }

  /// Downloads [url] to [file] and refuses anything that isn't a SoundFont,
  /// so an error page is never saved (and then reused) as an instrument.
  Future<void> _download(String url, File file) async {
    await _dio.download(url, file.path);
    if (!await _isSoundfont(file)) {
      throw const FormatException('Downloaded file is not a SoundFont');
    }
  }

  static Future<bool> _isSoundfont(File file) async {
    final handle = await file.open();
    try {
      final header = await handle.read(12);
      return header.length == 12 &&
          String.fromCharCodes(header.sublist(0, 4)) == 'RIFF' &&
          String.fromCharCodes(header.sublist(8, 12)) == 'sfbk';
    } finally {
      await handle.close();
    }
  }

  Future<String> _stageFile(
    String path,
    Future<void> Function(File) write,
  ) async {
    final temporary = File('$path.part');
    try {
      await write(temporary);
      return (await temporary.rename(path)).path;
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }
}
