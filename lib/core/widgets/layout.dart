import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// What to add on each side so that a page keeps a comfortable width on a
/// tablet, or a phone on its side: lines of text ran from edge to edge there.
/// Added as padding, so the empty sides still scroll the page.
double sideMargin(BuildContext context) => math.max(0, (MediaQuery.sizeOf(context).width - 720) / 2);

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
