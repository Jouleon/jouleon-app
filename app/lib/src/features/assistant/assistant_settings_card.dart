// Settings → Assistant: off (default) / local model / cloud with an explicit opt-in.
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../platform.dart';
import '../../rust/api.dart';
import '../../units.dart';
import 'assistant_controller.dart';
import 'assistant_service.dart';
import 'assistant_settings.dart';
import 'claude_code.dart';
import 'gemini_nano.dart';
import 'model_download.dart';
import '../../widgets/outline_page.dart';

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
Future<bool> showCloudOptInDialog(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => const _CloudOptInDialog(),
  );
  return ok ?? false;
}

class _CloudOptInDialog extends StatefulWidget {
  const _CloudOptInDialog();

  @override
  State<_CloudOptInDialog> createState() => _CloudOptInDialogState();
}

class _CloudOptInDialogState extends State<_CloudOptInDialog> {
  bool _ticked = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      key: const Key('assistant.optIn'),
      title: Text(l10n.assistantOptInTitle),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.assistantOptInBody,
                key: const Key('assistant.optIn.body'),
              ),
              const SizedBox(height: 12),
              CheckboxListTile(
                key: const Key('assistant.optIn.checkbox'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _ticked,
                title: Text(l10n.assistantOptInCheckbox),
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
          child: Text(l10n.assistantOptInCancel),
        ),
        FilledButton(
          key: const Key('assistant.optIn.confirm'),
          onPressed: _ticked ? () => Navigator.of(context).pop(true) : null,
          child: Text(l10n.assistantOptInConfirm),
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
  late final TextEditingController _claudePath;
  bool _showKey = false;

  /// Claude Code (desktop, subscription access): last status check and whether one runs.
  ClaudeCodeStatus? _claudeStatus;
  bool _claudeBusy = false;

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
    _claudePath = TextEditingController(text: s.claudeCodePath ?? '');
  }

  @override
  void dispose() {
    _nCtx.dispose();
    _threads.dispose();
    _cloudModel.dispose();
    _apiKey.dispose();
    _claudePath.dispose();
    super.dispose();
  }

  AssistantSettings get _s => ref.read(assistantProvider).settings;

  void _update(AssistantSettings s) =>
      ref.read(assistantProvider.notifier).updateSettings(s);

  Future<void> _setMode(AssistantMode mode) async {
    if (mode == AssistantMode.cloud && !_s.cloudConsent) {
      final ok = await showCloudOptInDialog(context);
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
    final l10n = context.l10n;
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
      if (_claudePath.text.trim() != (next.claudeCodePath ?? '')) {
        sync(_claudePath, next.claudeCodePath ?? '');
      }
    });

    final modeHint = switch (s.mode) {
      AssistantMode.off => l10n.assistantSettingsModeOffHint,
      AssistantMode.local => l10n.assistantSettingsModeLocalHint,
      AssistantMode.cloud => l10n.assistantSettingsModeCloudHint,
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            OutlineHeading(l10n.assistantSettingsTitle, level: 2),
            const SizedBox(height: 12),
            SegmentedButton<AssistantMode>(
              key: const Key('assistant.mode'),
              segments: [
                ButtonSegment(
                  value: AssistantMode.off,
                  label: Text(
                    l10n.assistantSettingsModeOff,
                    key: const Key('assistant.mode.off'),
                  ),
                ),
                ButtonSegment(
                  value: AssistantMode.local,
                  enabled: isDesktopPlatform || GeminiNanoClient.supported,
                  label: Text(
                    l10n.assistantSettingsModeLocal,
                    key: const Key('assistant.mode.local'),
                  ),
                ),
                ButtonSegment(
                  value: AssistantMode.cloud,
                  label: Text(
                    l10n.assistantSettingsModeCloud,
                    key: const Key('assistant.mode.cloud'),
                  ),
                ),
              ],
              selected: {s.mode},
              onSelectionChanged: (sel) => _setMode(sel.first),
            ),
            const SizedBox(height: 8),
            Text(modeHint, key: const Key('assistant.modeHint')),
            if (s.consentOutdated) ...[
              const SizedBox(height: 8),
              Text(
                l10n.assistantSettingsConsentOutdated,
                key: const Key('assistant.consentOutdated'),
              ),
            ],
            if (s.mode == AssistantMode.local) ..._local(context, s),
            if (s.mode == AssistantMode.cloud) ..._cloud(context, s),
            // A key from before the consent was withdrawn or asked again.
            if (!s.cloudConsent && s.apiKey.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(l10n.assistantSettingsKeyLeft),
                  TextButton(
                    key: const Key('assistant.deleteKey'),
                    onPressed: () => _update(_s.copyWith(apiKey: '')),
                    child: Text(l10n.assistantSettingsKeyDelete),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _local(BuildContext context, AssistantSettings s) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final models = ref.watch(_recommendedModelsProvider);
    final downloads = ref.watch(modelDownloadsProvider);
    final android = GeminiNanoClient.supported;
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
                l10n.assistantSettingsEngineGguf,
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
              ? l10n.assistantSettingsEngineNanoHint
              : l10n.assistantSettingsEngineGgufHint,
        ),
      ],
      if (android && s.localEngine == LocalEngine.geminiNano)
        ..._nano(context, s)
      else ...[
        const SizedBox(height: 16),
        Text(
          l10n.assistantSettingsModelFileLabel,
          style: theme.textTheme.labelLarge,
        ),
        Row(
          children: [
            Expanded(
              child: SelectableText(
                s.modelPath ?? l10n.assistantSettingsNoModel,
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
                child: Text(l10n.assistantSettingsPickModelButton),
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
                decoration: InputDecoration(
                  labelText: l10n.assistantSettingsContextSizeLabel,
                ),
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
                  labelText: l10n.assistantSettingsThreadsLabel,
                  helperText: l10n.assistantSettingsThreadsHint,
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
          Text(
            l10n.assistantSettingsRecommendedModels,
            style: theme.textTheme.labelLarge,
          ),
          Text(
            l10n.assistantSettingsModelsHint,
            style: theme.textTheme.bodySmall,
          ),
          for (final m in models)
            _ModelTile(
              model: m,
              progress: downloads[m.id],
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
    final l10n = context.l10n;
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
            DropdownMenuItem(value: m, child: Text(m.label(l10n))),
        ],
        onChanged: (m) {
          if (m == null) return;
          setState(() => _nanoStatus = null);
          _update(_s.copyWith(nanoModel: m));
        },
      ),
      const SizedBox(height: 8),
      if (status != null)
        Text(status.message(l10n), key: const Key('assistant.nanoStatus')),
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
            child: Text(l10n.assistantSettingsNanoCheckButton),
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
              child: Text(l10n.assistantSettingsNanoDownloadButton),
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

  List<Widget> _cloud(BuildContext context, AssistantSettings s) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    // The Claude subscription goes through Claude Code, which exists on desktop only.
    final subscription =
        isDesktopPlatform && s.cloudAccess == CloudAccess.subscription;
    return [
      const SizedBox(height: 16),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.cloud_upload_outlined, color: theme.colorScheme.tertiary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              l10n.assistantSettingsConsentGiven,
              key: const Key('assistant.consentGiven'),
            ),
          ),
          TextButton(
            key: const Key('assistant.revoke'),
            onPressed: () => _update(
              _s.copyWith(
                mode: AssistantMode.off,
                cloudConsent: false,
                apiKey: '',
              ),
            ),
            child: Text(l10n.assistantSettingsRevokeButton),
          ),
        ],
      ),
      const SizedBox(height: 12),
      SizedBox(
        width: 360,
        child: TextField(
          key: const Key('assistant.cloudModel'),
          controller: _cloudModel,
          decoration: InputDecoration(
            labelText: l10n.assistantSettingsCloudModelLabel,
          ),
          onChanged: (v) => _update(
            _s.copyWith(
              cloudModel: v.trim().isEmpty ? defaultCloudModel : v.trim(),
            ),
          ),
        ),
      ),
      if (isDesktopPlatform) ...[
        const SizedBox(height: 12),
        Text(
          l10n.assistantSettingsCloudAccessLabel,
          style: theme.textTheme.labelLarge,
        ),
        const SizedBox(height: 4),
        SegmentedButton<CloudAccess>(
          key: const Key('assistant.cloudAccess'),
          segments: [
            ButtonSegment(
              value: CloudAccess.apiKey,
              label: Text(
                l10n.assistantSettingsCloudAccessApiKey,
                key: const Key('assistant.cloudAccess.apiKey'),
              ),
            ),
            ButtonSegment(
              value: CloudAccess.subscription,
              label: Text(
                l10n.assistantSettingsCloudAccessSubscription,
                key: const Key('assistant.cloudAccess.subscription'),
              ),
            ),
          ],
          selected: {s.cloudAccess},
          onSelectionChanged: (sel) {
            setState(() => _claudeStatus = null);
            _update(_s.copyWith(cloudAccess: sel.first));
          },
        ),
      ],
      if (subscription)
        ..._subscription(context, s)
      else ...[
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
              labelText: l10n.assistantSettingsApiKeyLabel,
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
          l10n.assistantSettingsApiKeyNote,
          key: const Key('assistant.apiKeyNote'),
          style: theme.textTheme.bodySmall,
        ),
      ],
    ];
  }

  /// Claude subscription (desktop): note, optional path to `claude`, Test connection.
  List<Widget> _subscription(BuildContext context, AssistantSettings s) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final status = _claudeStatus;
    Future<void> test() async {
      setState(() => _claudeBusy = true);
      final r = await ref
          .read(claudeCodeProvider)
          .checkStatus(_s.claudeCodePath);
      if (!mounted) return;
      setState(() {
        _claudeStatus = r;
        _claudeBusy = false;
      });
      // A failed connection with the old status can be retried now.
      if (r.ready) ref.read(assistantProvider.notifier).reconnect().ignore();
    }

    return [
      const SizedBox(height: 8),
      Text(
        l10n.assistantSettingsSubscriptionNote,
        key: const Key('assistant.subscriptionNote'),
        style: theme.textTheme.bodySmall,
      ),
      const SizedBox(height: 12),
      SizedBox(
        width: 480,
        child: TextField(
          key: const Key('assistant.claudeCodePath'),
          controller: _claudePath,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: l10n.assistantSettingsClaudeCodePathLabel,
            helperText: l10n.assistantSettingsClaudeCodePathHint,
          ),
          onChanged: (v) {
            setState(() => _claudeStatus = null);
            _update(
              _s.copyWith(
                claudeCodePath: () => v.trim().isEmpty ? null : v.trim(),
              ),
            );
          },
        ),
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          OutlinedButton(
            key: const Key('assistant.claudeCodeTest'),
            onPressed: _claudeBusy ? null : test,
            child: Text(l10n.assistantSettingsClaudeCodeTestButton),
          ),
          if (_claudeBusy)
            const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
        ],
      ),
      if (status != null) ...[
        const SizedBox(height: 8),
        SelectableText(
          status.message(l10n),
          key: const Key('assistant.claudeCodeStatus'),
          style: status.ready
              ? null
              : TextStyle(color: theme.colorScheme.error),
        ),
      ],
    ];
  }
}

class _ModelTile extends StatelessWidget {
  const _ModelTile({
    required this.model,
    required this.progress,
    required this.onDownload,
    required this.onCancel,
  });

  final RecommendedModelDto model;
  final DownloadProgress? progress;
  final VoidCallback onDownload;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final verified = model.sha256 != null;
    final size = model.totalSizeBytes;
    final p = progress;
    final info = [
      if (size != null) formatSi(size.toDouble(), 'B', digits: 3),
      l10n.assistantModelLicence(model.licence),
      l10n.assistantModelMinRam(
        formatSi(model.minRamBytes.toDouble(), 'B', digits: 2),
      ),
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
                  l10n.assistantModelManualDownload,
                  key: Key('assistant.model.${model.id}.manual'),
                  style: theme.textTheme.labelMedium,
                )
              else if (p != null && p.running)
                TextButton(
                  key: Key('assistant.model.${model.id}.cancel'),
                  onPressed: onCancel,
                  child: Text(l10n.assistantModelCancelButton),
                )
              else
                OutlinedButton(
                  key: Key('assistant.model.${model.id}.download'),
                  onPressed: onDownload,
                  child: Text(
                    p != null && p.done
                        ? l10n.assistantModelUseButton
                        : l10n.assistantModelDownloadButton,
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
                    l10n.assistantModelManualDownloadHint,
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
                  ? l10n.assistantModelVerifying
                  : p.total != null
                  ? l10n.assistantModelDownloadingOf(
                      formatSi(p.received.toDouble(), 'B', digits: 3),
                      formatSi(p.total!.toDouble(), 'B', digits: 3),
                    )
                  : l10n.assistantModelDownloading(
                      formatSi(p.received.toDouble(), 'B', digits: 3),
                    ),
              style: theme.textTheme.bodySmall,
            ),
          ],
          if (p != null && p.done)
            Text(
              l10n.assistantModelDownloadDone(p.path ?? ''),
              key: Key('assistant.model.${model.id}.done'),
              style: theme.textTheme.bodySmall,
            ),
          if (p?.error != null)
            Text(
              l10n.assistantModelDownloadFailed(p!.error!),
              key: Key('assistant.model.${model.id}.error'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
        ],
      ),
    );
  }
}
