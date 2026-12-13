import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../app/theme/paradox_theme.dart';
import '../../core/engine/sample_assets_generator.dart';
import '../../core/models/media_asset.dart';
import '../../state/studio_controller.dart';
import '../timeline/waveform_painter.dart';

enum _BrowserTab { images, audio, files }

/// Region 2 (Top-Left): Flat monochrome Media, Image, Audio, and Layer/File
/// Browser with [RepaintBoundary] thumbnails for butter-smooth scrolling.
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

  @override
  Widget build(BuildContext context) {
    return Container(
      color: ParadoxColors.bgSurface,
      child: Column(
        children: [
          // Clean monochrome header
          Container(
            height: 36,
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
                PopupMenuButton<String>(
                  tooltip: 'إضافة عنصر 2.5D',
                  padding: EdgeInsets.zero,
                  onSelected: (preset) {
                    final label = SampleAssetsGenerator
                            .proceduralImagePresetsAr[preset] ??
                        preset;
                    final res = _studio.dispatch('add_layer', {
                      'name': label,
                      'proceduralPreset': preset,
                      'z': 60.0,
                      'width': 260.0,
                      'height': 260.0,
                    });
                    final newId = res.data['layerId'] as String?;
                    if (newId != null) _studio.selectLayer(newId);
                  },
                  itemBuilder: (_) => [
                    for (final entry in SampleAssetsGenerator
                        .proceduralImagePresetsAr.entries)
                      PopupMenuItem<String>(
                        value: entry.key,
                        height: 34,
                        child: Text(
                          entry.value,
                          style: const TextStyle(fontSize: 12, letterSpacing: 0),
                        ),
                      ),
                  ],
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: ParadoxColors.bgInteractive,
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: const Icon(
                      Icons.add_rounded,
                      size: 16,
                      color: ParadoxColors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Monochrome Samsung pill segmented tabs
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
                  _segTab(_BrowserTab.files, 'الملفات'),
                ],
              ),
            ),
          ),

          // Content
          Expanded(
            child: switch (_tab) {
              _BrowserTab.images => _buildImagesGrid(),
              _BrowserTab.audio => _buildAudioList(),
              _BrowserTab.files => _buildFilesAndProjects(),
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

    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 6,
        mainAxisSpacing: 6,
        childAspectRatio: 1.2,
      ),
      itemCount: images.length,
      itemBuilder: (context, index) {
        final asset = images[index];
        return InkWell(
          onTap: () => _studio.addImageAssetToStage(asset),
          borderRadius: BorderRadius.circular(9),
          child: Container(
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
                                color: ParadoxColors.bgBlack
                                    .withValues(alpha: 0.7),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: const Icon(
                                Icons.add_rounded,
                                size: 12,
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
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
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
          ),
        );
      },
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
        return Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: ParadoxColors.bgElevated,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: ParadoxColors.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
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
                      onTap: () => _studio.audioSyncService.previewAsset(asset),
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        decoration: BoxDecoration(
                          color: ParadoxColors.bgInteractive,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.play_arrow_rounded,
                              size: 13,
                              color: ParadoxColors.textPrimary,
                            ),
                            SizedBox(width: 3),
                            Text(
                              'معاينة',
                              style: TextStyle(fontSize: 10.5, letterSpacing: 0),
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
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        decoration: BoxDecoration(
                          color: ParadoxColors.bgHover,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.add_rounded,
                              size: 13,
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
      },
    );
  }

  Widget _buildFilesAndProjects() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
      children: [
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _studio.saveCurrentProject,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                ),
                icon: const Icon(Icons.save_outlined, size: 14),
                label: const Text(
                  'حفظ',
                  style: TextStyle(fontSize: 11, letterSpacing: 0),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _studio.pickAndOpenProject,
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                ),
                icon: const Icon(Icons.folder_open_outlined, size: 14),
                label: const Text(
                  'فتح ملف',
                  style: TextStyle(fontSize: 11, letterSpacing: 0),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        const Text(
          'طبقات المشهد (حسب العمق Z)',
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            color: ParadoxColors.textMuted,
            letterSpacing: 0,
          ),
        ),
        const SizedBox(height: 4),
        for (final layer in _studio.project.layers.reversed)
          InkWell(
            onTap: () => _studio.selectLayer(layer.id),
            borderRadius: BorderRadius.circular(7),
            child: Container(
              margin: const EdgeInsets.only(bottom: 4),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: _studio.selectedLayerId == layer.id
                    ? ParadoxColors.bgInteractive
                    : ParadoxColors.bgElevated,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(
                  color: _studio.selectedLayerId == layer.id
                      ? ParadoxColors.borderStrong
                      : ParadoxColors.borderSubtle,
                ),
              ),
              child: Row(
                children: [
                  if (layer.parentId != null) ...[
                    const Icon(
                      Icons.subdirectory_arrow_left_rounded,
                      size: 12,
                      color: ParadoxColors.textMuted,
                    ),
                    const SizedBox(width: 3),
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

        if (_studio.savedProjects.isNotEmpty) ...[
          const SizedBox(height: 8),
          const Text(
            'المشاريع المحفوظة',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: ParadoxColors.textMuted,
              letterSpacing: 0,
            ),
          ),
          const SizedBox(height: 4),
          for (final info in _studio.savedProjects)
            ListTile(
              dense: true,
              visualDensity: VisualDensity.compact,
              contentPadding: const EdgeInsets.symmetric(horizontal: 6),
              leading: const Icon(
                Icons.description_outlined,
                size: 15,
                color: ParadoxColors.textSecondary,
              ),
              title: Text(
                info.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5),
              ),
              subtitle: Text(
                '${info.layerCount} طبقات • ${(info.sizeBytes / 1024).toStringAsFixed(1)} KB',
                style: const TextStyle(
                  fontSize: 10,
                  color: ParadoxColors.textMuted,
                ),
              ),
              onTap: () => _studio.openProjectFile(info.filePath),
            ),
        ],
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
