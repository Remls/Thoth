import 'dart:convert';

import 'package:http/http.dart' as http;

/// A failure an AI provider answered with.
class AiException implements Exception {
  const AiException(this.message, {this.statusCode});

  final String message;

  /// The HTTP status the API answered with, when the error came from one.
  final int? statusCode;

  @override
  String toString() => message;
}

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

/// A model a provider offers: its [id], the [name] it shows people, and
/// whether it is one of the [main] models a list shows first.
typedef ModelInfo = ({String id, String name, bool main});

/// The bold heading a summary of the model's thinking opens with, or null
/// when [text] has none.
String? thoughtHeading(String text) {
  final heading = RegExp(r'\*\*(.+?)\*\*').firstMatch(text)?.group(1)?.trim();
  return heading == null || heading.isEmpty ? null : heading;
}

/// A provider's API.
abstract class AiClient {
  AiClient({required this.apiKey, required this.client, required this.baseUrl});

  final String apiKey;
  final http.Client client;
  final String baseUrl;

  /// The headers every request carries.
  Map<String, String> get headers;

  /// The models that write text, in the order a list shows them.
  Future<List<ModelInfo>> listModels();

  /// The text of a streamed response to [input] under the instructions in
  /// [prompt]. While the model thinks, [onThought] gets the heading of each
  /// summary of its thinking, from providers that send them. [onTokens] gets
  /// the tokens the call used once the response ends.
  Stream<String> generateStream({
    required String model,
    required String prompt,
    required String input,
    List<PromptImage> images = const [],
    void Function(String heading)? onThought,
    void Function(int tokens)? onTokens,
  });

  Future<Map<String, dynamic>> getJson(String path) async {
    final res = await client.get(Uri.parse('$baseUrl$path'), headers: headers);
    check(res);
    return jsonOf(res);
  }

  /// The events of the streamed reply to [body]. [thoughts] is the part of
  /// the request that asks for summaries of the model's thinking. It is left
  /// out when the API turns it down with a message that has [thoughtWord].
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

  /// Throws an [AiException] with the API's message when [res] is an error.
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
