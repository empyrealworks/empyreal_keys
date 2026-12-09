import 'dart:async';

import 'package:empyrealkeys/services/soundfont.dart';
import 'package:empyrealkeys/state/midi_provider.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Soundfonts extends Fake implements SoundfontService {
  final _paths = <String, Completer<String>>{};

  @override
  Future<String> getSoundfontPath(String filename) =>
      _paths.putIfAbsent(filename, Completer<String>.new).future;

  @override
  Future<List<String>> getListOfLocalSoundfonts() async => [];

  void finish(String filename) => _paths[filename]!.complete('/$filename');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_midi_16kb');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late _Soundfonts soundfonts;
  late MidiProvider midi;
  late List<String> loadedPaths;
  late List<String> savedSelections;

  setUp(() async {
    soundfonts = _Soundfonts();
    loadedPaths = [];
    savedSelections = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'loadSoundfont') {
        final path = call.arguments['path'] as String;
        loadedPaths.add(path);
        return path != '/broken.sf2';
      }
      return null;
    });

    midi = MidiProvider(
      font: 'Default.SF2',
      soundfontService: soundfonts,
      onSoundfontLoaded: savedSelections.add,
    );
    soundfonts.finish('Default.SF2');
    await Future<void>.delayed(Duration.zero);
  });

  tearDown(() {
    midi.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('keeps the current instrument when a replacement fails', () async {
    final result = midi.loadMidi('broken.sf2');
    soundfonts.finish('broken.sf2');

    expect(await result, isFalse);
    expect(midi.isSoundfontLoaded, isTrue);
    expect(midi.activeSoundfont, 'Default.SF2');
    expect(savedSelections, ['Default.SF2']);
  });

  test('an older download cannot override the latest selection', () async {
    final older = midi.loadMidi('older.sf2');
    final latest = midi.loadMidi('latest.sf2');
    soundfonts.finish('latest.sf2');
    expect(await latest, isTrue);

    soundfonts.finish('older.sf2');
    expect(await older, isNull);
    expect(midi.activeSoundfont, 'latest.sf2');
    expect(loadedPaths, ['/Default.SF2', '/latest.sf2']);
    expect(savedSelections, ['Default.SF2', 'latest.sf2']);
  });
}
