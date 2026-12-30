const defaultGeminiModel = 'gemini-3.8-flash';

/// The service that translates and summarizes. Settings are stored under
/// these names.
enum TextProvider {
  gemini(
    assistant: 'Gemini',
    company: 'Google',
    keyLabel: 'Gemini',
    exampleModel: defaultGeminiModel,
    keysUrl: 'https://aistudio.google.com/apikey',
    billingUrl: 'https://aistudio.google.com/billing',
    logo: 'assets/logos/gemini.svg',
  ),
  anthropic(
    assistant: 'Claude',
    company: 'Anthropic',
    keyLabel: 'Anthropic',
    exampleModel: 'claude-opus-5-6',
    keysUrl: 'https://platform.claude.com/settings/keys',
    billingUrl: 'https://platform.claude.com/settings/billing',
    logo: 'assets/logos/claude.svg',
  ),
  openai(
    assistant: 'ChatGPT',
    company: 'OpenAI',
    keyLabel: 'OpenAI',
    exampleModel: 'gpt-5-mini',
    keysUrl: 'https://platform.openai.com/api-keys',
    billingUrl: 'https://platform.openai.com/usage',
    logo: 'assets/logos/openai.svg',
  );

  const TextProvider({
    required this.assistant,
    required this.company,
    required this.keyLabel,
    required this.exampleModel,
    required this.keysUrl,
    required this.billingUrl,
    required this.logo,
  });

  final String assistant;
  final String company;

  /// The name its API key goes by.
  final String keyLabel;

  final String exampleModel;
  final String keysUrl;
  final String billingUrl;

  /// The asset with the logo.
  final String logo;

  /// The message for a missing API key.
  String get noKey =>
      'Add ${this == gemini ? 'a' : 'an'} $keyLabel API key in Settings';

  /// The message for a missing model.
  String get noModel => 'Choose a $assistant model in Settings';

  /// The company and its assistant.
  String get title => '$company ($assistant)';
}
