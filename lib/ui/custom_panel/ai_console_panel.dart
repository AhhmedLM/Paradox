import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/paradox_theme.dart';
import '../../services/cloud_mcp_bridge_service.dart';
import '../../state/studio_controller.dart';

/// Monochrome AI Automation Console inside Region 3 («مخصص»).
class AiConsolePanel extends StatefulWidget {
  const AiConsolePanel({
    super.key,
    required this.controller,
  });

  final StudioController controller;

  @override
  State<AiConsolePanel> createState() => _AiConsolePanelState();
}

class _AiConsolePanelState extends State<AiConsolePanel> {
  bool _allowLan = false;
  late final TextEditingController _cloudUrlController;
  late final TextEditingController _scriptController;
  String? _lastOutput;
  bool _lastOk = true;

  StudioController get _studio => widget.controller;

  @override
  void initState() {
    super.initState();
    _cloudUrlController = TextEditingController(
      text: widget.controller.cloudBridge.serverUrl,
    );
    _scriptController = TextEditingController(
      text: '''{
  "type": "add_layer",
  "params": {
    "name": "عنصر AI",
    "proceduralPreset": "floating_crystal",
    "x": 140,
    "y": -60,
    "z": 120,
    "width": 170,
    "height": 210
  }
}''',
    );
  }

  @override
  void dispose() {
    _cloudUrlController.dispose();
    _scriptController.dispose();
    super.dispose();
  }

  void _runJsonCommand() {
    final res = _studio.executeRawJsonScript(_scriptController.text);
    setState(() {
      _lastOk = res.ok;
      _lastOutput = res.message;
    });
  }

  void _copyText(String value, String label) {
    Clipboard.setData(ClipboardData(text: value));
    _studio.setStatusMessage('تم نسخ $label');
  }

  Future<void> _toggleCloudConnection() async {
    final cloud = _studio.cloudBridge;
    if (cloud.isConnected || cloud.isConnecting) {
      await _studio.disconnectCloudMcp();
      return;
    }
    await _studio.connectCloudMcp(_cloudUrlController.text);
  }

  @override
  Widget build(BuildContext context) {
    final server = _studio.aiServer;
    final running = server.isRunning;
    final cloud = _studio.cloudBridge;
    if (_cloudUrlController.text.isEmpty && cloud.serverUrl.isNotEmpty) {
      _cloudUrlController.text = cloud.serverUrl;
    }

    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        _buildCloudRelayCard(cloud),
        const SizedBox(height: 8),

        // Local MCP / HTTP Server Card
        Container(
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(
            color: ParadoxColors.bgDeep,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: ParadoxColors.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: running
                          ? ParadoxColors.accentEmerald
                          : ParadoxColors.textMuted,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      running ? 'خادم MCP / HTTP نشط' : 'خادم الأتمتة متوقف',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: ParadoxColors.textPrimary,
                        letterSpacing: 0,
                      ),
                    ),
                  ),
                  Transform.scale(
                    scale: 0.76,
                    child: Switch(
                      value: running,
                      onChanged: (v) async {
                        if (v) {
                          await _studio.startAiServer(allowLan: _allowLan);
                        } else {
                          await _studio.stopAiServer();
                        }
                      },
                    ),
                  ),
                ],
              ),
              if (running) ...[
                SelectableText(
                  server.mcpEndpoint,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: ParadoxColors.textSecondary,
                    fontFamily: 'monospace',
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'الطلبات: ${server.requestCount} • v${_studio.commandEngine.stateVersion}',
                  style: const TextStyle(
                    fontSize: 10,
                    color: ParadoxColors.textMuted,
                    letterSpacing: 0,
                  ),
                ),
              ],
              if (server.lastError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    server.lastError!,
                    style: const TextStyle(
                      fontSize: 10,
                      color: ParadoxColors.accentRose,
                    ),
                  ),
                ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: _flatBtn(
                      icon: Icons.link_rounded,
                      label: 'نسخ MCP',
                      onTap: () => _copyText(server.mcpEndpoint, 'رابط MCP'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _flatBtn(
                      icon: Icons.data_object_rounded,
                      label: 'نسخ JSON',
                      onTap: () => _copyText(
                        _studio.project.toPrettyJson(),
                        'حالة المشروع JSON',
                      ),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'اتصال Wi-Fi من جهاز خارجي (0.0.0.0)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        color: ParadoxColors.textMuted,
                        letterSpacing: 0,
                      ),
                    ),
                  ),
                  Transform.scale(
                    scale: 0.70,
                    child: Switch(
                      value: _allowLan,
                      onChanged: (v) async {
                        setState(() => _allowLan = v);
                        if (running) {
                          await _studio.startAiServer(allowLan: v);
                        }
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),

        // Quick AI Macros
        const Text(
          'أتمتة سريعة للمشهد',
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            color: ParadoxColors.textMuted,
            letterSpacing: 0,
          ),
        ),
        const SizedBox(height: 5),
        Wrap(
          spacing: 5,
          runSpacing: 5,
          children: [
            _macroChip(
              label: 'توزيع عمق بارالاكس 2.5D',
              onTap: () => _studio.dispatch(
                'apply_parallax_preset',
                const {},
                source: 'ai_console',
              ),
            ),
            _macroChip(
              label: 'مسار 8 سلس للطبقة',
              onTap: () {
                final id = _studio.selectedLayerId;
                if (id == null) return;
                _studio.dispatch(
                  'generate_smooth_orbit_path',
                  {'layerId': id, 'pattern': 'figure8'},
                  source: 'ai_console',
                );
              },
            ),
            _macroChip(
              label: 'إضافة عنصر بالذكاء',
              onTap: () {
                _studio.dispatch(
                  'add_layer',
                  {
                    'id':
                        'ai_item_${DateTime.now().millisecondsSinceEpoch % 1000}',
                    'name': 'عنصر AI',
                    'proceduralPreset': 'neon_rings',
                    'x': -100,
                    'y': -40,
                    'z': 120,
                    'width': 180,
                    'height': 180,
                  },
                  source: 'ai_console',
                );
              },
            ),
          ],
        ),
        const SizedBox(height: 8),

        const Text(
          'تنفيذ أمر أو حزمة JSON',
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            color: ParadoxColors.textMuted,
            letterSpacing: 0,
          ),
        ),
        const SizedBox(height: 4),
        Directionality(
          textDirection: TextDirection.ltr,
          child: TextField(
            controller: _scriptController,
            maxLines: 4,
            style: const TextStyle(
              fontSize: 10.5,
              fontFamily: 'monospace',
              color: ParadoxColors.textPrimary,
            ),
            decoration: const InputDecoration(
              hintText: '{"type": "add_layer", "params": {...}}',
            ),
          ),
        ),
        const SizedBox(height: 6),
        FilledButton.icon(
          onPressed: _runJsonCommand,
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 7),
          ),
          icon: const Icon(Icons.play_arrow_rounded, size: 15),
          label: const Text(
            'تنفيذ أمر AI',
            style: TextStyle(fontSize: 11, letterSpacing: 0),
          ),
        ),
        if (_lastOutput != null)
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Text(
              _lastOutput!,
              style: TextStyle(
                fontSize: 10.5,
                color: _lastOk
                    ? ParadoxColors.accentEmerald
                    : ParadoxColors.accentRose,
                letterSpacing: 0,
              ),
            ),
          ),

        const SizedBox(height: 10),
        const Text(
          'سجل الأوامر',
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            color: ParadoxColors.textMuted,
            letterSpacing: 0,
          ),
        ),
        const SizedBox(height: 4),
        for (final entry in _studio.commandLogs.take(8))
          Container(
            margin: const EdgeInsets.only(bottom: 4),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
            decoration: BoxDecoration(
              color: ParadoxColors.bgDeep,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: ParadoxColors.borderSubtle),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: ParadoxColors.bgInteractive,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    entry.source,
                    style: const TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w600,
                      color: ParadoxColors.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    entry.summary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: entry.ok
                          ? ParadoxColors.textPrimary
                          : ParadoxColors.accentRose,
                      letterSpacing: 0,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildCloudRelayCard(CloudMcpBridgeService cloud) {
    final Color statusColor;
    switch (cloud.state) {
      case CloudBridgeState.connected:
        statusColor = ParadoxColors.accentEmerald;
      case CloudBridgeState.connecting:
      case CloudBridgeState.reconnecting:
        statusColor = ParadoxColors.accentAmber;
      case CloudBridgeState.error:
        statusColor = ParadoxColors.accentRose;
      case CloudBridgeState.disconnected:
        statusColor = ParadoxColors.textMuted;
    }
    final active = cloud.isConnected || cloud.isConnecting;

    return Container(
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: ParadoxColors.bgDeep,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
          color: cloud.isConnected
              ? ParadoxColors.borderActive
              : ParadoxColors.borderSubtle,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: statusColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'الربط السحابي — Gemini Task Mode',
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
              Text(
                cloud.state.labelAr,
                style: TextStyle(
                  fontSize: 9.5,
                  color: statusColor,
                  letterSpacing: 0,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: TextField(
                    controller: _cloudUrlController,
                    enabled: !active,
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontFamily: 'monospace',
                      color: ParadoxColors.textPrimary,
                    ),
                    decoration: const InputDecoration(
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 7,
                      ),
                      hintText: 'https://paradox-mcp-xxx.a.run.app',
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              InkWell(
                onTap: _toggleCloudConnection,
                borderRadius: BorderRadius.circular(7),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: active
                        ? ParadoxColors.bgInteractive
                        : ParadoxColors.accentPrimary,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Text(
                    active ? 'قطع' : 'اتصال',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: active
                          ? ParadoxColors.textPrimary
                          : ParadoxColors.bgBlack,
                      letterSpacing: 0,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (cloud.lastError != null)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(
                cloud.lastError!,
                style: const TextStyle(
                  fontSize: 10,
                  color: ParadoxColors.accentRose,
                  letterSpacing: 0,
                ),
              ),
            ),
          const SizedBox(height: 6),
          _flatBtn(
            key: const Key('cloud_setup_guide_button'),
            icon: Icons.menu_book_rounded,
            label: 'دليل النشر والربط السحابي (Cloud Run)',
            onTap: _showCloudSetupGuideDialog,
          ),
          if (cloud.isConnected && cloud.formattedPairingCode != null) ...[
            const SizedBox(height: 7),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: ParadoxColors.bgSurface,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: ParadoxColors.borderActive),
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'رمز الاقتران',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: ParadoxColors.textSecondary,
                        letterSpacing: 0,
                      ),
                    ),
                  ),
                  SelectableText(
                    cloud.formattedPairingCode!,
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      fontFamily: 'monospace',
                      color: ParadoxColors.textPrimary,
                      letterSpacing: 1.5,
                    ),
                  ),
                  const SizedBox(width: 6),
                  InkWell(
                    onTap: () => _copyText(
                      cloud.pairingCode!,
                      'رمز الاقتران',
                    ),
                    child: const Icon(
                      Icons.copy_rounded,
                      size: 14,
                      color: ParadoxColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 5),
            Row(
              children: [
                Expanded(
                  child: _flatBtn(
                    icon: Icons.cloud_done_outlined,
                    label: 'نسخ رابط Gemini MCP',
                    onTap: () => _copyText(
                      cloud.mcpUrl,
                      'رابط Gemini MCP',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'في gemini.google.com ← Connected Apps ← Add a custom app الصق الرابط ثم أدخل رمز الاقتران • طلبات: ${cloud.cloudRequestCount}',
              style: const TextStyle(
                fontSize: 9.5,
                color: ParadoxColors.textMuted,
                letterSpacing: 0,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _showCloudSetupGuideDialog() async {
    const deployCommand =
        'git clone https://github.com/AhhmedLM/Paradox.git && cd Paradox/cloud_mcp_relay && chmod +x deploy_cloud_run.sh && ./deploy_cloud_run.sh';
    const samplePrompt =
        'استخدم @Paradox لقراءة حالة المشروع ثم صوّر إطاراً عند الثانية 2.0 عبر render_preview_frame وحلّل إيقاع الصوت عبر analyze_audio_beats ثم أضف حركة متزامنة مع الإيقاع.';

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ParadoxColors.bgSurface,
        title: const Text(
          'دليل النشر والربط مع Gemini Task Mode',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: ParadoxColors.textPrimary,
            letterSpacing: 0,
          ),
        ),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                _guideSection(
                  title: 'الخطوة 1 — نشر خادم Cloud Run مجاناً (مرة واحدة)',
                  body:
                      'فعّل رصيد Google Cloud (\$10/شهرياً) المشمول في اشتراك Google AI Pro من developers.google.com/profile ← My Benefits، ثم افتح Google Cloud Shell على shell.cloud.google.com ونفّذ هذا الأمر:',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: ParadoxColors.bgBlack,
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(color: ParadoxColors.borderSubtle),
                        ),
                        child: const SelectableText(
                          deployCommand,
                          textDirection: TextDirection.ltr,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontFamily: 'monospace',
                            color: ParadoxColors.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      _flatBtn(
                        icon: Icons.copy_rounded,
                        label: 'نسخ أمر النشر',
                        onTap: () => _copyText(deployCommand, 'أمر نشر Cloud Run'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                _guideSection(
                  title: 'الخطوة 2 — ربط التطبيق',
                  body:
                      'بعد انتهاء النشر انسخ رابط الخدمة (مثل https://paradox-mcp-relay-xxxx.a.run.app) والصقه في خانة الربط السحابي داخل لوحة الذكاء AI ثم اضغط «اتصال» ليظهر رمز الاقتران من 6 أرقام.',
                ),
                const SizedBox(height: 8),
                _guideSection(
                  title: 'الخطوة 3 — الربط مع Gemini Task Mode',
                  body:
                      'افتح gemini.google.com (تأكد من تفعيل Activity / History في إعدادات Gemini) ← Settings ← Connected Apps ← Add a custom app، الصق رابط https://<your-service>.a.run.app/mcp ثم أدخل رمز الاقتران الظاهر على التابلت.',
                ),
                const SizedBox(height: 8),
                _guideSection(
                  title: 'أدوات الصور والصوت المدمجة + أمر جاهز للنسخ',
                  body:
                      'أدوات الوسائط المتعددة المتاحة بدون تضخيم JSON:\n• render_preview_frame\n• get_asset_preview\n• get_asset_media_url\n• import_asset_from_url\n• analyze_audio_beats',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: ParadoxColors.bgBlack,
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(color: ParadoxColors.borderSubtle),
                        ),
                        child: const SelectableText(
                          samplePrompt,
                          style: TextStyle(
                            fontSize: 10.5,
                            color: ParadoxColors.textSecondary,
                            letterSpacing: 0,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      _flatBtn(
                        icon: Icons.auto_awesome_rounded,
                        label: 'نسخ مثال أمر لـ Gemini',
                        onTap: () => _copyText(samplePrompt, 'مثال أمر Gemini'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('إغلاق'),
          ),
        ],
      ),
    );
  }

  Widget _guideSection({
    required String title,
    required String body,
    Widget? child,
  }) {
    return Container(
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: ParadoxColors.bgDeep,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: ParadoxColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: ParadoxColors.textPrimary,
              letterSpacing: 0,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            body,
            style: const TextStyle(
              fontSize: 10.5,
              color: ParadoxColors.textSecondary,
              height: 1.45,
              letterSpacing: 0,
            ),
          ),
          ?child,
        ],
      ),
    );
  }

  Widget _flatBtn({
    Key? key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(7),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: ParadoxColors.bgInteractive,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 13, color: ParadoxColors.textPrimary),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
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
  }

  Widget _macroChip({
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(7),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: ParadoxColors.bgElevated,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: ParadoxColors.borderSubtle),
        ),
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 10.5,
            color: ParadoxColors.textPrimary,
            letterSpacing: 0,
          ),
        ),
      ),
    );
  }
}
