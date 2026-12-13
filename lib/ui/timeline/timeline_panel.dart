import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/theme/paradox_theme.dart';
import '../../core/engine/sample_assets_generator.dart';
import '../../core/models/audio_track.dart';
import '../../core/models/layer_node.dart';
import '../../core/models/media_asset.dart';
import '../../state/studio_controller.dart';
import 'waveform_painter.dart';

/// Region 4 (Bottom-Right under Viewport): Infinite auto-expanding Samsung
/// Studio-style Timeline where video length is determined automatically by the
/// furthest clip/keyframe, with Drag & Drop from Media Browser, clip move &
/// left/right trim handles, layer drag-reordering, and quick layer creation.
class TimelinePanel extends StatefulWidget {
  const TimelinePanel({
    super.key,
    required this.controller,
  });

  final StudioController controller;

  @override
  State<TimelinePanel> createState() => _TimelinePanelState();
}

class _TimelinePanelState extends State<TimelinePanel> {
  static const double _headerWidth = 172.0;
  static const double _rulerHeight = 24.0;
  static const double _rowHeight = 36.0;

  final ScrollController _horizontalScroll = ScrollController();
  final ScrollController _verticalScrollHeaders = ScrollController();
  final ScrollController _verticalScrollTracks = ScrollController();
  final GlobalKey _tracksViewportKey = GlobalKey();
  bool _syncingVertical = false;

  StudioController get _studio => widget.controller;

  @override
  void initState() {
    super.initState();
    _verticalScrollHeaders.addListener(() {
      if (_syncingVertical || !_verticalScrollTracks.hasClients) return;
      _syncingVertical = true;
      _verticalScrollTracks.jumpTo(_verticalScrollHeaders.offset);
      _syncingVertical = false;
    });
    _verticalScrollTracks.addListener(() {
      if (_syncingVertical || !_verticalScrollHeaders.hasClients) return;
      _syncingVertical = true;
      _verticalScrollHeaders.jumpTo(_verticalScrollTracks.offset);
      _syncingVertical = false;
    });
  }

  @override
  void dispose() {
    _horizontalScroll.dispose();
    _verticalScrollHeaders.dispose();
    _verticalScrollTracks.dispose();
    super.dispose();
  }

  void _scrubFromLocalDx(double dx) {
    final time = dx / _studio.timelinePixelsPerSecond;
    _studio.seek(time);
  }

  double _dropGlobalOffsetToSeconds(Offset globalOffset) {
    final box =
        _tracksViewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return _studio.currentTime;
    final local = box.globalToLocal(globalOffset);
    final scrollOffset =
        _horizontalScroll.hasClients ? _horizontalScroll.offset : 0.0;
    final sec = (local.dx + scrollOffset) / _studio.timelinePixelsPerSecond;
    return math.max(0.0, sec);
  }

  Future<void> _showQuickAddLayerSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: ParadoxColors.bgElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: ParadoxColors.borderActive,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'إضافة طبقة أو مسار جديد عند المؤشر',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: ParadoxColors.textPrimary,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _sheetAction(
                    icon: Icons.add_photo_alternate_outlined,
                    label: 'صورة من التابلت',
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _studio.importImageFromDevice();
                    },
                  ),
                  _sheetAction(
                    icon: Icons.account_tree_outlined,
                    label: 'مجموعة أب (Null)',
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _studio.createEmptyGroupLayer();
                    },
                  ),
                  _sheetAction(
                    icon: Icons.graphic_eq_rounded,
                    label: 'مسار صوتي جديد',
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _studio.dispatch('add_audio_track', {
                        'name':
                            'مسار صوتي ${_studio.project.audioTracks.length + 1}',
                      });
                    },
                  ),
                  _sheetAction(
                    icon: Icons.audio_file_outlined,
                    label: 'استيراد ملف صوتي',
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _studio.importAudioFromDevice();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Text(
                'أو اختر عنصر 2.5D جاهز:',
                style: TextStyle(
                  fontSize: 11,
                  color: ParadoxColors.textSecondary,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final entry in SampleAssetsGenerator
                      .proceduralImagePresetsAr.entries)
                    InkWell(
                      onTap: () {
                        Navigator.of(ctx).pop();
                        final res = _studio.dispatch('add_layer', {
                          'name': entry.value,
                          'proceduralPreset': entry.key,
                          'z': 50.0,
                          'width': 260.0,
                          'height': 260.0,
                          'startTime': _studio.currentTime,
                        });
                        final newId = res.data['layerId'] as String?;
                        if (newId != null) _studio.selectLayer(newId);
                      },
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: ParadoxColors.bgDeep,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: ParadoxColors.borderSubtle),
                        ),
                        child: Text(
                          entry.value,
                          style: const TextStyle(
                            fontSize: 11,
                            color: ParadoxColors.textPrimary,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sheetAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: ParadoxColors.bgInteractive,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: ParadoxColors.borderSubtle),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: ParadoxColors.textPrimary),
            const SizedBox(width: 6),
            Text(
              label,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: ParadoxColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatShortTime(double sec) {
    final mins = (sec ~/ 60).toString().padLeft(2, '0');
    final rem = sec % 60;
    final s = rem.floor().toString().padLeft(2, '0');
    final t = ((rem - rem.floor()) * 10).floor();
    return '$mins:$s.$t';
  }

  @override
  Widget build(BuildContext context) {
    final project = _studio.project;
    final pxPerSec = _studio.timelinePixelsPerSecond;
    final contentEnd = project.effectiveDuration;
    // Unbounded auto-growing timeline: always keeps generous workspace past the last clip!
    final visibleSeconds = math.max(
      math.max(contentEnd + 28.0, _studio.currentTime + 20.0),
      40.0,
    );
    final totalTrackWidth = math.max(640.0, visibleSeconds * pxPerSec);
    final reversedLayers = project.layers.reversed.toList();

    return Container(
      color: ParadoxColors.bgDeep,
      child: Column(
        children: [
          // Slim flat monochrome Timeline toolbar
          Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: const BoxDecoration(
              color: ParadoxColors.bgSurface,
              border: Border(
                bottom: BorderSide(color: ParadoxColors.borderSubtle),
              ),
            ),
            child: Row(
              children: [
                const Text(
                  'التايم لاين',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: ParadoxColors.textPrimary,
                    letterSpacing: 0,
                  ),
                ),
                const SizedBox(width: 8),
                _flatPillBtn(
                  key: const Key('timeline_add_layer_button'),
                  icon: Icons.add_rounded,
                  label: 'طبقة جديدة',
                  emphasized: true,
                  onTap: _showQuickAddLayerSheet,
                ),
                const SizedBox(width: 5),
                _flatPillBtn(
                  icon: Icons.diamond_outlined,
                  label: 'مفتاح حركة',
                  onTap: _studio.stampTransformKeyframesAtPlayhead,
                ),
                const SizedBox(width: 5),
                _flatPillBtn(
                  icon: Icons.graphic_eq_rounded,
                  label: '+ صوت',
                  onTap: () => _studio.dispatch('add_audio_track', {
                    'name': 'مسار صوتي ${project.audioTracks.length + 1}',
                  }),
                ),
                const SizedBox(width: 5),
                _flatTogglePill(
                  label: 'تسجيل تلقائي',
                  active: _studio.autoKeyframe,
                  onTap: () => _studio.setAutoKeyframe(!_studio.autoKeyframe),
                ),
                const Spacer(),
                Text(
                  'النهاية ${_formatShortTime(contentEnd)}',
                  style: const TextStyle(
                    fontSize: 10,
                    color: ParadoxColors.textMuted,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 8),
                const Icon(
                  Icons.remove_rounded,
                  size: 13,
                  color: ParadoxColors.textMuted,
                ),
                SizedBox(
                  width: 74,
                  child: Slider(
                    value: pxPerSec,
                    min: 45,
                    max: 240,
                    onChanged: _studio.setTimelineZoom,
                  ),
                ),
                const Icon(
                  Icons.add_rounded,
                  size: 13,
                  color: ParadoxColors.textMuted,
                ),
              ],
            ),
          ),

          // Main split: RTL puts Track Headers on RIGHT and Infinite Tracks on LEFT
          Expanded(
            child: Row(
              children: [
                // RIGHT: Track Headers with Drag-to-Reorder support
                SizedBox(
                  width: _headerWidth,
                  child: Column(
                    children: [
                      Container(
                        height: _rulerHeight,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: const BoxDecoration(
                          color: ParadoxColors.bgBlack,
                          border: Border(
                            bottom: BorderSide(color: ParadoxColors.borderSubtle),
                            left: BorderSide(color: ParadoxColors.borderSubtle),
                          ),
                        ),
                        alignment: Alignment.centerRight,
                        child: Text(
                          '${project.layers.length} طبقات • ${project.audioTracks.length} صوت',
                          style: const TextStyle(
                            fontSize: 10,
                            color: ParadoxColors.textMuted,
                            letterSpacing: 0,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Container(
                          decoration: const BoxDecoration(
                            border: Border(
                              left: BorderSide(color: ParadoxColors.borderSubtle),
                            ),
                          ),
                          child: ListView(
                            controller: _verticalScrollHeaders,
                            children: [
                              _buildCameraHeader(),
                              for (var i = 0; i < reversedLayers.length; i++)
                                _buildReorderableLayerHeader(
                                  reversedLayers[i],
                                  i,
                                  reversedLayers.length,
                                ),
                              for (final track in project.audioTracks)
                                _buildAudioTrackHeader(track),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // LEFT: Scrollable LTR Infinite Timeline + Drop Target + Auto-End Marker + White Playhead
                Expanded(
                  key: _tracksViewportKey,
                  child: DragTarget<MediaAsset>(
                    onWillAcceptWithDetails: (_) => true,
                    onAcceptWithDetails: (details) {
                      final dropTime = _dropGlobalOffsetToSeconds(details.offset);
                      final asset = details.data;
                      if (asset.type == MediaAssetType.image) {
                        _studio.addImageAssetToStage(
                          asset,
                          startTime: dropTime,
                          spanDuration: 5.0,
                        );
                      } else {
                        _studio.addAudioAssetToTimeline(
                          asset,
                          startTime: dropTime,
                        );
                      }
                    },
                    builder: (context, candidateData, _) {
                      final isDragHovering = candidateData.isNotEmpty;
                      return Stack(
                        children: [
                          Directionality(
                            textDirection: TextDirection.ltr,
                            child: Scrollbar(
                              controller: _horizontalScroll,
                              thumbVisibility: true,
                              child: SingleChildScrollView(
                                controller: _horizontalScroll,
                                scrollDirection: Axis.horizontal,
                                child: SizedBox(
                                  width: totalTrackWidth,
                                  child: Stack(
                                    children: [
                                      Column(
                                        children: [
                                          GestureDetector(
                                            behavior: HitTestBehavior.opaque,
                                            onTapDown: (d) =>
                                                _scrubFromLocalDx(d.localPosition.dx),
                                            onHorizontalDragUpdate: (d) =>
                                                _scrubFromLocalDx(d.localPosition.dx),
                                            child: RepaintBoundary(
                                              child: SizedBox(
                                                height: _rulerHeight,
                                                width: totalTrackWidth,
                                                child: CustomPaint(
                                                  painter: _TimeRulerPainter(
                                                    visibleDuration:
                                                        visibleSeconds,
                                                    contentEnd: contentEnd,
                                                    pxPerSec: pxPerSec,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                          Expanded(
                                            child: ListView(
                                              controller: _verticalScrollTracks,
                                              children: [
                                                _buildCameraTrackLane(
                                                  totalTrackWidth,
                                                  pxPerSec,
                                                ),
                                                for (final layer
                                                    in reversedLayers)
                                                  _buildImageLayerLane(
                                                    layer,
                                                    totalTrackWidth,
                                                    pxPerSec,
                                                  ),
                                                for (final track
                                                    in project.audioTracks)
                                                  _buildAudioTrackLane(
                                                    track,
                                                    totalTrackWidth,
                                                    pxPerSec,
                                                  ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),

                                      // Subtle vertical end-of-content marker at last clip's end
                                      Positioned(
                                        left: contentEnd * pxPerSec,
                                        top: _rulerHeight,
                                        bottom: 0,
                                        child: IgnorePointer(
                                          child: Container(
                                            width: 1.2,
                                            color: ParadoxColors.borderStrong,
                                          ),
                                        ),
                                      ),

                                      // Isolated high-FPS pure white Samsung Studio playhead
                                      ValueListenableBuilder<double>(
                                        valueListenable:
                                            _studio.playheadNotifier,
                                        builder: (_, timeSec, _) {
                                          return Positioned(
                                            left: timeSec * pxPerSec - 5,
                                            top: 0,
                                            bottom: 0,
                                            child: IgnorePointer(
                                              child: SizedBox(
                                                width: 10,
                                                child: Column(
                                                  children: [
                                                    Container(
                                                      width: 8,
                                                      height: 10,
                                                      decoration:
                                                          const BoxDecoration(
                                                        color: Colors.white,
                                                        borderRadius:
                                                            BorderRadius
                                                                .vertical(
                                                          bottom:
                                                              Radius.circular(4),
                                                        ),
                                                      ),
                                                    ),
                                                    Expanded(
                                                      child: Container(
                                                        width: 1.5,
                                                        color: Colors.white,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),

                          if (isDragHovering)
                            Positioned.fill(
                              child: IgnorePointer(
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.04),
                                    border: Border.all(
                                      color: ParadoxColors.accentPrimary,
                                      width: 1.2,
                                    ),
                                  ),
                                  alignment: Alignment.center,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: ParadoxColors.bgElevated
                                          .withValues(alpha: 0.94),
                                      borderRadius: BorderRadius.circular(99),
                                      border: Border.all(
                                        color: ParadoxColors.borderStrong,
                                      ),
                                    ),
                                    child: const Text(
                                      'أفلت هنا لإضافة اللقطة في هذا التوقيت',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: ParadoxColors.textPrimary,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCameraHeader() {
    final selected = _studio.cameraSelected;
    return InkWell(
      onTap: _studio.selectCamera,
      child: Container(
        height: _rowHeight,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: selected ? ParadoxColors.bgInteractive : ParadoxColors.bgSurface,
          border: const Border(
            bottom: BorderSide(color: ParadoxColors.borderSubtle),
          ),
        ),
        child: Row(
          children: [
            Icon(
              Icons.videocam_outlined,
              size: 14,
              color: selected
                  ? ParadoxColors.textPrimary
                  : ParadoxColors.textSecondary,
            ),
            const SizedBox(width: 6),
            const Expanded(
              child: Text(
                'الكاميرا 2.5D',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: ParadoxColors.textPrimary,
                  letterSpacing: 0,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReorderableLayerHeader(
    ImageLayer layer,
    int reversedIdx,
    int totalCount,
  ) {
    final selected = _studio.selectedLayerId == layer.id;

    return DragTarget<String>(
      onWillAcceptWithDetails: (d) => d.data != layer.id,
      onAcceptWithDetails: (d) {
        final targetModelIndex = (totalCount - 1) - reversedIdx;
        _studio.reorderImageLayer(d.data, targetModelIndex);
      },
      builder: (context, candidates, _) {
        final highlightDrop = candidates.isNotEmpty;
        final row = InkWell(
          onTap: () => _studio.selectLayer(layer.id),
          child: Container(
            height: _rowHeight,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: highlightDrop
                  ? ParadoxColors.bgHover
                  : (selected
                      ? ParadoxColors.bgInteractive
                      : ParadoxColors.bgDeep),
              border: Border(
                top: highlightDrop
                    ? const BorderSide(
                        color: ParadoxColors.accentPrimary,
                        width: 1.5,
                      )
                    : BorderSide.none,
                bottom: const BorderSide(color: ParadoxColors.borderSubtle),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.drag_indicator_rounded,
                  size: 13,
                  color: ParadoxColors.textMuted,
                ),
                const SizedBox(width: 3),
                if (layer.parentId != null) ...[
                  const Icon(
                    Icons.subdirectory_arrow_left_rounded,
                    size: 12,
                    color: ParadoxColors.textMuted,
                  ),
                  const SizedBox(width: 2),
                ],
                Expanded(
                  child: Text(
                    layer.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                      color: layer.visible
                          ? ParadoxColors.textPrimary
                          : ParadoxColors.textMuted,
                      letterSpacing: 0,
                    ),
                  ),
                ),
                InkWell(
                  onTap: () => _studio.dispatch('update_layer', {
                    'layerId': layer.id,
                    'visible': !layer.visible,
                  }),
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: Icon(
                      layer.visible
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 13,
                      color: layer.visible
                          ? ParadoxColors.textSecondary
                          : ParadoxColors.textMuted,
                    ),
                  ),
                ),
                InkWell(
                  onTap: () => _studio.dispatch('update_layer', {
                    'layerId': layer.id,
                    'locked': !layer.locked,
                  }),
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: Icon(
                      layer.locked
                          ? Icons.lock_outline_rounded
                          : Icons.lock_open_rounded,
                      size: 13,
                      color: layer.locked
                          ? ParadoxColors.textPrimary
                          : ParadoxColors.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );

        return LongPressDraggable<String>(
          data: layer.id,
          delay: const Duration(milliseconds: 160),
          axis: Axis.vertical,
          feedback: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: _headerWidth,
              height: _rowHeight,
              child: Opacity(opacity: 0.9, child: row),
            ),
          ),
          childWhenDragging: Opacity(opacity: 0.35, child: row),
          child: row,
        );
      },
    );
  }

  Widget _buildAudioTrackHeader(AudioTrack track) {
    final selected = _studio.selectedAudioTrackId == track.id;
    return InkWell(
      onTap: () => _studio.selectAudioTrack(track.id),
      child: Container(
        height: _rowHeight,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: selected ? ParadoxColors.bgInteractive : ParadoxColors.bgBlack,
          border: const Border(
            bottom: BorderSide(color: ParadoxColors.borderSubtle),
          ),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.graphic_eq_rounded,
              size: 13,
              color: ParadoxColors.accentCyan,
            ),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                track.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: track.muted
                      ? ParadoxColors.textMuted
                      : ParadoxColors.textPrimary,
                  letterSpacing: 0,
                ),
              ),
            ),
            _trackBadgeToggle(
              label: 'M',
              active: track.muted,
              onTap: () => _studio.dispatch('update_audio_track', {
                'trackId': track.id,
                'muted': !track.muted,
              }),
            ),
            const SizedBox(width: 3),
            _trackBadgeToggle(
              label: 'S',
              active: track.solo,
              onTap: () => _studio.dispatch('update_audio_track', {
                'trackId': track.id,
                'solo': !track.solo,
              }),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCameraTrackLane(double totalWidth, double pxPerSec) {
    final kfTimes = _studio.project.camera.allKeyframeTimes;
    return GestureDetector(
      onTapDown: (d) {
        _studio.selectCamera();
        _scrubFromLocalDx(d.localPosition.dx);
      },
      child: Container(
        height: _rowHeight,
        width: totalWidth,
        decoration: BoxDecoration(
          color: _studio.cameraSelected
              ? ParadoxColors.bgElevated
              : ParadoxColors.bgSurface,
          border: const Border(
            bottom: BorderSide(color: ParadoxColors.borderSubtle),
          ),
        ),
        child: Stack(
          children: [
            for (final t in kfTimes)
              Positioned(
                left: t * pxPerSec - 5,
                top: (_rowHeight - 10) * 0.5,
                child: GestureDetector(
                  onTap: () {
                    _studio.selectCamera();
                    _studio.seek(t);
                  },
                  child: const Icon(
                    Icons.diamond_rounded,
                    size: 10,
                    color: ParadoxColors.accentAmber,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildImageLayerLane(
    ImageLayer layer,
    double totalWidth,
    double pxPerSec,
  ) {
    final selected = _studio.selectedLayerId == layer.id;
    final barLeft = layer.startTime * pxPerSec;
    final barWidth =
        math.max(26.0, (layer.endTime - layer.startTime) * pxPerSec);
    final kfTimes = layer.allKeyframeTimes;

    return GestureDetector(
      onTapDown: (d) {
        _studio.selectLayer(layer.id);
        _scrubFromLocalDx(d.localPosition.dx);
      },
      child: Container(
        height: _rowHeight,
        width: totalWidth,
        decoration: BoxDecoration(
          color: selected ? ParadoxColors.bgSurface : ParadoxColors.bgDeep,
          border: const Border(
            bottom: BorderSide(color: ParadoxColors.borderSubtle),
          ),
        ),
        child: Stack(
          children: [
            // Draggable & Trimmable Image Layer Clip Bar!
            Positioned(
              left: barLeft,
              top: 5,
              width: barWidth,
              height: _rowHeight - 10,
              child: Container(
                decoration: BoxDecoration(
                  color: selected
                      ? ParadoxColors.bgHover
                      : ParadoxColors.bgElevated,
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(
                    color: selected
                        ? ParadoxColors.borderStrong
                        : ParadoxColors.borderSubtle,
                  ),
                ),
                child: Row(
                  children: [
                    // Left edge trim handle (adjust startTime)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onHorizontalDragUpdate: (d) {
                        if (layer.locked) return;
                        final nextStart =
                            (layer.startTime + d.delta.dx / pxPerSec)
                                .clamp(0.0, layer.endTime - 0.3);
                        _studio.dispatch(
                          'update_layer',
                          {'layerId': layer.id, 'startTime': nextStart},
                          source: 'stylus',
                          recordUndo: false,
                        );
                      },
                      child: SizedBox(
                        width: 10,
                        height: double.infinity,
                        child: Center(
                          child: Container(
                            width: 2,
                            height: 12,
                            decoration: BoxDecoration(
                              color: selected
                                  ? ParadoxColors.textPrimary
                                  : ParadoxColors.textMuted,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      ),
                    ),

                    // Center body drag (moves entire clip + shifts keyframes)
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _studio.selectLayer(layer.id),
                        onHorizontalDragUpdate: (d) {
                          if (layer.locked) return;
                          final nextStart = math.max(
                            0.0,
                            layer.startTime + d.delta.dx / pxPerSec,
                          );
                          _studio.dispatch(
                            'move_layer_span',
                            {
                              'layerId': layer.id,
                              'startTime': nextStart,
                              'shiftKeyframes': true,
                            },
                            source: 'stylus',
                            recordUndo: false,
                          );
                        },
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Text(
                              layer.motionPath.length >= 2
                                  ? '${layer.name} • منحنى (${layer.motionPath.length})'
                                  : layer.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 9.5,
                                color: ParadoxColors.textSecondary,
                                letterSpacing: 0,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),

                    // Right edge trim/extend handle (unbounded! extends video length automatically)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onHorizontalDragUpdate: (d) {
                        if (layer.locked) return;
                        final nextEnd = math.max(
                          layer.startTime + 0.3,
                          layer.endTime + d.delta.dx / pxPerSec,
                        );
                        _studio.dispatch(
                          'update_layer',
                          {'layerId': layer.id, 'endTime': nextEnd},
                          source: 'stylus',
                          recordUndo: false,
                        );
                      },
                      child: SizedBox(
                        width: 10,
                        height: double.infinity,
                        child: Center(
                          child: Container(
                            width: 2,
                            height: 12,
                            decoration: BoxDecoration(
                              color: selected
                                  ? ParadoxColors.textPrimary
                                  : ParadoxColors.textMuted,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Keyframe diamonds
            for (final t in kfTimes)
              Positioned(
                left: t * pxPerSec - 5,
                top: (_rowHeight - 10) * 0.5,
                child: GestureDetector(
                  onTap: () {
                    _studio.selectLayer(layer.id);
                    _studio.seek(t);
                  },
                  child: const Icon(
                    Icons.diamond_rounded,
                    size: 10,
                    color: ParadoxColors.accentAmber,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildAudioTrackLane(
    AudioTrack track,
    double totalWidth,
    double pxPerSec,
  ) {
    return DragTarget<MediaAsset>(
      onWillAcceptWithDetails: (d) => d.data.type == MediaAssetType.audio,
      onAcceptWithDetails: (d) {
        final dropTime = _dropGlobalOffsetToSeconds(d.offset);
        _studio.addAudioAssetToTimeline(
          d.data,
          targetTrackId: track.id,
          startTime: dropTime,
        );
      },
      builder: (context, candidates, _) {
        final audioHover = candidates.isNotEmpty;
        return Container(
          height: _rowHeight,
          width: totalWidth,
          decoration: BoxDecoration(
            color: audioHover ? ParadoxColors.bgElevated : ParadoxColors.bgBlack,
            border: const Border(
              bottom: BorderSide(color: ParadoxColors.borderSubtle),
            ),
          ),
          child: Stack(
            children: [
              for (final clip in track.clips)
                Positioned(
                  left: clip.startTime * pxPerSec,
                  top: 4,
                  width: math.max(30.0, clip.duration * pxPerSec),
                  height: _rowHeight - 8,
                  child: RepaintBoundary(
                    child: Container(
                      decoration: BoxDecoration(
                        color: _studio.selectedAudioClipId == clip.id
                            ? ParadoxColors.bgHover
                            : ParadoxColors.bgElevated,
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(
                          color: _studio.selectedAudioClipId == clip.id
                              ? ParadoxColors.borderStrong
                              : ParadoxColors.borderSubtle,
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            CustomPaint(
                              painter: WaveformPainter(
                                peaks: _studio.project
                                        .findAsset(clip.assetId)
                                        ?.waveformPeaks ??
                                    const [],
                                color: track.muted
                                    ? ParadoxColors.textMuted
                                    : ParadoxColors.accentCyan,
                                fadeInFraction: clip.duration > 0
                                    ? (clip.fadeIn / clip.duration)
                                        .clamp(0.0, 0.5)
                                    : 0.0,
                                fadeOutFraction: clip.duration > 0
                                    ? (clip.fadeOut / clip.duration)
                                        .clamp(0.0, 0.5)
                                    : 0.0,
                              ),
                            ),
                            Row(
                              children: [
                                // Center move drag
                                Expanded(
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () =>
                                        _studio.selectAudioClip(track.id, clip.id),
                                    onHorizontalDragUpdate: (details) {
                                      if (track.locked) return;
                                      final nextStart = math.max(
                                        0.0,
                                        clip.startTime +
                                            details.delta.dx / pxPerSec,
                                      );
                                      _studio.dispatch(
                                        'update_audio_clip',
                                        {
                                          'trackId': track.id,
                                          'clipId': clip.id,
                                          'startTime': nextStart,
                                        },
                                        source: 'stylus',
                                        recordUndo: false,
                                      );
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        5,
                                        2,
                                        4,
                                        0,
                                      ),
                                      child: Text(
                                        clip.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w500,
                                          color: ParadoxColors.textPrimary,
                                          letterSpacing: 0,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                // Right trim/extend handle
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onHorizontalDragUpdate: (d) {
                                    if (track.locked) return;
                                    final nextDur = math.max(
                                      0.25,
                                      clip.duration + d.delta.dx / pxPerSec,
                                    );
                                    _studio.dispatch(
                                      'update_audio_clip',
                                      {
                                        'trackId': track.id,
                                        'clipId': clip.id,
                                        'duration': nextDur,
                                      },
                                      source: 'stylus',
                                      recordUndo: false,
                                    );
                                  },
                                  child: SizedBox(
                                    width: 10,
                                    height: double.infinity,
                                    child: Center(
                                      child: Container(
                                        width: 2,
                                        height: 12,
                                        decoration: BoxDecoration(
                                          color: ParadoxColors.textSecondary,
                                          borderRadius:
                                              BorderRadius.circular(2),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _trackBadgeToggle({
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Container(
        width: 20,
        height: 20,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active
              ? ParadoxColors.accentPrimary
              : ParadoxColors.bgInteractive,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
            color: active ? ParadoxColors.bgBlack : ParadoxColors.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _flatPillBtn({
    Key? key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool emphasized = false,
  }) {
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(7),
      child: Container(
        height: 23,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: emphasized
              ? ParadoxColors.accentPrimary
              : ParadoxColors.bgInteractive,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 12,
              color: emphasized
                  ? ParadoxColors.bgBlack
                  : ParadoxColors.textPrimary,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: emphasized ? FontWeight.w600 : FontWeight.w400,
                color: emphasized
                    ? ParadoxColors.bgBlack
                    : ParadoxColors.textPrimary,
                letterSpacing: 0,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _flatTogglePill({
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(7),
      child: Container(
        height: 23,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: active ? ParadoxColors.bgHover : ParadoxColors.bgDeep,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(
            color: active
                ? ParadoxColors.borderStrong
                : ParadoxColors.borderSubtle,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 5.5,
              height: 5.5,
              decoration: BoxDecoration(
                color: active
                    ? ParadoxColors.accentRose
                    : ParadoxColors.textMuted,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                color: active
                    ? ParadoxColors.textPrimary
                    : ParadoxColors.textSecondary,
                letterSpacing: 0,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TimeRulerPainter extends CustomPainter {
  const _TimeRulerPainter({
    required this.visibleDuration,
    required this.contentEnd,
    required this.pxPerSec,
  });

  final double visibleDuration;
  final double contentEnd;
  final double pxPerSec;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = ParadoxColors.bgBlack,
    );

    // Subtle shaded active content span up to last clip's end
    canvas.drawRect(
      Rect.fromLTWH(0, 0, contentEnd * pxPerSec, size.height),
      Paint()..color = const Color(0xFF101010),
    );

    canvas.drawLine(
      Offset(0, size.height - 0.5),
      Offset(size.width, size.height - 0.5),
      Paint()..color = ParadoxColors.borderSubtle,
    );

    final majorPaint = Paint()
      ..color = ParadoxColors.textMuted
      ..strokeWidth = 1.0;
    final minorPaint = Paint()
      ..color = ParadoxColors.borderSubtle
      ..strokeWidth = 1.0;

    final maxSec = visibleDuration.ceil();
    final stepSec = pxPerSec < 60 ? 2 : 1;
    for (var s = 0; s <= maxSec; s += stepSec) {
      final x = s * pxPerSec;
      canvas.drawLine(
        Offset(x, size.height - 9),
        Offset(x, size.height),
        majorPaint,
      );

      final label = s >= 60
          ? '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}'
          : '${s}s';
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: const TextStyle(
            fontSize: 9.5,
            color: ParadoxColors.textMuted,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(x + 3, 2));

      if (stepSec == 1) {
        final subDivs = pxPerSec > 130 ? 4 : 2;
        for (var sub = 1; sub < subDivs; sub++) {
          final sx = x + (sub / subDivs) * pxPerSec;
          canvas.drawLine(
            Offset(sx, size.height - 4),
            Offset(sx, size.height),
            minorPaint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TimeRulerPainter oldDelegate) =>
      oldDelegate.visibleDuration != visibleDuration ||
      oldDelegate.contentEnd != contentEnd ||
      oldDelegate.pxPerSec != pxPerSec;
}
