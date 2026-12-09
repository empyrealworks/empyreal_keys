import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_midi_16kb/flutter_midi_16kb.dart';

import '../services/soundfont.dart';

class MidiProvider with ChangeNotifier {
  final SoundfontService soundfontService;
  final ValueChanged<String> onSoundfontLoaded;

  String? _activeSoundfont;
  int _request = 0;
  bool _disposed = false;
  List<String> downloadedSoundfonts = [];

  String? get activeSoundfont => _activeSoundfont;
  bool get isSoundfontLoaded => _activeSoundfont != null;

  MidiProvider({
    required String font,
    required this.soundfontService,
    required this.onSoundfontLoaded,
  }) {
    unawaited(loadMidi(font));
  }

  /// Returns null if another selection superseded this request.
  Future<bool?> loadMidi(String font) async {
    final request = ++_request;
    try {
      final path = await soundfontService.getSoundfontPath(font);
      final localSoundfonts = await soundfontService.getListOfLocalSoundfonts();
      if (_disposed || request != _request) return null;

      final loaded = await FlutterMidi16kb.loadSoundfont(path);
      if (_disposed) return null;
      if (loaded) {
        _activeSoundfont = font;
        onSoundfontLoaded(font);
      }
      if (request == _request) downloadedSoundfonts = localSoundfonts;
      notifyListeners();
      return request == _request ? loaded : null;
    } catch (error) {
      if (kDebugMode) {
        debugPrint('Could not prepare SoundFont $font (${error.runtimeType})');
      }
      return !_disposed && request == _request ? false : null;
    }
  }

  Future<void> unloadMidi() async {
    ++_request;
    if (await FlutterMidi16kb.unloadSoundfont() && !_disposed) {
      _activeSoundfont = null;
      notifyListeners();
    }
  }

  void playNote({
    required int midiNote,
    int channel = 0,
    int velocity = 75,
  }) {
    if (isSoundfontLoaded) {
      FlutterMidi16kb.playNote(
        channel: channel,
        key: midiNote,
        velocity: velocity,
      );
    }
  }

  void stopNote({required int midiNote, int channel = 0}) {
    if (isSoundfontLoaded) {
      FlutterMidi16kb.stopNote(channel: channel, key: midiNote);
    }
  }

  void stopAllNotes() {
    if (isSoundfontLoaded) {
      FlutterMidi16kb.stopAllNotes();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(FlutterMidi16kb.dispose());
    super.dispose();
  }
}
