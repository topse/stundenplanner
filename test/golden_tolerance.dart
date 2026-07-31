import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Golden comparison that ignores rasterizer-level edge blending.
///
/// A golden regenerated on a different Flutter/engine build differs from the
/// checked-in one in how much a *boundary* pixel is blended with its
/// background: identical glyph boxes, identical layout, but an edge row that
/// reads `#6E7280` in one build and `#B0B6C4` in the other, and rotated
/// geometry (the debug banner) whose edges dither differently. Exact
/// comparison turns every engine upgrade into a red test and trains people to
/// re-bless goldens without looking — which is how a real regression slips
/// through.
///
/// A plain "allow N% of pixels to differ" tolerance is the wrong trade here:
/// the measured engine noise is ~0.24% of the wall golden, while a genuinely
/// missing 4 px conflict border on one cell is only ~0.13% — a threshold big
/// enough to absorb the noise would hide the regression.
///
/// So the rule is about *where* a pixel differs, not how many do. A differing
/// pixel is written off as blending only if it sits on a rendered boundary in
/// **both** images (some 8-neighbour in its own image differs from it by more
/// than [edgeThreshold]). Anything else — a fill that changed colour, a border
/// that vanished, a badge that moved into open space — is *structural* and
/// still fails, because those pixels have uniform surroundings. Measured
/// against the real engine-upgrade diff: 2536 of 2578 differing pixels are
/// edge pixels, and the 42 that are not fit far inside [maxStructuralFraction].
class AntiAliasTolerantGoldenComparator extends LocalFileComparator {
  AntiAliasTolerantGoldenComparator(
    super.testFile, {
    this.edgeThreshold = 32,
    this.maxStructuralFraction = 0.0002,
    this.maxTotalFraction = 0.02,
  });

  /// How much a neighbour must differ for a pixel to count as sitting on a
  /// rendered boundary (max per-channel distance, 0–255).
  final int edgeThreshold;

  /// Share of the image allowed to differ *away* from any boundary. Sized
  /// well above the observed engine noise (~0.004%) and well below the
  /// smallest regression worth catching (~0.13% for one missing cell border).
  final double maxStructuralFraction;

  /// Coarse backstop: even all-on-edge differences are a failure past this
  /// share, so a wholesale re-layout can't hide behind the edge rule.
  final double maxTotalFraction;

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final goldenBytes = await getGoldenBytes(golden);
    final actual = await _decode(imageBytes);
    final expected = await _decode(Uint8List.fromList(goldenBytes));

    final result = compareRgba(actual, expected, edgeThreshold: edgeThreshold);
    if (result.acceptedBy(this)) return true;

    // Fall through to the stock comparator so the failure carries the usual
    // masked/isolated diff artifacts under test/**/failures/.
    final stock = await GoldenFileComparator.compareLists(
      imageBytes,
      goldenBytes,
    );
    throw FlutterError(
      'Golden "$golden": ${result.describe()}\n'
      '${await generateFailureOutput(stock, golden, basedir)}',
    );
  }

  static Future<RgbaImage> _decode(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final image = frame.image;
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final rgba = RgbaImage(
      width: image.width,
      height: image.height,
      pixels: data!.buffer.asUint8List(),
    );
    image.dispose();
    codec.dispose();
    return rgba;
  }
}

/// Outcome of [compareRgba]: how many pixels differ, and how many of those do
/// so away from any rendered boundary.
class GoldenPixelDiff {
  const GoldenPixelDiff({
    required this.total,
    required this.different,
    required this.structural,
    required this.sizeMismatch,
  });

  final int total;
  final int different;

  /// Differing pixels that are *not* on a boundary in both images.
  final int structural;
  final bool sizeMismatch;

  double get differentFraction => total == 0 ? 0 : different / total;
  double get structuralFraction => total == 0 ? 0 : structural / total;

  bool acceptedBy(AntiAliasTolerantGoldenComparator c) =>
      !sizeMismatch &&
      structuralFraction <= c.maxStructuralFraction &&
      differentFraction <= c.maxTotalFraction;

  String describe() {
    if (sizeMismatch) return 'image dimensions differ';
    return 'pixel test failed — '
        '${(differentFraction * 100).toStringAsFixed(3)}% differ '
        '($different px), of which $structural are structural '
        '(${(structuralFraction * 100).toStringAsFixed(4)}%, away from any '
        'edge). Edge-only differences are tolerated as rasterizer noise; '
        'structural ones are not.';
  }
}

class RgbaImage {
  RgbaImage({required this.width, required this.height, required this.pixels});

  final int width;
  final int height;
  final Uint8List pixels;

  int _offset(int x, int y) => (y * width + x) * 4;

  /// Max per-channel distance between two pixels of this image.
  int distanceWithin(int ax, int ay, int bx, int by) {
    final a = _offset(ax, ay);
    final b = _offset(bx, by);
    var worst = 0;
    for (var c = 0; c < 4; c++) {
      final d = (pixels[a + c] - pixels[b + c]).abs();
      if (d > worst) worst = d;
    }
    return worst;
  }

  bool samePixelAs(RgbaImage other, int x, int y) {
    final o = _offset(x, y);
    for (var c = 0; c < 4; c++) {
      if (pixels[o + c] != other.pixels[o + c]) return false;
    }
    return true;
  }

  /// True when some 8-neighbour differs by more than [threshold] — i.e. the
  /// pixel lies on a rendered boundary, where fractional coverage makes the
  /// exact blend build-dependent.
  bool isOnEdge(int x, int y, int threshold) {
    for (var dy = -1; dy <= 1; dy++) {
      for (var dx = -1; dx <= 1; dx++) {
        if (dx == 0 && dy == 0) continue;
        final nx = x + dx;
        final ny = y + dy;
        if (nx < 0 || ny < 0 || nx >= width || ny >= height) continue;
        if (distanceWithin(x, y, nx, ny) > threshold) return true;
      }
    }
    return false;
  }
}

/// Classify every differing pixel between two raw-RGBA images. Exposed for
/// direct testing — see `test/golden_tolerance_test.dart`.
GoldenPixelDiff compareRgba(
  RgbaImage actual,
  RgbaImage expected, {
  int edgeThreshold = 32,
}) {
  if (actual.width != expected.width || actual.height != expected.height) {
    return const GoldenPixelDiff(
      total: 0,
      different: 0,
      structural: 0,
      sizeMismatch: true,
    );
  }
  var different = 0;
  var structural = 0;
  for (var y = 0; y < actual.height; y++) {
    for (var x = 0; x < actual.width; x++) {
      if (actual.samePixelAs(expected, x, y)) continue;
      different++;
      if (!actual.isOnEdge(x, y, edgeThreshold) ||
          !expected.isOnEdge(x, y, edgeThreshold)) {
        structural++;
      }
    }
  }
  return GoldenPixelDiff(
    total: actual.width * actual.height,
    different: different,
    structural: structural,
    sizeMismatch: false,
  );
}

/// Install the tolerant comparator for the current suite. Call from
/// `setUpAll`; `--update-goldens` is unaffected (it takes the `update` path).
void useAntiAliasTolerantGoldens(Uri testFile) {
  goldenFileComparator = AntiAliasTolerantGoldenComparator(testFile);
}
