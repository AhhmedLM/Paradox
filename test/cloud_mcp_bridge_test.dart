import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradox/core/commands/command_engine.dart';
import 'package:paradox/core/engine/sample_assets_generator.dart';
import 'package:paradox/core/models/media_asset.dart';
import 'package:paradox/core/models/paradox_project.dart';
import 'package:paradox/services/ai_automation_server.dart';
import 'package:paradox/services/cloud_mcp_bridge_service.dart';
import 'package:paradox/services/mcp_media_handler.dart';
import 'package:paradox/services/project_storage_service.dart';

final Uint8List _valid1x1Png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

void main() {
  group('MediaAsset & Audio Beat Analysis', () {
    test('MediaAsset serializes and deserializes remoteUrl, mimeType, and sizeBytes cleanly', () {
      const asset = MediaAsset(
        id: 'asset_cloud_1',
        name: 'خلفية سحابية',
        type: MediaAssetType.image,
        filePath: '/tmp/paradox/bg.png',
        remoteUrl: 'https://relay.example.com/media/123?exp=999&sig=abc',
        mimeType: 'image/png',
        sizeBytes: 42000,
        width: 1280,
        height: 720,
      );

      final roundTrip = MediaAsset.fromJson(asset.toJson());
      expect(roundTrip.id, asset.id);
      expect(roundTrip.remoteUrl, asset.remoteUrl);
      expect(roundTrip.mimeType, 'image/png');
      expect(roundTrip.sizeBytes, 42000);
      expect(roundTrip.filePath, '/tmp/paradox/bg.png');
    });

    test('analyze_audio_beats extracts beat timestamps and estimated BPM from waveform', () {
      final engine = CommandEngine(
        initialProject: ParadoxProject.createDemoProject(),
      );

      final res = engine.execute(
        'analyze_audio_beats',
        {'assetId': 'asset_audio_pulse', 'sensitivity': 0.65},
        source: 'mcp',
        recordUndo: false,
      );

      expect(res.ok, isTrue);
      expect(res.data['assetId'], 'asset_audio_pulse');
      expect(res.data['beatCount'] as int, greaterThanOrEqualTo(4));
      final beats = res.data['beats'] as List<dynamic>;
      expect(beats.first, containsPair('time', isA<double>()));
      expect(beats.first, containsPair('strength', isA<double>()));
      expect(res.data['estimatedBpm'], isNotNull);
    });

    test('CloudMcpBridgeService normalizes user-pasted URLs including /mcp suffix', () {
      final norm1 = CloudMcpBridgeService.normalizeServerUrls(
        'https://paradox-mcp-123.a.run.app/mcp/',
      );
      expect(norm1.httpBaseUrl, 'https://paradox-mcp-123.a.run.app');
      expect(norm1.wsUri.toString(), 'wss://paradox-mcp-123.a.run.app/ws/tablet');

      final norm2 = CloudMcpBridgeService.normalizeServerUrls(
        'paradox-mcp-123.a.run.app',
      );
      expect(norm2.httpBaseUrl, 'https://paradox-mcp-123.a.run.app');
      expect(norm2.wsUri.toString(), 'wss://paradox-mcp-123.a.run.app/ws/tablet');
    });
  });

  group('McpMediaHandler Local & Multimodal Tools', () {
    test('import_asset_from_url saves PNG & WAV to ParadoxMedia without Base64 in JSON', () async {
      final tempDir = await Directory.systemTemp.createTemp('paradox_media_test_');
      final wavBytes = SampleAssetsGenerator.generateProceduralWav(
        'cinematic_pulse_wav',
        durationSeconds: 2.0,
      );

      final mockCdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      mockCdn.listen((req) async {
        if (req.uri.path == '/hero.png') {
          req.response.headers.contentType = ContentType('image', 'png');
          req.response.add(_valid1x1Png);
        } else if (req.uri.path == '/beat.wav') {
          req.response.headers.contentType = ContentType('audio', 'wav');
          req.response.add(wavBytes);
        } else {
          req.response.statusCode = HttpStatus.notFound;
        }
        await req.response.close();
      });

      addTearDown(() async {
        await mockCdn.close(force: true);
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final storage = ProjectStorageService(overrideBaseDirectory: tempDir);
      final engine = CommandEngine(
        initialProject: ParadoxProject.createBlankProject(),
      );
      final handler = McpMediaHandler(
        commandEngine: engine,
        storageService: storage,
      );

      final imgRes = await handler.executeTool('import_asset_from_url', {
        'url': 'http://127.0.0.1:${mockCdn.port}/hero.png',
        'name': 'بطل المشهد',
        'addToScene': true,
        'x': 50,
        'y': -20,
        'z': 120,
      });
      expect(imgRes.isError, isFalse);
      final imgPayload = jsonDecode(imgRes.content.first['text'] as String)
          as Map<String, dynamic>;
      expect(imgPayload['type'], 'image');
      expect(File(imgPayload['filePath'] as String).existsSync(), isTrue);
      expect(imgPayload['layerId'], isNotNull);

      final audRes = await handler.executeTool('import_asset_from_url', {
        'url': 'http://127.0.0.1:${mockCdn.port}/beat.wav',
        'name': 'إيقاع مستورد',
        'addToScene': true,
        'startTime': 1.0,
      });
      expect(audRes.isError, isFalse);
      final audPayload = jsonDecode(audRes.content.first['text'] as String)
          as Map<String, dynamic>;
      expect(audPayload['type'], 'audio');
      expect((audPayload['durationSeconds'] as num).toDouble(), closeTo(2.0, 0.2));
      expect(File(audPayload['filePath'] as String).existsSync(), isTrue);
      expect(audPayload['clipId'], isNotNull);

      final exportedJson = engine.project.toPrettyJson();
      expect(exportedJson.contains('embeddedBase64'), isFalse);
      expect(exportedJson.contains('http://127.0.0.1:${mockCdn.port}/hero.png'), isTrue);
    });
  });

  group('End-to-End Dart CloudMcpBridgeService <-> Cloud Run Node Relay', () {
    test('Full Gemini Task Mode OAuth 2.1 + MCP + Audio Upload + Image Import flow', () async {
      final relayScript = File('cloud_mcp_relay/src/server.js');
      if (!relayScript.existsSync()) {
        fail('Missing cloud_mcp_relay/src/server.js from repo root');
      }

      final tempDir = await Directory.systemTemp.createTemp('paradox_e2e_');
      final relayMediaDir = Directory('${tempDir.path}/relay_media');
      await relayMediaDir.create(recursive: true);

      // Reserve an ephemeral free TCP port
      final probeSocket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = probeSocket.port;
      await probeSocket.close();

      final relayProc = await Process.start(
        'node',
        [relayScript.path],
        environment: {
          'PORT': '$port',
          'SIGNING_SECRET': 'e2e_signing_secret_paradox_25d',
          'MEDIA_DIR': relayMediaDir.path,
        },
      );

      final storage = ProjectStorageService(overrideBaseDirectory: tempDir);
      final engine = CommandEngine(
        initialProject: ParadoxProject.createDemoProject(),
      );
      final mediaHandler = McpMediaHandler(
        commandEngine: engine,
        storageService: storage,
      );
      final aiServer = AiAutomationServer(
        commandEngine: engine,
        mediaHandler: mediaHandler,
      );
      final bridge = CloudMcpBridgeService(
        aiServer: aiServer,
        storageService: storage,
        projectNameProvider: () => engine.project.name,
      );

      final httpClient = HttpClient();
      addTearDown(() async {
        httpClient.close(force: true);
        await bridge.dispose();
        await aiServer.stop();
        relayProc.kill(ProcessSignal.sigterm);
        await relayProc.exitCode.timeout(
          const Duration(seconds: 3),
          onTimeout: () {
            relayProc.kill(ProcessSignal.sigkill);
            return -1;
          },
        );
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final relayBase = 'http://127.0.0.1:$port';
      await _waitForRelayHealth(httpClient, relayBase);

      // 1. Connect Paradox tablet bridge over WebSocket -> receive 6-digit pairingCode
      final connected = await bridge.connect(relayBase);
      expect(connected, isTrue);
      expect(bridge.isConnected, isTrue);
      expect(bridge.pairingCode, matches(RegExp(r'^\d{6}$')));

      // 2. Gemini DCR registration
      const redirectUri = 'https://gemini.google.com/oauth/callback';
      final dcrRes = await _postJson(httpClient, '$relayBase/oauth/register', {
        'client_name': 'Gemini Task Mode E2E',
        'redirect_uris': [redirectUri],
        'token_endpoint_auth_method': 'none',
      });
      final clientId = dcrRes['client_id'] as String;
      expect(clientId, startsWith('dcr_'));

      // 3. OAuth 2.1 + PKCE S256 consent & token exchange
      const codeVerifier = 'paradox-e2e-pkce-code-verifier-value-0123456789';
      final codeChallenge = await _pkceChallengeViaNode(codeVerifier);

      final authReq = await httpClient.postUrl(Uri.parse('$relayBase/oauth/authorize'));
      authReq.followRedirects = false;
      authReq.headers.contentType = ContentType('application', 'x-www-form-urlencoded');
      authReq.write(
        Uri(
          queryParameters: {
            'client_id': clientId,
            'redirect_uri': redirectUri,
            'response_type': 'code',
            'state': 'e2e_state',
            'code_challenge': codeChallenge,
            'code_challenge_method': 'S256',
            'pairing_code': bridge.pairingCode!,
          },
        ).query,
      );
      final authResp = await authReq.close();
      await authResp.drain<void>();
      expect(authResp.statusCode, 302);
      final callbackUri = Uri.parse(authResp.headers.value('location')!);
      final authCode = callbackUri.queryParameters['code']!;

      final tokenReq = await httpClient.postUrl(Uri.parse('$relayBase/oauth/token'));
      tokenReq.headers.contentType = ContentType('application', 'x-www-form-urlencoded');
      tokenReq.write(
        Uri(
          queryParameters: {
            'grant_type': 'authorization_code',
            'code': authCode,
            'redirect_uri': redirectUri,
            'client_id': clientId,
            'code_verifier': codeVerifier,
          },
        ).query,
      );
      final tokenResp = await tokenReq.close();
      expect(tokenResp.statusCode, 200);
      final tokens = jsonDecode(await utf8.decodeStream(tokenResp)) as Map<String, dynamic>;
      final accessToken = tokens['access_token'] as String;

      // 4. Call MCP tools/call -> add_layer over Cloud Run WebSocket to live Dart engine
      final addLayerRpc = await _postJson(
        httpClient,
        '$relayBase/mcp',
        {
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'tools/call',
          'params': {
            'name': 'add_layer',
            'arguments': {
              'id': 'cloud_layer_e2e',
              'name': 'طبقة سحابية حية',
              'proceduralPreset': 'floating_crystal',
              'z': 180,
            },
          },
        },
        bearerToken: accessToken,
      );
      expect(addLayerRpc['result']['isError'], isFalse);
      expect(engine.project.findLayer('cloud_layer_e2e'), isNotNull);

      // 5. Call get_asset_media_url on audio asset -> tablet uploads WAV to Cloud Run & returns signed URL + inline audio
      final audioRpc = await _postJson(
        httpClient,
        '$relayBase/mcp',
        {
          'jsonrpc': '2.0',
          'id': 2,
          'method': 'tools/call',
          'params': {
            'name': 'get_asset_media_url',
            'arguments': {
              'assetId': 'asset_audio_pulse',
              'includeInlineAudio': true,
            },
          },
        },
        bearerToken: accessToken,
      );
      final audioContent = audioRpc['result']['content'] as List<dynamic>;
      final audioMeta = jsonDecode(audioContent[0]['text'] as String) as Map<String, dynamic>;
      expect(audioMeta['ok'], isTrue);
      expect(audioMeta['mimeType'], 'audio/wav');
      final signedAudioUrl = audioMeta['url'] as String;
      expect(signedAudioUrl, contains('/media/'));
      expect(audioContent[1]['type'], 'audio');
      expect(audioContent[1]['mimeType'], 'audio/wav');

      // Download WAV via signed URL -> verify valid RIFF WAVE header
      final dlReq = await httpClient.getUrl(Uri.parse(signedAudioUrl));
      final dlResp = await dlReq.close();
      expect(dlResp.statusCode, 200);
      final dlBytes = await dlResp.fold<List<int>>([], (acc, c) => acc..addAll(c));
      expect(String.fromCharCodes(dlBytes.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(dlBytes.sublist(8, 12)), 'WAVE');

      // 6. Gemini uploads a generated PNG to /api/media/upload -> imports it into tablet via import_asset_from_url
      final uploadedImg = await _postJson(
        httpClient,
        '$relayBase/api/media/upload',
        {
          'filename': 'gemini_sprite.png',
          'mimeType': 'image/png',
          'base64': base64Encode(_valid1x1Png),
        },
        bearerToken: accessToken,
      );
      final signedImgUrl = uploadedImg['url'] as String;

      final importRpc = await _postJson(
        httpClient,
        '$relayBase/mcp',
        {
          'jsonrpc': '2.0',
          'id': 3,
          'method': 'tools/call',
          'params': {
            'name': 'import_asset_from_url',
            'arguments': {
              'id': 'gemini_asset_1',
              'name': 'صورة Gemini',
              'url': signedImgUrl,
              'addToScene': true,
              'z': 200,
            },
          },
        },
        bearerToken: accessToken,
      );
      expect(importRpc['result']['isError'], isFalse);
      final importedAsset = engine.project.findAsset('gemini_asset_1');
      expect(importedAsset, isNotNull);
      expect(importedAsset!.remoteUrl, signedImgUrl);
      expect(File(importedAsset.filePath!).readAsBytesSync(), _valid1x1Png);
      expect(bridge.cloudRequestCount, greaterThanOrEqualTo(3));
    });
  });
}

Future<void> _waitForRelayHealth(HttpClient client, String baseUrl) async {
  for (var i = 0; i < 40; i++) {
    try {
      final req = await client.getUrl(Uri.parse('$baseUrl/health'));
      final res = await req.close();
      await res.drain<void>();
      if (res.statusCode == 200) return;
    } catch (_) {}
    await Future<void>.delayed(const Duration(milliseconds: 75));
  }
  throw StateError('Node relay server did not become healthy at $baseUrl');
}

Future<Map<String, dynamic>> _postJson(
  HttpClient client,
  String url,
  Map<String, dynamic> payload, {
  String? bearerToken,
}) async {
  final req = await client.postUrl(Uri.parse(url));
  req.headers.contentType = ContentType.json;
  if (bearerToken != null) {
    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearerToken');
  }
  req.write(jsonEncode(payload));
  final res = await req.close();
  final raw = await utf8.decodeStream(res);
  expect(res.statusCode, inInclusiveRange(200, 299), reason: 'POST $url failed: $raw');
  return jsonDecode(raw) as Map<String, dynamic>;
}

Future<String> _pkceChallengeViaNode(String verifier) async {
  final res = await Process.run('node', [
    '-e',
    "const c=require('crypto');process.stdout.write(c.createHash('sha256').update(process.argv[1]).digest('base64url'));",
    verifier,
  ]);
  expect(res.exitCode, 0);
  return (res.stdout as String).trim();
}
