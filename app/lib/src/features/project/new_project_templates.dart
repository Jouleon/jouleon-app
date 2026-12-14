// The converter templates of the "new project" dialog: grouped as the registry of Rust groups
// them (non-isolated, isolated, resonant, inverter), each a tile with a picture of its
// schematic, its name and a short description.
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

/// Short description of template [t] under its picture, `null` for none.
String? templateDescription(AppLocalizations l, Topology t) => switch (t) {
  Topology.buck => l.projectNewDescBuck,
  Topology.halfBridge => l.projectNewDescHalfBridge,
  Topology.b6 => l.projectNewDescB6,
  Topology.boost => l.projectNewDescBoost,
  Topology.dab => l.projectNewDescDab,
  Topology.fullBridge => l.projectNewDescFullBridge,
  Topology.flyback => l.projectNewDescFlyback,
  Topology.pushPull => l.projectNewDescPushPull,
  Topology.cllc => l.projectNewDescCllc,
  Topology.bidirectionalCll => l.projectNewDescBidirectionalCll,
  Topology.circuit => null,
};

/// Width of a template tile in logical px.
const double templateTileWidth = 260;

/// The entries of every template group: a heading and a wrap of tiles (picture of the
/// schematic, name, short description); choosing one pops the dialog with its [Topology].
/// [entries] and [previewOf] default to the registry and the Rust layouts; tests pass others
/// to show a template that is not calculated or has no layout.
List<Widget> newProjectTemplateOptions(
  BuildContext context, {
  List<TemplateInfoDto>? entries,
  SchematicDto? Function(Topology)? previewOf,
}) {
  final all = entries ?? templateRegistryEntries;
  final layoutOf = previewOf ?? templatePreviewSchematic;
  final out = <Widget>[];
  for (final group in TemplateGroupDto.values) {
    final infos = all.where((i) => i.group == group);
    if (infos.isEmpty) continue;
    out.add(_GroupHeading(group, templateText(infos.first.groupLabelKey)));
    out.add(
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final info in infos)
              _TemplateTile(info: info, preview: layoutOf(info.topology)),
          ],
        ),
      ),
    );
  }
  return out;
}

/// One template of the dialog: picture, name and description; disabled while the template
/// is not calculated.
class _TemplateTile extends StatelessWidget {
  const _TemplateTile({required this.info, required this.preview});

  final TemplateInfoDto info;
  final SchematicDto? preview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = templateText(info.labelKey);
    final description = templateDescription(context.l10n, info.topology);
    final on = info.implemented;
    final muted = on ? null : TextStyle(color: theme.disabledColor);
    return SizedBox(
      width: templateTileWidth,
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: Key('dialog.new.${info.topology.name}'),
          onTap: on ? () => Navigator.pop(context, info.topology) : null,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  height: 140,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface,
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: preview == null
                      ? Center(
                          child: Icon(
                            Icons.developer_board_outlined,
                            size: 40,
                            color: theme.disabledColor,
                          ),
                        )
                      : Padding(
                          padding: const EdgeInsets.all(4),
                          child: SchematicPreview(
                            key: Key(
                              'dialog.new.preview.${info.topology.name}',
                            ),
                            schematic: preview!,
                          ),
                        ),
                ),
                const SizedBox(height: 8),
                Text(
                  on ? name : context.l10n.projectNewNotAvailable(name),
                  style: theme.textTheme.titleSmall?.merge(muted),
                ),
                if (description != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    description,
                    key: Key('dialog.new.desc.${info.topology.name}'),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.merge(muted),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
