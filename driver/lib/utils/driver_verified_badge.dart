/// Whether the green "Verified" badge (client point 111) goes after a
/// driver's own name in the Driver app. One decision for every dashboard
/// and the edit profile hero; unit tested in `test/verified_driver_test.dart`.
library;

import 'package:driver/models/user_model.dart';
import 'package:driver/services/driver_document_status.dart';
import 'package:driver/utils/account_status.dart';
import 'package:driver/utils/document_verification.dart';
import 'package:driver/utils/verified_rules.dart';

abstract final class DriverVerifiedBadge {
  /// [user] is verified: `users.isDocumentVerify == true`
  /// ([VerifiedRules.documents], never `isAutoVerify`), and the status this
  /// app shows for the same person agrees ([DocumentVerification.showsVerified]):
  /// for a company driver (`ownerId` set, not the owner) the overall status
  /// computed from the required documents must be verified once one is known
  /// ([overall] when the caller has it, else [DocumentStatusCache]); for a
  /// platform driver, a fleet owner or a store's delivery man the flag alone
  /// decides. No profile (not loaded yet) is never verified.
  ///
  /// Read inside the screen's `GetX` / `Obx` builder: the profile is the
  /// controller's reactive `userModel` and [DocumentStatusCache] is an
  /// observable map, so an approval shows without a restart.
  static bool of(UserModel? user, {DocumentOverallStatus? overall}) {
    if (user == null || !VerifiedRules.documents(user.isDocumentVerify)) return false;
    if (overall != null && DriverDocumentStatus.isCompanyDriver(user)) return overall == DocumentOverallStatus.verified;
    return DocumentVerification.showsVerified(user);
  }

  /// The badge after the driver's own name (F33): green when [of], grey when
  /// not, nothing while the profile is not loaded yet (no id).
  static AccountMark mark(UserModel? user, {DocumentOverallStatus? overall}) {
    if (user == null || (user.id ?? '').trim().isEmpty) return AccountMark.none;
    return AccountMark.flag(of(user, overall: overall));
  }

  /// A driver of a company list, already read: [mark], black when the
  /// server says the account is deleted ([server], from AccountStatus).
  static AccountMark listed(UserModel driver, AccountMark server) => server.isDeleted ? AccountMark.deleted : mark(driver);
}
