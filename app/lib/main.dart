import 'package:flutter/material.dart';

import 'src/rust/api.dart';
import 'src/rust/frb_generated.dart';

Future<void> main() async {
  await RustLib.init();
  runApp(const JouleonApp());
}

class JouleonApp extends StatelessWidget {
  const JouleonApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Jouleon',
      theme: ThemeData(colorSchemeSeed: Colors.deepOrange, useMaterial3: true),
      darkTheme: ThemeData(
        colorSchemeSeed: Colors.deepOrange,
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      home: const BuckPage(),
    );
  }
}

/// Phase 0 demo: loss calculation of a synchronous buck converter in the Rust core.
class BuckPage extends StatefulWidget {
  const BuckPage({super.key});

  @override
  State<BuckPage> createState() => _BuckPageState();
}

class _BuckPageState extends State<BuckPage> {
  final _fields = <String, TextEditingController>{
    'V_in [V]': TextEditingController(text: '48'),
    'V_out [V]': TextEditingController(text: '12'),
    'I_out [A]': TextEditingController(text: '20'),
    'ΔI_L [A]': TextEditingController(text: '4'),
    'f_sw [kHz]': TextEditingController(text: '200'),
    'T_amb [°C]': TextEditingController(text: '40'),
    'R_th,ca [K/W]': TextEditingController(text: '2'),
  };
  late final List<ComponentInfo> _parts = listComponents();
  late String _part = _parts.first.id;
  BuckResult? _result;
  String? _error;

  double _v(String key) => double.tryParse(_fields[key]!.text.replaceAll(',', '.')) ?? double.nan;

  Future<void> _calculate() async {
    try {
      final r = await buckLosses(
        input: BuckInput(
          vIn: _v('V_in [V]'),
          vOut: _v('V_out [V]'),
          iOut: _v('I_out [A]'),
          iRipple: _v('ΔI_L [A]'),
          fSw: _v('f_sw [kHz]') * 1e3,
          highSide: _part,
          lowSide: _part,
          tAmbient: _v('T_amb [°C]'),
          rThCaseAmbient: _v('R_th,ca [K/W]'),
        ),
      );
      setState(() {
        _result = r;
        _error = null;
      });
    } catch (e) {
      setState(() {
        _result = null;
        _error = e.toString();
      });
    }
  }

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final inputs = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          initialValue: _part,
          decoration: const InputDecoration(labelText: 'Schalter (beide)'),
          items: [
            for (final p in _parts)
              DropdownMenuItem(value: p.id, child: Text('${p.id} · ${p.technology}')),
          ],
          onChanged: (v) => setState(() => _part = v ?? _part),
        ),
        for (final e in _fields.entries)
          TextField(
            controller: e.value,
            decoration: InputDecoration(labelText: e.key),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
          ),
        const SizedBox(height: 16),
        FilledButton(onPressed: _calculate, child: const Text('Berechnen')),
      ],
    );

    final r = _result;
    final results = r == null
        ? Text(_error ?? 'Parameter eingeben und berechnen.')
        : DataTable(
            columns: const [
              DataColumn(label: Text('')),
              DataColumn(label: Text('P_cond [W]'), numeric: true),
              DataColumn(label: Text('P_sw [W]'), numeric: true),
              DataColumn(label: Text('T_j [°C]'), numeric: true),
            ],
            rows: [
              DataRow(cells: [
                const DataCell(Text('High side')),
                DataCell(Text(r.highSideConductionW.toStringAsFixed(3))),
                DataCell(Text(r.highSideSwitchingW.toStringAsFixed(3))),
                DataCell(Text(r.highSideTJ.toStringAsFixed(1))),
              ]),
              DataRow(cells: [
                const DataCell(Text('Low side')),
                DataCell(Text(r.lowSideConductionW.toStringAsFixed(3))),
                const DataCell(Text('–')),
                DataCell(Text(r.lowSideTJ.toStringAsFixed(1))),
              ]),
              DataRow(cells: [
                const DataCell(Text('Summe')),
                const DataCell(Text('')),
                const DataCell(Text('')),
                DataCell(Text('${r.totalW.toStringAsFixed(3)} W')),
              ]),
            ],
          );

    return Scaffold(
      appBar: AppBar(title: Text('Jouleon · Rust-Kern ${coreVersion()}')),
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
                ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: children)
                : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
          );
        },
      ),
    );
  }
}
