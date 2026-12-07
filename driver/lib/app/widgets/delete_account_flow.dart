import 'package:driver/controllers/dash_board_controller.dart';
import 'package:driver/utils/account_reauth.dart';
import 'package:driver/utils/account_removal.dart';

/// Delete Account on every driver dashboard (food, cab, parcel, rental and
/// the company owner's): the website checks and deletes the account
/// (spec F30, [AccountRemovalFlow]). Offered only to the accounts that may
/// ([UserModel.canDeleteOwnAccount]).
abstract final class DeleteAccountFlow {
  static Future<void> start() => AccountRemovalFlow.own(
    reauth: AccountReauth.confirm,
    // Stopped first: a location tick after the users document is gone must
    // not run (or write) with a deleted account.
    before: DriverSessions.stopAll,
    kept: () async => DriverSessions.resumeAll(),
    // Ends the session without writing to the deleted users document, and
    // stops this phone receiving the account's job pushes. The flow has said
    // that the account is deleted.
    done: () => DriverSessions.endDeletedAccount(message: null),
  );
}
