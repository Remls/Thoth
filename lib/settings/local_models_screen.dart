import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../jobs/job.dart';
import '../languages/languages.dart';
import '../session.dart';
import '../transcription/local_models.dart';
import '../ui/confirm_dialog.dart';
import '../ui/notice.dart';
import '../ui/progress_text.dart';
import 'settings_group.dart';

/// The TinyASR models, to download and delete: those for the listed
/// languages first.
class LocalModelsScreen extends StatelessWidget {
  const LocalModelsScreen({super.key, required this.session});

  final Session session;

  LocalModelStore get store => session.localModels;

  Future<void> _download(LocalModel model) async {
    final job = ModelDownloadJob(store, model);
    await session.runAppJob(.localModel, model.title, job);
    if (job.state != JobState.failed) return;
    showFailure(
      'Could not download the model',
      detail: '${model.title}: ${job.error}',
      action: (label: 'Retry', onPressed: () => _download(model)),
    );
  }

  Future<void> _delete(BuildContext context, LocalModel model) async {
    final go = await confirmAction(
      context,
      title: 'Delete this model?',
      body: model.title,
      action: 'Delete',
      destructive: true,
    );
    if (go) store.delete(model);
  }

  Widget _row(BuildContext context, LocalModel model) {
    final received = store.received(model);
    final downloading = store.isDownloading(model);
    final size = received > 0 && !store.has(model)
        ? formatBytesOf(received, model.bytes)
        : formatBytes(model.bytes);
    return ListTile(
      title: Text(model.title),
      subtitle: downloading
          ? Column(
              crossAxisAlignment: .start,
              children: [
                Text(size),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: received > 0 && received < model.bytes
                      ? received / model.bytes
                      : null,
                ),
                const SizedBox(height: 4),
              ],
            )
          : Text(size),
      trailing: downloading
          ? IconButton(
              icon: const Icon(Symbols.close),
              tooltip: 'Cancel',
              onPressed: () => store.cancel(model),
            )
          : store.has(model)
          ? IconButton(
              icon: const Icon(Symbols.delete),
              color: Theme.of(context).colorScheme.error,
              tooltip: 'Delete',
              onPressed: () => _delete(context, model),
            )
          : IconButton(
              icon: const Icon(Symbols.download),
              tooltip: 'Download',
              onPressed: () => _download(model),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final languages = session.languages;
    return Scaffold(
      appBar: AppBar(title: const Text('Local model (TinyASR)')),
      body: ListenableBuilder(
        listenable: Listenable.merge([store, languages]),
        builder: (context, _) {
          final own = {
            for (final language in languages.all)
              store.modelFor(language.code) ?? language,
          };
          final others = [
            for (final model in store.models)
              if (!own.contains(model)) model,
          ]..sort((a, b) => a.title.compareTo(b.title));
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
            children: [
              const SettingsHeading('Your languages'),
              SettingsGroup([
                for (final entry in own)
                  switch (entry) {
                    final LocalModel model => _row(context, model),
                    final Language language => ListTile(
                      enabled: false,
                      title: Text(language.name),
                      subtitle: const Text('Not supported'),
                    ),
                    _ => const SizedBox.shrink(),
                  },
              ]),
              const SettingsHeading('Other languages'),
              SettingsGroup([for (final model in others) _row(context, model)]),
            ],
          );
        },
      ),
    );
  }
}
