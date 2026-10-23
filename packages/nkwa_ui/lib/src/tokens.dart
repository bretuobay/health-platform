import 'package:flutter/material.dart';

/// Baobab brand tokens, mirrored from `@eco/ui` (eco-packages/ui/src/styles/baobab.css)
/// so Nkwa reads as part of the same product family. Status colours borrow the
/// Ghana flag: green = good, gold = attention, red = critical.
abstract final class NkwaColors {
  static const primary = Color(0xFF2B46B0); // hsl(228 61% 43%)
  static const primaryDark = Color(0xFF8FA2F0); // lifted for dark surfaces
  static const onPrimary = Color(0xFFFCFDFC); // hsl(120 20% 99%)

  static const success = Color(0xFF006B3F); // Ghana green
  static const warning = Color(0xFFB8860B); // kente gold, darkened for AA on white
  static const warningBright = Color(0xFFFCD116); // flag gold, for dark mode / fills
  static const critical = Color(0xFFCE1126); // Ghana red

  static const ink = Color(0xFF14171F);
  static const paper = Color(0xFFF7F7F5);
  static const night = Color(0xFF0E1016);
}

abstract final class NkwaSpace {
  static const xs = 4.0, sm = 8.0, md = 16.0, lg = 24.0, xl = 32.0;
}

abstract final class NkwaRadius {
  static const sm = 4.0, md = 6.0, lg = 8.0, xl = 12.0; // --radius-* in baobab.css
}

/// Minimum interactive size: 48dp, gloved-hand / bedside friendly (--ui-size-interactive: 3rem).
const kNkwaTapTarget = 48.0;
