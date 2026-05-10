import 'package:flutter/material.dart';
import 'dart:convert';
import 'dart:async';
import 'package:http/http.dart' as http;
import 'package:genui/genui.dart';
import 'package:genui_a2a/genui_a2a.dart';
import 'package:genui/genui.dart' as genui;
import 'package:logging/logging.dart';

// GenUI surfaces require a catalogId that matches one of the controller catalogs.
const String kBasicCatalogId =
    'https://a2ui.org/specification/v0_8/basic_catalog.json';

void main() {
  // Setup logging.
  Logger.root.level = Level.ALL;
  Logger.root.onRecord.listen((record) {
    debugPrint('${record.loggerName}: ${record.message}');
  });

  runApp(const ChatApp());
  Logger('Main').info('The app has successfully started!');
}

class ChatApp extends StatelessWidget {
  const ChatApp({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: Colors.blue,
      brightness: Brightness.light,
    );
    return MaterialApp(
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: colorScheme,
        scaffoldBackgroundColor: colorScheme.surface,
        cardTheme: CardThemeData(
          elevation: 1.5,
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: colorScheme.outlineVariant),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: colorScheme.surfaceContainerHighest,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: colorScheme.outlineVariant),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: colorScheme.outlineVariant),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: colorScheme.primary, width: 1.5),
          ),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
        textTheme: Typography.material2021().black.apply(
              bodyColor: colorScheme.onSurface,
              displayColor: colorScheme.onSurface,
            ),
      ),
      home: const ChatScreen(),
    );
  }
}

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _textController = TextEditingController();
  final _controller = SurfaceController(
    catalogs: [BasicCatalogItems.asCatalog().copyWith(catalogId: kBasicCatalogId)],
  );
  late final A2uiTransportAdapter _transport;
  late final Conversation _conversation;
  late final A2uiAgentConnector _connector;
  final _surfaceIds = <String>[];
  final List<ChatMessage> _messages = [];
  final Map<String, String> _surfaceRootById = {};



  // --- REPLACE THIS WITH YOUR ADK ENDPOINT ---
  final String agentUrl = "http://localhost:8080/run"; 

  @override
  void initState() {
    super.initState();
   
    _transport = A2uiTransportAdapter(onSend: _onSendToLLM);
    _conversation = Conversation(
      controller: _controller,
      transport: _transport,
    );

    // Debug: confirm if any A2UI messages are actually parsed/received.
    _transport.incomingMessages.listen((msg) {
      Logger('A2uiIncomingMessage').info('A2UI message: ${msg.runtimeType} $msg');
    });

    _connector = A2uiAgentConnector(
      url: Uri.parse("http://localhost:8080/run1"),
    );

    _connector.stream.listen(_controller.handleMessage);   // Listen for messages from the remote agent.




      // Listen to conversation events
    _conversation.events.listen((event) {
         Logger('ChatScreenEvents').info('Conversation event: ${event.runtimeType}: $event');
         if (event is ConversationSurfaceAdded) {
            Logger('ChatScreen77').info('Surface added: $event');
            _onSurfaceAdded(event);
         } else if (event is ConversationSurfaceRemoved) {
            _onSurfaceRemoved(event);
         }
    });
    
  }


  /// Normalizes a path that must be absolute in the data model.
  String _normalizeAbsolutePath(String path) {
    final p = path.trim();
    if (p.isEmpty) return '/';
    return p.startsWith('/') ? p : '/$p';
  }

  /// Preserves relative paths for template item bindings.
  ///
  /// In GenUI, a path **without** a leading `/` is interpreted relative to the
  /// current [DataContext] (e.g. within a template item like `/items/0`).
  String _normalizePathPreserveRelative(String path) {
    final p = path.trim();
    if (p.isEmpty) return '';
    return p;
  }

  String _remapComponentId(String surfaceId, String id) {
    final root = _surfaceRootById[surfaceId];
    if (root != null && id == root) return 'root';
    return id;
  }

  Object? _decodeBackendDataModelValue(Object? node) {
    if (node is! Map<String, dynamic>) return null;
    if (node.containsKey('valueString')) return node['valueString'];
    if (node.containsKey('valueNumber')) return node['valueNumber'];
    if (node.containsKey('valueBool')) return node['valueBool'];
    if (node.containsKey('valueNull')) return null;

    final valueMap = node['valueMap'];
    if (valueMap is List) {
      final entries = <String, Object?>{};
      for (final e in valueMap) {
        if (e is! Map<String, dynamic>) continue;
        final key = e['key'];
        if (key is! String) continue;
        entries[key] = _decodeBackendDataModelValue(e);
      }

      final keys = entries.keys.toList();
      final allInts = keys.every((k) => int.tryParse(k) != null);
      if (allInts) {
        final indexed = keys.map(int.parse).toList()..sort();
        final isDense = indexed.isNotEmpty &&
            indexed.first == 0 &&
            indexed.last == indexed.length - 1;
        if (isDense) {
          return List<Object?>.generate(
            indexed.length,
            (i) => entries[i.toString()],
          );
        }
      }
      return entries;
    }
    return null;
  }

  Object? _convertBackendTextRef(Object? textRef) {
    if (textRef is String) return textRef;
    if (textRef is! Map<String, dynamic>) return null;
    if (textRef['literalString'] is String) return textRef['literalString'];
    final path = textRef['path'];
    if (path is String) {
      return <String, Object?>{'path': _normalizePathPreserveRelative(path)};
    }
    return null;
  }

  /// Values inside backend `context[]` entries (path bindings, literals).
  Object? _bindingValueToGenUi(Object? v) {
    if (v is Map<String, dynamic> && v['path'] is String) {
      return <String, Object?>{
        'path': _normalizePathPreserveRelative(v['path'] as String),
      };
    }
    return v;
  }

  /// Backend sometimes sends `action: { name, context: [{key,value},...] }`
  /// which does not match GenUI v0.9 (`event` or `functionCall` only).
  Map<String, Object?> _normalizeBackendAction(Map<String, dynamic> raw) {
    if (raw.containsKey('event') || raw.containsKey('functionCall')) {
      return Map<String, Object?>.from(raw);
    }
    final name = raw['name'];
    final ctx = raw['context'];
    if (name is! String) {
      return Map<String, Object?>.from(raw);
    }

    // Prefer built-in client function when this is clearly an open-URL action.
    if (name.toUpperCase() == 'OPEN_URL' && ctx is List) {
      Object? urlVal;
      for (final item in ctx) {
        if (item is Map<String, dynamic> && item['key'] == 'url') {
          urlVal = item['value'];
          break;
        }
      }
      if (urlVal != null) {
        return <String, Object?>{
          'functionCall': <String, Object?>{
            'call': 'openUrl',
            'args': <String, Object?>{'url': _bindingValueToGenUi(urlVal)},
          },
        };
      }
    }

    Map<String, Object?>? contextMap;
    if (ctx is List) {
      contextMap = <String, Object?>{};
      for (final item in ctx) {
        if (item is Map<String, dynamic> && item['key'] is String) {
          contextMap[item['key'] as String] =
              _bindingValueToGenUi(item['value']);
        }
      }
    } else if (ctx is Map<String, dynamic>) {
      contextMap = Map<String, Object?>.from(ctx);
    }

    return <String, Object?>{
      'event': <String, Object?>{
        'name': name,
        if (contextMap != null && contextMap.isNotEmpty) 'context': contextMap,
      },
    };
  }

  Map<String, Object?>? _propsForCatalogType(
    String surfaceId,
    String type,
    Map<String, dynamic> propsRaw,
    Object? Function(Object? children) convertChildren,
  ) {
    switch (type) {
      case 'Column':
      case 'Row':
        final out = <String, Object?>{};
        if (propsRaw['justify'] is String) out['justify'] = propsRaw['justify'];
        if (propsRaw['align'] is String) out['align'] = propsRaw['align'];
        if (propsRaw.containsKey('children')) {
          out['children'] = convertChildren(propsRaw['children']);
        }
        return out;
      case 'Card':
        final child = propsRaw['child'];
        if (child is String) {
          return <String, Object?>{
            'child': _remapComponentId(surfaceId, child),
          };
        }
        return <String, Object?>{};
      case 'Text':
        return <String, Object?>{
          'text': _convertBackendTextRef(propsRaw['text']) ?? '',
          if (propsRaw['usageHint'] is String) 'variant': propsRaw['usageHint'],
        };
      case 'Image':
        final url = propsRaw['url'];
        final altText = propsRaw['altText'];
        final out = <String, Object?>{};
        if (url is Map<String, dynamic> && url['path'] is String) {
          out['url'] = <String, Object?>{
            'path': _normalizePathPreserveRelative(url['path'] as String),
          };
        }
        final desc = _convertBackendTextRef(altText);
        if (desc != null) out['description'] = desc;
        if (propsRaw['usageHint'] is String) {
          out['variant'] = propsRaw['usageHint'];
        }
        return out;
      case 'List':
        final out = <String, Object?>{};
        if (propsRaw.containsKey('children')) {
          out['children'] = convertChildren(propsRaw['children']);
        }
        if (propsRaw['direction'] is String) {
          out['direction'] = propsRaw['direction'];
        }
        if (propsRaw['align'] is String) out['align'] = propsRaw['align'];
        return out;
      default:
        return null;
    }
  }

  /// Converts one backend component row into one or more GenUI v0.9 components.
  List<Map<String, Object?>> _expandBackendComponent(
    String surfaceId,
    Map<String, dynamic> backendComponentEntry,
  ) {
    final idRaw = backendComponentEntry['id'];
    final componentRaw = backendComponentEntry['component'];
    if (idRaw is! String || componentRaw is! Map<String, dynamic>) {
      return const [];
    }

    final id = _remapComponentId(surfaceId, idRaw);
    if (componentRaw.length != 1) return const [];

    final type = componentRaw.keys.first;
    final propsRaw = componentRaw[type];
    if (propsRaw is! Map<String, dynamic>) return const [];

    Object? convertChildren(Object? children) {
      if (children is! Map<String, dynamic>) return children;
      if (children['explicitList'] is List) {
        return (children['explicitList'] as List)
            .whereType<String>()
            .map((cid) => _remapComponentId(surfaceId, cid))
            .toList();
      }
      if (children['template'] is Map<String, dynamic>) {
        final t = children['template'] as Map<String, dynamic>;
        final componentId = t['componentId'];
        final dataBinding = t['dataBinding'];
        if (componentId is String && dataBinding is String) {
          return {
            'componentId': _remapComponentId(surfaceId, componentId),
            // This binding points to the collection on the root model.
            'path': _normalizeAbsolutePath(dataBinding),
          };
        }
      }
      return children;
    }

    if (type == 'Button') {
      final results = <Map<String, Object?>>[];
      final childVal = propsRaw['child'];
      late final String childId;
      if (childVal is String) {
        childId = _remapComponentId(surfaceId, childVal);
      } else if (childVal is Map<String, dynamic> && childVal.length == 1) {
        childId = '${id}_label';
        final nestedType = childVal.keys.first;
        final nestedProps = childVal[nestedType];
        if (nestedProps is Map<String, dynamic>) {
          final nestedFields = _propsForCatalogType(
            surfaceId,
            nestedType,
            nestedProps,
            convertChildren,
          );
          if (nestedFields != null) {
            results.add(<String, Object?>{
              'id': childId,
              'component': nestedType,
              ...nestedFields,
            });
          } else {
            results.add(<String, Object?>{
              'id': childId,
              'component': 'Text',
              'text': '',
            });
          }
        }
      } else {
        childId = '${id}_label';
      }

      final actionRaw = propsRaw['action'];
      final actionNorm = actionRaw is Map<String, dynamic>
          ? _normalizeBackendAction(actionRaw)
          : <String, Object?>{};

      results.add(<String, Object?>{
        'id': id,
        'component': 'Button',
        'child': childId,
        'action': actionNorm,
        if (propsRaw['variant'] is String) 'variant': propsRaw['variant'],
        if (propsRaw['checks'] is List) 'checks': propsRaw['checks'],
      });
      return results;
    }

    final props =
        _propsForCatalogType(surfaceId, type, propsRaw, convertChildren);
    if (props != null) {
      return [
        <String, Object?>{
          'id': id,
          'component': type,
          ...props,
        },
      ];
    }

    final out = <String, Object?>{'id': id, 'component': type};
    for (final entry in propsRaw.entries) {
      final k = entry.key;
      final v = entry.value;
      if (k == 'children') {
        out['children'] = convertChildren(v);
      } else if (k == 'child' && v is String) {
        out['child'] = _remapComponentId(surfaceId, v);
      } else {
        out[k] = v;
      }
    }
    return [out];
  }

  void _ingestBackendA2uiData(Map<String, dynamic> data) {
    // Already GenUI v0.9? Let the normal parser handle it.
    if (data['version'] == 'v0.9') {
      _transport.addMessage(A2uiMessage.fromJson(Map<String, Object?>.from(data)));
      return;
    }

    if (data['beginRendering'] is Map<String, dynamic>) {
      final br = data['beginRendering'] as Map<String, dynamic>;
      final surfaceId = br['surfaceId'];
      final root = br['root'];
      if (surfaceId is String) {
        if (root is String) _surfaceRootById[surfaceId] = root;
        _transport.addMessage(
          A2uiMessage.fromJson({
            'version': 'v0.9',
            'createSurface': {
              'surfaceId': surfaceId,
              'catalogId': kBasicCatalogId,
              'theme': <String, Object?>{},
            },
          }),
        );
      }
      return;
    }

    if (data['surfaceUpdate'] is Map<String, dynamic>) {
      final su = data['surfaceUpdate'] as Map<String, dynamic>;
      final surfaceId = su['surfaceId'];
      final componentsRaw = su['components'];
      if (surfaceId is! String || componentsRaw is! List) return;

      final converted = <Map<String, Object?>>[];
      for (final c in componentsRaw) {
        if (c is! Map<String, dynamic>) continue;
        converted.addAll(_expandBackendComponent(surfaceId, c));
      }

      if (converted.isEmpty) return;
      _transport.addMessage(
        A2uiMessage.fromJson(<String, Object?>{
          'version': 'v0.9',
          'updateComponents': <String, Object?>{
            'surfaceId': surfaceId,
            'components': converted,
          },
        }),
      );
      return;
    }

    if (data['dataModelUpdate'] is Map<String, dynamic>) {
      final dm = data['dataModelUpdate'] as Map<String, dynamic>;
      final surfaceId = dm['surfaceId'];
      final contents = dm['contents'];
      if (surfaceId is! String || contents is! List) return;

      final rootValue = <String, Object?>{};
      for (final entry in contents) {
        if (entry is! Map<String, dynamic>) continue;
        final key = entry['key'];
        if (key is! String) continue;
        rootValue[key] = _decodeBackendDataModelValue(entry);
      }

      _transport.addMessage(
        A2uiMessage.fromJson(<String, Object?>{
          'version': 'v0.9',
          'updateDataModel': <String, Object?>{
            'surfaceId': surfaceId,
            'path': '/',
            'value': rootValue,
          },
        }),
      );
      return;
    }
  }

  void _handleSubmitted(String text) async {
    if (text.isEmpty) return;
    _textController.clear();
    final message = ChatMessage.user(text);
    setState(() {
      _messages.insert(0, message);
    });

    final responseText = await _connector.connectAndSend(
        message,
        clientCapabilities: genui.A2UiClientCapabilities(supportedCatalogIds: ['a2ui/0.9.0'])
    );

    // Handling response depends on your app's logic
  }


  Future<void> _onSendToLLM(ChatMessage message) async {
    final client = http.Client();
    final firstChunk = Completer<void>();
    try {
      // Set up the request
      final request = http.Request("POST", Uri.parse(agentUrl));
      request.headers["Content-Type"] = "application/json";
      request.body = jsonEncode({
        "appName": "app",
        "userId": "ojas",
        "sessionId": "123",
        "newMessage": {
          "role": "user",
          "parts": [
            {"text": message.parts.whereType<TextPart>().first.text}
          ],
        },
      });

      // Send and listen to the stream
      final response = await client.send(request);
      Logger('ChatScreenHttp').info(
        'Backend status=${response.statusCode} contentType=${response.headers['content-type']}',
      );

      // Feed agent output back into the GenUI transport.
      var sawSse = false;
      final rawBuffer = StringBuffer();

      void processDecoded(Object? decoded) {
        if (decoded is! Map<String, dynamic>) return;

        // Shape 1: { "content": "<text possibly containing JSON blocks>" }
        final Object? contentRaw = decoded["content"];
        if (contentRaw is String && contentRaw.isNotEmpty) {
          Logger("Shape 1 taken");
          _transport.addChunk(contentRaw);
          return;
        }

        // Shape 2: JSON-RPC/A2A envelope where A2UI is inside result.status.message.parts
        final Object? resultRaw = decoded["result"];
        Logger("Shape 2 taken");
        if (resultRaw is! Map<String, dynamic>) return;
        final Object? statusRaw = resultRaw["status"];
        if (statusRaw is! Map<String, dynamic>) return;
        final Object? messageRaw = statusRaw["message"];
        if (messageRaw is! Map<String, dynamic>) return;
        final Object? partsRaw = messageRaw["parts"];
        if (partsRaw is! List) return;

        for (final part in partsRaw) {
          if (part is! Map<String, dynamic>) continue;
          final kind = part["kind"];

          if (kind == "text") {
            final text = part["text"];
            if (text is String && text.isNotEmpty) {
              _transport.addChunk(text);
            }
            continue;
          }

          if (kind == "data") {
            final metadata = part["metadata"];
            final mimeType = metadata is Map<String, dynamic>
                ? metadata["mimeType"]
                : null;
            if (mimeType != "application/json+a2ui") continue;

            final data = part["data"];
            if (data is! Map<String, dynamic>) continue;
            try {
              _ingestBackendA2uiData(data);
            } catch (e) {
              Logger('ChatScreen').severe('Failed to parse A2UI part: $e');
            }
          }
        }
      }

      response.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
        (line) {
          // SSE shape: "data: <json>"
          if (line.startsWith("data: ")) {
            sawSse = true;
            final String jsonString = line.substring("data: ".length);
            try {
              processDecoded(jsonDecode(jsonString));
              if (!firstChunk.isCompleted) firstChunk.complete();
            } catch (e) {
              Logger('ChatScreen').severe('Bad SSE JSON line: $e');
              if (!firstChunk.isCompleted) firstChunk.complete();
            }
            return;
          }

          // Non-SSE: buffer raw body so we can jsonDecode at end.
          if (line.trim().isNotEmpty) {
            rawBuffer.writeln(line);
          }
        },
        onError: (e, st) {
          if (!firstChunk.isCompleted) firstChunk.complete();
          Logger('ChatScreen').severe("Stream error from backend: $e");
        },
        onDone: () {
          if (!sawSse) {
            final raw = rawBuffer.toString().trim();
            if (raw.isNotEmpty) {
              try {
                processDecoded(jsonDecode(raw));
              } catch (e) {
                Logger('ChatScreen').severe('Bad JSON body from backend: $e');
                Logger('ChatScreen').severe('Raw body (truncated): ${raw.substring(0, raw.length > 500 ? 500 : raw.length)}');
              }
            } else {
              Logger('ChatScreen').warning('Backend returned empty body.');
            }
          }
          if (!firstChunk.isCompleted) firstChunk.complete();
        },
      );

      // Unblock ConversationWaiting after we see output (or stream ends/errors).
      await firstChunk.future;
    } catch (e) {
      Logger('ChatScreen').severe("Failed to connect to backend: $e");
    } finally {
      client.close();
    }
}


 void _sendMessage(String text) {
    if (text.trim().isEmpty) return;
    _conversation.sendRequest(ChatMessage.user(text));
    Logger('ChatScreen').severe('Message sent: $text');

  }

   void _onSurfaceAdded(ConversationSurfaceAdded update) {
    setState(() {
      _surfaceIds.add(update.surfaceId);
    });
  }

  void _onSurfaceRemoved(ConversationSurfaceRemoved update) {
    setState(() {
      _surfaceIds.remove(update.surfaceId);
    });
  }

    @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
       title: const Text('A2UI Example'),
      ),
      body: Column(
        children: [
          ValueListenableBuilder(
            valueListenable: _conversation.state,
            builder: (context, state, child) {
              if (state.latestText.trim().isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  state.latestText,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              );
            },
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              itemCount: _surfaceIds.length,
              itemBuilder: (context, index) {
                // For each surface, create a Surface to display it.
                final id = _surfaceIds[index];
                return Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Builder(
                        builder: (context) {
                          final baseScheme = Theme.of(context).colorScheme;
                          final surfaceCardScheme = baseScheme.copyWith(
                            surface: Colors.green.shade100,
                            onSurface: Colors.green.shade900,
                          );
                          return Theme(
                            data: Theme.of(context).copyWith(
                              colorScheme: surfaceCardScheme,
                            ),
                            child: Surface(
                              surfaceContext: _controller.contextFor(id),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _textController,
                      decoration: const InputDecoration(
                        hintText: 'Enter a message',
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  ElevatedButton(
                    onPressed: () {
                      // Send the user's text to the agent.
                      _sendMessage(_textController.text);
                      _textController.clear();
                    },
                    child: const Text('Send'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

}