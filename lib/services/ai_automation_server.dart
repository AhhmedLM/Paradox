import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/commands/command_engine.dart';
import '../core/commands/command_schema.dart';
import 'mcp_media_handler.dart';

/// Embedded local HTTP + Model Context Protocol (MCP JSON-RPC 2.0) server
/// allowing external AI agents to inspect and control Paradox in real time.
///
/// Endpoints:
/// - `GET  /health`           Server & stateVersion status
/// - `GET  /api/v1/project`   Full project JSON (`?evaluateAt=1.5` optional)
/// - `GET  /api/v1/schema`    Machine-readable command & MCP schema
/// - `GET  /api/v1/assets/:id` Raw binary image/audio stream for local agents
/// - `POST /api/v1/commands`  Execute single command or `{ "commands": [...] }`
/// - `POST /mcp`              Standard MCP Streamable HTTP JSON-RPC 2.0 endpoint
/// - `GET  /api/v1/events`    SSE live event stream on scene updates
class AiAutomationServer {
  AiAutomationServer({
    required this.commandEngine,
    this.mediaHandler,
    this.onStatusChanged,
  });

  final CommandEngine commandEngine;
  final McpMediaHandler? mediaHandler;
  final void Function()? onStatusChanged;

  HttpServer? _server;
  String _host = '127.0.0.1';
  int _port = 7420;
  int _requestCount = 0;
  String? _lastError;
  final List<HttpResponse> _sseClients = [];

  bool get isRunning => _server != null;
  String get host => _host;
  int get port => _port;
  int get requestCount => _requestCount;
  String? get lastError => _lastError;
  String get baseUrl => 'http://$_host:$_port';
  String get mcpEndpoint => '$baseUrl/mcp';

  Future<bool> start({
    int port = 7420,
    bool allowLanConnections = false,
  }) async {
    await stop();
    _host = allowLanConnections ? '0.0.0.0' : '127.0.0.1';
    _port = port;
    _lastError = null;
    try {
      final address = allowLanConnections
          ? InternetAddress.anyIPv4
          : InternetAddress.loopbackIPv4;
      _server = await HttpServer.bind(address, port, shared: true);
      _port = _server!.port;
      _server!.listen(
        _handleRequest,
        onError: (Object err) {
          _lastError = err.toString();
          onStatusChanged?.call();
        },
      );
      onStatusChanged?.call();
      return true;
    } catch (e) {
      _lastError = 'تعذر تشغيل الخادم على المنفذ $port: $e';
      _server = null;
      onStatusChanged?.call();
      return false;
    }
  }

  Future<void> stop() async {
    for (final client in List<HttpResponse>.from(_sseClients)) {
      try {
        await client.close();
      } catch (_) {}
    }
    _sseClients.clear();
    final srv = _server;
    _server = null;
    if (srv != null) {
      await srv.close(force: true);
    }
    onStatusChanged?.call();
  }

  /// Broadcasts a scene update event to any connected SSE AI listeners.
  void broadcastStateEvent(String eventName, Map<String, dynamic> payload) {
    if (_sseClients.isEmpty) return;
    final frame = 'event: $eventName\ndata: ${jsonEncode(payload)}\n\n';
    final dead = <HttpResponse>[];
    for (final res in _sseClients) {
      try {
        res.write(frame);
      } catch (_) {
        dead.add(res);
      }
    }
    for (final d in dead) {
      _sseClients.remove(d);
    }
  }

  Future<void> _handleRequest(HttpRequest req) async {
    _requestCount++;
    _addCorsHeaders(req.response);

    if (req.method == 'OPTIONS') {
      req.response.statusCode = HttpStatus.noContent;
      await req.response.close();
      return;
    }

    final path = req.uri.path;
    try {
      if (req.method == 'GET' && path == '/health') {
        await _sendJson(req.response, {
          'ok': true,
          'server': ParadoxCommandSchema.serverName,
          'version': ParadoxCommandSchema.serverVersion,
          'projectId': commandEngine.project.id,
          'projectName': commandEngine.project.name,
          'stateVersion': commandEngine.stateVersion,
          'endpoints': {
            'project': '/api/v1/project',
            'schema': '/api/v1/schema',
            'assets': '/api/v1/assets/:id',
            'commands': '/api/v1/commands',
            'mcp': '/mcp',
            'events': '/api/v1/events',
          },
        });
      } else if (req.method == 'GET' && path == '/api/v1/schema') {
        await _sendJson(req.response, {
          'protocolVersion': ParadoxCommandSchema.protocolVersion,
          'server': ParadoxCommandSchema.serverName,
          'tools': ParadoxCommandSchema.mcpTools(),
        });
      } else if (req.method == 'GET' && path == '/api/v1/project') {
        final evalStr = req.uri.queryParameters['evaluateAt'];
        final evalAt = evalStr == null ? null : double.tryParse(evalStr);
        final res = commandEngine.execute(
          'get_project_state',
          {
            'evaluateAt': ?evalAt,
            'includeEmbeddedBytes':
                req.uri.queryParameters['includeEmbeddedBytes'] == 'true',
          },
          source: 'http',
          recordUndo: false,
        );
        await _sendJson(req.response, res.toJson());
      } else if (req.method == 'GET' && path.startsWith('/api/v1/assets/')) {
        await _handleAssetDownload(req, path.substring('/api/v1/assets/'.length));
      } else if (req.method == 'POST' && path == '/api/v1/commands') {
        final body = await _readJsonBody(req);
        if (body == null) {
          await _sendJson(
            req.response,
            {'ok': false, 'error': 'Invalid JSON request body'},
            statusCode: HttpStatus.badRequest,
          );
          return;
        }
        final result = body.containsKey('commands')
            ? commandEngine.execute('batch', body, source: 'http')
            : commandEngine.execute(
                (body['type'] ?? body['command'] ?? '').toString(),
                (body['params'] as Map<String, dynamic>?) ?? const {},
                source: 'http',
              );
        await _sendJson(
          req.response,
          result.toJson(),
          statusCode: result.ok ? HttpStatus.ok : HttpStatus.unprocessableEntity,
        );
      } else if (path == '/mcp') {
        if (req.method == 'DELETE') {
          req.response.statusCode = HttpStatus.noContent;
          await req.response.close();
        } else if (req.method == 'POST') {
          await _handleMcpHttp(req);
        } else {
          await _sendJson(
            req.response,
            {'ok': false, 'error': 'Method not allowed on /mcp'},
            statusCode: HttpStatus.methodNotAllowed,
          );
        }
      } else if (req.method == 'GET' && path == '/api/v1/events') {
        req.response.headers
          ..contentType = ContentType('text', 'event-stream', charset: 'utf-8')
          ..set('Cache-Control', 'no-cache')
          ..set('Connection', 'keep-alive');
        req.response.write(
          'event: connected\ndata: ${jsonEncode({
            'projectId': commandEngine.project.id,
            'stateVersion': commandEngine.stateVersion,
          })}\n\n',
        );
        _sseClients.add(req.response);
        req.response.done.whenComplete(() {
          _sseClients.remove(req.response);
        });
        return;
      } else {
        await _sendJson(
          req.response,
          {'ok': false, 'error': 'Not Found: $path'},
          statusCode: HttpStatus.notFound,
        );
      }
    } catch (e) {
      await _sendJson(
        req.response,
        {'ok': false, 'error': e.toString()},
        statusCode: HttpStatus.internalServerError,
      );
    } finally {
      onStatusChanged?.call();
    }
  }

  Future<void> _handleAssetDownload(HttpRequest req, String encodedId) async {
    final assetId = Uri.decodeComponent(encodedId);
    final asset = commandEngine.project.findAsset(assetId);
    final handler = mediaHandler;
    if (asset == null || handler == null) {
      await _sendJson(
        req.response,
        {'ok': false, 'error': 'Asset not found: $assetId'},
        statusCode: HttpStatus.notFound,
      );
      return;
    }

    final resolved = await handler.resolveAssetBinary(asset);
    if (resolved == null) {
      await _sendJson(
        req.response,
        {'ok': false, 'error': 'Asset binary unavailable: $assetId'},
        statusCode: HttpStatus.notFound,
      );
      return;
    }

    req.response.statusCode = HttpStatus.ok;
    req.response.headers
      ..contentType = ContentType.parse(resolved.mimeType)
      ..contentLength = resolved.bytes.length
      ..set('Content-Disposition', 'inline; filename="${resolved.filename}"');
    req.response.add(resolved.bytes);
    await req.response.close();
  }

  Future<void> _handleMcpHttp(HttpRequest req) async {
    final body = await _readJsonBody(req);
    if (body == null || body['jsonrpc'] != '2.0') {
      await _sendJson(
        req.response,
        {
          'jsonrpc': '2.0',
          'id': body?['id'],
          'error': {'code': -32600, 'message': 'Invalid JSON-RPC 2.0 request'},
        },
        statusCode: HttpStatus.badRequest,
      );
      return;
    }

    final incomingSession = req.headers.value('mcp-session-id');
    final sessionId =
        (incomingSession != null && incomingSession.trim().isNotEmpty)
            ? incomingSession.trim()
            : 'paradox_local_session';
    req.response.headers.set('Mcp-Session-Id', sessionId);

    final responseMap = await processMcpJsonRpc(body, countRequest: false);
    if (responseMap == null) {
      req.response.statusCode = HttpStatus.accepted;
      await req.response.close();
      return;
    }
    await _sendJson(req.response, responseMap);
  }

  /// Processes a single JSON-RPC 2.0 MCP message (shared by both the local
  /// Streamable HTTP endpoint and the Cloud Run WebSocket bridge).
  Future<Map<String, dynamic>?> processMcpJsonRpc(
    Map<String, dynamic> body, {
    CloudMediaUploader? cloudUploader,
    bool countRequest = true,
  }) async {
    if (countRequest) {
      _requestCount++;
      onStatusChanged?.call();
    }
    if (body['jsonrpc'] != '2.0') {
      return {
        'jsonrpc': '2.0',
        'id': body['id'],
        'error': {'code': -32600, 'message': 'Invalid JSON-RPC 2.0 request'},
      };
    }

    final id = body['id'];
    final method = (body['method'] ?? '').toString();
    final params =
        (body['params'] as Map<String, dynamic>?) ?? const <String, dynamic>{};

    switch (method) {
      case 'initialize':
        final clientProto = params['protocolVersion']?.toString();
        final negotiated = clientProto == '2025-06-18'
            ? '2025-06-18'
            : ParadoxCommandSchema.protocolVersion;
        return {
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'protocolVersion': negotiated,
            'capabilities': {
              'tools': {'listChanged': false},
              'resources': {'subscribe': false, 'listChanged': false},
            },
            'serverInfo': {
              'name': ParadoxCommandSchema.serverName,
              'version': ParadoxCommandSchema.serverVersion,
            },
          },
        };

      case 'notifications/initialized':
        return null;

      case 'ping':
        return {'jsonrpc': '2.0', 'id': id, 'result': <String, dynamic>{}};

      case 'tools/list':
        return {
          'jsonrpc': '2.0',
          'id': id,
          'result': {'tools': ParadoxCommandSchema.mcpTools()},
        };

      case 'tools/call':
        final toolName = (params['name'] ?? '').toString();
        final args =
            (params['arguments'] as Map<String, dynamic>?) ?? const {};

        final handler = mediaHandler;
        if (handler != null && handler.handlesTool(toolName)) {
          final mediaResult = await handler.executeTool(
            toolName,
            args,
            cloudUploader: cloudUploader,
          );
          return {
            'jsonrpc': '2.0',
            'id': id,
            'result': {
              'isError': mediaResult.isError,
              'content': mediaResult.content,
            },
          };
        }

        final cmdResult = commandEngine.execute(
          toolName,
          args,
          source: 'mcp',
        );
        return {
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'isError': !cmdResult.ok,
            'content': [
              {
                'type': 'text',
                'text': const JsonEncoder.withIndent('  ')
                    .convert(cmdResult.toJson()),
              },
            ],
          },
        };

      case 'resources/list':
        return {
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'resources': [
              {
                'uri': 'paradox://project/current',
                'name': 'Current Paradox 2.5D Project',
                'mimeType': 'application/json',
              },
              {
                'uri': 'paradox://project/schema',
                'name': 'Paradox Command & Scene Schema',
                'mimeType': 'application/json',
              },
            ],
          },
        };

      case 'resources/read':
        final uri = (params['uri'] ?? '').toString();
        if (uri == 'paradox://project/current') {
          return {
            'jsonrpc': '2.0',
            'id': id,
            'result': {
              'contents': [
                {
                  'uri': uri,
                  'mimeType': 'application/json',
                  'text': commandEngine.project.toPrettyJson(),
                },
              ],
            },
          };
        }
        if (uri == 'paradox://project/schema') {
          return {
            'jsonrpc': '2.0',
            'id': id,
            'result': {
              'contents': [
                {
                  'uri': uri,
                  'mimeType': 'application/json',
                  'text': jsonEncode(ParadoxCommandSchema.mcpTools()),
                },
              ],
            },
          };
        }
        return {
          'jsonrpc': '2.0',
          'id': id,
          'error': {'code': -32602, 'message': 'Unknown resource URI: $uri'},
        };

      default:
        return {
          'jsonrpc': '2.0',
          'id': id,
          'error': {'code': -32601, 'message': 'Method not found: $method'},
        };
    }
  }

  Future<Map<String, dynamic>?> _readJsonBody(HttpRequest req) async {
    try {
      final raw = await utf8.decoder.bind(req).join();
      if (raw.trim().isEmpty) return <String, dynamic>{};
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  void _addCorsHeaders(HttpResponse res) {
    res.headers
      ..set('Access-Control-Allow-Origin', '*')
      ..set('Access-Control-Allow-Methods', 'GET, POST, DELETE, OPTIONS')
      ..set(
        'Access-Control-Allow-Headers',
        'Content-Type, Authorization, Mcp-Session-Id',
      )
      ..set('Access-Control-Expose-Headers', 'Mcp-Session-Id');
  }

  Future<void> _sendJson(
    HttpResponse res,
    Map<String, dynamic> body, {
    int statusCode = HttpStatus.ok,
  }) async {
    res.statusCode = statusCode;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
    await res.close();
  }
}
