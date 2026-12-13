import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'ai_automation_server.dart';
import 'mcp_media_handler.dart';
import 'project_storage_service.dart';

enum CloudBridgeState {
  disconnected('غير متصل'),
  connecting('جارٍ الاتصال...'),
  connected('متصل بالسحابة'),
  reconnecting('إعادة الاتصال...'),
  error('خطأ في الاتصال');

  const CloudBridgeState(this.labelAr);
  final String labelAr;
}

/// Maintains an outbound WebSocket tunnel from the Paradox Android tablet
/// to the user's Google Cloud Run MCP relay so Gemini Task Mode can control the
/// live scene and exchange images/audio over HTTPS + OAuth 2.1.
class CloudMcpBridgeService {
  CloudMcpBridgeService({
    required this.aiServer,
    required this.storageService,
    this.projectNameProvider,
    this.onStatusChanged,
    this.httpClientFactory,
  });

  final AiAutomationServer aiServer;
  final ProjectStorageService storageService;
  final String Function()? projectNameProvider;
  final void Function()? onStatusChanged;
  final HttpClient Function()? httpClientFactory;

  CloudBridgeState _state = CloudBridgeState.disconnected;
  String _serverUrl = '';
  Uri? _wsUri;
  String _deviceId = '';
  String? _pairingCode;
  String? _tabletToken;
  String? _mcpUrl;
  String? _mediaUploadUrl;
  String? _lastError;
  int _cloudRequestCount = 0;

  WebSocket? _socket;
  StreamSubscription<dynamic>? _socketSub;
  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;
  bool _intentionalDisconnect = false;
  bool _disposed = false;
  String? _preferredPin;
  Completer<bool>? _registerCompleter;

  CloudBridgeState get state => _state;
  bool get isConnected => _state == CloudBridgeState.connected;
  bool get isConnecting =>
      _state == CloudBridgeState.connecting ||
      _state == CloudBridgeState.reconnecting;
  String get serverUrl => _serverUrl;
  String get mcpUrl =>
      _mcpUrl ?? (_serverUrl.isNotEmpty ? '$_serverUrl/mcp' : '');
  String? get pairingCode => _pairingCode;
  String? get formattedPairingCode {
    final code = _pairingCode;
    if (code == null || code.length != 6) return code;
    return '${code.substring(0, 3)} ${code.substring(3)}';
  }

  String get deviceId => _deviceId;
  String? get lastError => _lastError;
  int get cloudRequestCount => _cloudRequestCount;

  /// Normalizes a user-pasted Cloud Run URL (even if `/mcp` was appended) into
  /// clean HTTP(S) base URL + `/ws/tablet` WebSocket URI.
  static ({String httpBaseUrl, Uri wsUri}) normalizeServerUrls(String rawUrl) {
    var trimmed = rawUrl.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('يرجى إدخال رابط خادم Cloud Run.');
    }
    if (!trimmed.contains('://')) {
      final isLocal = trimmed.startsWith('127.0.0.1') ||
          trimmed.startsWith('localhost') ||
          trimmed.startsWith('10.') ||
          trimmed.startsWith('192.168.');
      trimmed = '${isLocal ? 'http' : 'https'}://$trimmed';
    }

    var parsed = Uri.parse(trimmed);
    if (!parsed.hasAuthority || parsed.host.isEmpty) {
      throw const FormatException('رابط الخادم غير صالح.');
    }

    String httpScheme;
    if (parsed.scheme == 'wss' || parsed.scheme == 'https') {
      httpScheme = 'https';
    } else if (parsed.scheme == 'ws' || parsed.scheme == 'http') {
      httpScheme = 'http';
    } else {
      throw FormatException('بروتوكول غير مدعوم: ${parsed.scheme}');
    }

    var path = parsed.path.replaceAll(RegExp(r'/+$'), '');
    if (path.endsWith('/mcp')) {
      path = path.substring(0, path.length - '/mcp'.length);
    } else if (path.endsWith('/ws/tablet')) {
      path = path.substring(0, path.length - '/ws/tablet'.length);
    }
    path = path.replaceAll(RegExp(r'/+$'), '');

    final baseUri = Uri(
      scheme: httpScheme,
      host: parsed.host,
      port: parsed.hasPort ? parsed.port : null,
      path: path,
    );
    final wsUri = Uri(
      scheme: httpScheme == 'https' ? 'wss' : 'ws',
      host: parsed.host,
      port: parsed.hasPort ? parsed.port : null,
      path: '$path/ws/tablet',
    );

    return (httpBaseUrl: baseUri.toString(), wsUri: wsUri);
  }

  Future<void> loadSavedConfig() async {
    try {
      final dir = await storageService.getProjectsDirectory();
      final cfgFile = File(p.join(dir.path, '.cloud_mcp_config.json'));
      if (await cfgFile.exists()) {
        final raw = await cfgFile.readAsString(encoding: utf8);
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          final savedUrl = (decoded['serverUrl'] as String?)?.trim() ?? '';
          final savedDevice = (decoded['deviceId'] as String?)?.trim() ?? '';
          if (savedUrl.isNotEmpty) _serverUrl = savedUrl;
          if (savedDevice.isNotEmpty) _deviceId = savedDevice;
        }
      }
    } catch (_) {}

    if (_deviceId.isEmpty) {
      _deviceId = 'tablet_${DateTime.now().millisecondsSinceEpoch}';
    }
    _notify();
  }

  Future<void> _saveConfig() async {
    try {
      final dir = await storageService.getProjectsDirectory();
      final cfgFile = File(p.join(dir.path, '.cloud_mcp_config.json'));
      await cfgFile.writeAsString(
        jsonEncode({
          'serverUrl': _serverUrl,
          'deviceId': _deviceId,
        }),
        encoding: utf8,
      );
    } catch (_) {}
  }

  Future<bool> connect(
    String rawServerUrl, {
    String? preferredPin,
  }) async {
    if (_disposed) return false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _intentionalDisconnect = false;
    _preferredPin = preferredPin;

    late final ({String httpBaseUrl, Uri wsUri}) normalized;
    try {
      normalized = normalizeServerUrls(rawServerUrl);
    } catch (e) {
      _lastError = e is FormatException ? e.message : e.toString();
      _state = CloudBridgeState.error;
      _notify();
      return false;
    }

    await _closeSocketOnly();

    if (_deviceId.isEmpty) {
      _deviceId = 'tablet_${DateTime.now().millisecondsSinceEpoch}';
    }
    _serverUrl = normalized.httpBaseUrl;
    _wsUri = normalized.wsUri;
    _lastError = null;
    _pairingCode = null;
    _tabletToken = null;
    _reconnectAttempts = 0;
    _state = CloudBridgeState.connecting;
    _notify();

    await _saveConfig();
    return _openSocket();
  }

  Future<bool> _openSocket() async {
    final wsUri = _wsUri;
    if (wsUri == null || _disposed || _intentionalDisconnect) return false;

    final completer = Completer<bool>();
    _registerCompleter = completer;

    try {
      final ws = await WebSocket.connect(wsUri.toString())
          .timeout(const Duration(seconds: 15));
      if (_disposed || _intentionalDisconnect) {
        await ws.close();
        if (!completer.isCompleted) completer.complete(false);
        return false;
      }

      ws.pingInterval = const Duration(seconds: 25);
      _socket = ws;

      _socketSub = ws.listen(
        (data) => _handleSocketMessage(ws, data),
        onError: (Object err) {
          _lastError = 'انقطع الاتصال السحابي: $err';
          if (!completer.isCompleted) completer.complete(false);
          _handleSocketClosed(ws);
        },
        onDone: () {
          if (!completer.isCompleted) completer.complete(false);
          _handleSocketClosed(ws);
        },
        cancelOnError: false,
      );

      ws.add(
        jsonEncode({
          'type': 'register',
          'deviceId': _deviceId,
          'deviceName': 'Paradox Tablet',
          'projectName': projectNameProvider?.call() ?? 'مشروع Paradox',
          if (_preferredPin != null) 'preferredPin': _preferredPin,
        }),
      );

      return await completer.future.timeout(
        const Duration(seconds: 15),
        onTimeout: () {
          _lastError = 'انتهت مهلة تسجيل التابلت مع خادم Cloud Run.';
          _state = CloudBridgeState.error;
          _notify();
          return false;
        },
      );
    } catch (e) {
      _lastError = 'تعذر الاتصال بخادم Cloud Run: $e';
      _state = CloudBridgeState.error;
      _notify();
      if (!completer.isCompleted) completer.complete(false);
      return false;
    }
  }

  void _handleSocketMessage(WebSocket ws, dynamic raw) {
    if (_socket != ws || raw is! String) return;
    Map<String, dynamic> msg;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      msg = decoded;
    } catch (_) {
      return;
    }

    final type = msg['type']?.toString();
    if (type == 'registered') {
      _pairingCode = msg['pairingCode']?.toString();
      _tabletToken = msg['tabletToken']?.toString();
      _mcpUrl = msg['mcpUrl']?.toString();
      _mediaUploadUrl = msg['mediaUploadUrl']?.toString();
      _lastError = null;
      _reconnectAttempts = 0;
      _state = CloudBridgeState.connected;
      _notify();
      if (_registerCompleter != null && !_registerCompleter!.isCompleted) {
        _registerCompleter!.complete(true);
      }
      return;
    }

    if (type == 'mcp_request') {
      unawaited(_processIncomingMcpRequest(ws, msg));
    }
  }

  Future<void> _processIncomingMcpRequest(
    WebSocket ws,
    Map<String, dynamic> msg,
  ) async {
    final reqId = msg['reqId']?.toString() ?? '';
    final payload =
        (msg['payload'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
    _cloudRequestCount++;
    _notify();

    Map<String, dynamic> responsePayload;
    try {
      final res = await aiServer.processMcpJsonRpc(
        payload,
        cloudUploader: uploadMediaBytes,
      );
      responsePayload = res ??
          {
            'jsonrpc': '2.0',
            'id': payload['id'],
            'result': <String, dynamic>{},
          };
    } catch (e) {
      responsePayload = {
        'jsonrpc': '2.0',
        'id': payload['id'],
        'error': {'code': -32603, 'message': e.toString()},
      };
    }

    if (_socket == ws && !_disposed && !_intentionalDisconnect) {
      try {
        ws.add(
          jsonEncode({
            'type': 'mcp_response',
            'reqId': reqId,
            'payload': responsePayload,
          }),
        );
      } catch (_) {}
    }
  }

  void _handleSocketClosed(WebSocket ws) {
    if (_socket != ws) return;
    _socket = null;
    _socketSub = null;
    _pairingCode = null;
    _tabletToken = null;

    if (_disposed || _intentionalDisconnect) {
      _state = CloudBridgeState.disconnected;
      _notify();
      return;
    }

    _state = CloudBridgeState.reconnecting;
    _notify();
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_disposed || _intentionalDisconnect || _wsUri == null) return;
    _reconnectTimer?.cancel();
    final delaySec = math.min(30, 2 << math.min(4, _reconnectAttempts));
    _reconnectAttempts++;
    _reconnectTimer = Timer(Duration(seconds: delaySec), () {
      if (!_disposed && !_intentionalDisconnect) {
        unawaited(_openSocket());
      }
    });
  }

  /// Uploads binary image or audio bytes to Cloud Run `/api/media/upload`
  /// and returns a temporary HMAC-signed HTTPS URL for Gemini Task Mode.
  Future<CloudUploadedMedia> uploadMediaBytes(
    Uint8List bytes, {
    required String filename,
    required String mimeType,
  }) async {
    final uploadUrl = _mediaUploadUrl ??
        (_serverUrl.isNotEmpty ? '$_serverUrl/api/media/upload' : null);
    final token = _tabletToken;
    if (uploadUrl == null || token == null || token.isEmpty) {
      throw StateError('الخادم السحابي غير متصل أو لا يملك تصريح رفع الوسائط.');
    }

    final client = httpClientFactory?.call() ?? HttpClient();
    client.connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await client.postUrl(Uri.parse(uploadUrl));
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      req.headers.contentType = ContentType.parse(mimeType);
      req.headers.set('X-Filename', filename);
      req.contentLength = bytes.length;
      req.add(bytes);

      final res = await req.close();
      final bodyStr = await utf8.decodeStream(res);
      final decoded = jsonDecode(bodyStr);
      if (res.statusCode < 200 ||
          res.statusCode >= 300 ||
          decoded is! Map<String, dynamic> ||
          decoded['ok'] != true) {
        throw HttpException(
          'فشل رفع الوسائط (${res.statusCode}): $bodyStr',
        );
      }

      return CloudUploadedMedia(
        mediaId: decoded['mediaId'].toString(),
        url: decoded['url'].toString(),
        mimeType: decoded['mimeType']?.toString() ?? mimeType,
        sizeBytes: (decoded['sizeBytes'] as num?)?.toInt() ?? bytes.length,
        expiresAt: decoded['expiresAt']?.toString(),
      );
    } finally {
      client.close(force: true);
    }
  }

  void notifyProjectChanged(String projectName) {
    final ws = _socket;
    if (ws == null || _state != CloudBridgeState.connected) return;
    try {
      ws.add(
        jsonEncode({
          'type': 'project_event',
          'projectName': projectName,
        }),
      );
    } catch (_) {}
  }

  Future<void> disconnect() async {
    _intentionalDisconnect = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    await _closeSocketOnly();
    _pairingCode = null;
    _tabletToken = null;
    _lastError = null;
    _state = CloudBridgeState.disconnected;
    _notify();
  }

  Future<void> _closeSocketOnly() async {
    final sub = _socketSub;
    _socketSub = null;
    final ws = _socket;
    _socket = null;
    if (sub != null) {
      try {
        await sub.cancel();
      } catch (_) {}
    }
    if (ws != null) {
      try {
        await ws.close();
      } catch (_) {}
    }
  }

  void _notify() {
    if (!_disposed) {
      onStatusChanged?.call();
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    _intentionalDisconnect = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    await _closeSocketOnly();
  }
}
