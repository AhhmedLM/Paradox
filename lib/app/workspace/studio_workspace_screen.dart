import 'package:material_ui/material_ui.dart';

import '../../state/studio_controller.dart';
import '../../ui/bottom_bar/bottom_control_bar.dart';
import '../../ui/common/split_handle.dart';
import '../../ui/custom_panel/custom_context_panel.dart';
import '../../ui/media_browser/media_browser_panel.dart';
import '../../ui/timeline/timeline_panel.dart';
import '../../ui/viewport/viewport_panel.dart';
import '../theme/paradox_theme.dart';

/// Main Landscape Arabic RTL Workspace implementing Paradox's exact 5-region
/// tablet studio layout:
///
/// 1. Viewport (Top-Right): Main 2.5D interactive stage & stylus canvas
/// 2. Media & File Browser (Top-Left): Images, Audio, and `.paradox` files
/// 3. Custom Area «مخصص» (Bottom-Left under Media): Properties / Curves / AI / Stylus
/// 4. Timeline (Bottom-Right under Viewport): Multi-track Image & Audio timeline
///    separated from Viewport by a draggable split handle
/// 5. Bottom Control Bar (Very Bottom under Timeline): Playback & quick tools
class StudioWorkspaceScreen extends StatefulWidget {
  const StudioWorkspaceScreen({
    super.key,
    required this.controller,
  });

  final StudioController controller;

  @override
  State<StudioWorkspaceScreen> createState() => _StudioWorkspaceScreenState();
}

class _StudioWorkspaceScreenState extends State<StudioWorkspaceScreen> {
  /// Fraction of the right workspace height allocated to Region 1 (Viewport).
  double _viewportHeightFraction = 0.62;

  /// Width in logical pixels of the left sidebar (Regions 2 & 3).
  double _leftSidebarWidth = 310.0;

  /// Fraction of the left sidebar height allocated to Region 2 (Media Browser).
  double _mediaHeightFraction = 0.46;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        return Scaffold(
          backgroundColor: ParadoxColors.bgDeep,
          body: SafeArea(
            child: Column(
              children: [
                // Upper workspace split into Right (Viewport + Timeline) and Left (Media + Custom)
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final totalW = constraints.maxWidth;
                      final totalH = constraints.maxHeight;
                      final minSidebar = 230.0;
                      final maxSidebar = (totalW * 0.42).clamp(260.0, 460.0);
                      final sidebarW =
                          _leftSidebarWidth.clamp(minSidebar, maxSidebar);

                      final vpH = (totalH * _viewportHeightFraction)
                          .clamp(160.0, totalH - 150.0);
                      final mediaH = (totalH * _mediaHeightFraction)
                          .clamp(140.0, totalH - 160.0);

                      return Row(
                        children: [
                          // RIGHT SIDE (first child in RTL): Region 1 (Viewport) + Handle + Region 4 (Timeline)
                          Expanded(
                            child: Column(
                              children: [
                                // 1. المستعرض (Top-Right)
                                SizedBox(
                                  height: vpH,
                                  child: ViewportPanel(
                                    key: const Key('paradox_viewport_panel'),
                                    controller: widget.controller,
                                  ),
                                ),

                                // مقبض التحكم بين المستعرض والتايم لاين
                                SplitHandle(
                                  key: const Key('viewport_timeline_splitter'),
                                  axis: Axis.horizontal,
                                  label: 'تعديل المساحة',
                                  onDoubleTap: () => setState(
                                    () => _viewportHeightFraction = 0.62,
                                  ),
                                  onDelta: (dy) {
                                    setState(() {
                                      _viewportHeightFraction =
                                          ((vpH + dy) / totalH)
                                              .clamp(0.28, 0.80);
                                    });
                                  },
                                ),

                                // 4. التايم لاين (Bottom-Right under Viewport)
                                Expanded(
                                  child: TimelinePanel(
                                    key: const Key('paradox_timeline_panel'),
                                    controller: widget.controller,
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // Vertical splitter separating Right Workspace and Left Sidebar
                          SplitHandle(
                            key: const Key('workspace_sidebar_splitter'),
                            axis: Axis.vertical,
                            onDoubleTap: () =>
                                setState(() => _leftSidebarWidth = 310.0),
                            onDelta: (dx) {
                              // Dragging right (positive dx) widens left sidebar in RTL
                              setState(() {
                                _leftSidebarWidth = (sidebarW + dx)
                                    .clamp(minSidebar, maxSidebar);
                              });
                            },
                          ),

                          // LEFT SIDE (second child in RTL): Region 2 (Media) + Handle + Region 3 («مخصص»)
                          SizedBox(
                            width: sidebarW,
                            child: Column(
                              children: [
                                // 2. متصفح الملفات والصور والميديا (Top-Left)
                                SizedBox(
                                  height: mediaH,
                                  child: MediaBrowserPanel(
                                    key: const Key('paradox_media_browser'),
                                    controller: widget.controller,
                                  ),
                                ),

                                // Divider handle between Media Browser and «مخصص»
                                SplitHandle(
                                  key: const Key('media_custom_splitter'),
                                  axis: Axis.horizontal,
                                  onDoubleTap: () => setState(
                                    () => _mediaHeightFraction = 0.46,
                                  ),
                                  onDelta: (dy) {
                                    setState(() {
                                      _mediaHeightFraction =
                                          ((mediaH + dy) / totalH)
                                              .clamp(0.25, 0.72);
                                    });
                                  },
                                ),

                                // 3. منطقة «مخصص» (Bottom-Left under Media Browser)
                                Expanded(
                                  child: CustomContextPanel(
                                    key: const Key('paradox_custom_panel'),
                                    controller: widget.controller,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),

                // Optional subtle live status line for save/export/AI feedback
                if (widget.controller.statusBanner != null)
                  Container(
                    height: 22,
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: const BoxDecoration(
                      color: Color(0xFF0F1420),
                      border: Border(
                        top: BorderSide(color: ParadoxColors.borderSubtle),
                      ),
                    ),
                    alignment: Alignment.centerRight,
                    child: Text(
                      widget.controller.statusBanner!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10.5,
                        color: ParadoxColors.accentCyan,
                        letterSpacing: 0,
                      ),
                    ),
                  ),

                // 5. الشريط السفلي (أقصى الأسفل تحت التايم لاين)
                BottomControlBar(
                  key: const Key('paradox_bottom_bar'),
                  controller: widget.controller,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
