import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'golden_tolerance.dart';

/// The tolerant golden comparator must absorb a rasterizer's edge blending
/// *without* becoming a rubber stamp. These drive [compareRgba] directly so
/// the classification is pinned independently of any checked-in golden.
void main() {
  const w = 100;
  const h = 100;
  const total = w * h;

  /// White canvas with a solid black 40×40 square at (30,30).
  RgbaImage canvas({
    void Function(void Function(int x, int y, int r, int g, int b) set)? paint,
  }) {
    final px = Uint8List(total * 4);
    void set(int x, int y, int r, int g, int b) {
      final o = (y * w + x) * 4;
      px[o] = r;
      px[o + 1] = g;
      px[o + 2] = b;
      px[o + 3] = 255;
    }

    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final inSquare = x >= 30 && x < 70 && y >= 30 && y < 70;
        final v = inSquare ? 0 : 255;
        set(x, y, v, v, v);
      }
    }
    paint?.call(set);
    return RgbaImage(width: w, height: h, pixels: px);
  }

  // A comparator instance only to exercise the accept thresholds.
  final comparator = AntiAliasTolerantGoldenComparator(
    Uri.parse('/tmp/unused_golden_test.dart'),
  );

  test('identical images differ nowhere', () {
    final result = compareRgba(canvas(), canvas());
    expect(result.different, 0);
    expect(result.structural, 0);
    expect(result.acceptedBy(comparator), isTrue);
  });

  test('re-blended boundary pixels are tolerated', () {
    // Exactly the observed engine difference: the square's outline row keeps
    // its position but lands on a different coverage blend.
    final reblended = canvas(
      paint: (set) {
        for (var x = 30; x < 70; x++) {
          set(x, 30, 110, 114, 128);
          set(x, 69, 110, 114, 128);
        }
        for (var y = 30; y < 70; y++) {
          set(30, y, 110, 114, 128);
          set(69, y, 110, 114, 128);
        }
      },
    );
    final result = compareRgba(canvas(), reblended);
    expect(result.different, greaterThan(100), reason: 'the outline changed');
    expect(result.structural, 0, reason: 'every changed pixel is on an edge');
    expect(result.acceptedBy(comparator), isTrue);
  });

  test('a changed fill is structural and rejected', () {
    final recoloured = canvas(
      paint: (set) {
        for (var y = 40; y < 60; y++) {
          for (var x = 40; x < 60; x++) {
            set(x, y, 200, 0, 0);
          }
        }
      },
    );
    final result = compareRgba(canvas(), recoloured);
    expect(
      result.structural,
      greaterThan(200),
      reason: 'the interior of the recoloured block has uniform surroundings',
    );
    expect(result.acceptedBy(comparator), isFalse);
  });

  test('a vanished border is structural and rejected', () {
    // The regression the percentage tolerance would have hidden: a 4 px
    // conflict border that stopped being painted.
    RgbaImage withBorder({required bool present}) => canvas(
      paint: (set) {
        if (!present) return;
        for (var t = 0; t < 4; t++) {
          for (var x = 10; x < 90; x++) {
            set(x, 10 + t, 183, 28, 28);
            set(x, 89 - t, 183, 28, 28);
          }
          for (var y = 10; y < 90; y++) {
            set(10 + t, y, 183, 28, 28);
            set(89 - t, y, 183, 28, 28);
          }
        }
      },
    );
    final result = compareRgba(
      withBorder(present: true),
      withBorder(present: false),
    );
    expect(result.structural, greaterThan(200));
    expect(result.acceptedBy(comparator), isFalse);
  });

  test('a size change is always rejected', () {
    final smaller = RgbaImage(
      width: w - 1,
      height: h,
      pixels: Uint8List((w - 1) * h * 4),
    );
    final result = compareRgba(canvas(), smaller);
    expect(result.sizeMismatch, isTrue);
    expect(result.acceptedBy(comparator), isFalse);
  });
}
