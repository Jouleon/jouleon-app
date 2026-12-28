// The note that the last calculation belongs to other inputs than the project has now
// (jouleon/jouleon-app#51), above the results and the report with their PDF export.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../rust/api.dart';
import '../../rust/magnetics.dart';
import '../project/project_controller.dart';
import '../project/project_edit.dart';

/// Whether the inputs of the open project changed after the last "Calculate" in a way that can
/// change its results. `false` without a calculation.
final resultsOutdatedProvider = Provider<bool>((ref) {
  final (calculated, project, simulation) = ref.watch(
    projectProvider.select((s) => (s.calculated, s.project, s.simulation)),
  );
  if (calculated == null) return false;
  if (identical(calculated.project, project) &&
      identical(calculated.simulation, simulation)) {
    return false;
  }
  try {
    return _balanceInputs(calculated) !=
        _balanceInputs(
          ProjectFileDto(project: project, simulation: simulation),
        );
  } catch (_) {
    // Not serialisable, unlike the calculated inputs.
    return true;
  }
});

/// What the loss balance of [file] depends on, as the project file Rust writes (the DTOs
/// compare nested lists by identity): without the name, the sections of the other pages (sweep,
/// load profile, optimizer, magnetics designs) and components that no part uses, which saving
/// drops.
String _balanceInputs(ProjectFileDto file) {
  final p = file.project;
  final inductor = p.study.inductor;
  return projectFileToJson(
    file: ProjectFileDto(
      project: projectDropUnusedComponents(
        project: ProjectDto(
          name: '-',
          parts: p.parts,
          thermal: p.thermal,
          study: inductor?.design == null
              ? p.study
              : p.study.copyWith(
                  inductor: () => inductor!.copyWith(
                    design: () => _balanceDesign(inductor.design!),
                  ),
                ),
          componentsJson: p.componentsJson,
        ),
      ),
      simulation: file.simulation,
    ),
  );
}

/// Of a magnetics design the loss balance reads the temperature factor of the core loss only
/// (`steinmetz_t`), so everything else gets a fixed value; `null` without the factor.
InductorDesignDto? _balanceDesign(InductorDesignDto d) => d.steinmetzT == null
    ? null
    : InductorDesignDto(
        core: '-',
        gap: 0,
        fringing: false,
        conductor: const ConductorDto(
          kind: ConductorKind.round,
          d: 1e-3,
          dOuter: 1e-3,
        ),
        steinmetzT: d.steinmetzT,
      );

/// [child] (results of the last calculation), below the note while they are outdated.
class WithOutdatedNote extends ConsumerWidget {
  const WithOutdatedNote({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (ref.watch(resultsOutdatedProvider))
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Row(
            children: [
              Icon(
                Icons.info_outline,
                size: 18,
                color: Theme.of(context).colorScheme.tertiary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  context.l10n.resultsOutdated,
                  key: const Key('results.outdated'),
                ),
              ),
            ],
          ),
        ),
      // Keeps its state when the note comes and goes.
      Expanded(key: const ValueKey('results.child'), child: child),
    ],
  );
}
