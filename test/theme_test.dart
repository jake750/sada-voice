import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sada/core/theme/tokens.dart';

double contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (la > lb ? la + .05 : lb + .05) / (la > lb ? lb + .05 : la + .05);
}

void main() {
  for (final (name, p) in [('light', SadaPalette.light), ('dark', SadaPalette.dark)]) {
    test('$name text colours reach 4.5:1 on every surface they sit on', () {
      for (final bg in [p.canvas, p.surface, p.raised]) {
        for (final fg in [p.textPrimary, p.textSecondary, p.textMuted, p.accentInk, p.danger, p.success]) {
          expect(contrast(fg, bg), greaterThanOrEqualTo(4.5), reason: '$fg on $bg');
        }
      }
    });

    test('$name icons on the accent reach 3:1', () {
      // Only icons sit on the accent (record and play buttons); buttons
      // with text use the ink colour.
      expect(contrast(p.onAccent, p.accent), greaterThanOrEqualTo(3));
    });
  }
}
