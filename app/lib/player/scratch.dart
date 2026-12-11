import 'dart:async';

import 'package:just_audio/just_audio.dart';

import 'side_player.dart';

/// Sound side of scratching a playing record with a finger.
///
/// The screen reports how fast the finger turns the record relative to the
/// normal platter speed (`ratio`: 1 = normal, 0 = held still, negative =
/// pulled back). Forward motion changes the playback rate, so the music
/// speeds up, slows down and bends in pitch with the finger. Holding the
/// record stops the music, and pulling it back rewinds it by exactly the
/// distance the record turned. A friction noise follows the finger on top.
///
/// The player cannot play audio backwards, so a backward pull is heard as the
/// friction noise while the position rewinds.
class ScratchAudio {
  ScratchAudio(this._sp);

  final SidePlayer _sp;
  final AudioPlayer _noise = AudioPlayer();
  bool _noiseReady = false;
  double _pendingRadians = 0;
  bool _busy = false;

  Future<void> init() async {
    try {
      await _noise.setAudioSource(AudioSource.asset('assets/scratch.wav'));
      await _noise.setLoopMode(LoopMode.one);
      await _noise.setVolume(0);
      _noiseReady = true;
    } catch (_) {
      // Scratching still works without the friction sound.
    }
  }

  void begin() {
    _pendingRadians = 0;
    if (_noiseReady) unawaited(_noise.play());
  }

  /// Record rotation by the finger since the last [apply], in radians.
  void addRotation(double radians) => _pendingRadians += radians;

  /// Called about 20 times a second while the finger is on the record.
  Future<void> apply({
    required double ratio,
    required double normalSpeed,
    required double nominalOmega,
  }) async {
    if (_busy) return;
    _busy = true;
    try {
      final moved = _pendingRadians;
      _pendingRadians = 0;

      if (_noiseReady) {
        final volume = ratio < 0
            ? (0.35 + 0.45 * -ratio).clamp(0.0, 0.9)
            : ((ratio - 1).abs() * 0.55).clamp(0.0, 0.8);
        unawaited(_noise.setVolume(volume));
        unawaited(_noise.setSpeed(ratio.abs().clamp(0.5, 2.5)));
      }

      if (ratio > 0.15) {
        await _sp.setSpeed(normalSpeed * ratio.clamp(0.25, 3.0));
        if (!_sp.playing) _sp.resume();
      } else {
        if (_sp.playing) await _sp.pause();
        if (moved.abs() > 0.001) {
          // One full turn at normal speed is 60 / rpm seconds of music.
          final ms = moved / nominalOmega * 1000 * normalSpeed;
          var target = _sp.position + Duration(milliseconds: ms.round());
          if (target < Duration.zero) target = Duration.zero;
          await _sp.seekPosition(target);
        }
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> end() async {
    _pendingRadians = 0;
    if (_noiseReady) {
      await _noise.setVolume(0);
      await _noise.pause();
    }
  }

  Future<void> dispose() => _noise.dispose();
}
