/// Who gets the green "Verified" badge after their name (client point 111,
/// APP-SPEC-111-VERIFIED-BADGE.md section 1). One rule per role, identical in
/// the five apps and the admin panel (`spideliCustomerKycVerified()` /
/// `spideliVerifiedBadge()`). Missing, unreadable or unknown data is never
/// verified.
///
/// Pure, unit tested in `test/verified_badge_test.dart`.
library;

import 'package:spideliprovider/model/worker_verification_status.dart';

abstract final class VerifiedRules {
  /// Customer (APP-SPEC-111 section 1, "Customer"): Finance KYC approved, i.e.
  /// `users/{uid}.kycStatus` is "approved" or `kycLevel` is non-empty and not
  /// "none" (both compared trimmed, lower-case). Never `isDocumentVerify`
  /// (false on every customer) and never a business account approval alone.
  static bool customer({Object? kycStatus, Object? kycLevel}) {
    final String level = _text(kycLevel);
    return _text(kycStatus) == 'approved' || (level.isNotEmpty && level != 'none');
  }

  /// [customer] read from a `users/{uid}` document (null: none, or not read).
  static bool customerOf(Map<String, dynamic>? user) => user != null && customer(kycStatus: user['kycStatus'], kycLevel: user['kycLevel']);

  /// Driver, provider, store owner and worker (APP-SPEC-111 section 1): the
  /// admin (or, for a worker, its provider) approved the documents, i.e.
  /// `isDocumentVerify == true`. Only a real `true`: a string "true", a number
  /// or a missing field is not verified. Never `isAutoVerify`.
  static bool documents(Object? isDocumentVerify) => isDocumentVerify == true;

  /// Store (APP-SPEC-111 section 1, "Store (Vendor)"): `vendors/{id}.isDocumentVerify`
  /// when the store document holds a bool ([storeFlag]); only when it holds
  /// none (an older store) the owner's `users/{author}.isDocumentVerify`
  /// ([ownerFlag]).
  static bool store({Object? storeFlag, Object? ownerFlag}) => storeFlag is bool ? storeFlag : ownerFlag == true;

  /// The store document's own flag settles [store], so the owner's
  /// `users/{author}` need not be read.
  static bool storeDecides(Object? storeFlag) => storeFlag is bool;

  /// Worker (APP-SPEC-111 section 1, "Worker"): its provider approved the
  /// documents, `providers_workers/{id}.isDocumentVerify == true` ([flag]).
  /// Where this app also computes the worker's document status ([overall],
  /// `WorkerVerificationStatusRules.overall`), it must say Verified too, so
  /// the badge never contradicts a status shown on the same screen; null =
  /// not computed here, the flag alone decides.
  static bool worker({Object? flag, WorkerOverallStatus? overall}) => flag == true && (overall == null || overall == WorkerOverallStatus.verified);

  static String _text(Object? value) => (value?.toString() ?? '').trim().toLowerCase();
}
