import 'package:http/http.dart' as http;

import '../settings/settings.dart';
import 'ai_client.dart';
import 'anthropic.dart';
import 'gemini.dart';
import 'openai.dart';
import 'text_provider.dart';

/// The client for [provider]'s API.
AiClient aiClient(TextProvider provider, String apiKey, http.Client client) =>
    switch (provider) {
      TextProvider.gemini => GeminiClient(apiKey: apiKey, client: client),
      TextProvider.anthropic => AnthropicClient(apiKey: apiKey, client: client),
      TextProvider.openai => OpenAIClient(apiKey: apiKey, client: client),
    };

/// Runs a text prompt on the provider chosen for translation and summaries.
class TextGenerator {
  const TextGenerator({
    required this.provider,
    required this.apiKey,
    required this.model,
  });

  /// The generator for the current settings, or a message naming the setting
  /// that is missing.
  static (TextGenerator?, String?) fromSettings(Settings settings) {
    final provider = settings.textProvider;
    final apiKey = settings.key(provider);
    final model = settings.model(provider);
    if (apiKey.isEmpty) return (null, provider.noKey);
    if (model.isEmpty) return (null, provider.noModel);
    return (
      TextGenerator(provider: provider, apiKey: apiKey, model: model),
      null,
    );
  }

  final TextProvider provider;
  final String apiKey;
  final String model;

  /// Streams the response to [input] as [AiClient.generateStream] does.
  Stream<String> generate(
    http.Client client, {
    required String prompt,
    required String input,
    List<PromptImage> images = const [],
    void Function(String heading)? onThought,
    void Function(int tokens)? onTokens,
  }) {
    return aiClient(provider, apiKey, client).generateStream(
      model: model,
      prompt: prompt,
      input: input,
      images: images,
      onThought: onThought,
      onTokens: onTokens,
    );
  }
}
