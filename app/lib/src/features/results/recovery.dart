/// The reverse-recovery loss of a MOSFET in the loss tables and the report.
library;

import '../../../l10n/l10n.dart';

/// Whether the recovery of a hard-switched leg is part of the switching loss of this device: a MOSFET with a
/// switching loss, where no device of the result has a recovery loss of its own ([separate]). Its datasheet
/// measures E_on with a freewheeling diode, mostly the body diode of the same part, so E_on contains the
/// recovery. "0 W" would read as if it had been forgotten.
///
/// Not for the bridges that switch at zero voltage (full bridge, DAB, resonant converters, by the [role] of
/// the template): their switching loss is mostly E_off, which contains no recovery.
bool recoveryInSwitching({
  required bool mosfet,
  required double switchingW,
  required bool separate,
  String role = '',
}) =>
    mosfet &&
    switchingW > 0 &&
    !separate &&
    !role.startsWith('primary') &&
    !role.startsWith('secondary');

/// Text of the recovery column: [value] of an own recovery loss, or where it is contained.
String recoveryText({
  required bool inSwitching,
  required String Function() value,
}) => inSwitching ? currentL10n.resultsRecoveryInSwitching : value();
