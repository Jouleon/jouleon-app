// Read-only view of the schematic that a template project stores (format v11,
// `study.schematic`): pan and zoom only, plus the button that turns the project into an own
// circuit. The schematic is laid out by Rust from the operating point and the parts
// (`project_file_refresh_template_schematic`); this widget only shows it.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../error_log.dart';
import '../../messages.dart';
import '../../rust/schematic.dart';
import '../project/project_controller.dart';
import '../project/project_edit.dart' show topologyLabel;
import 'schematic_canvas.dart';
import 'schematic_controller.dart';
import 'schematic_model.dart';
import 'schematic_project.dart';

/// The stored schematic of the open project if it is a template project that has one.
final templateSchematicProvider = Provider<SchematicDto?>((ref) {
  final study = ref.watch(projectProvider.select((s) => s.project.study));
  return study.circuit == null ? study.schematic : null;
});

class TemplateSchematicView extends ConsumerWidget {
  const TemplateSchematicView({
    super.key,
    required this.schematic,
    this.onOpenFreeEditor,
  });

  final SchematicDto schematic;

  /// Switches the page to the free editor (the editor's own document).
  final VoidCallback? onOpenFreeEditor;

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l10n = context.l10n;
    final confirm = ref.read(projectActionsProvider).confirmDiscard;
    if (confirm != null && !await confirm()) return;
    try {
      final generation = ref
          .read(projectProvider.notifier)
          .newCircuitFromTemplate();
      if (generation == null) return;
      ref.read(schematicProjectLinkProvider).editProjectCircuit();
    } catch (e, st) {
      ErrorReporter.instance.reportFfi(e, st, 'template as circuit');
      messenger?.showSnackBar(
        SnackBar(
          content: Text(l10n.projectTemplateEditFailed(localizedError(e))),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    // The stored schematic's title is Rust's English template name ("Buck converter"); the
    // hint names the template in the interface language instead.
    final topology = ref.watch(
      projectProvider.select((s) => s.project.study.topology),
    );
    return Scaffold(
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  l10n.schematicTemplateReadOnlyHint(topologyLabel(topology)),
                  key: const Key('schematic.template.hint'),
                ),
                FilledButton.icon(
                  key: const Key('schematic.template.edit'),
                  icon: const Icon(Icons.edit_outlined),
                  label: Text(l10n.schematicTemplateEditButton),
                  onPressed: () => _edit(context, ref),
                ),
                if (onOpenFreeEditor != null)
                  TextButton(
                    key: const Key('schematic.template.freeEditor'),
                    onPressed: onOpenFreeEditor,
                    child: Text(l10n.schematicTemplateFreeEditorButton),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            // A scope of its own, so that the editor's document is not touched.
            child: ProviderScope(
              overrides: [
                schematicProvider.overrideWith(SchematicController.new),
              ],
              child: _Canvas(schematic: schematic),
            ),
          ),
        ],
      ),
    );
  }
}

/// Canvas of the stored schematic in the view's own [schematicProvider] scope.
class _Canvas extends ConsumerStatefulWidget {
  const _Canvas({required this.schematic});

  final SchematicDto schematic;

  @override
  ConsumerState<_Canvas> createState() => _CanvasState();
}

class _CanvasState extends ConsumerState<_Canvas> {
  final _canvasKey = GlobalKey<SchematicCanvasState>();

  @override
  void initState() {
    super.initState();
    _show();
  }

  @override
  void didUpdateWidget(_Canvas old) {
    super.didUpdateWidget(old);
    if (!sameDoc(old.schematic, widget.schematic)) _show();
  }

  void _show() {
    Future.microtask(() {
      if (!mounted) return;
      ref.read(schematicProvider.notifier).load(widget.schematic);
      _fitSoon();
    });
  }

  void _fitSoon() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final c = _canvasKey.currentState;
    final size = c?.context.size;
    if (c != null && size != null) c.fit(size);
  });

  Size? _size;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // The drawing follows the width of its pane until the user zooms or moves it.
      final size = constraints.biggest;
      if (_size != null &&
          _size != size &&
          (_canvasKey.currentState?.isFitted ?? false)) {
        _fitSoon();
      }
      _size = size;
      return SchematicCanvas(key: _canvasKey, readOnly: true);
    },
  );
}
