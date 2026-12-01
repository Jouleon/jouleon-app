// Settings → Assistant: off (default) / local model / cloud with an explicit opt-in.
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../platform.dart';
import '../../rust/api.dart';
import '../../units.dart';
import 'assistant_controller.dart';
import 'assistant_service.dart';
import 'assistant_settings.dart';
import 'assistant_strings.dart';
import 'gemini_nano.dart';
import 'model_download.dart';

/// Asks for a `.gguf` model file; `null` if cancelled. Replaced in widget tests.
typedef ModelFilePicker = Future<String?> Function();

final modelFilePickerProvider = Provider<ModelFilePicker>(
  (ref) =>
      () async => (await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(label: 'GGUF', extensions: ['gguf']),
        ],
      ))?.path,
);

final _recommendedModelsProvider = Provider<List<RecommendedModelDto>>((ref) {
  try {
    return ref.watch(assistantServiceProvider).recommendedModels();
  } catch (_) {
    return const [];
  }
});

/// Shows the cloud opt-in dialog; `true` only if the user ticked the checkbox and confirmed.
Future<bool> showCloudOptInDialog(
  BuildContext context,
  AssistantStrings str,
) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => _CloudOptInDialog(strings: str),
  );
  return ok ?? false;
}

class _CloudOptInDialog extends StatefulWidget {
  const _CloudOptInDialog({required this.strings});

  final AssistantStrings strings;

  @override
  State<_CloudOptInDialog> createState() => _CloudOptInDialogState();
}

class _CloudOptInDialogState extends State<_CloudOptInDialog> {
  bool _ticked = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    return AlertDialog(
      key: const Key('assistant.optIn'),
      title: Text(s.optInTitle),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(s.optInBody, key: const Key('assistant.optIn.body')),
              const SizedBox(height: 12),
              CheckboxListTile(
                key: const Key('assistant.optIn.checkbox'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _ticked,
                title: Text(s.optInCheckbox),
                onChanged: (v) => setState(() => _ticked = v ?? false),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('assistant.optIn.cancel'),
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(s.optInCancel),
        ),
        FilledButton(
          key: const Key('assistant.optIn.confirm'),
          onPressed: _ticked ? () => Navigator.of(context).pop(true) : null,
          child: Text(s.optInConfirm),
        ),
      ],
    );
  }
}

class AssistantSettingsCard extends ConsumerStatefulWidget {
  const AssistantSettingsCard({super.key});

  @override
  ConsumerState<AssistantSettingsCard> createState() =>
      _AssistantSettingsCardState();
}

class _AssistantSettingsCardState extends ConsumerState<AssistantSettingsCard> {
  late final TextEditingController _nCtx;
  late final TextEditingController _threads;
  late final TextEditingController _cloudModel;
  late final TextEditingController _apiKey;
  bool _showKey = false;

  /// Gemini Nano (Android): last availability check, running check/download, last error.
  NanoStatus? _nanoStatus;
  bool _nanoBusy = false;
  String? _nanoError;

  @override
  void initState() {
    super.initState();
    final s = ref.read(assistantProvider).settings;
    _nCtx = TextEditingController(text: '${s.nCtx}');
    _threads = TextEditingController(text: '${s.nThreads}');
    _cloudModel = TextEditingController(text: s.cloudModel);
    _apiKey = TextEditingController(text: s.apiKey);
  }

  @override
  void dispose() {
    _nCtx.dispose();
    _threads.dispose();
    _cloudModel.dispose();
    _apiKey.dispose();
    super.dispose();
  }

  AssistantSettings get _s => ref.read(assistantProvider).settings;

  void _update(AssistantSettings s) =>
      ref.read(assistantProvider.notifier).updateSettings(s);

  Future<void> _setMode(AssistantMode mode, AssistantStrings str) async {
    if (mode == AssistantMode.cloud && !_s.cloudConsent) {
      final ok = await showCloudOptInDialog(context, str);
      if (!ok || !mounted) return;
      _update(_s.copyWith(mode: AssistantMode.cloud, cloudConsent: true));
      return;
    }
    _update(_s.copyWith(mode: mode));
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(assistantProvider);
    final s = state.settings;
    final str = AssistantStrings.of(s.language);
    final theme = Theme.of(context);
    // The stored settings arrive after the first build.
    ref.listen(assistantProvider.select((st) => st.settings), (prev, next) {
      void sync(TextEditingController c, String v) {
        if (c.text != v) c.text = v;
      }

      if (prev == null || int.tryParse(_nCtx.text) != next.nCtx) {
        sync(_nCtx, '${next.nCtx}');
      }
      if (prev == null || int.tryParse(_threads.text) != next.nThreads) {
        sync(_threads, '${next.nThreads}');
      }
      if (_cloudModel.text.trim() != next.cloudModel) {
        sync(_cloudModel, next.cloudModel);
      }
      sync(_apiKey, next.apiKey);
    });

    final modeHint = switch (s.mode) {
      AssistantMode.off => str.modeOffHint,
      AssistantMode.local => str.modeLocalHint,
      AssistantMode.cloud => str.modeCloudHint,
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(str.settingsTitle, style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            SegmentedButton<AssistantMode>(
              key: const Key('assistant.mode'),
              segments: [
                ButtonSegment(
                  value: AssistantMode.off,
                  label: Text(
                    str.modeOff,
                    key: const Key('assistant.mode.off'),
                  ),
                ),
                ButtonSegment(
                  value: AssistantMode.local,
                  enabled: isDesktopPlatform || GeminiNanoClient.supported,
                  label: Text(
                    str.modeLocal,
                    key: const Key('assistant.mode.local'),
                  ),
                ),
                ButtonSegment(
                  value: AssistantMode.cloud,
                  label: Text(
                    str.modeCloud,
                    key: const Key('assistant.mode.cloud'),
                  ),
                ),
              ],
              selected: {s.mode},
              onSelectionChanged: (sel) => _setMode(sel.first, str),
            ),
            const SizedBox(height: 8),
            Text(modeHint, key: const Key('assistant.modeHint')),
            const SizedBox(height: 12),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              children: [
                Text(str.language),
                DropdownButton<String>(
                  key: const Key('assistant.language'),
                  value: s.language,
                  items: const [
                    DropdownMenuItem(value: 'de', child: Text('Deutsch')),
                    DropdownMenuItem(value: 'en', child: Text('English')),
                  ],
                  onChanged: (v) {
                    if (v != null) _update(_s.copyWith(language: v));
                  },
                ),
              ],
            ),
            if (s.mode == AssistantMode.local) ..._local(context, s, str),
            if (s.mode == AssistantMode.cloud) ..._cloud(context, s, str),
          ],
        ),
      ),
    );
  }

  List<Widget> _local(
    BuildContext context,
    AssistantSettings s,
    AssistantStrings str,
  ) {
    final theme = Theme.of(context);
    final models = ref.watch(_recommendedModelsProvider);
    final downloads = ref.watch(modelDownloadsProvider);
    final android = GeminiNanoClient.supported;
    final de = s.language != 'en';
    return [
      if (android) ...[
        const SizedBox(height: 16),
        SegmentedButton<LocalEngine>(
          key: const Key('assistant.engine'),
          segments: [
            ButtonSegment(
              value: LocalEngine.geminiNano,
              label: Text(
                'Gemini Nano',
                key: const Key('assistant.engine.nano'),
              ),
            ),
            ButtonSegment(
              value: LocalEngine.gguf,
              label: Text(
                de ? 'GGUF-Modell' : 'GGUF model',
                key: const Key('assistant.engine.gguf'),
              ),
            ),
          ],
          selected: {s.localEngine},
          onSelectionChanged: (sel) =>
              _update(_s.copyWith(localEngine: sel.first)),
        ),
        const SizedBox(height: 8),
        Text(
          s.localEngine == LocalEngine.geminiNano
              ? (de
                    ? 'Gemini Nano des Systems (Android AICore). Keine Daten verlassen das '
                          'Gerät, kein Download durch Jouleon.'
                    : 'The system\'s Gemini Nano (Android AICore). No data leaves the '
                          'device, no download by Jouleon.')
              : (de
                    ? 'Ein GGUF-Modell von Hugging Face läuft auf dem Prozessor des Geräts '
                          '(llama.cpp); für Geräte ohne AICore.'
                    : 'A GGUF model from Hugging Face runs on the phone\'s CPU '
                          '(llama.cpp); for devices without AICore.'),
        ),
      ],
      if (android && s.localEngine == LocalEngine.geminiNano)
        ..._nano(context, s)
      else ...[
        const SizedBox(height: 16),
        Text(str.modelFile, style: theme.textTheme.labelLarge),
        Row(
          children: [
            Expanded(
              child: SelectableText(
                s.modelPath ?? str.noModel,
                key: const Key('assistant.modelPath'),
              ),
            ),
            // Choosing an own file is a desktop feature (Android: the download list below).
            if (!android)
              OutlinedButton(
                key: const Key('assistant.pickModel'),
                onPressed: () async {
                  final p = await ref.read(modelFilePickerProvider)();
                  if (p != null) _update(_s.copyWith(modelPath: () => p));
                },
                child: Text(str.pickModel),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 16,
          runSpacing: 8,
          children: [
            SizedBox(
              width: 200,
              child: TextField(
                key: const Key('assistant.nCtx'),
                controller: _nCtx,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(labelText: str.contextSize),
                onChanged: (v) {
                  final n = int.tryParse(v);
                  if (n != null && n > 0) _update(_s.copyWith(nCtx: n));
                },
              ),
            ),
            SizedBox(
              width: 200,
              child: TextField(
                key: const Key('assistant.threads'),
                controller: _threads,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: str.threads,
                  helperText: str.threadsHelper,
                ),
                onChanged: (v) {
                  final n = int.tryParse(v);
                  if (n != null && n >= 0) _update(_s.copyWith(nThreads: n));
                },
              ),
            ),
          ],
        ),
        if (models.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(str.recommendedModels, style: theme.textTheme.labelLarge),
          for (final m in models)
            _ModelTile(
              model: m,
              progress: downloads[m.id],
              strings: str,
              onDownload: () async {
                final path = await ref
                    .read(modelDownloadsProvider.notifier)
                    .start(m);
                if (path != null) _update(_s.copyWith(modelPath: () => path));
              },
              onCancel: () =>
                  ref.read(modelDownloadsProvider.notifier).cancel(m.id),
            ),
        ],
      ],
    ];
  }

  /// Gemini Nano (Android): model choice, availability and the AICore download.
  List<Widget> _nano(BuildContext context, AssistantSettings s) {
    final de = s.language != 'en';
    final status = _nanoStatus;
    final client = ref.read(geminiNanoProvider);

    Future<void> run(Future<void> Function() action) async {
      setState(() {
        _nanoBusy = true;
        _nanoError = null;
      });
      try {
        await action();
      } catch (e) {
        _nanoError = e is StateError ? e.message : '$e';
      } finally {
        if (mounted) setState(() => _nanoBusy = false);
      }
    }

    Future<void> check() =>
        run(() async => _nanoStatus = await client.checkStatus(_s.nanoModel));

    return [
      const SizedBox(height: 12),
      DropdownButton<NanoModel>(
        key: const Key('assistant.nanoModel'),
        isExpanded: true,
        value: s.nanoModel,
        items: [
          for (final m in NanoModel.values)
            DropdownMenuItem(value: m, child: Text(m.label)),
        ],
        onChanged: (m) {
          if (m == null) return;
          setState(() => _nanoStatus = null);
          _update(_s.copyWith(nanoModel: m));
        },
      ),
      const SizedBox(height: 8),
      if (status != null)
        Text(
          status.message(s.language),
          key: const Key('assistant.nanoStatus'),
        ),
      if (_nanoError != null)
        Text(
          _nanoError!,
          key: const Key('assistant.nanoError'),
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 12,
        runSpacing: 8,
        children: [
          OutlinedButton(
            key: const Key('assistant.nanoCheck'),
            onPressed: _nanoBusy ? null : check,
            child: Text(de ? 'Verfügbarkeit prüfen' : 'Check availability'),
          ),
          if (status?.availability == NanoAvailability.downloadable)
            FilledButton(
              key: const Key('assistant.nanoDownload'),
              onPressed: _nanoBusy
                  ? null
                  : () => run(() async {
                      await client.download(_s.nanoModel);
                      _nanoStatus = await client.checkStatus(_s.nanoModel);
                    }),
              child: Text(de ? 'Modell laden' : 'Download model'),
            ),
          if (_nanoBusy)
            const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
        ],
      ),
    ];
  }

  List<Widget> _cloud(
    BuildContext context,
    AssistantSettings s,
    AssistantStrings str,
  ) {
    final theme = Theme.of(context);
    return [
      const SizedBox(height: 16),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.cloud_upload_outlined, color: theme.colorScheme.tertiary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              str.optInGiven,
              key: const Key('assistant.consentGiven'),
            ),
          ),
          TextButton(
            key: const Key('assistant.revoke'),
            onPressed: () => _update(
              _s.copyWith(mode: AssistantMode.off, cloudConsent: false),
            ),
            child: Text(str.optInRevoke),
          ),
        ],
      ),
      const SizedBox(height: 12),
      SizedBox(
        width: 360,
        child: TextField(
          key: const Key('assistant.cloudModel'),
          controller: _cloudModel,
          decoration: InputDecoration(labelText: str.cloudModel),
          onChanged: (v) => _update(
            _s.copyWith(
              cloudModel: v.trim().isEmpty ? defaultCloudModel : v.trim(),
            ),
          ),
        ),
      ),
      const SizedBox(height: 12),
      SizedBox(
        width: 480,
        child: TextField(
          key: const Key('assistant.apiKey'),
          controller: _apiKey,
          obscureText: !_showKey,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: str.apiKey,
            suffixIcon: IconButton(
              icon: Icon(_showKey ? Icons.visibility_off : Icons.visibility),
              onPressed: () => setState(() => _showKey = !_showKey),
            ),
          ),
          onChanged: (v) => _update(_s.copyWith(apiKey: v.trim())),
        ),
      ),
      const SizedBox(height: 4),
      Text(
        str.apiKeyStorageNote,
        key: const Key('assistant.apiKeyNote'),
        style: theme.textTheme.bodySmall,
      ),
    ];
  }
}

class _ModelTile extends StatelessWidget {
  const _ModelTile({
    required this.model,
    required this.progress,
    required this.strings,
    required this.onDownload,
    required this.onCancel,
  });

  final RecommendedModelDto model;
  final DownloadProgress? progress;
  final AssistantStrings strings;
  final VoidCallback onDownload;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final verified = model.sha256 != null;
    final size = model.totalSizeBytes;
    final p = progress;
    final info = [
      if (size != null) formatSi(size.toDouble(), 'B', digits: 3),
      '${strings.licence}: ${model.licence}',
      '${strings.minRam} ${formatSi(model.minRamBytes.toDouble(), 'B', digits: 2)}',
    ].join(' · ');
    return Padding(
      key: Key('assistant.model.${model.id}'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(model.name),
                    Text(info, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              if (!verified)
                Text(
                  strings.manualDownload,
                  key: Key('assistant.model.${model.id}.manual'),
                  style: theme.textTheme.labelMedium,
                )
              else if (p != null && p.running)
                TextButton(
                  key: Key('assistant.model.${model.id}.cancel'),
                  onPressed: onCancel,
                  child: Text(strings.cancel),
                )
              else
                OutlinedButton(
                  key: Key('assistant.model.${model.id}.download'),
                  onPressed: onDownload,
                  child: Text(
                    p != null && p.done ? strings.use : strings.download,
                  ),
                ),
            ],
          ),
          if (!verified)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    strings.manualDownloadHint,
                    style: theme.textTheme.bodySmall,
                  ),
                  SelectableText(
                    [
                      model.url,
                      for (final x in model.extraParts) x.url,
                    ].join('\n'),
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          if (p != null && p.running) ...[
            const SizedBox(height: 4),
            LinearProgressIndicator(
              key: Key('assistant.model.${model.id}.progress'),
              value: p.verifying ? null : p.fraction,
            ),
            Text(
              p.verifying
                  ? strings.verifying
                  : '${strings.downloading} ${formatSi(p.received.toDouble(), 'B', digits: 3)}'
                        '${p.total != null ? ' / ${formatSi(p.total!.toDouble(), 'B', digits: 3)}' : ''}',
              style: theme.textTheme.bodySmall,
            ),
          ],
          if (p != null && p.done)
            Text(
              '${strings.downloadDone}: ${p.path}',
              key: Key('assistant.model.${model.id}.done'),
              style: theme.textTheme.bodySmall,
            ),
          if (p?.error != null)
            Text(
              '${strings.downloadFailed}: ${p!.error}',
              key: Key('assistant.model.${model.id}.error'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
        ],
      ),
    );
  }
}
