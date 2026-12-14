import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../app/theme/paradox_theme.dart';
import '../../core/engine/sample_assets_generator.dart';
import '../../core/models/media_asset.dart';
import '../../state/studio_controller.dart';
import '../timeline/waveform_painter.dart';

enum _BrowserTab { images, audio, files }

/// Region 2 (Top-Left): Flat monochrome Media, Image, Audio, and Layer/File
/// Browser supporting tactile Drag & Drop onto both the 2.5D Viewport and the
/// Timeline tracks, plus quick layer creation and layer drag-reordering.
class MediaBrowserPanel extends StatefulWidget {
  const MediaBrowserPanel({
    super.key,
    required this.controller,
  });

  final StudioController controller;

  @override
  State<MediaBrowserPanel> createState() => _MediaBrowserPanelState();
}

class _MediaBrowserPanelState extends State<MediaBrowserPanel> {
  _BrowserTab _tab = _BrowserTab.images;

  StudioController get _studio => widget.controller;

  Future<void> _showAddLayerSheet() async {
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
                'إضافة طبقة جديدة',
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
                  _quickCreateTile(
                    icon: Icons.add_photo_alternate_outlined,
                    title: 'استيراد صورة',
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _studio.importImageFromDevice();
                    },
                  ),
                  _quickCreateTile(
                    icon: Icons.audio_file_outlined,
                    title: 'استيراد صوت',
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _studio.importAudioFromDevice();
                    },
                  ),
                  _quickCreateTile(
                    icon: Icons.account_tree_outlined,
                    title: 'مجموعة أب (Null)',
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _studio.createEmptyGroupLayer();
                    },
                  ),
                  _quickCreateTile(
                    icon: Icons.graphic_eq_rounded,
                    title: 'مسار صوتي جديد',
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _studio.dispatch('add_audio_track', {
                        'name':
                            'مسار صوتي ${_studio.activeAudioTracks.length + 1}',
                      });
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Text(
                'عناصر 2.5D جاهزة',
                style: TextStyle(
                  fontSize: 11.5,
                  color: ParadoxColors.textSecondary,
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 82,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final entry in SampleAssetsGenerator
                        .proceduralImagePresetsAr.entries)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: InkWell(
                          onTap: () {
                            Navigator.of(ctx).pop();
                            final res = _studio.dispatch('add_layer', {
                              'name': entry.value,
                              'proceduralPreset': entry.key,
                              'z': 60.0,
                              'width': 260.0,
                              'height': 260.0,
                              'startTime': _studio.currentTime,
                            });
                            final newId = res.data['layerId'] as String?;
                            if (newId != null) _studio.selectLayer(newId);
                          },
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            width: 96,
                            decoration: BoxDecoration(
                              color: ParadoxColors.bgDeep,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: ParadoxColors.borderSubtle,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: const BorderRadius.vertical(
                                      top: Radius.circular(9),
                                    ),
                                    child: CustomPaint(
                                      painter: _ProceduralThumbPainter(
                                        preset: entry.key,
                                      ),
                                    ),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 3,
                                  ),
                                  child: Text(
                                    entry.value,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      fontSize: 10,
                                      color: ParadoxColors.textPrimary,
                                    ),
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
            ],
          ),
        ),
      ),
    );
  }

  Widget _quickCreateTile({
    required IconData icon,
    required String title,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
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
              title,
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

  @override
  Widget build(BuildContext context) {
    return Container(
      color: ParadoxColors.bgSurface,
      child: Column(
        children: [
          Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: const BoxDecoration(
              color: ParadoxColors.bgElevated,
              border: Border(
                bottom: BorderSide(color: ParadoxColors.borderSubtle),
              ),
            ),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'الميديا والملفات',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: ParadoxColors.textPrimary,
                      letterSpacing: 0,
                    ),
                  ),
                ),
                _iconAction(
                  icon: Icons.add_photo_alternate_outlined,
                  tooltip: 'استيراد صورة',
                  onTap: _studio.importImageFromDevice,
                ),
                const SizedBox(width: 4),
                _iconAction(
                  icon: Icons.audio_file_outlined,
                  tooltip: 'استيراد صوت',
                  onTap: _studio.importAudioFromDevice,
                ),
                const SizedBox(width: 4),
                _iconAction(
                  icon: Icons.add_rounded,
                  tooltip: 'إضافة طبقة جديدة',
                  onTap: _showAddLayerSheet,
                ),
              ],
            ),
          ),

          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
            child: Container(
              height: 29,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: ParadoxColors.bgDeep,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: ParadoxColors.borderSubtle),
              ),
              child: Row(
                children: [
                  _segTab(_BrowserTab.images, 'الصور'),
                  _segTab(_BrowserTab.audio, 'الصوتيات'),
                  _segTab(_BrowserTab.files, 'الطبقات'),
                ],
              ),
            ),
          ),

          Expanded(
            child: switch (_tab) {
              _BrowserTab.images => _buildImagesGrid(),
              _BrowserTab.audio => _buildAudioList(),
              _BrowserTab.files => _buildLayersAndFiles(),
            },
          ),
        ],
      ),
    );
  }

  Widget _segTab(_BrowserTab tab, String label) {
    final active = _tab == tab;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _tab = tab),
        child: Container(
          decoration: BoxDecoration(
            color: active ? ParadoxColors.bgHover : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              color: active
                  ? ParadoxColors.textPrimary
                  : ParadoxColors.textSecondary,
              letterSpacing: 0,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildImagesGrid() {
    final images = _studio.project.assets
        .where((a) => a.type == MediaAssetType.image)
        .toList();

    if (images.isEmpty) {
      return Center(
        child: TextButton.icon(
          onPressed: _studio.importImageFromDevice,
          icon: const Icon(Icons.add_photo_alternate_outlined),
          label: const Text('استيراد صورة جديدة'),
        ),
      );
    }

    return Column(
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(10, 0, 10, 4),
          child: Align(
            alignment: Alignment.centerRight,
            child: Text(
              'اضغط لإضافة فورية أو اسحب وأفلت على المستعرض أو التايم لاين',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 9.5,
                color: ParadoxColors.textMuted,
              ),
            ),
          ),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 6,
              mainAxisSpacing: 6,
              childAspectRatio: 1.18,
            ),
            itemCount: images.length,
            itemBuilder: (context, index) {
              final asset = images[index];
              final card = _buildImageAssetCard(asset);
              return LongPressDraggable<MediaAsset>(
                data: asset,
                delay: const Duration(milliseconds: 140),
                dragAnchorStrategy: pointerDragAnchorStrategy,
                feedback: Material(
                  color: Colors.transparent,
                  child: SizedBox(
                    width: 118,
                    height: 92,
                    child: Opacity(opacity: 0.92, child: card),
                  ),
                ),
                childWhenDragging: Opacity(opacity: 0.35, child: card),
                child: InkWell(
                  onTap: () => _studio.addImageAssetToStage(asset),
                  borderRadius: BorderRadius.circular(9),
                  child: card,
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildImageAssetCard(MediaAsset asset) {
    return Container(
      decoration: BoxDecoration(
        color: ParadoxColors.bgElevated,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: ParadoxColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(8),
              ),
              child: RepaintBoundary(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _AssetThumbnail(asset: asset),
                    Positioned(
                      top: 4,
                      left: 4,
                      child: Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: ParadoxColors.bgBlack.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: const Icon(
                          Icons.drag_indicator_rounded,
                          size: 12,
                          color: ParadoxColors.textSecondary,
                        ),
                      ),
                    ),
                    Positioned(
                      bottom: 4,
                      right: 4,
                      child: Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: ParadoxColors.bgBlack.withValues(alpha: 0.75),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: const Icon(
                          Icons.add_rounded,
                          size: 13,
                          color: ParadoxColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Text(
              asset.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10.5,
                color: ParadoxColors.textPrimary,
                letterSpacing: 0,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAudioList() {
    final audios = _studio.project.assets
        .where((a) => a.type == MediaAssetType.audio)
        .toList();

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
      itemCount: audios.length + 1,
      separatorBuilder: (_, _) => const SizedBox(height: 6),
      itemBuilder: (context, index) {
        if (index == audios.length) {
          return OutlinedButton.icon(
            onPressed: _studio.importAudioFromDevice,
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 8),
            ),
            icon: const Icon(Icons.upload_file_outlined, size: 15),
            label: const Text(
              'استيراد ملف صوتي',
              style: TextStyle(fontSize: 11.5, letterSpacing: 0),
            ),
          );
        }

        final asset = audios[index];
        final card = _buildAudioCard(asset);
        return LongPressDraggable<MediaAsset>(
          data: asset,
          delay: const Duration(milliseconds: 140),
          dragAnchorStrategy: pointerDragAnchorStrategy,
          feedback: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: 210,
              child: Opacity(opacity: 0.92, child: card),
            ),
          ),
          childWhenDragging: Opacity(opacity: 0.35, child: card),
          child: card,
        );
      },
    );
  }

  Widget _buildAudioCard(MediaAsset asset) {
    final isPreviewing = _studio.previewingAudioAssetId == asset.id;
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: ParadoxColors.bgElevated,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
          color: isPreviewing
              ? ParadoxColors.accentCyan
              : ParadoxColors.borderSubtle,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.drag_indicator_rounded,
                size: 13,
                color: ParadoxColors.textMuted,
              ),
              const SizedBox(width: 4),
              const Icon(
                Icons.music_note_rounded,
                size: 13,
                color: ParadoxColors.accentCyan,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  asset.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: ParadoxColors.textPrimary,
                    letterSpacing: 0,
                  ),
                ),
              ),
              Text(
                '${asset.durationSeconds.toStringAsFixed(1)}ث',
                style: const TextStyle(
                  fontSize: 10,
                  color: ParadoxColors.textMuted,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          RepaintBoundary(
            child: SizedBox(
              height: 22,
              width: double.infinity,
              child: CustomPaint(
                painter: WaveformPainter(
                  peaks: asset.waveformPeaks,
                  color: ParadoxColors.accentCyan,
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: () => _studio.togglePreviewAudioAsset(asset),
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    decoration: BoxDecoration(
                      color: isPreviewing
                          ? ParadoxColors.bgHover
                          : ParadoxColors.bgInteractive,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          isPreviewing
                              ? Icons.stop_rounded
                              : Icons.play_arrow_rounded,
                          size: 14,
                          color: ParadoxColors.textPrimary,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          isPreviewing ? 'إيقاف' : 'معاينة',
                          style: const TextStyle(
                            fontSize: 10.5,
                            letterSpacing: 0,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: InkWell(
                  onTap: () => _studio.addAudioAssetToTimeline(asset),
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    decoration: BoxDecoration(
                      color: ParadoxColors.bgHover,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.add_rounded,
                          size: 14,
                          color: ParadoxColors.textPrimary,
                        ),
                        SizedBox(width: 3),
                        Text(
                          'للتايم لاين',
                          style: TextStyle(
                            fontSize: 10.5,
                            color: ParadoxColors.textPrimary,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLayersAndFiles() {
    final activeShot = _studio.activeShot;
    final shots = _studio.project.shots;
    // Reorderable list of layers (displayed top-to-bottom reversed vs model order)
    final reversedLayers = _studio.activeLayers.reversed.toList();

    return Column(
      children: [
        if (activeShot != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
            child: InkWell(
              onTap: _studio.exitShot,
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: BoxDecoration(
                  color: Color(activeShot.accentColorValue).withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: Color(activeShot.accentColorValue).withValues(alpha: 0.6),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.chevron_right_rounded,
                      size: 16,
                      color: ParadoxColors.textPrimary,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        'داخل: ${activeShot.name}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: ParadoxColors.textPrimary,
                        ),
                      ),
                    ),
                    const Text(
                      'عودة',
                      style: TextStyle(
                        fontSize: 10,
                        color: ParadoxColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          )
        else if (shots.isNotEmpty)
          SizedBox(
            height: 32,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
              itemCount: shots.length,
              itemBuilder: (_, idx) {
                final s = shots[idx];
                final sel = _studio.selectedShotId == s.id;
                final acc = Color(s.accentColorValue);
                return Padding(
                  padding: const EdgeInsets.only(left: 5),
                  child: InkWell(
                    onTap: () => _studio.enterShot(s.id),
                    borderRadius: BorderRadius.circular(7),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: BoxDecoration(
                        color: sel
                            ? acc.withValues(alpha: 0.24)
                            : ParadoxColors.bgElevated,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(
                          color: sel ? acc : ParadoxColors.borderSubtle,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.movie_filter_outlined, size: 12, color: acc),
                          const SizedBox(width: 4),
                          Text(
                            '${s.name} (${s.layers.length})',
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: ParadoxColors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),

        Padding(
          padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _showAddLayerSheet,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                  ),
                  icon: const Icon(Icons.add_rounded, size: 15),
                  label: const Text(
                    'طبقة جديدة',
                    style: TextStyle(fontSize: 11, letterSpacing: 0),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              OutlinedButton.icon(
                onPressed: _studio.createEmptyGroupLayer,
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                ),
                icon: const Icon(Icons.account_tree_outlined, size: 14),
                label: const Text(
                  'مجموعة',
                  style: TextStyle(fontSize: 11, letterSpacing: 0),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ReorderableListView.builder(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            buildDefaultDragHandles: false,
            itemCount: reversedLayers.length,
            onReorderItem: (oldIndex, newIndex) {
              final movedLayer = reversedLayers[oldIndex];
              final targetModelIndex =
                  (reversedLayers.length - 1) - newIndex;
              _studio.reorderImageLayer(movedLayer.id, targetModelIndex);
            },
            itemBuilder: (context, index) {
              final layer = reversedLayers[index];
              final selected = _studio.selectedLayerId == layer.id;
              return Container(
                key: ValueKey('layer_row_${layer.id}'),
                margin: const EdgeInsets.only(bottom: 4),
                decoration: BoxDecoration(
                  color: selected
                      ? ParadoxColors.bgInteractive
                      : ParadoxColors.bgElevated,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: selected
                        ? ParadoxColors.borderStrong
                        : ParadoxColors.borderSubtle,
                  ),
                ),
                child: InkWell(
                  onTap: () => _studio.selectLayer(layer.id),
                  borderRadius: BorderRadius.circular(7),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 6,
                    ),
                    child: Row(
                      children: [
                        ReorderableDragStartListener(
                          index: index,
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 2),
                            child: Icon(
                              Icons.drag_handle_rounded,
                              size: 15,
                              color: ParadoxColors.textMuted,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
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
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: ParadoxColors.textPrimary,
                              letterSpacing: 0,
                            ),
                          ),
                        ),
                        Text(
                          'Z ${layer.baseTransform.z.round()}',
                          textDirection: TextDirection.ltr,
                          style: const TextStyle(
                            fontSize: 10,
                            color: ParadoxColors.textMuted,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _iconAction({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: ParadoxColors.bgInteractive,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Icon(icon, size: 14, color: ParadoxColors.textPrimary),
        ),
      ),
    );
  }
}

class _AssetThumbnail extends StatelessWidget {
  const _AssetThumbnail({required this.asset});

  final MediaAsset asset;

  @override
  Widget build(BuildContext context) {
    if (asset.filePath != null && File(asset.filePath!).existsSync()) {
      return Image.file(
        File(asset.filePath!),
        fit: BoxFit.cover,
        cacheWidth: 220,
        errorBuilder: (_, _, _) => _proceduralThumb(),
      );
    }
    return _proceduralThumb();
  }

  Widget _proceduralThumb() {
    return Container(
      color: ParadoxColors.bgDeep,
      child: CustomPaint(
        painter: _ProceduralThumbPainter(
          preset: asset.proceduralPreset ?? 'floating_crystal',
        ),
      ),
    );
  }
}

class _ProceduralThumbPainter extends CustomPainter {
  const _ProceduralThumbPainter({required this.preset});

  final String preset;

  @override
  void paint(Canvas canvas, Size size) {
    SampleAssetsGenerator.paintProceduralImage(
      canvas,
      Offset.zero & size,
      preset,
    );
  }

  @override
  bool shouldRepaint(covariant _ProceduralThumbPainter oldDelegate) =>
      oldDelegate.preset != preset;
}
