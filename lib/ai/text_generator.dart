import 'package:http/http.dart' as http;

import '../settings/settings.dart';
import 'ai_client.dart';
import 'anthropic.dart';
import 'gemini.dart';
import 'openai.dart';
import 'text_provider.dart';

AiClient aiClient(TextProvider provider, String apiKey, http.Client client) =>
    switch (provider) {
      TextProvider.gemini => GeminiClient(apiKey: apiKey, client: client),
      TextProvider.anthropic => AnthropicClient(apiKey: apiKey, client: client),
      TextProvider.openai => OpenAIClient(apiKey: apiKey, client: client),
    };

class TextGenerator {
  const TextGenerator({
    required this.provider,
    required this.apiKey,
    required this.model,
  });

  /// The generator for translations and summaries in the current settings, or a
  /// message naming the missing setting.
  static (TextGenerator?, String?) fromSettings(Settings settings) =>
      _of(settings, settings.textProvider);

  /// The generator that reads the text shown in videos, or a message naming the
  /// missing setting.
  static (TextGenerator?, String?) forScreenText(Settings settings) =>
      _of(settings, settings.screenTextProvider);

  static (TextGenerator?, String?) _of(
    Settings settings,
    TextProvider provider,
  ) {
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

  Stream<String> generate(
    http.Client client, {
    required String prompt,
    required String input,
    List<PromptImage> images = const [],
    bool smallImages = false,
    bool thinkLess = false,
    void Function(String heading)? onThought,
    void Function(int tokens)? onTokens,
  }) {
    return aiClient(provider, apiKey, client).generateStream(
      model: model,
      prompt: prompt,
      input: input,
      images: images,
      smallImages: smallImages,
      thinkLess: thinkLess,
      onThought: onThought,
      onTokens: onTokens,
    );
  }
}
