import 'dart:async';
import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/legal_text.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

/// F51 question 2: a driver whose account has no Terms acceptance on record
/// accepts the Terms and Conditions and the Privacy Policy once, at sign-in
/// or app start, before the dashboard (TermsAtSignInScreen). That is every
/// driver a company or the admin created, and every driver who signed up
/// before the app saved the acceptance (3 Nov 2026): the user chose all of
/// them (7 Dec 2026). A sign-up records it itself (FireStoreUtils.updateUser
/// with `acceptedTerms`).
abstract final class TermsAtSignIn {
  /// How long saving may take before the dashboard opens anyway: the write
  /// stays queued on a phone without a connection and is sent once it has
  /// one.
  static const Duration limit = Duration(seconds: 8);

  /// Writes the acceptance of [uid]. Replaced in tests.
  @visibleForTesting
  static Future<void> Function(String uid) write = FireStoreUtils.recordTermsAccepted;

  /// The driver's profile ([profile], `users/{uid}`) holds no acceptance. A
  /// value of any kind is one; so is a time just written and not sent yet
  /// ([pendingWrites]: until the server has it, the phone's copy shows the
  /// server's time as null).
  static bool needed(Map<String, dynamic> profile, {bool pendingWrites = false}) {
    if (profile[LegalText.acceptedAtField] != null) return false;
    return !(pendingWrites && profile.containsKey(LegalText.acceptedAtField));
  }

  /// Records that [uid] accepted. True when the dashboard may open: saved;
  /// still sending after [wait] (no connection: it stays queued); or refused
  /// by the security rules (the driver did accept, and is never kept from
  /// working over the record: they are asked again at the next sign-in).
  /// False on anything else (the profile is gone, an unexpected error): the
  /// driver may try again or log out.
  static Future<bool> save(String uid, {Duration wait = limit}) async {
    try {
      await write(uid).timeout(wait);
      return true;
    } on TimeoutException {
      log('Terms acceptance still sending: queued until the phone is online');
      return true;
    } on FirebaseException catch (e) {
      log('Terms acceptance not saved: ${e.code}');
      return e.code == 'permission-denied';
    } catch (e) {
      log('Terms acceptance not saved: $e');
      return false;
    }
  }
}
