import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../rust/api.dart';
import '../../units.dart';
import 'buck_controller.dart';
import '../../messages.dart';

/// One numeric input of the buck screen: label, SI unit and default text.
class _Field {
  const _Field(this.key, this.label, this.unit, this.initial);

  final String key;
  final String label;
  final String unit;
  final String initial;
}

const _fields = [
  _Field('vIn', 'V_in', 'V', '48'),
  _Field('vOut', 'V_out', 'V', '12'),
  _Field('iOut', 'I_out', 'A', '20'),
  _Field('iRipple', 'ΔI_L', 'A', '4'),
  _Field('fSw', 'f_sw', 'Hz', '200k'),
  _Field('tAmbient', 'T_amb', '°C', '40'),
  _Field('rThCa', 'R_th,ca', 'K/W', '2'),
];

/// Phase 0 demo: loss calculation of a synchronous buck converter in the Rust core.
class BuckPage extends ConsumerStatefulWidget {
  const BuckPage({super.key});

  @override
  ConsumerState<BuckPage> createState() => _BuckPageState();
}

class _BuckPageState extends ConsumerState<BuckPage> {
  final _formKey = GlobalKey<FormState>();
  final _controllers = {
    for (final f in _fields) f.key: TextEditingController(text: f.initial),
  };
  String? _part;

  double _value(String key) => parseSi(_controllers[key]!.text)!;

  void _calculate() {
    if (!_formKey.currentState!.validate()) return;
    final part = _part ?? ref.read(componentsProvider).first.id;
    ref
        .read(buckResultProvider.notifier)
        .calculate(
          BuckInput(
            vIn: _value('vIn'),
            vOut: _value('vOut'),
            iOut: _value('iOut'),
            iRipple: _value('iRipple'),
            fSw: _value('fSw'),
            highSide: part,
            lowSide: part,
            tAmbient: _value('tAmbient'),
            rThCaseAmbient: _value('rThCa'),
          ),
        );
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final parts = ref.watch(componentsProvider);
    final result = ref.watch(buckResultProvider);
    final part = _part ?? parts.first.id;

    final inputs = Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<String>(
            key: const Key('buck.part'),
            initialValue: part,
            // Library ids can be long; never overflow the 320 px input column.
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Schalter (beide)'),
            items: [
              for (final p in parts)
                DropdownMenuItem(
                  value: p.id,
                  child: Text(
                    '${p.id} · ${p.technology}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (v) => setState(() => _part = v),
          ),
          for (final f in _fields)
            TextFormField(
              key: Key('buck.${f.key}'),
              controller: _controllers[f.key],
              decoration: InputDecoration(
                labelText: f.label,
                suffixText: f.unit,
                helperText: f.key == 'fSw'
                    ? 'SI-Präfixe: 200k, 4.7µ, 10m'
                    : null,
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: (t) => parseSi(t ?? '') == null ? 'Keine Zahl' : null,
              onFieldSubmitted: (_) => _calculate(),
            ),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('buck.calculate'),
            onPressed: result.isLoading ? null : _calculate,
            child: const Text('Berechnen (Ctrl+Enter)'),
          ),
        ],
      ),
    );

    final results = switch (result) {
      AsyncData(value: final r?) => _ResultTable(r),
      AsyncError(:final error) => Text(
        'Fehler: ${germanError(error)}',
        key: const Key('buck.error'),
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
      AsyncLoading() => const Center(child: CircularProgressIndicator()),
      _ => const Text('Parameter eingeben und berechnen.'),
    };

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true):
            _calculate,
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text('Jouleon · Rust-Kern ${ref.watch(coreVersionProvider)}'),
        ),
        body: LayoutBuilder(
          builder: (context, c) {
            // Desktop first: side by side on wide windows, stacked on phones.
            final wide = c.maxWidth > 800;
            final children = [
              SizedBox(width: wide ? 320 : null, child: inputs),
              const SizedBox(width: 24, height: 24),
              if (wide) Expanded(child: results) else results,
            ];
            return SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: children,
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: children,
                    ),
            );
          },
        ),
      ),
    );
  }
}

class _ResultTable extends StatelessWidget {
  const _ResultTable(this.r);

  final BuckResult r;

  @override
  Widget build(BuildContext context) {
    return DataTable(
      key: const Key('buck.result'),
      columns: const [
        DataColumn(label: Text('')),
        DataColumn(label: Text('P_cond'), numeric: true),
        DataColumn(label: Text('P_sw'), numeric: true),
        DataColumn(label: Text('T_j'), numeric: true),
      ],
      rows: [
        DataRow(
          cells: [
            const DataCell(Text('High side')),
            DataCell(Text(formatSi(r.highSideConductionW, 'W'))),
            DataCell(Text(formatSi(r.highSideSwitchingW, 'W'))),
            DataCell(Text(formatCelsius(r.highSideTJ))),
          ],
        ),
        DataRow(
          cells: [
            const DataCell(Text('Low side')),
            DataCell(Text(formatSi(r.lowSideConductionW, 'W'))),
            const DataCell(Text('–')),
            DataCell(Text(formatCelsius(r.lowSideTJ))),
          ],
        ),
        DataRow(
          cells: [
            const DataCell(Text('Summe')),
            const DataCell(Text('')),
            const DataCell(Text('')),
            DataCell(
              Text(formatSi(r.totalW, 'W'), key: const Key('buck.total')),
            ),
          ],
        ),
      ],
    );
  }
}
