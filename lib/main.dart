import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app/theme/paradox_theme.dart';
import 'app/workspace/studio_workspace_screen.dart';
import 'state/studio_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Paradox is crafted primarily for Android Tablets in Landscape orientation.
  await SystemChrome.setPreferredOrientations(const [
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: ParadoxColors.bgDeep,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );

  runApp(const ParadoxApp());
}

class ParadoxApp extends StatefulWidget {
  const ParadoxApp({
    super.key,
    this.controller,
  });

  final StudioController? controller;

  @override
  State<ParadoxApp> createState() => _ParadoxAppState();
}

class _ParadoxAppState extends State<ParadoxApp> {
  late final StudioController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? StudioController();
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
      title: 'Paradox — استوديو الأنميشن 2.5D',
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
      home: StudioWorkspaceScreen(controller: _controller),
    );
  }
}
