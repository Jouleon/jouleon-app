// Import of a hand-drawn circuit from a photo (jouleon/jouleon#407): the photo with what was
// found in it on one side, questions, parts and the resulting schematic on the other. The parts
// are found on the device, placed by the user, or read by the cloud model of the assistant after
// the user agreed to send this photo; the wires are followed on the device. The circuit goes into
// the schematic editor or, for a recognised converter, into a new project of its template.
import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../layout.dart';
import '../../rust/api.dart' show Topology;
import '../../rust/schematic.dart';
import '../../rust/sketch.dart';
import '../../shell/app_view.dart';
import '../assistant/assistant_controller.dart';
import '../assistant/claude_code.dart';
import '../project/project_controller.dart';
import '../schematic/schematic_api.dart';
import '../schematic/schematic_preview.dart';
import '../schematic/schematic_project.dart';
import '../start/start_panel.dart' show startVisibleProvider;
import 'sketch_canvas.dart';
import 'sketch_controller.dart';
import 'sketch_panels.dart';
import 'sketch_photo.dart';
import 'sketch_texts.dart';

/// Opens the import. [onSchematic] takes the finished schematic; `false` keeps the import open
/// (the user wants to keep the old drawing). Without it the schematic becomes a new own-circuit
/// project.
Future<void> openSketchImport(
  BuildContext context, {
  Future<bool> Function(SchematicDto schematic)? onSchematic,
}) => Navigator.of(context, rootNavigator: true).push(
  MaterialPageRoute<void>(
    fullscreenDialog: true,
    builder: (_) => SketchImportPage(onSchematic: onSchematic),
  ),
);

/// Opens the project of a recognised converter [match] in place of the open one, after asking
/// about unsaved changes; `false` if the user keeps the old one.
Future<bool> openTemplateMatch(WidgetRef ref, TemplateMatchDto match) async {
  final project = match.project;
  if (project == null) return false;
  final confirm = ref.read(projectActionsProvider).confirmDiscard;
  if (confirm != null && !await confirm()) return false;
  ref.read(projectProvider.notifier).newFromFile(project);
  ref.read(startVisibleProvider.notifier).hide();
  ref.read(navigationRequestProvider.notifier).show(AppView.project);
  return true;
}

class SketchImportPage extends ConsumerStatefulWidget {
  const SketchImportPage({super.key, this.onSchematic});

  final Future<bool> Function(SchematicDto schematic)? onSchematic;

  @override
  ConsumerState<SketchImportPage> createState() => _SketchImportPageState();
}

class _SketchImportPageState extends ConsumerState<SketchImportPage> {
  final _canvas = GlobalKey<SketchCanvasState>();

  /// The circuit is being taken over.
  var _taking = false;

  @override
  void initState() {
    super.initState();
    // After the first build: the state must not change during it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_ctl.recoverPhoto());
    });
  }

  SketchController get _ctl => ref.read(sketchProvider.notifier);

  void _show(Offset at) => _canvas.currentState?.reveal(at);

  Future<bool> _ask({
    required String key,
    required String title,
    required String text,
    required String cancel,
    String? ok,
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          key: Key('sketch.$key'),
          title: Text(title),
          content: SingleChildScrollView(child: Text(text)),
          actions: [
            TextButton(
              key: Key('sketch.$key.cancel'),
              onPressed: () => Navigator.pop(c, false),
              child: Text(cancel),
            ),
            if (ok != null)
              FilledButton(
                key: Key('sketch.$key.ok'),
                onPressed: () => Navigator.pop(c, true),
                child: Text(ok),
              ),
          ],
        ),
      ) ??
      false;

  Future<void> _photo({bool camera = false}) async {
    final l = context.l10n;
    if (ref.read(sketchProvider).hasParts &&
        !await _ask(
          key: 'replace',
          title: l.sketchReplaceTitle,
          text: l.sketchDiscardText,
          cancel: l.sketchKeep,
          ok: l.sketchReplaceOk,
        )) {
      return;
    }
    await _ctl.choosePhoto(camera: camera);
  }

  /// Finds the parts on the device. The photo stays here, so only parts that would be replaced are
  /// a reason to ask.
  Future<void> _find() async {
    final l = context.l10n;
    if (ref.read(sketchProvider).hasParts &&
        !await _ask(
          key: 'again',
          title: l.sketchFindAgainTitle,
          text: l.sketchConsentReplaces,
          cancel: l.sketchKeep,
          ok: l.sketchFindButton,
        )) {
      return;
    }
    if (mounted) await _ctl.findParts();
  }

  /// Asks for this photo each time: it leaves the device.
  Future<void> _read() async {
    final l = context.l10n;
    final settings = ref.read(assistantProvider).settings;
    final ready =
        settings.cloudAllowed &&
        (settings.cloudAccess == CloudAccess.subscription ||
            settings.apiKey.trim().isNotEmpty);
    if (!ready) {
      await _ask(
        key: 'setup',
        title: l.sketchReadButton,
        text: l.sketchReadSetup,
        cancel: l.sketchClose,
      );
      return;
    }
    final again = ref.read(sketchProvider).hasParts;
    final ok = await _ask(
      key: 'consent',
      title: l.sketchConsentTitle,
      text: [
        l.sketchConsentText,
        // With parts in it the photo can no longer be cut.
        again ? l.sketchConsentReplaces : l.sketchConsentCrop,
        l.sketchConsentCheck,
      ].join('\n\n'),
      cancel: l.sketchCancel,
      ok: l.sketchConsentOk,
    );
    if (ok && mounted) await _ctl.read();
  }

  /// `true` if there are no open questions or the user takes the circuit as it is.
  Future<bool> _confirmQuestions() async {
    final n = ref.read(sketchProvider).questions;
    if (n == 0) return true;
    final l = context.l10n;
    return _ask(
      key: 'open',
      title: l.sketchOpenQuestionsTitle(n),
      text: l.sketchOpenQuestionsText,
      cancel: l.sketchOpenQuestionsBack,
      ok: l.sketchOpenQuestionsOk,
    );
  }

  /// Hands the finished circuit to [take] and closes the import if that returns `true`. Before,
  /// the field that is being typed in hands over its value (it does so when it loses the focus,
  /// in a microtask), and Rust answers for it.
  Future<void> _takeOver(Future<bool> Function(SketchReviewDto r) take) async {
    if (_taking) return;
    setState(() => _taking = true);
    try {
      FocusManager.instance.primaryFocus?.unfocus();
      await Future<void>.microtask(() {});
      // The field says what is wrong with it.
      if (!mounted || _ctl.invalidInput) return;
      await _ctl.settled();
      if (!mounted) return;
      final review = ref.read(sketchProvider).review;
      if (review == null || !await _confirmQuestions() || !mounted) return;
      if (await take(review) && mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _taking = false);
    }
  }

  Future<void> _takeSchematic() =>
      _takeOver((r) => (widget.onSchematic ?? _newCircuit)(r.schematic));

  Future<bool> _newCircuit(SchematicDto schematic) async {
    final confirm = ref.read(projectActionsProvider).confirmDiscard;
    if (confirm != null && !await confirm()) return false;
    ref.read(projectProvider.notifier).newCircuit(schematic: schematic);
    ref.read(startVisibleProvider.notifier).hide();
    ref.read(schematicProjectLinkProvider).editProjectCircuit();
    return true;
  }

  Future<void> _takeTemplate(Topology topology) => _takeOver((r) async {
    // The last change may have ended the match; the cards show that.
    final match = r.templates
        .where((m) => m.topology == topology && m.differences.isEmpty)
        .firstOrNull;
    return match != null && await openTemplateMatch(ref, match);
  });

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final st = ref.watch(sketchProvider);
    final phone = MediaQuery.sizeOf(context).width < compactWidth;
    return PopScope(
      canPop: !st.hasParts,
      onPopInvokedWithResult: (popped, _) async {
        if (popped || _taking) return;
        final leave = await _ask(
          key: 'leave',
          title: l.sketchLeaveTitle,
          text: l.sketchDiscardText,
          cancel: l.sketchKeep,
          ok: l.sketchLeaveOk,
        );
        if (leave && context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        key: const Key('sketch.page'),
        appBar: AppBar(
          title: Text(l.sketchTitle),
          actions: [
            if (st.photo != null)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: phone
                    ? IconButton.filled(
                        key: const Key('sketch.take'),
                        tooltip: l.sketchTake,
                        onPressed: _canTake(st) ? _takeSchematic : null,
                        icon: const Icon(Icons.check),
                      )
                    : FilledButton.icon(
                        key: const Key('sketch.take'),
                        onPressed: _canTake(st) ? _takeSchematic : null,
                        icon: const Icon(Icons.check),
                        label: Text(l.sketchTake),
                      ),
              ),
          ],
        ),
        // While the circuit is taken over nothing can be changed any more.
        body: SafeArea(
          child: AbsorbPointer(
            absorbing: _taking,
            child: Column(
              children: [
                if (st.error case final error?)
                  MaterialBanner(
                    key: const Key('sketch.error'),
                    content: SelectableText(error),
                    leading: const Icon(Icons.error_outline),
                    actions: [
                      TextButton(
                        onPressed: _ctl.clearError,
                        child: Text(l.sketchClose),
                      ),
                    ],
                  ),
                Expanded(
                  child: st.photo == null ? _start(context, st) : _work(st),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  bool _canTake(SketchState st) =>
      !_taking &&
      st.hasParts &&
      (st.review != null || st.reviewing) &&
      !st.reading;

  Widget _start(BuildContext context, SketchState st) {
    final l = context.l10n;
    if (st.loading) return const Center(child: CircularProgressIndicator());
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            spacing: 16,
            children: [
              const Icon(Icons.draw_outlined, size: 56),
              Text(
                kIsWeb ? l.sketchIntroNoCloud : l.sketchIntro,
                textAlign: TextAlign.center,
              ),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                alignment: WrapAlignment.center,
                children: [
                  if (ref.watch(sketchPhotoSourceProvider).hasCamera)
                    FilledButton.icon(
                      key: const Key('sketch.camera'),
                      onPressed: () => _photo(camera: true),
                      icon: const Icon(Icons.photo_camera_outlined),
                      label: Text(l.sketchTakePhoto),
                    ),
                  FilledButton.tonalIcon(
                    key: const Key('sketch.pick'),
                    onPressed: _photo,
                    icon: const Icon(Icons.image_outlined),
                    label: Text(l.sketchPickPhoto),
                  ),
                ],
              ),
              Text(
                l.sketchPhotoTips,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _work(SketchState st) => LayoutBuilder(
    builder: (context, c) {
      final photo = Column(
        children: [
          _tools(context, st),
          const Divider(height: 1),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(child: SketchCanvas(key: _canvas)),
                if (_toolHint(context, st) case final hint?)
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: 8,
                    child: IgnorePointer(
                      child: Center(
                        child: Material(
                          elevation: 2,
                          borderRadius: BorderRadius.circular(8),
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Text(hint, textAlign: TextAlign.center),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (st.reading || st.loading) _busy(context, st),
              ],
            ),
          ),
        ],
      );
      final panel = _panel(context, st);
      return c.maxWidth >= expandedWidth
          ? Row(
              children: [
                Expanded(child: photo),
                const VerticalDivider(width: 1),
                SizedBox(width: 380, child: panel),
              ],
            )
          : Column(
              children: [
                Expanded(flex: 3, child: photo),
                const Divider(height: 1),
                Expanded(flex: 2, child: panel),
              ],
            );
    },
  );

  Widget _busy(BuildContext context, SketchState st) => Positioned.fill(
    child: ColoredBox(
      color: Colors.black38,
      child: Center(
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 12,
              children: [
                const CircularProgressIndicator(),
                if (st.reading) ...[
                  Text(
                    st.cloud
                        ? context.l10n.sketchReading
                        : context.l10n.sketchFinding,
                  ),
                  TextButton(
                    key: const Key('sketch.read.cancel'),
                    onPressed: _ctl.cancelReading,
                    child: Text(context.l10n.sketchCancel),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );

  String? _toolHint(BuildContext context, SketchState st) {
    final l = context.l10n;
    return switch (st.tool) {
      SketchTool.part => l.sketchHintPart(sketchKindName(st.addKind)),
      SketchTool.text => l.sketchHintText,
      SketchTool.connect =>
        st.connectFrom == null ? l.sketchHintConnect : l.sketchHintConnectTo,
      SketchTool.crop => l.sketchHintCrop,
      SketchTool.select when !st.hasParts => l.sketchHintStart,
      SketchTool.select => null,
    };
  }

  Widget _tools(BuildContext context, SketchState st) {
    final l = context.l10n;
    final idle = !st.reading && !st.loading;
    final api = ref.read(schematicApiProvider);
    Widget tool(SketchTool t, IconData icon, String text) => IconButton(
      key: Key('sketch.tool.${t.name}'),
      tooltip: text,
      isSelected: st.tool == t,
      style: IconButton.styleFrom(
        backgroundColor: st.tool == t
            ? Theme.of(context).colorScheme.secondaryContainer
            : null,
      ),
      onPressed: idle ? () => _ctl.setTool(t) : null,
      icon: Icon(icon),
    );
    Widget action(String key, IconData icon, String text, VoidCallback? on) =>
        IconButton(
          key: Key('sketch.$key'),
          tooltip: text,
          onPressed: idle ? on : null,
          icon: Icon(icon),
        );
    return SizedBox(
      height: 52,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: st.hasParts
                ? FilledButton.tonalIcon(
                    key: const Key('sketch.find'),
                    onPressed: idle ? _find : null,
                    icon: const Icon(Icons.center_focus_strong_outlined),
                    label: Text(l.sketchFindButton),
                  )
                : FilledButton.icon(
                    key: const Key('sketch.find'),
                    onPressed: idle ? _find : null,
                    icon: const Icon(Icons.center_focus_strong_outlined),
                    label: Text(l.sketchFindButton),
                  ),
          ),
          // The web demo has no cloud model.
          if (!kIsWeb)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: OutlinedButton.icon(
                key: const Key('sketch.read'),
                onPressed: idle ? _read : null,
                icon: const Icon(Icons.auto_awesome_outlined),
                label: Text(l.sketchReadButton),
              ),
            ),
          tool(SketchTool.select, Icons.near_me_outlined, l.sketchToolSelect),
          MenuAnchor(
            menuChildren: [
              for (final k in sketchKinds(api))
                MenuItemButton(
                  key: Key('sketch.add.${k.name}'),
                  leadingIcon: SchematicSymbolIcon(kind: k, size: 28),
                  onPressed: () => _ctl.setTool(SketchTool.part, kind: k),
                  child: Text(sketchKindName(k)),
                ),
            ],
            builder: (context, menu, _) => TextButton.icon(
              key: const Key('sketch.tool.part'),
              style: TextButton.styleFrom(
                backgroundColor: st.tool == SketchTool.part
                    ? Theme.of(context).colorScheme.secondaryContainer
                    : null,
              ),
              onPressed: idle
                  ? () => menu.isOpen ? menu.close() : menu.open()
                  : null,
              icon: const Icon(Icons.add_box_outlined),
              label: Text(l.sketchToolPart),
            ),
          ),
          tool(
            SketchTool.connect,
            Icons.polyline_outlined,
            l.sketchToolConnect,
          ),
          tool(SketchTool.text, Icons.format_color_text, l.sketchToolText),
          if (!st.hasParts) ...[
            tool(SketchTool.crop, Icons.crop, l.sketchToolCrop),
            action(
              'rotate',
              Icons.rotate_90_degrees_cw_outlined,
              l.sketchRotate,
              _ctl.rotatePhoto,
            ),
          ],
          const VerticalDivider(),
          action(
            'undo',
            Icons.undo,
            l.sketchUndo,
            st.canUndo ? _ctl.undo : null,
          ),
          action(
            'redo',
            Icons.redo,
            l.sketchRedo,
            st.canRedo ? _ctl.redo : null,
          ),
          action(
            'delete.selection',
            Icons.delete_outline,
            l.sketchDelete,
            st.selectedPart != null || st.selectedText != null
                ? _ctl.deleteSelection
                : null,
          ),
          action('fit', Icons.fit_screen_outlined, l.sketchFit, () {
            _canvas.currentState?.fit();
          }),
          if (ref.watch(sketchPhotoSourceProvider).hasCamera)
            action(
              'camera',
              Icons.photo_camera_outlined,
              l.sketchTakePhoto,
              () => _photo(camera: true),
            ),
          action('pick', Icons.image_outlined, l.sketchPickPhoto, _photo),
        ],
      ),
    );
  }

  Widget _panel(BuildContext context, SketchState st) {
    final l = context.l10n;
    final open = st.review?.issues.where((i) => i.level.index < 2).length ?? 0;
    return DefaultTabController(
      length: 3,
      child: Column(
        children: [
          TabBar(
            tabs: [
              Tab(
                key: const Key('sketch.tab.issues'),
                text: open == 0
                    ? l.sketchTabIssues
                    : l.sketchTabIssuesOpen(open),
              ),
              Tab(key: const Key('sketch.tab.parts'), text: l.sketchTabParts),
              Tab(key: const Key('sketch.tab.result'), text: l.sketchTabResult),
            ],
          ),
          // Keeps its height: the list does not jump while the wires are followed.
          SizedBox(
            height: 3,
            child: st.reviewing ? const LinearProgressIndicator() : null,
          ),
          Expanded(
            child: TabBarView(
              children: [
                Builder(
                  builder: (context) => SketchIssueList(
                    onShow: _show,
                    onEdit: () => DefaultTabController.of(context).animateTo(1),
                  ),
                ),
                SketchPartList(onShow: _show),
                SketchResult(
                  onTemplate: (m) => unawaited(_takeTemplate(m.topology)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
