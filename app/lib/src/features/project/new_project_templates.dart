// The converter templates of the "new project" dialog: grouped as the registry of Rust groups
// them (non-isolated, isolated, resonant, inverter), each with a picture of its schematic.
// Which templates exist, their groups and whether they are calculated come from the registry
// (`template_registry()`); the pictures are the schematics Rust lays out for a new project.
import 'package:material_ui/material_ui.dart';

import '../../rust/api.dart';
import '../../rust/schematic.dart';
import '../schematic/schematic_preview.dart';
import '../../../l10n/l10n.dart';
import 'template_registry.dart';

/// The schematic of a new project of [t] as Rust lays it out, `null` while the template has
/// no layout (or the layout fails). Computed once per template.
SchematicDto? templatePreviewSchematic(Topology t) =>
    _previews.putIfAbsent(t, () {
      try {
        return projectTemplateSchematic(project: projectNew(topology: t));
      } catch (_) {
        return null;
      }
    });

final Map<Topology, SchematicDto?> _previews = {};

/// Heading of a group of the dialog.
class _GroupHeading extends StatelessWidget {
  const _GroupHeading(this.group, this.text);

  final TemplateGroupDto group;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
    child: Text(
      text,
      key: Key('dialog.new.group.${group.name}'),
      style: Theme.of(context).textTheme.labelLarge,
    ),
  );
}

/// The entries of every template group; choosing one pops the dialog with its [Topology].
/// [entries] and [previewOf] default to the registry and the Rust layouts; tests pass others
/// to show a template that is not calculated or has no layout.
List<Widget> newProjectTemplateOptions(
  BuildContext context, {
  List<TemplateInfoDto>? entries,
  SchematicDto? Function(Topology)? previewOf,
}) {
  final all = entries ?? templateRegistryEntries;
  final layoutOf = previewOf ?? templatePreviewSchematic;
  final theme = Theme.of(context);
  final out = <Widget>[];
  for (final group in TemplateGroupDto.values) {
    final infos = all.where((i) => i.group == group);
    if (infos.isEmpty) continue;
    out.add(_GroupHeading(group, templateText(infos.first.groupLabelKey)));
    for (final info in infos) {
      final name = templateText(info.labelKey);
      final preview = layoutOf(info.topology);
      out.add(
        SimpleDialogOption(
          key: Key('dialog.new.${info.topology.name}'),
          onPressed: info.implemented
              ? () => Navigator.pop(context, info.topology)
              : null,
          child: Row(
            children: [
              Container(
                width: 112,
                height: 64,
                decoration: BoxDecoration(
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: preview == null
                    ? Icon(
                        Icons.developer_board_outlined,
                        color: theme.disabledColor,
                      )
                    : Padding(
                        padding: const EdgeInsets.all(2),
                        child: SchematicPreview(
                          key: Key('dialog.new.preview.${info.topology.name}'),
                          schematic: preview,
                        ),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  info.implemented
                      ? name
                      : context.l10n.projectNewNotAvailable(name),
                  style: info.implemented
                      ? null
                      : TextStyle(color: theme.disabledColor),
                ),
              ),
            ],
          ),
        ),
      );
    }
  }
  return out;
}
