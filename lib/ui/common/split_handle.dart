import 'package:material_ui/material_ui.dart';

import '../../app/theme/paradox_theme.dart';

/// Minimal flat Samsung Studio-style pill splitter handle between panes.
class SplitHandle extends StatefulWidget {
  const SplitHandle({
    super.key,
    required this.axis,
    required this.onDelta,
    this.onDoubleTap,
    this.label,
  });

  final Axis axis;
  final ValueChanged<double> onDelta;
  final VoidCallback? onDoubleTap;
  final String? label;

  @override
  State<SplitHandle> createState() => _SplitHandleState();
}

class _SplitHandleState extends State<SplitHandle> {
  bool _dragging = false;
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final isHorizontalBar = widget.axis == Axis.horizontal;
    final active = _dragging || _hovering;

    return MouseRegion(
      cursor: isHorizontalBar
          ? SystemMouseCursors.resizeRow
          : SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTap: widget.onDoubleTap,
        onVerticalDragStart: isHorizontalBar
            ? (_) => setState(() => _dragging = true)
            : null,
        onVerticalDragUpdate: isHorizontalBar
            ? (details) => widget.onDelta(details.delta.dy)
            : null,
        onVerticalDragEnd: isHorizontalBar
            ? (_) => setState(() => _dragging = false)
            : null,
        onHorizontalDragStart: !isHorizontalBar
            ? (_) => setState(() => _dragging = true)
            : null,
        onHorizontalDragUpdate: !isHorizontalBar
            ? (details) => widget.onDelta(details.delta.dx)
            : null,
        onHorizontalDragEnd: !isHorizontalBar
            ? (_) => setState(() => _dragging = false)
            : null,
        child: Container(
          height: isHorizontalBar ? 12 : double.infinity,
          width: isHorizontalBar ? double.infinity : 8,
          color: ParadoxColors.bgBlack,
          alignment: Alignment.center,
          child: isHorizontalBar
              ? Container(
                  width: active ? 46 : 34,
                  height: 3.2,
                  decoration: BoxDecoration(
                    color: active
                        ? ParadoxColors.textSecondary
                        : ParadoxColors.borderActive,
                    borderRadius: BorderRadius.circular(99),
                  ),
                )
              : Container(
                  width: 2.5,
                  height: active ? 42 : 30,
                  decoration: BoxDecoration(
                    color: active
                        ? ParadoxColors.textSecondary
                        : ParadoxColors.borderSubtle,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
        ),
      ),
    );
  }
}
