import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Turntable layout in a square stage of side [w].
///
/// The tonearm pivots at [pivot]. Its needle moves along an arc; the arm angle
/// is solved so the needle sits exactly at the groove radius that matches the
/// playback position, from the outer edge (start of the side) to the inner
/// groove next to the label (end of the side).
class TurntableGeometry {
  TurntableGeometry(this.w)
    : center = Offset(0.43 * w, 0.50 * w),
      platterR = 0.415 * w,
      recordR = 0.395 * w,
      outerR = 0.375 * w,
      innerR = 0.165 * w,
      labelR = 0.135 * w,
      pivot = Offset(0.885 * w, 0.115 * w),
      armLength = 0.56 * w,
      restR = 0.48 * w;

  final double w;
  final Offset center;
  final double platterR, recordR, outerR, innerR, labelR;
  final Offset pivot;
  final double armLength;

  /// Needle distance from the spindle when the arm is on its rest.
  final double restR;

  double get _base => (center - pivot).direction;
  double get _d => (center - pivot).distance;

  /// Arm angle that puts the needle at distance [r] from the spindle.
  double thetaForRadius(double r) {
    final cosA = (_d * _d + armLength * armLength - r * r) / (2 * _d * armLength);
    return _base - math.acos(cosA.clamp(-1.0, 1.0));
  }

  Offset needle(double theta) => pivot + Offset.fromDirection(theta, armLength);

  double radiusForTheta(double theta) => (needle(theta) - center).distance;

  double get thetaRest => thetaForRadius(restR);
  double get thetaStart => thetaForRadius(outerR);
  double get thetaEnd => thetaForRadius(innerR);

  double radiusForFraction(double f) => outerR - f.clamp(0.0, 1.0) * (outerR - innerR);

  double thetaForFraction(double f) => thetaForRadius(radiusForFraction(f));

  /// 0 at the outer edge, 1 at the inner groove. Negative = off the record.
  double fractionForTheta(double theta) => (outerR - radiusForTheta(theta)) / (outerR - innerR);

  /// Arm angle pointing at a touch, limited to the arm's travel.
  double thetaForTouch(Offset p) {
    var t = (p - pivot).direction;
    return t.clamp(thetaRest, thetaEnd);
  }

  /// Whether a touch grabs the arm (tube or headshell).
  bool hitsArm(Offset p, double theta) {
    final a = pivot;
    final b = needle(theta);
    final ab = b - a;
    final t = (((p - a).dx * ab.dx + (p - a).dy * ab.dy) / (ab.distanceSquared)).clamp(0.0, 1.0);
    final closest = a + ab * t;
    return (p - closest).distance < 0.07 * w || (p - b).distance < 0.11 * w;
  }
}

/// Plinth and platter. The platter rim has strobe dots that turn with it.
class DeckPainter extends CustomPainter {
  DeckPainter(this.g, this.rotation, {required this.glow});

  final TurntableGeometry g;
  final double rotation;

  /// 0..1, a warm light around the platter while playing.
  final double glow;

  @override
  void paint(Canvas canvas, Size size) {
    final w = g.w;
    final plinth = RRect.fromRectAndRadius(Offset.zero & Size(w, w), Radius.circular(0.05 * w));
    canvas.drawRRect(
      plinth.shift(Offset(0, 0.015 * w)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.6)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 0.03 * w),
    );
    canvas.drawRRect(
      plinth,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF3B2A1E), Color(0xFF24180F), Color(0xFF332318)],
        ).createShader(Offset.zero & Size(w, w)),
    );
    // Wood grain.
    final grain = Paint()
      ..color = Colors.white.withValues(alpha: 0.025)
      ..strokeWidth = 1;
    for (var i = 0; i < 40; i++) {
      final y = w * i / 40 + math.sin(i * 1.7) * 3;
      canvas.drawLine(Offset(0.02 * w, y), Offset(0.98 * w, y + math.sin(i.toDouble()) * 6), grain);
    }
    canvas.drawRRect(
      plinth.deflate(1),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.white.withValues(alpha: 0.06),
    );

    if (glow > 0) {
      canvas.drawCircle(
        g.center,
        g.platterR + 0.02 * w,
        Paint()
          ..color = const Color(0xFFE0A458).withValues(alpha: 0.18 * glow)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 0.05 * w),
      );
    }

    // Platter.
    canvas.drawCircle(
      g.center + Offset(0, 0.01 * w),
      g.platterR,
      Paint()
        ..color = Colors.black54
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 0.015 * w),
    );
    canvas.drawCircle(
      g.center,
      g.platterR,
      Paint()
        ..shader = SweepGradient(
          colors: const [Color(0xFF8D8D8D), Color(0xFF5A5A5A), Color(0xFFB0B0B0), Color(0xFF5A5A5A), Color(0xFF8D8D8D)],
        ).createShader(Rect.fromCircle(center: g.center, radius: g.platterR)),
    );
    // Strobe dots on the rim.
    final dot = Paint()..color = Colors.black.withValues(alpha: 0.45);
    for (var i = 0; i < 72; i++) {
      final a = rotation + i * 2 * math.pi / 72;
      canvas.drawCircle(g.center + Offset.fromDirection(a, g.platterR - 0.006 * w), 0.0028 * w, dot);
    }

    // Tonearm base and rest post.
    canvas.drawCircle(
      g.pivot,
      0.075 * w,
      Paint()
        ..shader = const RadialGradient(colors: [Color(0xFF6B6B6B), Color(0xFF2B2B2B)])
            .createShader(Rect.fromCircle(center: g.pivot, radius: 0.075 * w)),
    );
    canvas.drawCircle(
      g.pivot,
      0.075 * w,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = Colors.white24,
    );
    final rest = g.needle(g.thetaRest) - Offset.fromDirection(g.thetaRest, 0.07 * w);
    canvas.drawCircle(rest, 0.022 * w, Paint()..color = const Color(0xFF1C1C1C));
    canvas.drawCircle(rest, 0.012 * w, Paint()..color = const Color(0xFF444444));

    // Speed / power light.
    canvas.drawCircle(
      Offset(0.08 * w, 0.92 * w),
      0.012 * w,
      Paint()..color = glow > 0.05 ? const Color(0xFFFF5A36) : const Color(0xFF4A2A22),
    );
  }

  @override
  bool shouldRepaint(DeckPainter old) => old.rotation != rotation || old.glow != glow || old.g.w != g.w;
}

/// The vinyl itself, drawn centered in its own box of size 2*recordR.
/// The label (cover) is a separate widget on top.
class RecordPainter extends CustomPainter {
  RecordPainter({
    required this.radius,
    required this.outerR,
    required this.innerR,
    required this.labelR,
    required this.rotation,
    required this.trackBreaks,
  });

  final double radius, outerR, innerR, labelR, rotation;

  /// Fractions (0..1) of the side where one track ends and the next begins.
  final List<double> trackBreaks;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    canvas.drawCircle(c, radius, Paint()..color = const Color(0xFF0B0B0C));

    // Grooves.
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.6;
    var i = 0;
    for (var r = innerR; r < outerR; r += 1.6) {
      groove.color = Colors.white.withValues(alpha: (i++ % 3 == 0) ? 0.05 : 0.025);
      canvas.drawCircle(c, r, groove);
    }
    // Lead-in edge.
    canvas.drawCircle(
      c,
      radius - 1,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.white.withValues(alpha: 0.08),
    );
    // Silent gaps between tracks look lighter, like on a real record.
    final gap = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..color = Colors.black;
    final gapLight = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = Colors.white.withValues(alpha: 0.12);
    for (final f in trackBreaks) {
      final r = outerR - f * (outerR - innerR);
      canvas.drawCircle(c, r, gap);
      canvas.drawCircle(c, r + 1.2, gapLight);
    }

    // A faint off-center imperfection so the spin is visible on the vinyl too.
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(rotation);
    final wobble = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..color = Colors.white.withValues(alpha: 0.025)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
    canvas.drawArc(
      Rect.fromCircle(center: Offset.zero, radius: (outerR + innerR) / 2),
      0.2,
      1.4,
      false,
      wobble,
    );
    canvas.restore();

    // Dead wax around the label.
    canvas.drawCircle(
      c,
      labelR + 0.02 * radius,
      Paint()..color = const Color(0xFF111113),
    );
  }

  @override
  bool shouldRepaint(RecordPainter old) =>
      old.rotation != rotation || old.radius != radius || old.trackBreaks != trackBreaks;
}

/// Light reflection that stays still while the record turns under it,
/// the way a lamp reflects off real vinyl.
class SheenPainter extends CustomPainter {
  SheenPainter({required this.radius, required this.labelR});

  final double radius, labelR;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final rect = Rect.fromCircle(center: c, radius: radius);
    final ring = Path()
      ..fillType = PathFillType.evenOdd
      ..addOval(rect)
      ..addOval(Rect.fromCircle(center: c, radius: labelR + 0.02 * radius));
    canvas.drawPath(
      ring,
      Paint()
        ..shader = SweepGradient(
          colors: [
            Colors.transparent,
            Colors.white.withValues(alpha: 0.10),
            Colors.transparent,
            Colors.transparent,
            Colors.white.withValues(alpha: 0.07),
            Colors.transparent,
            Colors.transparent,
          ],
          stops: const [0.0, 0.08, 0.18, 0.5, 0.58, 0.68, 1.0],
          transform: const GradientRotation(-0.9),
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(SheenPainter old) => old.radius != radius;
}

/// Tonearm with counterweight, tube, headshell and needle.
class TonearmPainter extends CustomPainter {
  TonearmPainter(this.g, this.theta, {required this.lift});

  final TurntableGeometry g;
  final double theta;

  /// 0 = needle in the groove, 1 = lifted (bigger, softer shadow).
  final double lift;

  @override
  void paint(Canvas canvas, Size size) {
    final w = g.w;
    final shadowOffset = Offset(0.01 * w, 0.012 * w) * (1 + 2.5 * lift);
    _arm(canvas, offset: shadowOffset, shadow: true);
    _arm(canvas, offset: Offset.zero, shadow: false);
  }

  Paint _shadowPaint() => Paint()
    ..color = Colors.black.withValues(alpha: 0.45 - 0.15 * lift)
    ..maskFilter = MaskFilter.blur(BlurStyle.normal, 0.006 * g.w * (1 + 2 * lift));

  void _arm(Canvas canvas, {required Offset offset, required bool shadow}) {
    final Paint? shadowPaint = shadow ? _shadowPaint() : null;
    final w = g.w;
    final p = g.pivot + offset;
    final tip = g.needle(theta) + offset;
    final dir = Offset.fromDirection(theta, 1);
    final back = p - dir * (0.085 * w);

    final metal = shadowPaint ??
        (Paint()
          ..shader = LinearGradient(
            colors: const [Color(0xFFE8E8E8), Color(0xFF9A9A9A), Color(0xFFDADADA)],
            transform: GradientRotation(theta),
          ).createShader(Rect.fromPoints(back, tip)));

    // Counterweight.
    canvas.save();
    canvas.translate(back.dx, back.dy);
    canvas.rotate(theta);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: 0.06 * w, height: 0.055 * w), Radius.circular(0.01 * w)),
      shadowPaint ?? (Paint()..color = const Color(0xFF2E2E2E)),
    );
    canvas.restore();

    // Tube.
    canvas.drawLine(
      back,
      tip - dir * (0.05 * w),
      (shadow ? _shadowPaint() : metal)
        ..strokeWidth = 0.018 * w
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke,
    );

    // Headshell, angled like a real offset headshell.
    canvas.save();
    canvas.translate(tip.dx, tip.dy);
    canvas.rotate(theta + 0.35);
    final shell = RRect.fromRectAndRadius(
      Rect.fromLTWH(-0.07 * w, -0.022 * w, 0.085 * w, 0.044 * w),
      Radius.circular(0.008 * w),
    );
    canvas.drawRRect(shell, shadowPaint ?? (Paint()..color = const Color(0xFF1E1E1E)));
    if (!shadow) {
      canvas.drawRRect(
        shell,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = Colors.white24,
      );
      // Finger lift.
      canvas.drawLine(
        Offset(-0.02 * w, 0.022 * w),
        Offset(-0.005 * w, 0.045 * w),
        Paint()
          ..color = const Color(0xFFBDBDBD)
          ..strokeWidth = 0.006 * w
          ..strokeCap = StrokeCap.round,
      );
      // Cartridge accent.
      canvas.drawRect(Rect.fromLTWH(-0.01 * w, -0.012 * w, 0.02 * w, 0.024 * w), Paint()..color = const Color(0xFFE0A458));
    }
    canvas.restore();

    if (!shadow) {
      // Pivot cap.
      canvas.drawCircle(p, 0.03 * w, Paint()..color = const Color(0xFF9E9E9E));
      canvas.drawCircle(p, 0.018 * w, Paint()..color = const Color(0xFF3A3A3A));
    }
  }

  @override
  bool shouldRepaint(TonearmPainter old) => old.theta != theta || old.lift != lift || old.g.w != g.w;
}

/// Small static record for the home grid.
class MiniRecordPainter extends CustomPainter {
  const MiniRecordPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    canvas.drawCircle(c, r, Paint()..color = const Color(0xFF0E0E10));
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.5
      ..color = Colors.white.withValues(alpha: 0.06);
    for (var rr = r * 0.4; rr < r * 0.96; rr += 2.5) {
      canvas.drawCircle(c, rr, groove);
    }
    final rect = Rect.fromCircle(center: c, radius: r);
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = SweepGradient(
          colors: [Colors.transparent, Colors.white.withValues(alpha: 0.12), Colors.transparent],
          stops: const [0.05, 0.15, 0.25],
        ).createShader(rect),
    );
    canvas.drawCircle(c, r * 0.32, Paint()..color = const Color(0xFFB5462F));
    canvas.drawCircle(c, r * 0.035, Paint()..color = Colors.black);
  }

  @override
  bool shouldRepaint(MiniRecordPainter old) => false;
}
