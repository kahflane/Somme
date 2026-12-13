import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// What a tool gave back: its text, and whether it was a refusal.
typedef ToolAnswer = ({bool failed, String text});

/// A stand-in for an agent like Claude Code: it speaks MCP to Somme over the
/// socket in the test's own folder, the way `Somme --mcp` passes it on.
class FakeAgent {
  FakeAgent._(this._out, this._leave);
  final IOSink _out;
  final Future<void> Function() _leave;
  final _waiting = <int, Completer<Map<String, dynamic>>>{};
  int _next = 1;

  /// Connects to the Somme that keeps its data in [dataDir] and says hello.
  static Future<FakeAgent> connect(String dataDir, {String name = 'test-agent'}) async {
    final socket = await Socket.connect(InternetAddress('$dataDir/agents/mcp.sock', type: InternetAddressType.unix), 0);
    final agent = FakeAgent._(socket, () async {
      await socket.flush();
      socket.destroy();
    });
    await agent._hello(socket.cast<List<int>>(), name);
    return agent;
  }

  /// Talks through a started `Somme --mcp`, as Claude Code does.
  static Future<FakeAgent> over(Process bridge, {String name = 'bridge-agent'}) async {
    final agent = FakeAgent._(bridge.stdin, () => bridge.stdin.close());
    await agent._hello(bridge.stdout, name).timeout(const Duration(seconds: 20));
    return agent;
  }

  Future<void> _hello(Stream<List<int>> from, String name) async {
    from.transform(utf8.decoder).transform(const LineSplitter()).listen(_on, onError: (_) {});
    await _ask('initialize', {
      'protocolVersion': '2025-06-18',
      'capabilities': <String, Object?>{},
      'clientInfo': {'name': name, 'version': '1.0'},
    });
    _send({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
  }

  void _on(String line) {
    if (line.trim().isEmpty) return;
    final message = jsonDecode(line) as Map<String, dynamic>;
    final id = message['id'];
    if (id is int) _waiting.remove(id)?.complete(message);
  }

  void _send(Map<String, Object?> message) => _out.write('${jsonEncode(message)}\n');

  Future<Map<String, dynamic>> _ask(String method, Map<String, Object?> params) {
    final id = _next++;
    final answer = Completer<Map<String, dynamic>>();
    _waiting[id] = answer;
    _send({'jsonrpc': '2.0', 'id': id, 'method': method, 'params': params});
    return answer.future;
  }

  /// The names of the tools Somme offers.
  Future<List<String>> tools() async {
    final answer = await _ask('tools/list', {});
    return [for (final tool in (answer['result'] as Map)['tools'] as List) (tool as Map)['name'] as String];
  }

  /// Calls one tool, like `run_script`.
  Future<ToolAnswer> call(String tool, Map<String, Object?> args) async {
    final answer = await _ask('tools/call', {'name': tool, 'arguments': args});
    final result = (answer['result'] as Map?) ?? const {};
    final text = [for (final part in (result['content'] as List?) ?? const []) (part as Map)['text']].join('\n');
    return (failed: result['isError'] == true || answer['error'] != null, text: text);
  }

  Future<void> close() => _leave();
}
