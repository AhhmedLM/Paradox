import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/engine/audio_pcm_mixer.dart';
import '../../services/video_exporter_service.dart';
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
///   editable project title, layout/sidebar toggles, Quick Guide («؟»), Save, Export.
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
  bool _sidebarCollapsed = false;
  int _layoutPreset = 0; // 0 = Balanced, 1 = Viewport focus, 2 = Timeline focus

  StudioController get _studio => widget.controller;

  void _cycleLayoutPreset() {
    setState(() {
      _layoutPreset = (_layoutPreset + 1) % 3;
      _viewportHeightFraction = switch (_layoutPreset) {
        1 => 0.74,
        2 => 0.44,
        _ => 0.62,
      };
    });
  }

  void _resetWorkspaceLayout() {
    setState(() {
      _sidebarCollapsed = false;
      _layoutPreset = 0;
      _viewportHeightFraction = 0.62;
      _leftSidebarWidth = 300.0;
      _mediaHeightFraction = 0.46;
    });
  }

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

  Future<void> _showQuickGuideDialog() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.help_outline_rounded, size: 19),
            SizedBox(width: 8),
            Text(
              'دليل استخدام Paradox السريع',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
          ],
        ),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                _guideRow(
                  icon: Icons.open_with_rounded,
                  title: 'المستعرض ومقابض التحجيم والتدوير',
                  desc:
                      'اضغط على أي طبقة لتحريكها، اسحب النقاط البيضاء في الزوايا لتغيير الحجم، واسحب المقبض العلوي الدائري لتدوير الطبقة مع قراءة مباشرة للزاوية والحجم.',
                ),
                const SizedBox(height: 8),
                _guideRow(
                  icon: Icons.movie_filter_outlined,
                  title: 'نظام اللقطات (تايم لاين خاص لكل لقطة)',
                  desc:
                      'أضف لقطة من «+ لقطة» في التايم لاين، ثم اضغط «دخول» لفتح التايم لاين الداخلي الخاص بها (طبقاتها وكاميرتها وصوتها المنفصل)، وعد للمشهد الرئيسي في أي وقت.',
                ),
                const SizedBox(height: 8),
                _guideRow(
                  icon: Icons.linear_scale_rounded,
                  title: 'التايم لاين والقص السريع',
                  desc:
                      'اسحب طرفي أي طبقة أو مقطع صوتي لتغيير البداية والنهاية، اسحب الرأس الأبيض للمؤشر الزمني، أو استخدم زر «قص عند المؤشر» من شريط التايم لاين.',
                ),
                const SizedBox(height: 8),
                _guideRow(
                  icon: Icons.touch_app_outlined,
                  title: 'القلم S-Pen واللمس بالإصبع',
                  desc:
                      'يدعم المستعرض القلم واللمس معاً في وضع «عزل ذكي» (ويعزل فقط راحة اليد الكبيرة). إذا كان «القلم فقط» مفعلاً سيظهر تنبيه يمكنك من إعادة اللمس بضغطة.',
                ),
                const SizedBox(height: 8),
                _guideRow(
                  icon: Icons.audiotrack_rounded,
                  title: 'الصوت والتصدير المتعدد MP4',
                  desc:
                      'استورد MP3 أو WAV أو M4A أو OGG وأضفه إلى التايم لاين. يتم تصدير الإطارات بشكل متوازٍ متعدد في نفس الوقت مع دمج الصوت بصيغة AAC ستيريو.',
                ),
                const SizedBox(height: 8),
                _guideRow(
                  icon: Icons.auto_awesome_outlined,
                  title: 'أتمتة الذكاء الاصطناعي AI',
                  desc:
                      'يمكنك إخفاء اللوحة الجانبية من الأعلى لتوسيع مساحة العمل، أو فتح تبويب «الذكاء AI» لربط الخادم المحلي أو السحابي مع Gemini.',
                ),
              ],
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('فهمت'),
          ),
        ],
      ),
    );
  }

  Widget _guideRow({
    required IconData icon,
    required String title,
    required String desc,
  }) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: ParadoxColors.bgDeep,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: ParadoxColors.borderSubtle),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: ParadoxColors.bgInteractive,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 16, color: ParadoxColors.textPrimary),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: ParadoxColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  desc,
                  style: const TextStyle(
                    fontSize: 11,
                    color: ParadoxColors.textSecondary,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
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
    var mode = 0; // 0 = MP4 Video, 1 = PNG Sequence, 2 = Single Frame PNG
    var resolution = VideoResolutionPreset.p720;
    var quality = VideoQualityPreset.high;
    var parallelWorkers = 0; // 0 = Auto multi-frame
    var fps = _studio.project.fps.clamp(24, 60);
    if (fps != 24 && fps != 30 && fps != 60) fps = 30;
    var includeAudio = true;
    var saveToGallery = true;
    var useCustomRange = false;
    var exportActiveShotOnly = false;
    final initialEnd = _studio.project.effectiveDuration;
    final startCtrl = TextEditingController(text: '0.0');
    final endCtrl = TextEditingController(text: initialEnd.toStringAsFixed(1));

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final targetProj = (exportActiveShotOnly && _studio.activeShot != null)
              ? _studio.activeShot!.toSubProject(_studio.project)
              : _studio.project;
          final autoEnd = targetProj.effectiveDuration;
          final parsedStart =
              (double.tryParse(startCtrl.text.trim()) ?? 0.0).clamp(0.0, 99999.0);
          final parsedEnd = double.tryParse(endCtrl.text.trim()) ?? autoEnd;
          final effectiveStart = useCustomRange ? parsedStart : 0.0;
          final effectiveEnd = useCustomRange
              ? (parsedEnd > parsedStart + 0.1 ? parsedEnd : parsedStart + 0.2)
              : autoEnd;
          final effectiveSpan =
              (effectiveEnd - effectiveStart).clamp(0.2, 99999.0);
          final estFrames = (effectiveSpan * fps).ceil();

          final activeClips = AudioPcmMixer.collectActiveAudioClips(
            targetProj,
            startSeconds: effectiveStart,
            endSeconds: effectiveEnd,
          );

          return AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.movie_outlined, size: 19),
                SizedBox(width: 8),
                Text(
                  'تصدير الفيديو وإعدادات الإخراج',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            content: SizedBox(
              width: 450,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Output format tabs
                    SegmentedButton<int>(
                      segments: const [
                        ButtonSegment(value: 0, label: Text('فيديو MP4')),
                        ButtonSegment(value: 1, label: Text('إطارات PNG')),
                        ButtonSegment(value: 2, label: Text('إطار واحد')),
                      ],
                      selected: {mode},
                      onSelectionChanged: (s) =>
                          setDialogState(() => mode = s.first),
                    ),
                    const SizedBox(height: 12),

                    if (mode == 0) ...[
                      if (_studio.isInsideShot) ...[
                        const Text(
                          'نطاق التصدير',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: ParadoxColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 5),
                        SegmentedButton<bool>(
                          segments: [
                            ButtonSegment(
                              value: false,
                              label: Text(
                                'المشروع الكامل (${_studio.project.effectiveDuration.toStringAsFixed(1)}ث)',
                                style: const TextStyle(fontSize: 10.5),
                              ),
                            ),
                            ButtonSegment(
                              value: true,
                              label: Text(
                                'اللقطة فقط (${_studio.activeShot!.duration.toStringAsFixed(1)}ث)',
                                style: const TextStyle(fontSize: 10.5),
                              ),
                            ),
                          ],
                          selected: {exportActiveShotOnly},
                          onSelectionChanged: (s) => setDialogState(() {
                            exportActiveShotOnly = s.first;
                            final newEnd = exportActiveShotOnly &&
                                    _studio.activeShot != null
                                ? _studio.activeShot!.duration
                                : _studio.project.effectiveDuration;
                            endCtrl.text = newEnd.toStringAsFixed(1);
                          }),
                        ),
                        const SizedBox(height: 10),
                      ],
                      // Resolution
                      const Text(
                        'الدقة',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: ParadoxColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final res in VideoResolutionPreset.values)
                            ChoiceChip(
                              label: Text(
                                res.labelAr,
                                style: const TextStyle(fontSize: 11),
                              ),
                              selected: resolution == res,
                              onSelected: (_) =>
                                  setDialogState(() => resolution = res),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),

                      // Frame Rate
                      Row(
                        children: [
                          const Text(
                            'الإطارات/ث:',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: ParadoxColors.textSecondary,
                            ),
                          ),
                          const SizedBox(width: 10),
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
                      const SizedBox(height: 10),

                      // Quality / Bitrate
                      const Text(
                        'الجودة ومعدل البت',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: ParadoxColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final q in VideoQualityPreset.values)
                            ChoiceChip(
                              label: Text(
                                '${q.labelAr} (${q.bitrateBps ~/ 1000000}M)',
                                style: const TextStyle(fontSize: 11),
                              ),
                              selected: quality == q,
                              onSelected: (_) =>
                                  setDialogState(() => quality = q),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),

                      // Parallel multi-frame rendering concurrency
                      const Text(
                        'تعدد معالجة الإطارات في نفس اللحظة',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: ParadoxColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final opt in const [
                            (val: 0, label: 'تلقائي متعدد'),
                            (val: 2, label: '×2'),
                            (val: 4, label: '×4'),
                            (val: 6, label: '×6'),
                          ])
                            ChoiceChip(
                              label: Text(
                                opt.label,
                                style: const TextStyle(fontSize: 11),
                              ),
                              selected: parallelWorkers == opt.val,
                              onSelected: (_) => setDialogState(
                                () => parallelWorkers = opt.val,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),

                      // Auto-end vs Custom range
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              useCustomRange
                                  ? 'نطاق زمني مخصص'
                                  : 'المدة تلقائية حتى آخر لقطة (${autoEnd.toStringAsFixed(1)}ث)',
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: ParadoxColors.textPrimary,
                              ),
                            ),
                          ),
                          Switch(
                            value: useCustomRange,
                            onChanged: (v) =>
                                setDialogState(() => useCustomRange = v),
                          ),
                        ],
                      ),
                      if (useCustomRange)
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: startCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                  decimal: true,
                                ),
                                textDirection: TextDirection.ltr,
                                decoration: const InputDecoration(
                                  labelText: 'من (ثانية)',
                                ),
                                onChanged: (_) => setDialogState(() {}),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: endCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                  decimal: true,
                                ),
                                textDirection: TextDirection.ltr,
                                decoration: const InputDecoration(
                                  labelText: 'إلى (ثانية)',
                                ),
                                onChanged: (_) => setDialogState(() {}),
                              ),
                            ),
                          ],
                        ),

                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'تضمين مسارات الصوت (AAC)',
                              style: TextStyle(fontSize: 11.5),
                            ),
                          ),
                          Switch(
                            value: includeAudio,
                            onChanged: (v) =>
                                setDialogState(() => includeAudio = v),
                          ),
                        ],
                      ),
                      if (includeAudio)
                        Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: ParadoxColors.bgDeep,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: activeClips.isEmpty
                                  ? ParadoxColors.accentAmber.withValues(alpha: 0.5)
                                  : ParadoxColors.accentEmerald
                                      .withValues(alpha: 0.5),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                activeClips.isEmpty
                                    ? Icons.volume_off_outlined
                                    : Icons.graphic_eq_rounded,
                                size: 14,
                                color: activeClips.isEmpty
                                    ? ParadoxColors.accentAmber
                                    : ParadoxColors.accentEmerald,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  activeClips.isEmpty
                                      ? 'لا توجد مقاطع صوتية نشطة في التايم لاين حالياً (تأكد من وجود مقطع وعدم كتم المسار M).'
                                      : 'سيتم دمج ${activeClips.length} مقطع صوتي بنظام AAC ستيريو مع الفيديو.',
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    color: ParadoxColors.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'حفظ تلقائي في المعرض (Movies/Paradox)',
                              style: TextStyle(fontSize: 11.5),
                            ),
                          ),
                          Switch(
                            value: saveToGallery,
                            onChanged: (v) =>
                                setDialogState(() => saveToGallery = v),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'الإطارات المتوقعة: $estFrames إطار • ${effectiveSpan.toStringAsFixed(1)} ثانية',
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: ParadoxColors.textMuted,
                        ),
                      ),
                    ] else if (mode == 1) ...[
                      Text(
                        'تصدير كامل المشهد (${autoEnd.toStringAsFixed(1)}ث) كسلسلة إطارات PNG بالتوازي مع ملفات الصوت وملف .paradox ومخطط FFmpeg.',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: ParadoxColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      SegmentedButton<int>(
                        segments: const [
                          ButtonSegment(value: 24, label: Text('24 fps')),
                          ButtonSegment(value: 30, label: Text('30 fps')),
                          ButtonSegment(value: 60, label: Text('60 fps')),
                        ],
                        selected: {fps},
                        onSelectionChanged: (s) =>
                            setDialogState(() => fps = s.first),
                      ),
                    ] else ...[
                      Text(
                        'حفظ الإطار الحالي عند ${_studio.currentTime.toStringAsFixed(2)}ث كصورة PNG عالية الدقة (${_studio.project.stageWidth}×${_studio.project.stageHeight}).',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: ParadoxColors.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('إلغاء'),
              ),
              FilledButton.icon(
                onPressed: () async {
                  final customStart = useCustomRange
                      ? (double.tryParse(startCtrl.text.trim()) ?? 0.0)
                      : null;
                  final customEnd = useCustomRange
                      ? (double.tryParse(endCtrl.text.trim()) ?? autoEnd)
                      : null;
                  Navigator.of(ctx).pop();
                  if (mode == 0) {
                    await _studio.exportMp4Video(
                      VideoExportSettings(
                        resolution: resolution,
                        fps: fps,
                        quality: quality,
                        includeAudio: includeAudio,
                        saveToGallery: saveToGallery,
                        parallelWorkers: parallelWorkers,
                        startSeconds: customStart,
                        endSeconds: customEnd,
                      ),
                      exportActiveShotOnly: exportActiveShotOnly,
                    );
                  } else if (mode == 1) {
                    await _studio.exportAnimationBundle(
                      fps: fps,
                      resolutionScale: 0.75,
                    );
                  } else {
                    await _studio.exportCurrentFramePng();
                  }
                },
                icon: Icon(
                  mode == 0
                      ? Icons.video_file_outlined
                      : Icons.ios_share_rounded,
                  size: 15,
                ),
                label: Text(
                  mode == 0
                      ? 'بدء تصدير MP4'
                      : (mode == 1 ? 'تصدير حزمة PNG' : 'حفظ الإطار PNG'),
                ),
              ),
            ],
          );
        },
      ),
    );
    startCtrl.dispose();
    endCtrl.dispose();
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
                                        onOpenProperties: () {
                                          if (_sidebarCollapsed) {
                                            setState(
                                              () => _sidebarCollapsed = false,
                                            );
                                          }
                                        },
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

                              if (!_sidebarCollapsed) ...[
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
      height: 44,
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
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 6),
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
            const SizedBox(width: 4),
            Container(width: 1, height: 16, color: ParadoxColors.borderSubtle),
            const SizedBox(width: 6),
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
                    constraints: const BoxConstraints(maxWidth: 165),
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
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _studio.statusBanner!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 10.5,
                  color: ParadoxColors.textSecondary,
                  letterSpacing: 0,
                ),
              ),
            ),
          ] else
            const Spacer(),

          // Layout focus cycle button
          _topIconBtn(
            icon: Icons.view_agenda_outlined,
            tooltip: switch (_layoutPreset) {
              1 => 'النمط: تركيز المستعرض (اضغط للتبديل)',
              2 => 'النمط: تركيز التايم لاين (اضغط للتبديل)',
              _ => 'تبديل تخطيط المستعرض / التايم لاين',
            },
            active: _layoutPreset != 0,
            onTap: _cycleLayoutPreset,
          ),
          const SizedBox(width: 5),

          // Collapse/expand left sidebar (Media & Properties)
          _topIconBtn(
            key: const Key('toggle_sidebar_button'),
            icon: _sidebarCollapsed
                ? Icons.view_sidebar_rounded
                : Icons.view_sidebar_outlined,
            tooltip: _sidebarCollapsed
                ? 'إظهار لوحة الميديا والخصائص'
                : 'إخفاء اللوحة الجانبية لتوسيع العرض',
            active: _sidebarCollapsed,
            onTap: () =>
                setState(() => _sidebarCollapsed = !_sidebarCollapsed),
          ),
          const SizedBox(width: 5),

          // Quick Guide button (`?`)
          _topIconBtn(
            key: const Key('quick_guide_button'),
            icon: Icons.help_outline_rounded,
            tooltip: 'دليل سريع للاستخدام',
            active: false,
            onTap: _showQuickGuideDialog,
          ),
          const SizedBox(width: 6),

          // Explicit Save button («حفظ»)
          InkWell(
            key: const Key('studio_save_button'),
            onTap: saving ? null : () => _studio.saveCurrentProject(),
            borderRadius: BorderRadius.circular(99),
            child: Container(
              height: 30,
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

          // Export button or isolated ValueListenableBuilder progress pill
          if (_studio.isExporting)
            ValueListenableBuilder<ExportProgress>(
              valueListenable: _studio.exportProgressNotifier,
              builder: (_, prog, _) {
                final pct = (prog.fraction * 100).round();
                final fpsTxt = prog.framesPerSecond > 0.1
                    ? ' • ${prog.framesPerSecond.toStringAsFixed(0)} fps'
                    : '';
                return Tooltip(
                  message: prog.phaseAr.isNotEmpty
                      ? '${prog.phaseAr} (اضغط للإلغاء)'
                      : 'جارٍ التصدير...',
                  child: InkWell(
                    onTap: _studio.cancelExport,
                    borderRadius: BorderRadius.circular(99),
                    child: Container(
                      height: 30,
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
                            '$pct% (${prog.doneFrames}/${prog.totalFrames}$fpsTxt)',
                            textDirection: TextDirection.ltr,
                            style: const TextStyle(
                              fontSize: 10.5,
                              color: ParadoxColors.textPrimary,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(
                            Icons.close_rounded,
                            size: 13,
                            color: ParadoxColors.textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            )
          else
            InkWell(
              onTap: _showExportDialog,
              borderRadius: BorderRadius.circular(99),
              child: Container(
                height: 30,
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

          // More options menu (Save As, Rename, Open File, Reset Layout, Quick Guide)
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
                case 'reset_layout':
                  _resetWorkspaceLayout();
                  break;
                case 'guide':
                  await _showQuickGuideDialog();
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
              PopupMenuItem(
                value: 'reset_layout',
                height: 36,
                child: Text('إعادة ضبط مساحة العمل', style: TextStyle(fontSize: 12)),
              ),
              PopupMenuItem(
                value: 'guide',
                height: 36,
                child: Text('دليل الاستخدام السريع', style: TextStyle(fontSize: 12)),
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

  Widget _topIconBtn({
    Key? key,
    required IconData icon,
    required String tooltip,
    required bool active,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: active ? ParadoxColors.bgHover : ParadoxColors.bgElevated,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: active
                  ? ParadoxColors.borderStrong
                  : ParadoxColors.borderSubtle,
            ),
          ),
          child: Icon(
            icon,
            size: 15,
            color: active
                ? ParadoxColors.textPrimary
                : ParadoxColors.textSecondary,
          ),
        ),
      ),
    );
  }
}
