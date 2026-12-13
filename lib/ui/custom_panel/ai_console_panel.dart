import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/paradox_theme.dart';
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
  late final TextEditingController _scriptController;
  String? _lastOutput;
  bool _lastOk = true;

  StudioController get _studio => widget.controller;

  @override
  void initState() {
    super.initState();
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

  @override
  Widget build(BuildContext context) {
    final server = _studio.aiServer;
    final running = server.isRunning;

    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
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

  Widget _flatBtn({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(7),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 5),
        decoration: BoxDecoration(
          color: ParadoxColors.bgInteractive,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 13, color: ParadoxColors.textPrimary),
            const SizedBox(width: 4),
            Text(
              label,
              style: const TextStyle(
                fontSize: 10.5,
                color: ParadoxColors.textPrimary,
                letterSpacing: 0,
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
