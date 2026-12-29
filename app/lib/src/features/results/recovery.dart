/// The reverse-recovery loss of a MOSFET in the loss tables and the report.
library;

import '../../../l10n/l10n.dart';

/// Whether the recovery of a hard-switched leg is part of the switching loss of this device: a MOSFET with a
/// switching loss and no recovery loss of its own. Its datasheet measures E_on with a freewheeling
/// diode, mostly the body diode of the same part, so E_on contains the recovery. "0 W" would read as if it had
/// been forgotten.
bool recoveryInSwitching({
  required bool mosfet,
  required double switchingW,
  required double recoveryW,
}) => mosfet && switchingW > 0 && recoveryW == 0;

/// Text of the recovery column: [value] of an own recovery loss, or where it is contained.
String recoveryText({
  required bool inSwitching,
  required String Function() value,
}) => inSwitching ? currentL10n.resultsRecoveryInSwitching : value();
