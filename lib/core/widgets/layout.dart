import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Centres [child], and scrolls it when it doesn't fit: large text, a small
/// phone, or a phone on its side.
class CenterOrScroll extends StatelessWidget {
  const CenterOrScroll({super.key, required this.child, this.padding = EdgeInsets.zero});
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          padding: padding,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: math.max(0, box.maxHeight - padding.vertical)),
            child: Center(child: child),
          ),
        ),
      );
}
