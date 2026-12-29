import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:umbrella_vpn/core/theme.dart';

void main() {
  const OccasionSkin skin = OccasionSkin(
    primary: Color(0xFFB71C1C),
    secondary: Color(0xFF7F0F1A),
    accent: Color(0xFFFFB300),
  );

  test('an occasion skin sets the primary colour, and the default themes keep theirs', () {
    expect(AppTheme.light(skin: skin).colorScheme.primary, const Color(0xFFB71C1C));
    expect(AppTheme.dark(skin: skin).colorScheme.primary, isNot(const Color(0xFFB71C1C)));
    expect(AppTheme.light().colorScheme.primary, isNot(const Color(0xFFB71C1C)));
  });

  test('text on a light occasion colour is dark, on a dark one is white', () {
    const OccasionSkin gold = OccasionSkin(
      primary: Color(0xFFFFB300),
      secondary: Color(0xFF7F0F1A),
      accent: Color(0xFFFFB300),
    );
    expect(AppTheme.light(skin: gold).colorScheme.onPrimary, const Color(0xFF10131C));
    expect(AppTheme.light(skin: skin).colorScheme.onPrimary, Colors.white);
  });
}
