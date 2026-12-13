import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/theme/paradox_theme.dart';
import '../../core/models/audio_track.dart';
import '../../core/models/layer_node.dart';
import '../../state/studio_controller.dart';
import 'waveform_painter.dart';

/// Region 4 (Bottom-Right under Viewport): Multi-track Timeline supporting
/// 2.5D Camera track, Image Layer tracks with smooth keyframes/motion paths,
/// and independent Audio Layer tracks with live waveforms & clip dragging.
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
  static const double _headerWidth = 176.0;
  static const double _rulerHeight = 26.0;
  static const double _rowHeight = 36.0;

  final ScrollController _horizontalScroll = ScrollController();
  final ScrollController _verticalScrollHeaders = ScrollController();
  final ScrollController _verticalScrollTracks = ScrollController();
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

  @override
  Widget build(BuildContext context) {
    final project = _studio.project;
    final pxPerSec = _studio.timelinePixelsPerSecond;
    final totalTrackWidth = math.max(540.0, project.duration * pxPerSec + 80.0);

    return Container(
      color: ParadoxColors.bgSurface,
      child: Column(
        children: [
          // Timeline mini toolbar
          Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: const BoxDecoration(
              color: ParadoxColors.bgElevated,
              border: Border(
                bottom: BorderSide(color: ParadoxColors.borderSubtle),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.view_timeline_rounded,
                  size: 15,
                  color: ParadoxColors.accentBlue,
                ),
                const SizedBox(width: 6),
                const Text(
                  'التايم لاين',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: ParadoxColors.textPrimary,
                    letterSpacing: 0,
                  ),
                ),
                const SizedBox(width: 10),
                _miniPillButton(
                  icon: Icons.diamond_rounded,
                  label: 'مفتاح حركة',
                  color: ParadoxColors.accentAmber,
                  onTap: _studio.stampTransformKeyframesAtPlayhead,
                ),
                const SizedBox(width: 6),
                _miniPillButton(
                  icon: Icons.audiotrack_rounded,
                  label: '+ مسار صوتي',
                  color: ParadoxColors.accentCyan,
                  onTap: () => _studio.dispatch('add_audio_track', {
                    'name': 'مسار صوتي ${project.audioTracks.length + 1}',
                  }),
                ),
                const SizedBox(width: 8),
                _miniToggle(
                  label: 'تسجيل تلقائي',
                  active: _studio.autoKeyframe,
                  activeColor: ParadoxColors.accentRose,
                  onTap: () => _studio.setAutoKeyframe(!_studio.autoKeyframe),
                ),
                const Spacer(),
                const Icon(
                  Icons.zoom_out_rounded,
                  size: 14,
                  color: ParadoxColors.textMuted,
                ),
                SizedBox(
                  width: 90,
                  child: Slider(
                    value: pxPerSec,
                    min: 45,
                    max: 240,
                    onChanged: _studio.setTimelineZoom,
                  ),
                ),
                const Icon(
                  Icons.zoom_in_rounded,
                  size: 14,
                  color: ParadoxColors.textMuted,
                ),
              ],
            ),
          ),

          // Main split: RTL puts track headers on the RIGHT and tracks on the LEFT
          Expanded(
            child: Row(
              children: [
                // RIGHT column: Track headers
                SizedBox(
                  width: _headerWidth,
                  child: Column(
                    children: [
                      // Corner above headers matching ruler height
                      Container(
                        height: _rulerHeight,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: const BoxDecoration(
                          color: ParadoxColors.bgDeep,
                          border: Border(
                            bottom: BorderSide(color: ParadoxColors.borderSubtle),
                            left: BorderSide(color: ParadoxColors.borderSubtle),
                          ),
                        ),
                        alignment: Alignment.centerRight,
                        child: Text(
                          '${project.layers.length} صور • ${project.audioTracks.length} صوت',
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
                              for (final layer in project.layers.reversed)
                                _buildImageLayerHeader(layer),
                              for (final track in project.audioTracks)
                                _buildAudioTrackHeader(track),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // LEFT column: Scrollable LTR timeline ruler + horizontal tracks + playhead
                Expanded(
                  child: Directionality(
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
                                  // Interactive Time Ruler
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTapDown: (d) =>
                                        _scrubFromLocalDx(d.localPosition.dx),
                                    onHorizontalDragUpdate: (d) =>
                                        _scrubFromLocalDx(d.localPosition.dx),
                                    child: SizedBox(
                                      height: _rulerHeight,
                                      width: totalTrackWidth,
                                      child: CustomPaint(
                                        painter: _TimeRulerPainter(
                                          duration: project.duration,
                                          pxPerSec: pxPerSec,
                                          fps: project.fps,
                                        ),
                                      ),
                                    ),
                                  ),

                                  // Track Lanes
                                  Expanded(
                                    child: ListView(
                                      controller: _verticalScrollTracks,
                                      children: [
                                        _buildCameraTrackLane(
                                          totalTrackWidth,
                                          pxPerSec,
                                        ),
                                        for (final layer
                                            in project.layers.reversed)
                                          _buildImageLayerLane(
                                            layer,
                                            totalTrackWidth,
                                            pxPerSec,
                                          ),
                                        for (final track in project.audioTracks)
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

                              // Playhead vertical line + handle
                              Positioned(
                                left: _studio.currentTime * pxPerSec - 6,
                                top: 0,
                                bottom: 0,
                                child: IgnorePointer(
                                  child: SizedBox(
                                    width: 12,
                                    child: Column(
                                      children: [
                                        Container(
                                          width: 12,
                                          height: 12,
                                          decoration: const BoxDecoration(
                                            color: ParadoxColors.accentRose,
                                            borderRadius: BorderRadius.vertical(
                                              bottom: Radius.circular(6),
                                            ),
                                          ),
                                        ),
                                        Expanded(
                                          child: Container(
                                            width: 1.8,
                                            color: ParadoxColors.accentRose,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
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
          color: selected
              ? ParadoxColors.accentAmber.withValues(alpha: 0.16)
              : ParadoxColors.bgElevated.withValues(alpha: 0.65),
          border: const Border(
            bottom: BorderSide(color: ParadoxColors.borderSubtle),
          ),
        ),
        child: const Row(
          children: [
            Icon(
              Icons.videocam_rounded,
              size: 15,
              color: ParadoxColors.accentAmber,
            ),
            SizedBox(width: 6),
            Expanded(
              child: Text(
                'الكاميرا 2.5D',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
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

  Widget _buildImageLayerHeader(ImageLayer layer) {
    final selected = _studio.selectedLayerId == layer.id;
    return InkWell(
      onTap: () => _studio.selectLayer(layer.id),
      child: Container(
        height: _rowHeight,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: selected
              ? ParadoxColors.accentBlue.withValues(alpha: 0.16)
              : ParadoxColors.bgSurface,
          border: const Border(
            bottom: BorderSide(color: ParadoxColors.borderSubtle),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 3,
              height: 20,
              decoration: BoxDecoration(
                color: Color(layer.accentColorValue),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(width: 5),
            if (layer.parentId != null) ...[
              const Icon(
                Icons.subdirectory_arrow_left_rounded,
                size: 12,
                color: ParadoxColors.accentAmber,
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
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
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
                      ? Icons.visibility_rounded
                      : Icons.visibility_off_rounded,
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
                  layer.locked ? Icons.lock_rounded : Icons.lock_open_rounded,
                  size: 13,
                  color: layer.locked
                      ? ParadoxColors.accentAmber
                      : ParadoxColors.textMuted,
                ),
              ),
            ),
          ],
        ),
      ),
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
          color: selected
              ? ParadoxColors.accentCyan.withValues(alpha: 0.14)
              : const Color(0xFF0E1520),
          border: const Border(
            bottom: BorderSide(color: ParadoxColors.borderSubtle),
          ),
        ),
        child: Row(
          children: [
            Icon(
              Icons.graphic_eq_rounded,
              size: 14,
              color: Color(track.colorValue),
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
              activeColor: ParadoxColors.accentRose,
              onTap: () => _studio.dispatch('update_audio_track', {
                'trackId': track.id,
                'muted': !track.muted,
              }),
            ),
            const SizedBox(width: 3),
            _trackBadgeToggle(
              label: 'S',
              active: track.solo,
              activeColor: ParadoxColors.accentAmber,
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
              ? ParadoxColors.accentAmber.withValues(alpha: 0.08)
              : ParadoxColors.bgDeep.withValues(alpha: 0.75),
          border: const Border(
            bottom: BorderSide(color: ParadoxColors.borderSubtle),
          ),
        ),
        child: Stack(
          children: [
            for (final t in kfTimes)
              Positioned(
                left: t * pxPerSec - 6,
                top: (_rowHeight - 12) * 0.5,
                child: GestureDetector(
                  onTap: () {
                    _studio.selectCamera();
                    _studio.seek(t);
                  },
                  child: const Icon(
                    Icons.diamond_rounded,
                    size: 12,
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
    final barWidth = math.max(18.0, (layer.endTime - layer.startTime) * pxPerSec);
    final accent = Color(layer.accentColorValue);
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
          color: selected
              ? ParadoxColors.accentBlue.withValues(alpha: 0.07)
              : ParadoxColors.bgSurface,
          border: const Border(
            bottom: BorderSide(color: ParadoxColors.borderSubtle),
          ),
        ),
        child: Stack(
          children: [
            Positioned(
              left: barLeft,
              top: 5,
              width: barWidth,
              height: _rowHeight - 10,
              child: Container(
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: selected ? 0.30 : 0.18),
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(
                    color: accent.withValues(alpha: selected ? 0.9 : 0.45),
                  ),
                ),
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: layer.motionPath.length >= 2
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.gesture_rounded,
                            size: 12,
                            color: accent,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'منحنى (${layer.motionPath.length})',
                            style: const TextStyle(
                              fontSize: 9.5,
                              color: ParadoxColors.textPrimary,
                              letterSpacing: 0,
                            ),
                          ),
                        ],
                      )
                    : null,
              ),
            ),
            for (final t in kfTimes)
              Positioned(
                left: t * pxPerSec - 6,
                top: (_rowHeight - 12) * 0.5,
                child: GestureDetector(
                  onTap: () {
                    _studio.selectLayer(layer.id);
                    _studio.seek(t);
                  },
                  child: const Icon(
                    Icons.diamond_rounded,
                    size: 12,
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
    final trackColor = Color(track.colorValue);
    return Container(
      height: _rowHeight,
      width: totalWidth,
      decoration: const BoxDecoration(
        color: Color(0xFF0C121D),
        border: Border(
          bottom: BorderSide(color: ParadoxColors.borderSubtle),
        ),
      ),
      child: Stack(
        children: [
          for (final clip in track.clips)
            Positioned(
              left: clip.startTime * pxPerSec,
              top: 4,
              width: math.max(24.0, clip.duration * pxPerSec),
              height: _rowHeight - 8,
              child: GestureDetector(
                onTap: () => _studio.selectAudioClip(track.id, clip.id),
                onHorizontalDragUpdate: (details) {
                  if (track.locked) return;
                  final nextStart = (clip.startTime + details.delta.dx / pxPerSec)
                      .clamp(0.0, _studio.project.duration - 0.1);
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
                child: Container(
                  decoration: BoxDecoration(
                    color: trackColor.withValues(
                      alpha: _studio.selectedAudioClipId == clip.id ? 0.28 : 0.16,
                    ),
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(
                      color: _studio.selectedAudioClipId == clip.id
                          ? trackColor
                          : trackColor.withValues(alpha: 0.55),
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
                                : trackColor,
                            fadeInFraction: clip.duration > 0
                                ? (clip.fadeIn / clip.duration).clamp(0.0, 0.5)
                                : 0.0,
                            fadeOutFraction: clip.duration > 0
                                ? (clip.fadeOut / clip.duration).clamp(0.0, 0.5)
                                : 0.0,
                          ),
                        ),
                        Positioned(
                          top: 2,
                          left: 5,
                          right: 5,
                          child: Text(
                            clip.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w600,
                              color: ParadoxColors.textPrimary,
                              letterSpacing: 0,
                            ),
                          ),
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
  }

  Widget _trackBadgeToggle({
    required String label,
    required bool active,
    required Color activeColor,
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
              ? activeColor.withValues(alpha: 0.24)
              : ParadoxColors.bgInteractive,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: active ? activeColor : ParadoxColors.borderSubtle,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: active ? activeColor : ParadoxColors.textMuted,
          ),
        ),
      ),
    );
  }

  Widget _miniPillButton({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: color.withValues(alpha: 0.45)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: color,
                letterSpacing: 0,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _miniToggle({
    required String label,
    required bool active,
    required Color activeColor,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: active
              ? activeColor.withValues(alpha: 0.18)
              : ParadoxColors.bgDeep,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: active ? activeColor : ParadoxColors.borderSubtle,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: active ? activeColor : ParadoxColors.textMuted,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                color: active ? activeColor : ParadoxColors.textSecondary,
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
    required this.duration,
    required this.pxPerSec,
    required this.fps,
  });

  final double duration;
  final double pxPerSec;
  final int fps;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = ParadoxColors.bgDeep,
    );
    canvas.drawLine(
      Offset(0, size.height - 0.5),
      Offset(size.width, size.height - 0.5),
      Paint()..color = ParadoxColors.borderSubtle,
    );

    final majorPaint = Paint()
      ..color = ParadoxColors.textSecondary.withValues(alpha: 0.7)
      ..strokeWidth = 1.0;
    final minorPaint = Paint()
      ..color = ParadoxColors.borderActive
      ..strokeWidth = 1.0;

    final maxSec = duration.ceil();
    for (var s = 0; s <= maxSec; s++) {
      final x = s * pxPerSec;
      canvas.drawLine(
        Offset(x, size.height - 11),
        Offset(x, size.height),
        majorPaint,
      );

      final tp = TextPainter(
        text: TextSpan(
          text: '${s}s',
          style: const TextStyle(
            fontSize: 9.5,
            color: ParadoxColors.textSecondary,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(x + 3, 2));

      // Sub-second ticks
      final subDivs = pxPerSec > 130 ? 4 : 2;
      for (var sub = 1; sub < subDivs; sub++) {
        final sx = x + (sub / subDivs) * pxPerSec;
        if (sx > duration * pxPerSec) break;
        canvas.drawLine(
          Offset(sx, size.height - 5),
          Offset(sx, size.height),
          minorPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TimeRulerPainter oldDelegate) =>
      oldDelegate.duration != duration ||
      oldDelegate.pxPerSec != pxPerSec ||
      oldDelegate.fps != fps;
}
