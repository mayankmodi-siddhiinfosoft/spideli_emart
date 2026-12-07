import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/collection_name.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/service/account_marks.dart';
import 'package:customer/service/finance_account_marks.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/verified_lookup.dart';
import 'package:customer/utils/account_status.dart';
import 'package:customer/utils/verified_rules.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:get/get.dart';

/// The signed-in customer's own green "Verified" badge (client point 111,
/// APP-SPEC-111-VERIFIED-BADGE.md section 4.1: Finance KYC approved,
/// [VerifiedRules.customer]), kept live by ONE listener on `users/{uid}` for
/// the session, so an admin approval shows without reopening the app. Wrap
/// only the badge in `Obx` and read [customer].
abstract final class VerifiedSelf {
  /// The signed-in customer is verified. False while signed out.
  static final RxBool customer = false.obs;

  /// The signed-in customer's own badge (Spideli F33): green when verified,
  /// grey when not, [AccountMark.none] while signed out or not loaded yet.
  static final Rx<AccountMark> mark = AccountMark.none.obs;

  static StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _subscription;

  /// Starts (or restarts) the listener for [uid], once the signed-in
  /// customer's profile is loaded. Seeds [customer] from
  /// `Constant.userModel` when it is that customer, and on every snapshot
  /// copies `kycStatus` / `kycLevel` onto it. A listener error keeps the last
  /// value.
  static void start(String uid) {
    _subscription?.cancel();
    _subscription = null;
    // Answers (and refusals) kept while signed out or for another account.
    VerifiedLookup.reset();
    AccountStatus.reset();
    AccountMarks.reset();
    FinanceMarks.reset();
    final String id = uid.trim();
    final UserModel? me = Constant.userModel;
    final bool? kyc = id.isNotEmpty && me != null && me.id == id ? me.kycVerified : null;
    customer.value = kyc == true;
    mark.value = AccountMark.flag(kyc);
    if (id.isEmpty) return;
    try {
      _subscription = FireStoreUtils.fireStore
          .collection(CollectionName.users)
          .doc(id)
          .snapshots()
          .listen(
            (snapshot) {
              final Map<String, dynamic>? data = snapshot.data();
              customer.value = VerifiedRules.customerOf(data);
              // No profile (being deleted): no badge on one's own name.
              mark.value = data == null ? AccountMark.none : AccountMark.flag(customer.value);
              final UserModel? current = Constant.userModel;
              if (current != null && current.id == id) {
                current.kycStatus = data?['kycStatus']?.toString();
                current.kycLevel = data?['kycLevel']?.toString();
              }
            },
            onError: (Object error) => debugPrint('VerifiedSelf: listener failed (${error.runtimeType})'),
          );
    } catch (error) {
      debugPrint('VerifiedSelf: listener not started (${error.runtimeType})');
    }
  }

  /// Stops the listener when the customer signs out or deletes the account.
  static void stop() {
    _subscription?.cancel();
    _subscription = null;
    customer.value = false;
    mark.value = AccountMark.none;
    VerifiedLookup.reset();
    AccountStatus.reset();
    AccountMarks.reset();
    FinanceMarks.reset();
  }

  /// [stop], for tests.
  @visibleForTesting
  static void reset() => stop();
}
