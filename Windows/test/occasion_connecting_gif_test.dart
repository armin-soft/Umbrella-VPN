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

  test('every occasion has all four busy-state GIFs on disk', () {
    const List<String> bases = <String>[
      BrandAssets.connecting,
      BrandAssets.reconnecting,
      BrandAssets.switching,
      BrandAssets.paused,
    ];
    for (final String id in BrandAssets.occasionGifIds) {
      for (final String base in bases) {
        final String path = BrandAssets.forOccasion(base, id);
        expect(File(path).existsSync(), isTrue, reason: path);
      }
    }
  });
}
