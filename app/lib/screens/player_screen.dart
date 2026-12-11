import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../data/models.dart';
import '../player/scratch.dart';
import '../player/side_player.dart';
import '../widgets/cover_image.dart';
import '../widgets/download_button.dart';
import '../widgets/turntable.dart';

enum _Arm {
  /// On the rest post.
  rest,

  /// Swinging over the record to drop the needle at [_PlayerScreenState._cueFraction].
  cueing,

  /// Needle in the groove, following the music.
  playing,

  /// Lifted above the record, music paused.
  paused,

  /// Held by the listener's finger.
  dragging,

  /// Swinging back to the rest post.
  returning,
}

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key, required this.album, this.startSide = RecordSide.a, this.startTrack});

  /// The record. If it comes without sides (a list summary), the full record loads on open.
  final Album album;

  /// Side to put on the platter first.
  final RecordSide startSide;

  /// Track on [startSide] to drop the needle on once the record is in place.
  final int? startTrack;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> with TickerProviderStateMixin {
  static const _rpmOptions = [33, 45];
  static const _armSpeed = 1.1; // rad/s when the arm swings by itself

  // Angles do not depend on the stage size, so a unit geometry is enough here.
  final _unit = TurntableGeometry(1);

  late final SidePlayer _sp;
  late final ScratchAudio _scratch;
  late final AnimationController _entrance;
  late final AnimationController _flip;
  late final Ticker _ticker;
  StreamSubscription<void>? _endSub;

  Album? _album;
  String? _loadError;
  late RecordSide _side = widget.startSide;
  RecordSide? _flipTo;

  _Arm _arm = _Arm.rest;
  late double _theta = _unit.thetaRest;
  double _lift = 0;
  double _cueFraction = 0;
  bool _dropping = false;

  bool _motorOn = false;
  double _rotation = 0;
  double _omega = 0;
  Duration _lastTick = Duration.zero;

  int _rpm = 33;
  double _pitch = 0; // -0.08..0.08

  // Scratching: the finger holds the record while it plays.
  final Stopwatch _clock = Stopwatch()..start();
  bool _scratching = false;
  double _fingerAngle = 0;
  double _fingerOmega = 0;
  int _lastMoveUs = 0;
  int _lastScratchApplyUs = 0;
  int _rampUntilUs = 0;

  bool _closing = false;
  bool _routeReady = false;

  @override
  void initState() {
    super.initState();
    final scope = AppScope.read(context);
    _sp = SidePlayer(settings: scope.settings, downloads: scope.downloads);
    _scratch = ScratchAudio(_sp)..init();
    _entrance = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));
    _flip = AnimationController(vsync: this, duration: const Duration(milliseconds: 1000));
    _ticker = createTicker(_tick)..start();
    _endSub = _sp.sideEnded.listen((_) => _onSideEnded());
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animation = ModalRoute.of(context)?.animation;
    if (animation == null || animation.status == AnimationStatus.completed) {
      _routeReady = true;
      _maybeEnter();
    } else if (!_routeReady) {
      void listener(AnimationStatus s) {
        if (s == AnimationStatus.completed) {
          animation.removeStatusListener(listener);
          _routeReady = true;
          _maybeEnter();
        }
      }

      animation.addStatusListener(listener);
    }
  }

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final album = widget.album.hasSides
          ? widget.album
          : await AppScope.read(context).library.album(widget.album.id);
      if (!mounted) return;
      _album = album;
      await _sp.load(album, _side);
      await _sp.setSpeed(_speed);
      if (!mounted) return;
      setState(() {});
      _maybeEnter();
    } catch (_) {
      if (mounted) setState(() => _loadError = 'Не удалось открыть пластинку');
    }
  }

  void _maybeEnter() {
    if (_routeReady && _album != null && !_entrance.isAnimating && _entrance.value == 0) {
      _entrance.forward().then((_) {
        final track = widget.startTrack;
        if (mounted && track != null && track < _sp.tracks.length) _playTrack(track);
      });
    }
  }

  @override
  void dispose() {
    _endSub?.cancel();
    _ticker.dispose();
    _entrance.dispose();
    _flip.dispose();
    _scratch.dispose();
    _sp.dispose();
    super.dispose();
  }

  double get _speed => _rpm / (100 / 3) * (1 + _pitch);

  /// Platter speed in rad/s at the selected rpm and pitch.
  double get _nominalOmega => 2 * math.pi * _rpm / 60 * (1 + _pitch);

  // ------------------------------------------------------------------ frame loop

  void _tick(Duration elapsed) {
    final dt = ((elapsed - _lastTick).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _lastTick = elapsed;

    final now = _clock.elapsedMicroseconds;
    final targetOmega = _motorOn ? _nominalOmega : 0.0;
    if (_scratching && _arm != _Arm.playing) {
      // Paused, stopped or flipped from the buttons mid-scratch.
      _scratching = false;
      unawaited(_scratch.end());
    }
    if (_scratching) {
      // The finger turns the record; a finger held still stops it.
      if (now - _lastMoveUs > 60000) _fingerOmega *= math.pow(0.02, dt).toDouble();
      _omega = _fingerOmega;
      if (now - _lastScratchApplyUs > 50000) {
        _lastScratchApplyUs = now;
        _scratch.apply(ratio: _fingerOmega / _nominalOmega, normalSpeed: _speed, nominalOmega: _nominalOmega);
      }
    } else {
      // Platter inertia: spins up in about a second, coasts down a little slower.
      // After a scratch the motor pulls the record back to speed a bit faster.
      final k = now < _rampUntilUs ? 6.0 : (targetOmega > _omega ? 3.0 : 2.0);
      _omega += (targetOmega - _omega) * math.min(1.0, dt * k);
      if (_omega.abs() < 0.002) _omega = 0;
      _rotation = (_rotation + _omega * dt) % (2 * math.pi);
      if (_rampUntilUs != 0 && now - _lastScratchApplyUs > 50000) {
        // The music follows the platter while it gets back to speed.
        _lastScratchApplyUs = now;
        final done = now >= _rampUntilUs;
        final ratio = done || targetOmega == 0 ? 1.0 : (_omega / targetOmega).clamp(0.25, 3.0);
        _sp.setSpeed(_speed * ratio);
        if (done) _rampUntilUs = 0;
      }
    }

    double targetLift = 1;
    switch (_arm) {
      case _Arm.rest:
        _theta = _unit.thetaRest;
        targetLift = 0;
      case _Arm.playing:
        _theta = _unit.thetaForFraction(_sp.fraction);
        targetLift = 0;
      case _Arm.paused:
      case _Arm.dragging:
        break;
      case _Arm.cueing:
        if (!_dropping && _swingTo(_unit.thetaForFraction(_cueFraction), dt)) _dropNeedle();
      case _Arm.returning:
        if (_swingTo(_unit.thetaRest, dt)) _arm = _Arm.rest;
    }
    _lift += (targetLift - _lift) * math.min(1.0, dt * 8);

    if (mounted) setState(() {});
  }

  /// Moves the arm toward [target]; true once it is there.
  bool _swingTo(double target, double dt) {
    final step = _armSpeed * dt;
    final diff = target - _theta;
    if (diff.abs() <= step) {
      _theta = target;
      return true;
    }
    _theta += step * diff.sign;
    return false;
  }

  // ------------------------------------------------------------------ actions

  bool get _busy => _album == null || _flip.isAnimating || _closing;
  bool get _hasTracks => _sp.tracks.isNotEmpty;

  void _play() {
    if (_busy || !_hasTracks) return;
    if (_arm == _Arm.paused) {
      _motorOn = true;
      _arm = _Arm.playing;
      _sp.play();
    } else if (_arm == _Arm.rest || _arm == _Arm.returning) {
      _cueTo(0);
    }
  }

  void _cueTo(double fraction) {
    _motorOn = true;
    _cueFraction = fraction.clamp(0.0, 1.0);
    _arm = _Arm.cueing;
  }

  Future<void> _dropNeedle() async {
    _dropping = true;
    try {
      await _sp.seekFraction(_cueFraction);
    } finally {
      _dropping = false;
    }
    // The listener may have grabbed the arm or pressed stop meanwhile.
    if (_arm != _Arm.cueing && _arm != _Arm.dragging) return;
    _arm = _Arm.playing;
    await _sp.play();
  }

  Future<void> _pause() async {
    if (_arm != _Arm.playing && _arm != _Arm.cueing) return;
    _motorOn = false;
    _arm = _Arm.paused;
    await _sp.pause();
  }

  Future<void> _stop() async {
    _motorOn = false;
    if (_arm != _Arm.rest) _arm = _Arm.returning;
    await _sp.stop();
  }

  Future<void> _onSideEnded() async {
    // The run-out groove: the arm lifts and goes home by itself.
    if (_scratching) {
      _scratching = false;
      unawaited(_scratch.end());
    }
    _motorOn = false;
    _arm = _Arm.returning;
    await _sp.pause();
    await _sp.seekFraction(0);
  }

  Future<void> _flipRecord() async {
    if (_busy) return;
    await _stop();
    _flipTo = _side.other;
    await _flip.forward(from: 0);
    _side = _flipTo!;
    _flipTo = null;
    _flip.value = 0;
    await _sp.load(_album!, _side);
    await _sp.setSpeed(_speed);
    if (mounted) setState(() {});
  }

  void _playTrack(int index) {
    if (_busy) return;
    final dur = _sp.duration.inMilliseconds;
    if (dur == 0) return;
    var offset = 0;
    for (var i = 0; i < index; i++) {
      offset += _sp.tracks[i].duration.inMilliseconds;
    }
    if (_arm == _Arm.playing) _sp.pause();
    _cueTo(offset / dur + 0.0001);
  }

  Future<void> _setSpeed({int? rpm, double? pitch}) async {
    setState(() {
      _rpm = rpm ?? _rpm;
      _pitch = pitch ?? _pitch;
    });
    await _sp.setSpeed(_speed);
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    _motorOn = false;
    unawaited(_sp.pause());
    if (_arm != _Arm.rest) _arm = _Arm.returning;
    await _entrance.reverse();
    if (mounted) Navigator.of(context).pop();
  }

  // ------------------------------------------------------------------ tonearm gestures

  void _onPanStart(DragStartDetails d, TurntableGeometry g) {
    if (_busy || !_hasTracks || _entrance.value < 1) return;
    if (!g.hitsArm(d.localPosition, _theta)) {
      _maybeStartScratch(d.localPosition, g);
      return;
    }
    if (_arm == _Arm.playing) _sp.pause();
    _arm = _Arm.dragging;
    HapticFeedback.selectionClick();
  }

  void _onPanUpdate(DragUpdateDetails d, TurntableGeometry g) {
    if (_scratching) {
      _scratchMove(d.localPosition, g);
      return;
    }
    if (_arm != _Arm.dragging) return;
    _theta = g.thetaForTouch(d.localPosition);
  }

  void _onPanEnd() {
    if (_scratching) {
      _endScratch();
      return;
    }
    if (_arm != _Arm.dragging) return;
    final f = _unit.fractionForTheta(_theta);
    if (f < -0.02) {
      // Put back on the rest: like stop.
      _motorOn = false;
      _arm = _Arm.returning;
      _sp.stop();
    } else if (f >= 0.995) {
      _onSideEnded();
    } else {
      // Needle down where the finger left it. Dropping it on a still
      // platter starts the motor, like on many real decks.
      _cueFraction = f.clamp(0.0, 1.0);
      _motorOn = true;
      HapticFeedback.lightImpact();
      _dropNeedle();
    }
  }

  // ------------------------------------------------------------------ scratching

  void _maybeStartScratch(Offset p, TurntableGeometry g) {
    if (_arm != _Arm.playing) return;
    final r = (p - g.center).distance;
    // Anywhere on the vinyl or the label, but not on the spindle itself.
    if (r > g.recordR || r < g.labelR * 0.15) return;
    _scratching = true;
    _fingerAngle = (p - g.center).direction;
    _fingerOmega = _omega;
    _lastMoveUs = _clock.elapsedMicroseconds;
    _rampUntilUs = 0;
    _scratch.begin();
    HapticFeedback.selectionClick();
  }

  void _scratchMove(Offset p, TurntableGeometry g) {
    final now = _clock.elapsedMicroseconds;
    final a = (p - g.center).direction;
    var delta = a - _fingerAngle;
    if (delta > math.pi) delta -= 2 * math.pi;
    if (delta < -math.pi) delta += 2 * math.pi;
    _fingerAngle = a;
    final dt = math.max(0.004, (now - _lastMoveUs) / 1e6);
    _lastMoveUs = now;
    _fingerOmega = _fingerOmega * 0.55 + (delta / dt) * 0.45;
    _rotation = (_rotation + delta) % (2 * math.pi);
    _scratch.addRotation(delta);
  }

  void _endScratch() {
    _scratching = false;
    unawaited(_scratch.end());
    if (_arm != _Arm.playing) return;
    // Let go: the motor brings the record back to speed and the music follows.
    _motorOn = true;
    _omega = _fingerOmega.clamp(-_nominalOmega * 3, _nominalOmega * 3);
    _rampUntilUs = _clock.elapsedMicroseconds + 700000;
    _lastScratchApplyUs = 0;
    _sp.setSpeed(_speed * (_omega / _nominalOmega).clamp(0.25, 3.0));
    if (!_sp.playing) _sp.resume();
  }

  // ------------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    final album = _album ?? widget.album;
    final scope = AppScope.of(context);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Scaffold(
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(album.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17)),
              if (album.artist.isNotEmpty)
                Text(album.artist, style: TextStyle(fontSize: 13, color: Theme.of(context).hintColor)),
            ],
          ),
          actions: [if (_album != null) DownloadButton(album: _album!)],
        ),
        body: Stack(
          children: [
            // Blurred cover behind everything.
            Positioned.fill(
              child: Opacity(
                opacity: 0.35,
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 40, sigmaY: 40),
                  child: CoverImage(album: album),
                ),
              ),
            ),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black.withValues(alpha: 0.3), const Color(0xFF141210)],
                  ),
                ),
              ),
            ),
            SafeArea(
              child: LayoutBuilder(
                builder: (context, c) {
                  final wide = c.maxWidth > c.maxHeight;
                  final stageSize = wide
                      ? math.min(c.maxHeight - 24, c.maxWidth * 0.55)
                      : math.min(c.maxWidth - 24, c.maxHeight * 0.55);
                  final stage = Center(child: _stage(album, stageSize));
                  final panel = _panel(scope);
                  return wide
                      ? Row(children: [SizedBox(width: stageSize + 24, child: stage), Expanded(child: panel)])
                      : Column(
                          children: [
                            const SizedBox(height: 8),
                            SizedBox(height: stageSize, child: stage),
                            Expanded(child: panel),
                          ],
                        );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stage(Album album, double w) {
    final g = TurntableGeometry(w);
    final recordBox = Rect.fromCircle(center: g.center, radius: g.recordR);
    final flipV = _flip.value;
    // 0..π for the first half, then -π..0 so the new side is not mirrored.
    final flipAngle = flipV < 0.5 ? flipV * math.pi : (flipV - 1) * math.pi;
    final flipLift = 1 + 0.08 * math.sin(flipV * math.pi);
    final shownSide = flipV < 0.5 ? _side : (_flipTo ?? _side);
    final e = Curves.easeInOutCubic.transform(_entrance.value);

    return SizedBox(
      width: w,
      height: w,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (d) => _onPanStart(d, g),
        onPanUpdate: (d) => _onPanUpdate(d, g),
        onPanEnd: (_) => _onPanEnd(),
        onPanCancel: _onPanEnd,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(child: CustomPaint(painter: DeckPainter(g, _rotation, glow: _omega / (2 * math.pi * 45 / 60)))),
            // Record and label, flipping together.
            Positioned.fromRect(
              rect: recordBox,
              child: Opacity(
                opacity: e.clamp(0.0, 1.0) < 0.05 ? 0 : 1,
                child: Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.identity()
                    ..setEntry(3, 2, 0.0012)
                    ..rotateY(flipAngle)
                    ..scaleByDouble(flipLift, flipLift, 1, 1),
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: CustomPaint(
                          painter: RecordPainter(
                            radius: g.recordR,
                            outerR: g.outerR,
                            innerR: g.innerR,
                            labelR: g.labelR,
                            rotation: _rotation,
                            trackBreaks: _sp.trackBreaks,
                          ),
                        ),
                      ),
                      Center(
                        child: Transform.rotate(
                          angle: _rotation,
                          child: _Label(album: album, side: shownSide, radius: g.labelR),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Positioned.fromRect(
              rect: recordBox,
              child: IgnorePointer(
                child: Opacity(
                  opacity: (1 - math.sin(flipV * math.pi)) * e,
                  child: CustomPaint(painter: SheenPainter(radius: g.recordR, labelR: g.labelR)),
                ),
              ),
            ),
            Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: TonearmPainter(g, _theta, lift: _lift)))),
            if (_arm == _Arm.dragging) _dragHint(g),
            // The sleeve: lands here from the list, then slides away to reveal the record.
            if (e < 1)
              Positioned.fromRect(
                rect: recordBox,
                child: Transform.translate(
                  offset: Offset(-e * 1.3 * w, e * 0.05 * w),
                  child: Transform.rotate(
                    angle: -e * 0.2,
                    child: Hero(
                      tag: 'cover-${album.id}',
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(4),
                          boxShadow: const [BoxShadow(color: Colors.black87, blurRadius: 18, offset: Offset(4, 8))],
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: CoverImage(album: album),
                      ),
                    ),
                  ),
                ),
              ),
            if (_album == null)
              Positioned.fromRect(
                rect: recordBox,
                child: Center(
                  child: _loadError == null
                      ? const CircularProgressIndicator()
                      : FilledButton.tonal(onPressed: _load, child: Text('$_loadError. Повторить')),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _dragHint(TurntableGeometry g) {
    final f = _unit.fractionForTheta(_theta);
    final text = f < -0.02
        ? 'На стойку'
        : () {
            final ms = (_sp.duration.inMilliseconds * f.clamp(0.0, 1.0)).round();
            var acc = 0;
            for (var i = 0; i < _sp.tracks.length; i++) {
              final len = _sp.tracks[i].duration.inMilliseconds;
              if (ms < acc + len || i == _sp.tracks.length - 1) {
                return '${i + 1}. ${_sp.tracks[i].title}  ${formatDuration(Duration(milliseconds: ms - acc))}';
              }
              acc += len;
            }
            return '';
          }();
    return Positioned(
      left: 0,
      right: 0,
      top: 4,
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(20)),
          child: Text(text, style: const TextStyle(fontSize: 13)),
        ),
      ),
    );
  }

  Widget _panel(AppScope scope) {
    final theme = Theme.of(context);
    final track = _sp.currentTrack;
    final isPlaying = _arm == _Arm.playing || _arm == _Arm.cueing;
    final pos = _sp.position;
    final trackStart = () {
      var acc = Duration.zero;
      for (var i = 0; i < _sp.currentIndex && i < _sp.tracks.length; i++) {
        acc += _sp.tracks[i].duration;
      }
      return acc;
    }();

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                border: Border.all(color: theme.colorScheme.primary),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text('Сторона ${_side.label}', style: TextStyle(color: theme.colorScheme.primary)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track == null ? 'На этой стороне нет треков' : '${_sp.currentIndex + 1}. ${track.title}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  if (track != null && _album != null && _album!.trackArtist(track).isNotEmpty)
                    Text(
                      _album!.trackArtist(track),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, color: theme.colorScheme.primary),
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          '${formatDuration(pos - trackStart)} / ${formatDuration(track?.duration ?? Duration.zero)}'
          '   ·   сторона ${formatDuration(pos)} / ${formatDuration(_sp.duration)}',
          style: TextStyle(color: theme.hintColor, fontFeatures: const [FontFeature.tabularFigures()]),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _RoundButton(icon: Icons.stop_rounded, label: 'Стоп', onTap: _stop),
            _RoundButton(
              icon: isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
              label: isPlaying ? 'Пауза' : 'Играть',
              big: true,
              onTap: isPlaying ? _pause : _play,
            ),
            _RoundButton(icon: Icons.flip_rounded, label: 'Перевернуть', onTap: _flipRecord),
          ],
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            SegmentedButton<int>(
              segments: [for (final r in _rpmOptions) ButtonSegment(value: r, label: Text('$r'))],
              selected: {_rpm},
              onSelectionChanged: (s) => _setSpeed(rpm: s.first),
              showSelectedIcon: false,
            ),
            const SizedBox(width: 8),
            Text('об/мин', style: TextStyle(color: theme.hintColor)),
            const Spacer(),
            GestureDetector(
              onTap: () => _setSpeed(pitch: 0),
              child: Text(
                '${_pitch >= 0 ? '+' : ''}${(_pitch * 100).toStringAsFixed(1)}%',
                style: TextStyle(color: _pitch == 0 ? theme.hintColor : theme.colorScheme.primary),
              ),
            ),
          ],
        ),
        Slider(
          value: _pitch,
          min: -0.08,
          max: 0.08,
          divisions: 32,
          onChanged: (v) => _setSpeed(pitch: v),
        ),
        const SizedBox(height: 4),
        for (var i = 0; i < _sp.tracks.length; i++)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: SizedBox(
              width: 28,
              child: i == _sp.currentIndex && isPlaying
                  ? Icon(Icons.graphic_eq, color: theme.colorScheme.primary, size: 20)
                  : Text('${_side.label}${i + 1}', style: TextStyle(color: theme.hintColor)),
            ),
            title: Text(_sp.tracks[i].title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: _album == null || _album!.trackArtist(_sp.tracks[i]).isEmpty
                ? null
                : Text(
                    _album!.trackArtist(_sp.tracks[i]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: theme.hintColor, fontSize: 12),
                  ),
            trailing: Text(formatDuration(_sp.tracks[i].duration), style: TextStyle(color: theme.hintColor)),
            onTap: () => _playTrack(i),
          ),
      ],
    );
  }
}

/// Paper label in the middle of the record: the cover, a side letter and the spindle hole.
class _Label extends StatelessWidget {
  const _Label({required this.album, required this.side, required this.radius});

  final Album album;
  final RecordSide side;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: radius * 2,
      height: radius * 2,
      child: Stack(
        alignment: Alignment.center,
        children: [
          ClipOval(child: SizedBox.expand(child: CoverImage(album: album))),
          Align(
            alignment: const Alignment(0, 0.62),
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: radius * 0.08),
              decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(4)),
              child: Text(
                side.label,
                style: TextStyle(fontSize: radius * 0.22, fontWeight: FontWeight.w800, color: Colors.white),
              ),
            ),
          ),
          Container(
            width: radius * 0.12,
            height: radius * 0.12,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(colors: [Color(0xFFDADADA), Color(0xFF7A7A7A)]),
            ),
          ),
        ],
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.label, required this.onTap, this.big = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = big ? 72.0 : 54.0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: big ? theme.colorScheme.primary : theme.colorScheme.surfaceContainerHighest,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: size,
              height: size,
              child: Icon(icon, size: big ? 40 : 28, color: big ? theme.colorScheme.onPrimary : null),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(label, style: TextStyle(fontSize: 12, color: theme.hintColor)),
      ],
    );
  }
}
