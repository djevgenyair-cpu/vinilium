import 'dart:async';

import 'package:just_audio/just_audio.dart';

import '../data/downloads.dart';
import '../data/models.dart';
import '../data/settings.dart';

/// Plays one side of a record as a single continuous timeline.
///
/// The tonearm works in "side time": 0 is the first second of the first
/// track, [duration] is the end of the last one. This class maps that onto
/// the track list underneath.
class SidePlayer {
  SidePlayer({required this.settings, required this.downloads});

  final Settings settings;
  final Downloads downloads;
  final AudioPlayer _player = AudioPlayer();

  Album? _album;
  RecordSide _side = RecordSide.a;
  List<Duration> _offsets = const [];
  Duration _duration = Duration.zero;

  RecordSide get side => _side;
  Duration get duration => _duration;
  List<Track> get tracks => _album?.tracks(_side) ?? const [];

  bool get playing => _player.playing;
  Stream<PlayerState> get stateStream => _player.playerStateStream;

  /// Fires when the needle reaches the end of the side.
  Stream<void> get sideEnded => _player.processingStateStream
      .where((s) => s == ProcessingState.completed)
      .map((_) {});

  int get currentIndex => _player.currentIndex ?? 0;

  Track? get currentTrack {
    final t = tracks;
    return t.isEmpty ? null : t[currentIndex.clamp(0, t.length - 1)];
  }

  /// Position from the start of the side.
  Duration get position {
    if (_offsets.isEmpty) return Duration.zero;
    if (_player.processingState == ProcessingState.completed) return _duration;
    final i = currentIndex.clamp(0, _offsets.length - 1);
    final p = _offsets[i] + _player.position;
    return p > _duration ? _duration : p;
  }

  double get fraction =>
      _duration.inMilliseconds == 0 ? 0 : position.inMilliseconds / _duration.inMilliseconds;

  /// Side-relative start of each track after the first, as fractions 0..1.
  List<double> get trackBreaks {
    if (_duration.inMilliseconds == 0) return const [];
    return _offsets.skip(1).map((o) => o.inMilliseconds / _duration.inMilliseconds).toList();
  }

  Future<void> load(Album album, RecordSide side) async {
    _album = album;
    _side = side;
    final list = album.tracks(side);
    final offsets = <Duration>[];
    var acc = Duration.zero;
    for (final t in list) {
      offsets.add(acc);
      acc += t.duration;
    }
    _offsets = offsets;
    _duration = acc;
    await _player.stop();
    if (list.isEmpty) return;
    final sources = <AudioSource>[
      for (final t in list)
        switch (downloads.localTrack(album.id, side, t)) {
          final file? => AudioSource.file(file.path),
          null => AudioSource.uri(Uri.parse(settings.resolve(t.audioUrl))),
        },
    ];
    await _player.setAudioSources(sources, initialIndex: 0, initialPosition: Duration.zero);
  }

  /// Drops the needle at [f] of the side (0 = start, 1 = end).
  Future<void> seekFraction(double f) async {
    if (_offsets.isEmpty) return;
    final target = Duration(milliseconds: (_duration.inMilliseconds * f.clamp(0.0, 1.0)).round());
    var i = _offsets.length - 1;
    while (i > 0 && _offsets[i] > target) {
      i--;
    }
    var within = target - _offsets[i];
    final len = tracks[i].duration;
    // Never seek past a track's end, which would skip straight to the next.
    if (len > Duration.zero && within >= len) {
      within = len - const Duration(milliseconds: 300);
    }
    await _player.seek(within < Duration.zero ? Duration.zero : within, index: i);
  }

  /// Moves to a position measured from the start of the side.
  Future<void> seekPosition(Duration p) {
    final ms = _duration.inMilliseconds;
    if (ms == 0) return Future.value();
    return seekFraction(p.inMilliseconds / ms);
  }

  Future<void> seekToTrack(int index) async {
    if (index < 0 || index >= _offsets.length) return;
    await _player.seek(Duration.zero, index: index);
  }

  Future<void> play() async {
    if (_player.processingState == ProcessingState.completed) {
      await seekFraction(0);
    }
    unawaited(_player.play());
  }

  Future<void> pause() => _player.pause();

  /// Continues from where it is, without restarting a finished side.
  void resume() => unawaited(_player.play());

  Future<void> stop() async {
    await _player.pause();
    await seekFraction(0);
  }

  /// Vinyl speed: changes tempo and pitch together, like a real turntable.
  Future<void> setSpeed(double speed) async {
    await _player.setSpeed(speed);
    try {
      await _player.setPitch(speed);
    } catch (_) {
      // Pitch control is not available on every platform; tempo still changes.
    }
  }

  Future<void> dispose() => _player.dispose();
}
