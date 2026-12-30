/// The reverse-recovery loss of a position in the loss tables and the report.
library;

import '../../../l10n/l10n.dart';
import '../../rust/api.dart';

/// Text of the recovery column: the [value] of an own recovery loss, or where the recovery is counted. "0 W" would
/// read as if it had been forgotten.
String recoveryText(RecoveryPlace place, String Function() value) =>
    switch (place) {
      RecoveryPlace.ownValue => value(),
      RecoveryPlace.inSwitching => currentL10n.resultsRecoveryInSwitching,
      RecoveryPlace.absent => currentL10n.resultsRecoveryAbsent,
      RecoveryPlace.notCounted => currentL10n.resultsRecoveryNotCounted,
      RecoveryPlace.unknown => currentL10n.resultsRecoveryUnknown,
    };

/// Whether the note on the recovery column is needed below a table with these [places].
bool needsRecoveryNote(Iterable<RecoveryPlace> places) =>
    places.any((p) => p != RecoveryPlace.ownValue);
