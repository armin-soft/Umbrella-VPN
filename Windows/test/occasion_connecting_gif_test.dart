import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:umbrella_vpn/core/theme.dart';

void main() {
  test('busy-state GIF follows the active occasion', () {
    expect(
      BrandAssets.forOccasion(BrandAssets.connecting, 'yalda'),
      'assets/images/Connecting-yalda.gif',
    );
    expect(
      BrandAssets.forOccasion(BrandAssets.switching, 'ramadan'),
      'assets/images/Switching-Server-ramadan.gif',
    );
  });

  test('no occasion keeps the default GIF', () {
    expect(BrandAssets.forOccasion(BrandAssets.connecting, null), BrandAssets.connecting);
    expect(BrandAssets.forOccasion(BrandAssets.paused, 'unknown'), BrandAssets.paused);
  });

  test('every occasion has a GIF for every connection state on disk', () {
    for (final String id in BrandAssets.occasionGifIds) {
      for (final String base in BrandAssets.connectionStates) {
        final String path = BrandAssets.forOccasion(base, id);
        expect(path, isNot(base), reason: '$base has no $id variant');
        expect(File(path).existsSync(), isTrue, reason: path);
      }
    }
  });

  test('the connection-state images are GIF only', () {
    for (final String base in BrandAssets.connectionStates) {
      expect(base.toLowerCase().endsWith('.gif'), isTrue, reason: base);
    }
  });
}
