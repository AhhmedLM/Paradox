import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradox/core/commands/command_engine.dart';
import 'package:paradox/core/models/paradox_project.dart';
import 'package:paradox/services/ai_automation_server.dart';

void main() {
  group('CommandEngine & Embedded AI MCP/HTTP Server', () {
    late CommandEngine engine;
    late AiAutomationServer server;

    setUp(() async {
      engine = CommandEngine(initialProject: ParadoxProject.createDemoProject());
      server = AiAutomationServer(commandEngine: engine);
      final started = await server.start(port: 0);
      expect(started, isTrue);
    });

    tearDown(() async {
      await server.stop();
    });

    test('executes atomic batch commands with full undo/redo rollback', () {
      final initialCount = engine.project.layers.length;
      final res = engine.execute('batch', {
        'label': 'إضافة طبقتين للذكاء',
        'commands': [
          {
            'type': 'add_layer',
            'params': {
              'id': 'ai_test_1',
              'name': 'طبقة اختبار 1',
              'proceduralPreset': 'floating_crystal',
              'z': 150,
            },
          },
          {
            'type': 'set_keyframe',
            'params': {
              'layerId': 'ai_test_1',
              'property': 'x',
              'time': 2.0,
              'value': 220.0,
              'easing': 'cinematic',
            },
          },
        ],
      }, source: 'ai_console');

      expect(res.ok, isTrue);
      expect(engine.project.layers.length, initialCount + 1);
      expect(engine.project.findLayer('ai_test_1')!.tracks.isNotEmpty, isTrue);

      // Single undo rolls back the entire AI batch cleanly
      expect(engine.execute('undo', const {}).ok, isTrue);
      expect(engine.project.layers.length, initialCount);

      // Redo brings it back
      expect(engine.execute('redo', const {}).ok, isTrue);
      expect(engine.project.findLayer('ai_test_1'), isNotNull);
    });

    test('HTTP REST and MCP JSON-RPC 2.0 endpoints allow external AI control', () async {
      final client = HttpClient();
      try {
        // 1. Health check
        final healthReq = await client.getUrl(Uri.parse('${server.baseUrl}/health'));
        final healthRes = await healthReq.close();
        expect(healthRes.statusCode, 200);
        final healthJson = jsonDecode(await utf8.decodeStream(healthRes))
            as Map<String, dynamic>;
        expect(healthJson['ok'], isTrue);

        // 2. MCP initialize
        final initBody = await _postJson(
          client,
          '${server.baseUrl}/mcp',
          {
            'jsonrpc': '2.0',
            'id': 1,
            'method': 'initialize',
            'params': {},
          },
        );
        expect(initBody['result']['serverInfo']['name'], 'paradox-25d-studio');

        // 3. MCP tools/list
        final listBody = await _postJson(
          client,
          '${server.baseUrl}/mcp',
          {
            'jsonrpc': '2.0',
            'id': 2,
            'method': 'tools/list',
            'params': {},
          },
        );
        final tools = listBody['result']['tools'] as List<dynamic>;
        expect(tools.length, greaterThanOrEqualTo(20));

        // 4. MCP tools/call -> add_layer directly in live scene!
        final callBody = await _postJson(
          client,
          '${server.baseUrl}/mcp',
          {
            'jsonrpc': '2.0',
            'id': 3,
            'method': 'tools/call',
            'params': {
              'name': 'add_layer',
              'arguments': {
                'id': 'mcp_layer_01',
                'name': 'طبقة عبر MCP',
                'proceduralPreset': 'neon_rings',
                'x': 80,
                'y': -30,
                'z': 180,
              },
            },
          },
        );
        expect(callBody['result']['isError'], isFalse);
        expect(engine.project.findLayer('mcp_layer_01'), isNotNull);

        // 5. MCP resources/read -> read live project JSON
        final resBody = await _postJson(
          client,
          '${server.baseUrl}/mcp',
          {
            'jsonrpc': '2.0',
            'id': 4,
            'method': 'resources/read',
            'params': {'uri': 'paradox://project/current'},
          },
        );
        final text = resBody['result']['contents'][0]['text'] as String;
        expect(text, contains('mcp_layer_01'));
      } finally {
        client.close(force: true);
      }
    });
  });
}

Future<Map<String, dynamic>> _postJson(
  HttpClient client,
  String url,
  Map<String, dynamic> payload,
) async {
  final req = await client.postUrl(Uri.parse(url));
  req.headers.contentType = ContentType.json;
  req.write(jsonEncode(payload));
  final res = await req.close();
  expect(res.statusCode, 200);
  final raw = await utf8.decodeStream(res);
  return jsonDecode(raw) as Map<String, dynamic>;
}
