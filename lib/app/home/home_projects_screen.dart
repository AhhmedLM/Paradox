import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/models/paradox_project.dart';
import '../../services/project_storage_service.dart';
import '../../state/studio_controller.dart';
import '../theme/paradox_theme.dart';

enum _HomeSection { allProjects, starred, templates }

/// Main Home Screen («القائمة الرئيسية») inspired by Samsung Notes dark mode
/// on Galaxy Tab: pure OLED black canvas, slim rounded right navigation rail,
/// monochrome project cards grid, search, templates, and instant project launch.
class HomeProjectsScreen extends StatefulWidget {
  const HomeProjectsScreen({
    super.key,
    required this.controller,
    required this.onOpenEditor,
  });

  final StudioController controller;
  final VoidCallback onOpenEditor;

  @override
  State<HomeProjectsScreen> createState() => _HomeProjectsScreenState();
}

class _HomeProjectsScreenState extends State<HomeProjectsScreen> {
  _HomeSection _section = _HomeSection.allProjects;
  bool _railExpanded = false;
  bool _showSearch = false;
  bool _sortByName = false;
  bool _compactGrid = false;
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();

  StudioController get _studio => widget.controller;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<SavedProjectInfo> _filteredProjects() {
    var list = List<SavedProjectInfo>.from(_studio.savedProjects);
    if (_section == _HomeSection.starred) {
      list = list.where((p) => p.starred).toList();
    }
    if (_searchQuery.trim().isNotEmpty) {
      final q = _searchQuery.trim().toLowerCase();
      list = list.where((p) => p.name.toLowerCase().contains(q)).toList();
    }
    if (_sortByName) {
      list.sort((a, b) => a.name.compareTo(b.name));
    } else {
      list.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
    }
    return list;
  }

  Future<void> _openSaved(SavedProjectInfo info) async {
    final ok = await _studio.openProjectFile(info.filePath);
    if (ok && mounted) {
      widget.onOpenEditor();
    }
  }

  Future<void> _createAndOpen(ParadoxProject template) async {
    await _studio.createAndOpenProject(template);
    if (mounted) {
      widget.onOpenEditor();
    }
  }

  Future<void> _showNewProjectDialog() async {
    final nameCtrl = TextEditingController(
      text: 'مشروع ${_studio.savedProjects.length + 1}',
    );
    int selectedPreset = 0; // 0 = Blank, 1 = Parallax 3-layer, 2 = Full Demo

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text(
            'إنشاء مشروع جديد',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: nameCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'اسم المشروع',
                    hintText: 'مثال: مشهد المدينة 2.5D',
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'نقطة البداية',
                  style: TextStyle(
                    fontSize: 12,
                    color: ParadoxColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    _templateOptionCard(
                      title: 'مشهد فارغ',
                      subtitle: 'طبقة واحدة + صوت',
                      selected: selectedPreset == 0,
                      onTap: () => setDialogState(() => selectedPreset = 0),
                    ),
                    const SizedBox(width: 8),
                    _templateOptionCard(
                      title: 'بارالاكس 2.5D',
                      subtitle: '3 طبقات عمق',
                      selected: selectedPreset == 1,
                      onTap: () => setDialogState(() => selectedPreset = 1),
                    ),
                    const SizedBox(width: 8),
                    _templateOptionCard(
                      title: 'مشهد متكامل',
                      subtitle: '7 طبقات + منحنيات',
                      selected: selectedPreset == 2,
                      onTap: () => setDialogState(() => selectedPreset = 2),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: ParadoxColors.bgDeep,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: ParadoxColors.borderSubtle),
                  ),
                  child: const Row(
                    children: [
                      Icon(
                        Icons.all_inclusive_rounded,
                        size: 15,
                        color: ParadoxColors.textSecondary,
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'مدة الفيديو مفتوحة وتُحدد تلقائياً بنهاية آخر لقطة في التايم لاين.',
                          style: TextStyle(
                            fontSize: 11,
                            color: ParadoxColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('إنشاء وفتح'),
            ),
          ],
        ),
      ),
    );

    final chosenName = nameCtrl.text.trim().isEmpty
        ? 'مشروع جديد'
        : nameCtrl.text.trim();
    nameCtrl.dispose();

    if (confirmed != true) return;

    final id = 'proj_${DateTime.now().millisecondsSinceEpoch}';
    final ParadoxProject project;
    if (selectedPreset == 1) {
      project = ParadoxProject.createParallaxStageTemplate(
        id: id,
        name: chosenName,
      );
    } else if (selectedPreset == 2) {
      project = ParadoxProject.createDemoProject().copyWith(
        id: id,
        name: chosenName,
      );
    } else {
      project = ParadoxProject.createBlankProject(
        id: id,
        name: chosenName,
      );
    }
    await _createAndOpen(project);
  }

  Future<void> _showRenameDialog(SavedProjectInfo info) async {
    final ctrl = TextEditingController(text: info.name);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إعادة تسمية المشروع', style: TextStyle(fontSize: 14)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'الاسم الجديد'),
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
    final newName = ctrl.text.trim();
    ctrl.dispose();
    if (confirmed == true && newName.isNotEmpty) {
      await _studio.renameSavedProject(info.filePath, newName);
    }
  }

  Future<void> _confirmDelete(SavedProjectInfo info) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف المشروع', style: TextStyle(fontSize: 14)),
        content: Text(
          'هل تريد حذف «${info.name}» نهائياً من الجهاز؟',
          style: const TextStyle(
            fontSize: 12.5,
            color: ParadoxColors.textSecondary,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: ParadoxColors.accentRose,
              foregroundColor: ParadoxColors.bgBlack,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _studio.deleteSavedProject(info.filePath);
    }
  }

  Widget _templateOptionCard({
    required String title,
    required String subtitle,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? ParadoxColors.bgInteractive
                : ParadoxColors.bgDeep,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected
                  ? ParadoxColors.accentPrimary
                  : ParadoxColors.borderSubtle,
            ),
          ),
          child: Column(
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: selected
                      ? ParadoxColors.textPrimary
                      : ParadoxColors.textSecondary,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 10,
                  color: ParadoxColors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _sectionTitle() {
    return switch (_section) {
      _HomeSection.allProjects => 'كل المشاريع',
      _HomeSection.starred => 'المشاريع المفضلة',
      _HomeSection.templates => 'قوالب 2.5D جاهزة',
    };
  }

  String _formatDateAr(DateTime dt) {
    const months = [
      'يناير',
      'فبراير',
      'مارس',
      'أبريل',
      'مايو',
      'يونيو',
      'يوليو',
      'أغسطس',
      'سبتمبر',
      'أكتوبر',
      'نوفمبر',
      'ديسمبر',
    ];
    return '${dt.day} ${months[dt.month - 1]}';
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _studio,
      builder: (context, _) {
        final projects = _filteredProjects();

        return Scaffold(
          key: const Key('paradox_home_screen'),
          backgroundColor: ParadoxColors.bgBlack,
          body: SafeArea(
            child: Stack(
              children: [
                Row(
                  children: [
                    // RIGHT Samsung Notes-style rounded vertical rail
                    Padding(
                      padding: const EdgeInsets.fromLTRB(6, 10, 10, 10),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        width: _railExpanded ? 196 : 60,
                        decoration: BoxDecoration(
                          color: ParadoxColors.bgElevated,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: ParadoxColors.borderSubtle,
                          ),
                        ),
                        child: Column(
                          children: [
                            const SizedBox(height: 12),
                            InkWell(
                              onTap: () => setState(
                                () => _railExpanded = !_railExpanded,
                              ),
                              borderRadius: BorderRadius.circular(12),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                child: Row(
                                  mainAxisAlignment: _railExpanded
                                      ? MainAxisAlignment.start
                                      : MainAxisAlignment.center,
                                  children: [
                                    Image.asset(
                                      'assets/icon/paradox_icon.png',
                                      width: 34,
                                      height: 34,
                                      errorBuilder: (_, _, _) => const Icon(
                                        Icons.layers_rounded,
                                        size: 26,
                                        color: ParadoxColors.textPrimary,
                                      ),
                                    ),
                                    if (_railExpanded) ...[
                                      const SizedBox(width: 10),
                                      const Expanded(
                                        child: Text(
                                          'Paradox',
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w700,
                                            color: ParadoxColors.textPrimary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            _railItem(
                              icon: Icons.folder_copy_outlined,
                              label: 'كل المشاريع',
                              active: _section == _HomeSection.allProjects,
                              onTap: () => setState(
                                () => _section = _HomeSection.allProjects,
                              ),
                            ),
                            _railItem(
                              icon: Icons.star_outline_rounded,
                              label: 'المفضلة',
                              active: _section == _HomeSection.starred,
                              onTap: () => setState(
                                () => _section = _HomeSection.starred,
                              ),
                            ),
                            _railItem(
                              icon: Icons.dashboard_outlined,
                              label: 'القوالب',
                              active: _section == _HomeSection.templates,
                              onTap: () => setState(
                                () => _section = _HomeSection.templates,
                              ),
                            ),
                            const Spacer(),
                            const Divider(
                              height: 16,
                              indent: 12,
                              endIndent: 12,
                            ),
                            _railItem(
                              icon: Icons.file_open_outlined,
                              label: 'استيراد .paradox',
                              active: false,
                              onTap: () async {
                                final ok = await _studio.pickAndOpenProject();
                                if (ok && mounted) {
                                  widget.onOpenEditor();
                                }
                              },
                            ),
                            _railItem(
                              icon: Icons.play_circle_outline_rounded,
                              label: 'المشروع النشط',
                              active: false,
                              onTap: widget.onOpenEditor,
                            ),
                            const SizedBox(height: 10),
                          ],
                        ),
                      ),
                    ),

                    // MAIN GALLERY AREA (Left of rail in RTL)
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Minimal Samsung Notes top header
                          Padding(
                            padding: const EdgeInsets.fromLTRB(18, 14, 14, 10),
                            child: Row(
                              children: [
                                Expanded(
                                  child: _showSearch
                                      ? SizedBox(
                                          height: 38,
                                          child: TextField(
                                            controller: _searchController,
                                            autofocus: true,
                                            onChanged: (v) => setState(
                                              () => _searchQuery = v,
                                            ),
                                            decoration: InputDecoration(
                                              hintText: 'ابحث في مشاريعك...',
                                              prefixIcon: const Icon(
                                                Icons.search_rounded,
                                                size: 18,
                                              ),
                                              suffixIcon: IconButton(
                                                icon: const Icon(
                                                  Icons.close_rounded,
                                                  size: 16,
                                                ),
                                                onPressed: () {
                                                  _searchController.clear();
                                                  setState(() {
                                                    _searchQuery = '';
                                                    _showSearch = false;
                                                  });
                                                },
                                              ),
                                            ),
                                          ),
                                        )
                                      : Row(
                                          children: [
                                            Text(
                                              _sectionTitle(),
                                              style: const TextStyle(
                                                fontSize: 20,
                                                fontWeight: FontWeight.w700,
                                                color: ParadoxColors.textPrimary,
                                                letterSpacing: 0,
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            if (_section !=
                                                _HomeSection.templates)
                                              Text(
                                                '${projects.length}',
                                                style: const TextStyle(
                                                  fontSize: 13,
                                                  color:
                                                      ParadoxColors.textMuted,
                                                  fontFeatures: [
                                                    FontFeature.tabularFigures(),
                                                  ],
                                                ),
                                              ),
                                          ],
                                        ),
                                ),
                                _headerIconButton(
                                  icon: Icons.search_rounded,
                                  tooltip: 'بحث',
                                  onTap: () => setState(
                                    () => _showSearch = !_showSearch,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                _headerIconButton(
                                  icon: _sortByName
                                      ? Icons.sort_by_alpha_rounded
                                      : Icons.schedule_rounded,
                                  tooltip: _sortByName
                                      ? 'الترتيب حسب الاسم'
                                      : 'الترتيب حسب الأحدث',
                                  onTap: () =>
                                      setState(() => _sortByName = !_sortByName),
                                ),
                                const SizedBox(width: 6),
                                _headerIconButton(
                                  icon: _compactGrid
                                      ? Icons.grid_view_rounded
                                      : Icons.apps_rounded,
                                  tooltip: 'حجم البطاقات',
                                  onTap: () => setState(
                                    () => _compactGrid = !_compactGrid,
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // Content Grid
                          Expanded(
                            child: _section == _HomeSection.templates
                                ? _buildTemplatesGrid()
                                : _buildProjectsGrid(projects),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                // Samsung Notes-style bottom-left Floating Action Button
                Positioned(
                  left: 22,
                  bottom: 22,
                  child: Tooltip(
                    message: 'مشروع جديد',
                    child: InkWell(
                      key: const Key('home_new_project_fab'),
                      onTap: _showNewProjectDialog,
                      borderRadius: BorderRadius.circular(18),
                      child: Container(
                        height: 52,
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                        decoration: BoxDecoration(
                          color: ParadoxColors.bgInteractive,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: ParadoxColors.borderActive,
                          ),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.add_rounded,
                              size: 22,
                              color: ParadoxColors.textPrimary,
                            ),
                            SizedBox(width: 8),
                            Text(
                              'مشروع جديد',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: ParadoxColors.textPrimary,
                                letterSpacing: 0,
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
          ),
        );
      },
    );
  }

  Widget _buildProjectsGrid(List<SavedProjectInfo> projects) {
    if (projects.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.layers_outlined,
              size: 44,
              color: ParadoxColors.textMuted,
            ),
            const SizedBox(height: 12),
            Text(
              _section == _HomeSection.starred
                  ? 'لا توجد مشاريع مفضلة بعد'
                  : 'لا توجد مشاريع محفوظة',
              style: const TextStyle(
                fontSize: 14,
                color: ParadoxColors.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _showNewProjectDialog,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('إنشاء مشروع 2.5D جديد'),
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final cols = _compactGrid
            ? (w / 185).floor().clamp(3, 6)
            : (w / 235).floor().clamp(2, 5);

        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(18, 6, 14, 90),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            crossAxisSpacing: 14,
            mainAxisSpacing: 18,
            childAspectRatio: 0.96,
          ),
          itemCount: projects.length,
          itemBuilder: (context, index) {
            final info = projects[index];
            final isCurrent = _studio.currentFilePath == info.filePath;
            return _ProjectCard(
              info: info,
              isCurrent: isCurrent,
              dateLabel: _formatDateAr(info.modifiedAt),
              onTap: () => _openSaved(info),
              onToggleStar: () => _studio.toggleStarSavedProject(info.filePath),
              onRename: () => _showRenameDialog(info),
              onDuplicate: () => _studio.duplicateSavedProject(info.filePath),
              onDelete: () => _confirmDelete(info),
            );
          },
        );
      },
    );
  }

  Widget _buildTemplatesGrid() {
    final templates = [
      (
        title: 'مشهد 2.5D فارغ',
        desc: 'نقطة بداية نظيفة مع طبقة أساسية ومسار صوتي',
        meta: '8 ثوانٍ • 1280×720',
        icon: Icons.crop_landscape_rounded,
        builder: () => ParadoxProject.createBlankProject(
              name: 'مشروع ${_studio.savedProjects.length + 1}',
            ),
      ),
      (
        title: 'قالب بارالاكس ثلاثي الطبقات',
        desc: 'خلفية جبال + بوابة وسطى + عنصر أمامي مع حركة كاميرا سلسة',
        meta: '6 ثوانٍ • 3 طبقات عمق',
        icon: Icons.layers_rounded,
        builder: () => ParadoxProject.createParallaxStageTemplate(
              name: 'بارالاكس ${_studio.savedProjects.length + 1}',
            ),
      ),
      (
        title: 'واحة الفضاء 2.5D (عرض شامل)',
        desc: '7 طبقات بعمق Z، علاقات أب/ابن، مسار Bézier منحني، وطبقتي صوت',
        meta: '8 ثوانٍ • 7 طبقات + صوت',
        icon: Icons.view_in_ar_rounded,
        builder: () => ParadoxProject.createDemoProject().copyWith(
              id: 'proj_${DateTime.now().millisecondsSinceEpoch}',
              name: 'واحة الفضاء ${_studio.savedProjects.length + 1}',
            ),
      ),
      (
        title: 'قصة متعددة اللقطات (تايم لاين متداخل)',
        desc: 'لقطتان مستقلتان ولكل لقطة طبقاتها وكاميرتها وصوتها الخاص',
        meta: '8 ثوانٍ • لقطتان + موسيقى',
        icon: Icons.movie_filter_outlined,
        builder: () => ParadoxProject.createMultiShotStoryTemplate(
              name: 'قصة لقطات ${_studio.savedProjects.length + 1}',
            ),
      ),
    ];

    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(18, 6, 14, 90),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 310,
        crossAxisSpacing: 14,
        mainAxisSpacing: 14,
        childAspectRatio: 1.35,
      ),
      itemCount: templates.length,
      itemBuilder: (context, index) {
        final tpl = templates[index];
        return InkWell(
          onTap: () => _createAndOpen(tpl.builder()),
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: ParadoxColors.bgElevated,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: ParadoxColors.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: ParadoxColors.bgInteractive,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    tpl.icon,
                    size: 20,
                    color: ParadoxColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  tpl.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: ParadoxColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: Text(
                    tpl.desc,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: ParadoxColors.textSecondary,
                    ),
                  ),
                ),
                Text(
                  tpl.meta,
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: ParadoxColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _railItem({
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: Tooltip(
        message: _railExpanded ? '' : label,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: active ? ParadoxColors.bgHover : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisAlignment: _railExpanded
                  ? MainAxisAlignment.start
                  : MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 20,
                  color: active
                      ? ParadoxColors.textPrimary
                      : ParadoxColors.textSecondary,
                ),
                if (_railExpanded) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                        color: active
                            ? ParadoxColors.textPrimary
                            : ParadoxColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _headerIconButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: 36,
          height: 36,
          child: Icon(icon, size: 20, color: ParadoxColors.textPrimary),
        ),
      ),
    );
  }
}

class _ProjectCard extends StatelessWidget {
  const _ProjectCard({
    required this.info,
    required this.isCurrent,
    required this.dateLabel,
    required this.onTap,
    required this.onToggleStar,
    required this.onRename,
    required this.onDuplicate,
    required this.onDelete,
  });

  final SavedProjectInfo info;
  final bool isCurrent;
  final String dateLabel;
  final VoidCallback onTap;
  final VoidCallback onToggleStar;
  final VoidCallback onRename;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final hasThumb =
        info.thumbnailPath != null && File(info.thumbnailPath!).existsSync();

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Rounded dark preview card (Samsung Notes thumbnail aesthetic)
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: ParadoxColors.bgElevated,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isCurrent
                      ? ParadoxColors.borderStrong
                      : ParadoxColors.borderSubtle,
                  width: isCurrent ? 1.4 : 1.0,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (hasThumb)
                    Image.file(
                      File(info.thumbnailPath!),
                      fit: BoxFit.cover,
                      cacheWidth: 360,
                      errorBuilder: (_, _, _) => _fallbackPreview(),
                    )
                  else
                    _fallbackPreview(),

                  // Subtle top-left menu & star actions
                  Positioned(
                    top: 6,
                    left: 6,
                    child: PopupMenuButton<String>(
                      padding: EdgeInsets.zero,
                      onSelected: (value) {
                        switch (value) {
                          case 'star':
                            onToggleStar();
                            break;
                          case 'rename':
                            onRename();
                            break;
                          case 'duplicate':
                            onDuplicate();
                            break;
                          case 'delete':
                            onDelete();
                            break;
                        }
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: 'star',
                          height: 36,
                          child: Text(
                            info.starred ? 'إزالة من المفضلة' : 'إضافة للمفضلة',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'rename',
                          height: 36,
                          child: Text(
                            'إعادة تسمية',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'duplicate',
                          height: 36,
                          child: Text('تكرار', style: TextStyle(fontSize: 12)),
                        ),
                        const PopupMenuItem(
                          value: 'delete',
                          height: 36,
                          child: Text(
                            'حذف',
                            style: TextStyle(
                              fontSize: 12,
                              color: ParadoxColors.accentRose,
                            ),
                          ),
                        ),
                      ],
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: ParadoxColors.bgBlack.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(
                          Icons.more_vert_rounded,
                          size: 15,
                          color: ParadoxColors.textPrimary,
                        ),
                      ),
                    ),
                  ),

                  if (info.starred)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: ParadoxColors.bgBlack.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: const Icon(
                          Icons.star_rounded,
                          size: 13,
                          color: ParadoxColors.accentAmber,
                        ),
                      ),
                    ),

                  // Bottom-left compact duration pill
                  Positioned(
                    bottom: 6,
                    left: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: ParadoxColors.bgBlack.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '${info.durationSeconds.toStringAsFixed(0)}ث • ${info.layerCount} ط',
                        style: const TextStyle(
                          fontSize: 9.5,
                          color: ParadoxColors.textSecondary,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Centered Samsung Notes title & date metadata
          const SizedBox(height: 7),
          Text(
            info.name,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: ParadoxColors.textPrimary,
              letterSpacing: 0,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            dateLabel,
            textAlign: TextAlign.center,
            maxLines: 1,
            style: const TextStyle(
              fontSize: 10.5,
              color: ParadoxColors.textMuted,
              letterSpacing: 0,
            ),
          ),
        ],
      ),
    );
  }

  Widget _fallbackPreview() {
    return Container(
      color: ParadoxColors.bgSurface,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.layers_rounded,
            size: 28,
            color: ParadoxColors.textMuted,
          ),
          const SizedBox(height: 6),
          Text(
            '${info.stageWidth}×${info.stageHeight}',
            textDirection: TextDirection.ltr,
            style: const TextStyle(
              fontSize: 10,
              color: ParadoxColors.textMuted,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
