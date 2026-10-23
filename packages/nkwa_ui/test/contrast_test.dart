import 'dart:math' as math;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

/// WCAG 2.1 contrast ratio (relative luminance per §1.4.3).
double contrast(Color a, Color b) {
  double lum(Color c) {
    double ch(double v) => v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
    return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
  }

  final (l1, l2) = (lum(a), lum(b));
  return (math.max(l1, l2) + 0.05) / (math.min(l1, l2) + 0.05);
}

/// Every text/background pairing the components actually render.
List<(String, Color, Color, double)> pairs(BaobabPalette p, {required bool light}) => [
      // Body and secondary text on both planes (≥ 4.5:1, normal text).
      ('foreground / background', p.foreground, p.background, 4.5),
      ('foreground / surface', p.foreground, p.surface, 4.5),
      ('mutedForeground / background', p.mutedForeground, p.background, 4.5),
      ('mutedForeground / surface', p.mutedForeground, p.surface, 4.5),
      ('mutedForeground / wash', p.mutedForeground, p.wash, 4.5),
      // Primary as text (links, text buttons, active nav, emphasis).
      ('primary / surface', p.primary, p.surface, 4.5),
      ('primary / background', p.primary, p.background, 4.5),
      if (light) ('primary / wash (active nav)', p.primary, p.wash, 4.5),
      if (light) ('primary / primarySubtle (segmented, nav bar)', p.primary, p.primarySubtle, 4.5),
      if (!light) ('foreground / wash (active nav)', p.foreground, p.wash, 4.5),
      if (!light) ('foreground / primarySubtle', p.foreground, p.primarySubtle, 4.5),
      // Filled buttons and solid chips.
      ('primaryForeground / primary', p.primaryForeground, p.primary, 4.5),
      ('primaryForeground / primaryHover', p.primaryForeground, p.primaryHover, 4.5),
      // Status pills (caption text on subtle washes) and status text on cards.
      ('info / infoSubtle', p.info, p.infoSubtle, 4.5),
      ('success / successSubtle', p.success, p.successSubtle, 4.5),
      ('warning / warningSubtle', p.warning, p.warningSubtle, 4.5),
      ('danger / dangerSubtle', p.danger, p.dangerSubtle, 4.5),
      ('success / surface', p.success, p.surface, 4.5),
      ('warning / surface', p.warning, p.surface, 4.5),
      ('danger / surface', p.danger, p.surface, 4.5),
      ('info / surface', p.info, p.surface, 4.5),
      // Inverse surfaces (snackbar, tooltip).
      ('surface / foreground', p.surface, p.foreground, 4.5),
      // Non-text UI (WCAG 1.4.11 ≥ 3:1): control boundaries, focus ring, chart marks.
      ('fieldBorder / surface', p.fieldBorder, p.surface, 3),
      ('fieldBorder / background', p.fieldBorder, p.background, 3),
      ('focusRing / surface', p.focusRing, p.surface, 3),
      ('focusRing / background', p.focusRing, p.background, 3),
      ('primary indicator / wash', p.primary, p.wash, 3),
      for (final (i, c) in p.series.indexed) ('series[$i] / surface', c, p.surface, 3),
    ];

void main() {
  for (final (mode, p, light) in [('light', BaobabPalette.light, true), ('dark', BaobabPalette.dark, false)]) {
    group('$mode palette meets WCAG 2.1 AA', () {
      for (final (name, fg, bg, min) in pairs(p, light: light)) {
        test(name, () {
          final r = contrast(fg, bg);
          expect(r, greaterThanOrEqualTo(min), reason: '$name is ${r.toStringAsFixed(2)}:1, needs $min:1');
        });
      }
    });
  }

  test('mint is decoration only: it fails text contrast on white, so it is never a text token', () {
    expect(contrast(BaobabPalette.light.mint, BaobabPalette.light.surface), lessThan(4.5));
  });

  test('Emerald card edges are intentionally soft (decorative, exempt from 1.4.11)', () {
    expect(contrast(BaobabPalette.light.border, BaobabPalette.light.surface), lessThan(1.5));
  });
}
