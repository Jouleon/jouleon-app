// What a datasheet says about freewheeling and recovery of a MOSFET: fields of the datasheet and PLECS import.
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../rust/api.dart';
import '../../units.dart';

/// The entries of [FreewheelFields].
class FreewheelInput {
  FreewheelKindDto? eOnDiode;
  bool recoveryFree = false;
  final other = TextEditingController();

  /// The entered data, `null` if the second energy is not a number or negative.
  FreewheelDto? read() {
    final text = other.text.trim();
    final energy = eOnDiode == null || text.isEmpty ? null : parseSi(text);
    if (eOnDiode != null && text.isNotEmpty && !((energy ?? -1) >= 0)) {
      return null;
    }
    return FreewheelDto(
      eOnDiode: eOnDiode,
      eOnOther: energy,
      recoveryFree: recoveryFree,
    );
  }

  void dispose() => other.dispose();
}

/// Freewheeling diode of the E_on measurement, optionally the energy with the other kind of diode
/// ([secondEnergy]), and whether the part has a recovery. For an [igbt] only whether its antiparallel diode has one.
class FreewheelFields extends StatelessWidget {
  const FreewheelFields({
    super.key,
    required this.input,
    required this.onChanged,
    this.secondEnergy = true,
    this.igbt = false,
  });

  final FreewheelInput input;
  final VoidCallback onChanged;
  final bool secondEnergy;
  final bool igbt;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (!igbt)
          SizedBox(
            width: 320,
            child: DropdownButtonFormField<FreewheelKindDto?>(
              key: const Key('freewheel.diode'),
              initialValue: input.eOnDiode,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: l.freewheelTitle,
                isDense: true,
              ),
              items: [
                DropdownMenuItem(child: Text(l.freewheelUnknown)),
                DropdownMenuItem(
                  value: FreewheelKindDto.withRecovery,
                  child: Text(l.freewheelWithRecovery),
                ),
                DropdownMenuItem(
                  value: FreewheelKindDto.withoutRecovery,
                  child: Text(l.freewheelWithoutRecovery),
                ),
              ],
              onChanged: (v) {
                input.eOnDiode = v;
                onChanged();
              },
            ),
          ),
        if (!igbt && secondEnergy && input.eOnDiode != null)
          SizedBox(
            width: 320,
            child: ValueListenableBuilder(
              valueListenable: input.other,
              builder: (context, text, _) => TextField(
                key: const Key('freewheel.other'),
                controller: input.other,
                decoration: InputDecoration(
                  labelText: l.freewheelOther,
                  // Shows how the entry was read: without a prefix it is in J, not mJ.
                  helperText: switch (parseSi(text.text)) {
                    null => l.freewheelOtherHint,
                    final e => '= ${formatSiAny(e, 'J')}',
                  },
                  helperMaxLines: 3,
                  suffixText: 'J',
                  isDense: true,
                ),
              ),
            ),
          ),
        SizedBox(
          width: 320,
          child: CheckboxListTile(
            key: const Key('freewheel.recoveryFree'),
            value: input.recoveryFree,
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(
              igbt ? l.freewheelDiodeRecoveryFree : l.freewheelRecoveryFree,
            ),
            onChanged: (v) {
              input.recoveryFree = v ?? false;
              onChanged();
            },
          ),
        ),
      ],
    );
  }
}
