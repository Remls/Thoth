import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// A failure an AI provider answered with.
class AiException implements Exception {
  const AiException(this.message, {this.statusCode, this.isCutOff = false});

  /// A reply that reached the model's output limit.
  const AiException.cutOff()
    : this('the response was cut off at the output limit', isCutOff: true);

  final String message;

  final int? statusCode;

  final bool isCutOff;

  @override
  String toString() => message;
}

/// Whether [error] is a dropped connection, the API being busy, or a server
/// error.
bool isPassing(Object error) =>
    error is http.ClientException ||
    error is SocketException ||
    error is TimeoutException ||
    error is AiException &&
        (error.statusCode == 429 || (error.statusCode ?? 0) >= 500);

/// A picture sent along with a prompt, introduced by [label].
class PromptImage {
  const PromptImage({
    required this.label,
    required this.bytes,
    required this.mimeType,
  });

  final String label;
  final List<int> bytes;
  final String mimeType;
}

/// A model a provider offers. A list shows [main] ones first.
typedef ModelInfo = ({String id, String name, bool main});

/// The bold heading in a summary of the model's thinking, or null.
String? thoughtHeading(String text) {
  final heading = RegExp(r'\*\*(.+?)\*\*').firstMatch(text)?.group(1)?.trim();
  return heading == null || heading.isEmpty ? null : heading;
}

abstract class AiClient {
  AiClient({required this.apiKey, required this.client, required this.baseUrl});

  final String apiKey;
  final http.Client client;
  final String baseUrl;

  Map<String, String> get headers;

  /// The models that write text, in the order a list shows them.
  Future<List<ModelInfo>> listModels();

  /// The streamed response to [input] under the instructions in [prompt].
  /// [smallImages] has a model that can take [images] in at a lower resolution,
  /// for fewer tokens. [thinkLess] has a model that can think less do so.
  /// [onThought] gets the heading of each summary of the model's thinking, and
  /// [onTokens] the tokens used, once the response ends.
  Stream<String> generateStream({
    required String model,
    required String prompt,
    required String input,
    List<PromptImage> images = const [],
    bool smallImages = false,
    bool thinkLess = false,
    void Function(String heading)? onThought,
    void Function(int tokens)? onTokens,
  });

  Future<Map<String, dynamic>> getJson(String path) async {
    final res = await client.get(Uri.parse('$baseUrl$path'), headers: headers);
    check(res);
    return jsonOf(res);
  }

  /// The events of the streamed reply to [body]. [thoughts] has the settings of
  /// the model's thinking. It is left out when the API turns it down with a
  /// message that has [thoughtWord].
  Stream<Map<String, dynamic>> events(
    String path,
    Map<String, dynamic> body, {
    Map<String, dynamic>? thoughts,
    String thoughtWord = '',
  }) async* {
    Future<http.StreamedResponse> send(Map<String, dynamic> body) =>
        client.send(
          http.Request('POST', Uri.parse('$baseUrl$path'))
            ..headers.addAll({...headers, 'Content-Type': 'application/json'})
            ..body = jsonEncode(body),
        );
    var res = await send({...body, ...?thoughts});
    if (res.statusCode == 400 && thoughts != null) {
      final rejected = await http.Response.fromStream(res);
      if (!rejected.body.toLowerCase().contains(thoughtWord)) check(rejected);
      res = await send(body);
    }
    if (res.statusCode != 200) check(await http.Response.fromStream(res));
    final lines = res.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    await for (final line in lines) {
      if (!line.startsWith('data:')) continue;
      final payload = line.substring(5).trim();
      if (payload.isEmpty || payload == '[DONE]') continue;
      yield jsonDecode(payload) as Map<String, dynamic>;
    }
  }

  Map<String, dynamic> jsonOf(http.Response res) =>
      jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;

  /// Throws an [AiException] when [res] is an error.
  void check(http.Response res) {
    if (res.statusCode >= 200 && res.statusCode < 300) return;
    var message = 'HTTP ${res.statusCode}';
    try {
      final error = jsonOf(res)['error'];
      if (error is Map && error['message'] is String) {
        message = error['message'] as String;
      }
    } on FormatException {
      // Keeps the status code as the message.
    }
    throw AiException(message, statusCode: res.statusCode);
  }
}
