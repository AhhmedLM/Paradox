import 'package:material_ui/material_ui.dart';

import '../../app/theme/paradox_theme.dart';

/// Stylus- and touch-friendly draggable splitter handle used between the
/// Viewport and Timeline (and between sidebar panels).
class SplitHandle extends StatefulWidget {
  const SplitHandle({
    super.key,
    required this.axis,
    required this.onDelta,
    this.onDoubleTap,
    this.label,
  });

  /// [Axis.horizontal] creates a horizontal bar (drags vertically to resize
  /// top/bottom panes). [Axis.vertical] creates a vertical bar (drags
  /// horizontally to resize left/right panes).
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
          height: isHorizontalBar ? 14 : double.infinity,
          width: isHorizontalBar ? double.infinity : 10,
          color: active
              ? ParadoxColors.accentBlue.withValues(alpha: 0.14)
              : ParadoxColors.bgDeep,
          alignment: Alignment.center,
          child: isHorizontalBar
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 54,
                      height: 4,
                      decoration: BoxDecoration(
                        color: active
                            ? ParadoxColors.accentBlue
                            : ParadoxColors.borderActive,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                    if (widget.label != null) ...[
                      const SizedBox(width: 8),
                      Text(
                        widget.label!,
                        style: TextStyle(
                          fontSize: 9.5,
                          color: active
                              ? ParadoxColors.accentBlue
                              : ParadoxColors.textMuted,
                          letterSpacing: 0,
                        ),
                      ),
                    ],
                  ],
                )
              : Container(
                  width: 3,
                  height: 44,
                  decoration: BoxDecoration(
                    color: active
                        ? ParadoxColors.accentBlue
                        : ParadoxColors.borderActive,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
        ),
      ),
    );
  }
}
