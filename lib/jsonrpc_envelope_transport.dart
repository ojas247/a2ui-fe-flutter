// A2A types are only exposed under `package:genui_a2a/src/...` (not the public
// `genui_a2a.dart` barrel).
// ignore_for_file: implementation_imports

import 'dart:async';

import 'package:logging/logging.dart';
import 'package:genui_a2a/src/a2a/a2a.dart';

/// Same `X-A2A-Extensions` value [A2uiAgentConnector] uses for A2UI.
const String kA2uiExtensionHeader =
    'https://a2ui.org/a2a-extension/a2ui/v0.9';

/// [A2AClient] over SSE to `/run` (or similar), with JSON-RPC envelope fields
/// `appName`, `userId`, and `sessionId` merged into each POST body.
A2AClient createA2uiRunClient({
  required String url,
  required Logger? log,
  required String appName,
  required String userId,
  required String sessionId,
}) {
  return A2AClient(
    url: url,
    log: log,
    transport: JsonRpcEnvelopeTransport(
      inner: SseTransport(
        url: url,
        log: log,
        authHeaders: {'X-A2A-Extensions': kA2uiExtensionHeader},
      ),
      appName: appName,
      userId: userId,
      sessionId: sessionId,
    ),
  );
}

/// Wraps an A2A [Transport] and:
/// - Moves `params.message` to a top-level **`newMessage`** (sibling of
///   `params`), for `message/stream` and `message/send`.
/// - **`newMessage`** is only `{ "role", "parts" }`; each part is only
///   `{ "text" }` (A2A `kind` / `metadata` / ids are stripped).
/// - Merges **`appName`**, **`userId`**, **`sessionId`** into each JSON-RPC POST.
class JsonRpcEnvelopeTransport implements Transport {
  JsonRpcEnvelopeTransport({
    required Transport inner,
    required this.appName,
    required this.userId,
    required this.sessionId,
  }) : _inner = inner;

  final Transport _inner;
  final String appName;
  final String userId;
  final String sessionId;

  @override
  Map<String, String> get authHeaders => _inner.authHeaders;

  @override
  void close() => _inner.close();

  @override
  Future<Map<String, Object?>> get(
    String path, {
    Map<String, String> headers = const {},
  }) =>
      _inner.get(path, headers: headers);

  @override
  Future<Map<String, Object?>> send(
    Map<String, Object?> request, {
    String path = '',
    Map<String, String> headers = const {},
  }) =>
      _inner.send(_merge(request), path: path, headers: headers);

  @override
  Stream<Map<String, Object?>> sendStream(
    Map<String, Object?> request, {
    Map<String, String> headers = const {},
  }) =>
      _inner.sendStream(_merge(request), headers: headers);

  Map<String, Object?> _merge(Map<String, Object?> request) {
    final body = _hoistMessageToNewMessage(request);
    // Stable top-level key order for the wire JSON (jsonEncode preserves it).
    return <String, Object?>{
      if (body.containsKey('jsonrpc')) 'jsonrpc': body['jsonrpc'],
      if (body.containsKey('method')) 'method': body['method'],
      if (body.containsKey('id')) 'id': body['id'],
      if (body.containsKey('params')) 'params': body['params'],
      if (body.containsKey('newMessage')) 'newMessage': body['newMessage'],
      'appName': appName,
      'userId': userId,
      'sessionId': sessionId,
      for (final MapEntry<String, Object?> e in body.entries)
        if (!const {
          'jsonrpc',
          'method',
          'id',
          'params',
          'newMessage',
        }.contains(e.key))
          e.key: e.value,
    };
  }

  /// [A2AClient] puts the chat payload in `params.message`. Some servers expect
  /// it as **`newMessage`** next to **`params`** instead.
  static Map<String, Object?> _hoistMessageToNewMessage(
    Map<String, Object?> request,
  ) {
    final method = request['method'];
    if (method != 'message/stream' && method != 'message/send') {
      return Map<String, Object?>.from(request);
    }
    final paramsRaw = request['params'];
    if (paramsRaw == null || paramsRaw is! Map) {
      return Map<String, Object?>.from(request);
    }
    final params = Map<String, Object?>.from(
      paramsRaw.map((k, v) => MapEntry(k.toString(), v)),
    );
    if (!params.containsKey('message')) {
      return Map<String, Object?>.from(request);
    }
    final message = params.remove('message');
    final out = Map<String, Object?>.from(request);
    out['params'] = params;
    out['newMessage'] = _strictNewMessage(message);
    return out;
  }

  /// Wire shape required by `/run`: only `role` and `parts`, each part only
  /// `text` (no `kind`, `metadata`, `messageId`, etc.).
  static Map<String, Object?> _strictNewMessage(Object? messageRaw) {
    if (messageRaw == null || messageRaw is! Map) {
      return <String, Object?>{
        'role': 'user',
        'parts': <Map<String, String>>[],
      };
    }
    final m = Map<String, Object?>.from(
      messageRaw.map((k, v) => MapEntry(k.toString(), v)),
    );
    final role = m['role'];
    final roleStr = role is String ? role : 'user';

    final partsRaw = m['parts'];
    final strictParts = <Map<String, String>>[];
    if (partsRaw is List) {
      for (final p in partsRaw) {
        if (p is! Map) continue;
        final pm = Map<String, Object?>.from(
          p.map((k, v) => MapEntry(k.toString(), v)),
        );
        final kind = pm['kind'];
        final isText =
            kind == 'text' || (kind == null && pm.containsKey('text'));
        if (!isText) continue;
        final text = pm['text'];
        if (text is! String) continue;
        strictParts.add(<String, String>{'text': text});
      }
    }

    return <String, Object?>{
      'role': roleStr,
      'parts': strictParts,
    };
  }
}
