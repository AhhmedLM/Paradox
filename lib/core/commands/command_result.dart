/// Structured result returned by [CommandEngine] for both UI callers and
/// external AI agents (HTTP / MCP).
class CommandResult {
  const CommandResult({
    required this.ok,
    required this.commandType,
    required this.stateVersion,
    required this.message,
    this.data = const {},
    this.errorCode,
  });

  final bool ok;
  final String commandType;
  final int stateVersion;
  final String message;
  final Map<String, dynamic> data;
  final String? errorCode;

  factory CommandResult.success({
    required String commandType,
    required int stateVersion,
    required String message,
    Map<String, dynamic> data = const {},
  }) =>
      CommandResult(
        ok: true,
        commandType: commandType,
        stateVersion: stateVersion,
        message: message,
        data: data,
      );

  factory CommandResult.failure({
    required String commandType,
    required int stateVersion,
    required String errorCode,
    required String message,
  }) =>
      CommandResult(
        ok: false,
        commandType: commandType,
        stateVersion: stateVersion,
        message: message,
        errorCode: errorCode,
      );

  Map<String, dynamic> toJson() => {
        'ok': ok,
        'command': commandType,
        'stateVersion': stateVersion,
        'message': message,
        if (errorCode != null) 'errorCode': errorCode,
        if (data.isNotEmpty) 'data': data,
      };
}

/// Audit entry recorded for every human or AI command executed in Paradox.
class CommandLogEntry {
  const CommandLogEntry({
    required this.timestamp,
    required this.source,
    required this.commandType,
    required this.ok,
    required this.summary,
    this.params = const {},
  });

  final DateTime timestamp;

  /// `'ui'`, `'stylus'`, `'ai_console'`, `'http'`, or `'mcp'`.
  final String source;
  final String commandType;
  final bool ok;
  final String summary;
  final Map<String, dynamic> params;

  Map<String, dynamic> toJson() => {
        'timestamp': timestamp.toIso8601String(),
        'source': source,
        'command': commandType,
        'ok': ok,
        'summary': summary,
      };
}
