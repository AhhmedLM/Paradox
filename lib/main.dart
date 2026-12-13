import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app/home/home_projects_screen.dart';
import 'app/theme/paradox_theme.dart';
import 'app/workspace/studio_workspace_screen.dart';
import 'state/studio_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Paradox is crafted for Android Tablets in Landscape orientation.
  await SystemChrome.setPreferredOrientations(const [
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: ParadoxColors.bgBlack,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );

  runApp(const ParadoxApp());
}

class ParadoxApp extends StatefulWidget {
  const ParadoxApp({
    super.key,
    this.controller,
    this.startInEditor = false,
  });

  final StudioController? controller;

  /// Defaults to `false` so users land on the Samsung-style Home Projects
  /// screen; tests can also pass `true` to jump straight into the editor.
  final bool startInEditor;

  @override
  State<ParadoxApp> createState() => _ParadoxAppState();
}

class _ParadoxAppState extends State<ParadoxApp> {
  late final StudioController _controller;
  late final bool _ownsController;
  late bool _inEditor;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? StudioController();
    _inEditor = widget.startInEditor;
  }

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Paradox',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ParadoxTheme.buildDarkTheme(),
      theme: ParadoxTheme.buildDarkTheme(),
      locale: const Locale('ar'),
      supportedLocales: const [
        Locale('ar'),
        Locale('en'),
      ],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        child: _inEditor
            ? StudioWorkspaceScreen(
                key: const ValueKey('studio_editor'),
                controller: _controller,
                onNavigateHome: () {
                  setState(() => _inEditor = false);
                  _controller.refreshSavedProjects();
                },
              )
            : HomeProjectsScreen(
                key: const ValueKey('home_gallery'),
                controller: _controller,
                onOpenEditor: () => setState(() => _inEditor = true),
              ),
      ),
    );
  }
}
