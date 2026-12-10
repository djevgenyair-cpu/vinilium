import 'package:flutter/painting.dart' show Offset;
import 'package:flutter_test/flutter_test.dart';
import 'package:vinilium/data/models.dart';
import 'package:vinilium/widgets/turntable.dart';

void main() {
  group('TurntableGeometry', () {
    final g = TurntableGeometry(400);

    test('arm travels from rest to the outer edge to the inner groove', () {
      expect(g.thetaRest < g.thetaStart, isTrue);
      expect(g.thetaStart < g.thetaEnd, isTrue);
    });

    test('needle lands on the groove radius for each position', () {
      for (final f in [0.0, 0.25, 0.5, 0.75, 1.0]) {
        final theta = g.thetaForFraction(f);
        expect(g.radiusForTheta(theta), closeTo(g.radiusForFraction(f), 0.01));
        expect(g.fractionForTheta(theta), closeTo(f, 1e-6));
      }
    });

    test('rest position is off the record', () {
      expect(g.radiusForTheta(g.thetaRest), greaterThan(g.platterR));
      expect(g.fractionForTheta(g.thetaRest), lessThan(0));
    });

    test('touch is clamped to the arm travel', () {
      expect(g.thetaForTouch(g.center), inInclusiveRange(g.thetaRest, g.thetaEnd));
      expect(g.thetaForTouch(const Offset(0, 0)), inInclusiveRange(g.thetaRest, g.thetaEnd));
    });

    test('angles do not depend on screen size', () {
      final small = TurntableGeometry(1);
      expect(small.thetaForFraction(0.3), closeTo(g.thetaForFraction(0.3), 1e-9));
    });
  });

  test('album json round trip keeps sides', () {
    final album = Album.fromJson({
      'id': 1,
      'title': 'T',
      'artist': 'A',
      'year': 1977,
      'created_at': '2026-01-01',
      'cover_url': null,
      'track_count': 3,
      'duration_ms': 3000,
      'sides': {
        'A': {
          'tracks': [
            {'id': 1, 'position': 1, 'title': 'a1', 'duration_ms': 1000, 'size_bytes': 10, 'ext': 'mp3', 'audio_url': '/1'},
            {'id': 2, 'position': 2, 'title': 'a2', 'duration_ms': 1000, 'size_bytes': 10, 'ext': 'mp3', 'audio_url': '/2'},
          ],
        },
        'B': {
          'tracks': [
            {'id': 3, 'position': 1, 'title': 'b1', 'duration_ms': 1000, 'size_bytes': 10, 'ext': 'flac', 'audio_url': '/3'},
          ],
        },
      },
    });
    final again = Album.fromJson(album.toJson());
    expect(again.sideA.map((t) => t.title), ['a1', 'a2']);
    expect(again.sideB.single.ext, 'flac');
    expect(again.sideDuration(RecordSide.a), const Duration(seconds: 2));
    expect(again.totalBytes, 30);
  });
}
