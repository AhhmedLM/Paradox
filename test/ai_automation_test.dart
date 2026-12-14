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

    test('nested Shots commands support atomic batching, shotId scoping, split, pack, and undo/redo', () {
      // 1. Atomic batch creating 2 Shots and configuring layers/camera/audio inside each shot
      final batchRes = engine.execute('batch', {
        'label': 'بناء مشهد متعدد اللقطات',
        'commands': [
          {
            'type': 'add_shot',
            'params': {'id': 'ai_shot_1', 'name': 'الافتتاح', 'duration': 4.0},
          },
          {
            'type': 'enter_shot',
            'params': {'shotId': 'ai_shot_1'},
          },
          {
            'type': 'add_layer',
            'params': {
              'id': 's1_crystal',
              'name': 'بلورة اللقطة 1',
              'proceduralPreset': 'floating_crystal',
              'z': 80,
            },
          },
          {
            'type': 'set_camera_keyframe',
            'params': {'property': 'x', 'time': 2.0, 'value': 120.0},
          },
          {
            'type': 'exit_shot',
            'params': {},
          },
          {
            'type': 'add_shot',
            'params': {'id': 'ai_shot_2', 'name': 'الذروة', 'duration': 5.0},
          },
          {
            'type': 'add_layer',
            'params': {
              'shotId': 'ai_shot_2',
              'id': 's2_rings',
              'name': 'حلقات اللقطة 2',
              'proceduralPreset': 'neon_rings',
            },
          },
        ],
      }, source: 'mcp');

      expect(batchRes.ok, isTrue);
      expect(engine.activeShotId, isNull);
      expect(engine.project.shots.length, 2);
      expect(engine.project.findShot('ai_shot_1')!.layers.length, 1);
      expect(engine.project.findShot('ai_shot_1')!.camera.tracks.isNotEmpty, isTrue);
      expect(engine.project.findShot('ai_shot_2')!.startTime, closeTo(4.0, 0.01));
      expect(engine.project.findShot('ai_shot_2')!.layers.first.id, 's2_rings');

      // 2. Duplicate shot deep-clones with fresh IDs
      final dupRes = engine.execute('duplicate_shot', {'shotId': 'ai_shot_1'});
      expect(dupRes.ok, isTrue);
      final dupId = dupRes.data['shotId'] as String;
      final dupShot = engine.project.findShot(dupId)!;
      expect(dupShot.layers.length, 1);
      expect(dupShot.layers.first.id, isNot('s1_crystal'));
      expect(dupShot.startTime, closeTo(4.0, 0.01));

      // 3. Split shot creates two sequential shots preserving internal trimStart
      final splitRes = engine.execute('split_shot', {
        'shotId': 'ai_shot_2',
        'time': 6.0,
      });
      expect(splitRes.ok, isTrue);
      final leftShot = engine.project.findShot(splitRes.data['leftShotId'] as String)!;
      final rightShot = engine.project.findShot(splitRes.data['rightShotId'] as String)!;
      expect(leftShot.duration, closeTo(2.0, 0.01));
      expect(rightShot.startTime, closeTo(6.0, 0.01));
      expect(rightShot.duration, closeTo(3.0, 0.01));
      expect(rightShot.trimStart, closeTo(2.0, 0.01));

      // 4. Undo/redo rolls back split cleanly
      expect(engine.execute('undo', const {}).ok, isTrue);
      expect(engine.project.findShot('ai_shot_2')!.duration, closeTo(5.0, 0.01));
      expect(engine.execute('redo', const {}).ok, isTrue);
      expect(engine.project.findShot('ai_shot_2')!.duration, closeTo(2.0, 0.01));

      // 5. Pack master demo layers into a self-contained Shot
      final masterCount = engine.project.layers.length;
      expect(masterCount, greaterThan(0));
      final packRes = engine.execute('pack_layers_into_shot', {
        'name': 'مشهد مجمّع',
      });
      expect(packRes.ok, isTrue);
      expect(engine.project.layers, isEmpty);
      final packedShot = engine.project.findShot(packRes.data['shotId'] as String)!;
      expect(packedShot.layers.length, masterCount);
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
