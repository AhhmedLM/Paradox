import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/studio_controller.dart';
import '../../ui/bottom_bar/bottom_control_bar.dart';
import '../../ui/common/split_handle.dart';
import '../../ui/custom_panel/custom_context_panel.dart';
import '../../ui/media_browser/media_browser_panel.dart';
import '../../ui/timeline/timeline_panel.dart';
import '../../ui/viewport/viewport_panel.dart';
import '../theme/paradox_theme.dart';

/// Main Landscape Arabic RTL Studio Editor featuring:
/// - Minimal Samsung Notes/Studio top bar: Back to Home («القائمة الرئيسية»),
///   editable project title, Save («حفظ») with saved status, Save As, Export.
/// - Exact 5-region workspace with draggable split handles:
///   1. Viewport (Top-Right)
///   2. Media & File Browser (Top-Left)
///   3. Custom «مخصص» area (Bottom-Left under Media)
///   4. Timeline (Bottom-Right under Viewport)
///   5. Bottom Control Bar (Very Bottom under Timeline)
class StudioWorkspaceScreen extends StatefulWidget {
  const StudioWorkspaceScreen({
    super.key,
    required this.controller,
    this.onNavigateHome,
  });

  final StudioController controller;
  final VoidCallback? onNavigateHome;

  @override
  State<StudioWorkspaceScreen> createState() => _StudioWorkspaceScreenState();
}

class _StudioWorkspaceScreenState extends State<StudioWorkspaceScreen> {
  double _viewportHeightFraction = 0.62;
  double _leftSidebarWidth = 300.0;
  double _mediaHeightFraction = 0.46;

  StudioController get _studio => widget.controller;

  void _handleBackToHome() {
    _studio.pause();
    if (_studio.hasUnsavedChanges || _studio.currentFilePath == null) {
      _studio.saveCurrentProject(
        generateThumbnail: _studio.autoSaveEnabled,
        silent: true,
      );
    }
    widget.onNavigateHome?.call();
  }

  Future<void> _showRenameDialog() async {
    final ctrl = TextEditingController(text: _studio.project.name);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تسمية المشروع', style: TextStyle(fontSize: 14)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'اسم المشروع'),
          onSubmitted: (_) => Navigator.of(ctx).pop(true),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
    final name = ctrl.text.trim();
    ctrl.dispose();
    if (ok == true && name.isNotEmpty) {
      await _studio.renameCurrentProject(name);
    }
  }

  Future<void> _showSaveAsDialog() async {
    final ctrl = TextEditingController(text: '${_studio.project.name} (نسخة)');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حفظ نسخة باسم جديد', style: TextStyle(fontSize: 14)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'اسم النسخة الجديدة'),
          onSubmitted: (_) => Navigator.of(ctx).pop(true),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('حفظ نسخة'),
          ),
        ],
      ),
    );
    final name = ctrl.text.trim();
    ctrl.dispose();
    if (ok == true && name.isNotEmpty) {
      await _studio.saveProjectAs(name);
    }
  }

  Future<void> _showExportDialog() async {
    double scale = 0.5;
    int fps = _studio.project.fps;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text(
            'تصدير المشهد 2.5D',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          content: SizedBox(
            width: 370,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'تصدير الإطار الحالي كصورة PNG أو تصدير حزمة إطارات PNG كاملة مع الصوت وملف .paradox.',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: ParadoxColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Text('الدقة:', style: TextStyle(fontSize: 12)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SegmentedButton<double>(
                        segments: const [
                          ButtonSegment(value: 0.5, label: Text('50% سريع')),
                          ButtonSegment(value: 1.0, label: Text('100% كاملة')),
                        ],
                        selected: {scale},
                        onSelectionChanged: (s) =>
                            setDialogState(() => scale = s.first),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    const Text('الإطارات/ث:', style: TextStyle(fontSize: 12)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SegmentedButton<int>(
                        segments: const [
                          ButtonSegment(value: 24, label: Text('24')),
                          ButtonSegment(value: 30, label: Text('30')),
                          ButtonSegment(value: 60, label: Text('60')),
                        ],
                        selected: {fps},
                        onSelectionChanged: (s) =>
                            setDialogState(() => fps = s.first),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('إغلاق'),
            ),
            OutlinedButton(
              onPressed: () async {
                Navigator.of(ctx).pop();
                await _studio.exportCurrentFramePng();
              },
              child: const Text('إطار PNG واحد'),
            ),
            FilledButton(
              onPressed: () async {
                Navigator.of(ctx).pop();
                await _studio.exportAnimationBundle(
                  fps: fps,
                  resolutionScale: scale,
                );
              },
              child: const Text('تصدير حزمة PNG'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): () =>
            _studio.saveCurrentProject(),
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true):
            _studio.undo,
        const SingleActivator(LogicalKeyboardKey.keyY, control: true):
            _studio.redo,
        const SingleActivator(LogicalKeyboardKey.space): _studio.togglePlay,
      },
      child: Focus(
        autofocus: true,
        child: AnimatedBuilder(
          animation: _studio,
          builder: (context, _) {
            return Scaffold(
              backgroundColor: ParadoxColors.bgBlack,
              body: SafeArea(
                child: Column(
                  children: [
                    // Minimal Samsung Notes/Studio Top Header Bar
                    _buildTopStudioBar(),

                    // 4 main regions split Right (Viewport + Timeline) and Left (Media + Custom)
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final totalW = constraints.maxWidth;
                          final totalH = constraints.maxHeight;
                          final minSidebar = 230.0;
                          final maxSidebar =
                              (totalW * 0.42).clamp(260.0, 440.0);
                          final sidebarW =
                              _leftSidebarWidth.clamp(minSidebar, maxSidebar);

                          final vpH = (totalH * _viewportHeightFraction)
                              .clamp(150.0, totalH - 140.0);
                          final mediaH = (totalH * _mediaHeightFraction)
                              .clamp(130.0, totalH - 150.0);

                          return Row(
                            children: [
                              // RIGHT (first in RTL): 1. المستعرض + مقبض + 4. التايم لاين
                              Expanded(
                                child: Column(
                                  children: [
                                    SizedBox(
                                      height: vpH,
                                      child: ViewportPanel(
                                        key: const Key('paradox_viewport_panel'),
                                        controller: _studio,
                                      ),
                                    ),
                                    SplitHandle(
                                      key: const Key(
                                        'viewport_timeline_splitter',
                                      ),
                                      axis: Axis.horizontal,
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
                                    Expanded(
                                      child: TimelinePanel(
                                        key: const Key('paradox_timeline_panel'),
                                        controller: _studio,
                                      ),
                                    ),
                                  ],
                                ),
                              ),

                              SplitHandle(
                                key: const Key('workspace_sidebar_splitter'),
                                axis: Axis.vertical,
                                onDoubleTap: () =>
                                    setState(() => _leftSidebarWidth = 300.0),
                                onDelta: (dx) {
                                  setState(() {
                                    _leftSidebarWidth = (sidebarW + dx)
                                        .clamp(minSidebar, maxSidebar);
                                  });
                                },
                              ),

                              // LEFT (second in RTL): 2. متصفح الميديا + 3. مخصص
                              SizedBox(
                                width: sidebarW,
                                child: Column(
                                  children: [
                                    SizedBox(
                                      height: mediaH,
                                      child: MediaBrowserPanel(
                                        key: const Key('paradox_media_browser'),
                                        controller: _studio,
                                      ),
                                    ),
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
                                    Expanded(
                                      child: CustomContextPanel(
                                        key: const Key('paradox_custom_panel'),
                                        controller: _studio,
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

                    // 5. الشريط السفلي (أقصى الأسفل تحت التايم لاين)
                    BottomControlBar(
                      key: const Key('paradox_bottom_bar'),
                      controller: _studio,
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildTopStudioBar() {
    final unsaved = _studio.hasUnsavedChanges;
    final saving = _studio.isSaving;

    return Container(
      key: const Key('paradox_top_bar'),
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: const BoxDecoration(
        color: ParadoxColors.bgBlack,
        border: Border(
          bottom: BorderSide(color: ParadoxColors.borderSubtle),
        ),
      ),
      child: Row(
        children: [
          // Samsung Notes-style Back to Home button (`>` الرئيسية)
          if (widget.onNavigateHome != null)
            InkWell(
              key: const Key('studio_back_home_button'),
              onTap: _handleBackToHome,
              borderRadius: BorderRadius.circular(8),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: ParadoxColors.textPrimary,
                    ),
                    SizedBox(width: 2),
                    Text(
                      'الرئيسية',
                      style: TextStyle(
                        fontSize: 12,
                        color: ParadoxColors.textSecondary,
                        letterSpacing: 0,
                      ),
                    ),
                  ],
                ),
              ),
            ),

          if (widget.onNavigateHome != null) ...[
            const SizedBox(width: 6),
            Container(width: 1, height: 16, color: ParadoxColors.borderSubtle),
            const SizedBox(width: 8),
          ],

          // Editable project title
          InkWell(
            onTap: _showRenameDialog,
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 220),
                    child: Text(
                      _studio.project.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: ParadoxColors.textPrimary,
                        letterSpacing: 0,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    saving
                        ? 'جارٍ الحفظ...'
                        : (unsaved ? '• غير محفوظ' : 'محفوظ'),
                    style: TextStyle(
                      fontSize: 10.5,
                      color: unsaved
                          ? ParadoxColors.textSecondary
                          : ParadoxColors.textMuted,
                      letterSpacing: 0,
                    ),
                  ),
                ],
              ),
            ),
          ),

          if (_studio.statusBanner != null) ...[
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                _studio.statusBanner!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 10.5,
                  color: ParadoxColors.textMuted,
                  letterSpacing: 0,
                ),
              ),
            ),
          ] else
            const Spacer(),

          // Explicit Save button («حفظ»)
          InkWell(
            key: const Key('studio_save_button'),
            onTap: saving ? null : () => _studio.saveCurrentProject(),
            borderRadius: BorderRadius.circular(99),
            child: Container(
              height: 28,
              padding: const EdgeInsets.symmetric(horizontal: 11),
              decoration: BoxDecoration(
                color: unsaved
                    ? ParadoxColors.accentPrimary
                    : ParadoxColors.bgElevated,
                borderRadius: BorderRadius.circular(99),
                border: Border.all(
                  color: unsaved
                      ? ParadoxColors.accentPrimary
                      : ParadoxColors.borderSubtle,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (saving)
                    const SizedBox(
                      width: 11,
                      height: 11,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        color: ParadoxColors.textPrimary,
                      ),
                    )
                  else
                    Icon(
                      unsaved
                          ? Icons.save_outlined
                          : Icons.check_rounded,
                      size: 14,
                      color: unsaved
                          ? ParadoxColors.bgBlack
                          : ParadoxColors.textSecondary,
                    ),
                  const SizedBox(width: 5),
                  Text(
                    'حفظ',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: unsaved
                          ? ParadoxColors.bgBlack
                          : ParadoxColors.textPrimary,
                      letterSpacing: 0,
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(width: 6),

          // Export button or progress pill
          if (_studio.isExporting)
            InkWell(
              onTap: _studio.cancelExport,
              borderRadius: BorderRadius.circular(99),
              child: Container(
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: ParadoxColors.bgInteractive,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: ParadoxColors.borderActive),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 11,
                      height: 11,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        color: ParadoxColors.textPrimary,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${_studio.exportDoneFrames}/${_studio.exportTotalFrames}',
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(
                        fontSize: 10.5,
                        color: ParadoxColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            InkWell(
              onTap: _showExportDialog,
              borderRadius: BorderRadius.circular(99),
              child: Container(
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: 11),
                decoration: BoxDecoration(
                  color: ParadoxColors.bgElevated,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: ParadoxColors.borderSubtle),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.ios_share_rounded,
                      size: 13,
                      color: ParadoxColors.textPrimary,
                    ),
                    SizedBox(width: 5),
                    Text(
                      'تصدير',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: ParadoxColors.textPrimary,
                        letterSpacing: 0,
                      ),
                    ),
                  ],
                ),
              ),
            ),

          const SizedBox(width: 4),

          // More options menu (Save As, Rename, Open File)
          PopupMenuButton<String>(
            tooltip: 'المزيد',
            padding: EdgeInsets.zero,
            onSelected: (v) async {
              switch (v) {
                case 'save_as':
                  await _showSaveAsDialog();
                  break;
                case 'rename':
                  await _showRenameDialog();
                  break;
                case 'open':
                  await _studio.pickAndOpenProject();
                  break;
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'save_as',
                height: 36,
                child: Text('حفظ نسخة باسم جديد', style: TextStyle(fontSize: 12)),
              ),
              PopupMenuItem(
                value: 'rename',
                height: 36,
                child: Text('إعادة تسمية المشروع', style: TextStyle(fontSize: 12)),
              ),
              PopupMenuItem(
                value: 'open',
                height: 36,
                child: Text('فتح ملف .paradox', style: TextStyle(fontSize: 12)),
              ),
            ],
            child: const SizedBox(
              width: 30,
              height: 30,
              child: Icon(
                Icons.more_vert_rounded,
                size: 18,
                color: ParadoxColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
