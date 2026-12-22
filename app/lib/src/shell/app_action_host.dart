// The link from the assistant and the conversation to the app actions (`app_actions.dart`).
// The actions use both of them, so these two know only this slot, never the actions.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../rust/app_actions.dart';

/// Runs app actions for the assistant.
class AppActionHost {
  const AppActionHost({required this.run, required this.stop});

  /// Performs one action and answers when it has ended.
  final Future<AppActionReplyDto> Function(AppActionDto action) run;

  /// Ends waiting for the user or a calculation.
  final void Function() stop;
}

/// The host while the conversation is there to show the cards of the actions, else `null`.
final appActionHostProvider =
    NotifierProvider<AppActionHostSlot, AppActionHost?>(AppActionHostSlot.new);

class AppActionHostSlot extends Notifier<AppActionHost?> {
  /// An action is running, so that what the project does now is its doing.
  bool acting = false;

  @override
  AppActionHost? build() => null;

  void set(AppActionHost? host) => state = host;
}
