import 'package:customer/constant/collection_name.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/verified_rules.dart';
import 'package:firebase_auth/firebase_auth.dart' show FirebaseAuth;
import 'package:firebase_core/firebase_core.dart' show FirebaseException;
import 'package:flutter/foundation.dart' show visibleForTesting;

/// Whether a store, store owner, driver, provider, customer or worker is
/// verified, for the green badge after their name (client point 111,
/// APP-SPEC-111-VERIFIED-BADGE.md section 1; rules in [VerifiedRules]).
///
/// Each document is read at most once per session (one cached Future per id,
/// shared by every name on screen). Answers false without a read for an empty
/// id, and for `users` / `providers_workers` while nobody is signed in (a
/// guest: the rules refuse those reads). A failed read answers false: a
/// refused one (permission-denied) is kept until [reset] (sign-in, sign-out);
/// any other (offline) is tried again, at most once per [retryAfter] per id,
/// so rebuilt names do not read again on every build.
abstract final class VerifiedLookup {
  static final Map<String, Future<Map<String, dynamic>?>> _users = {};
  static final Map<String, Future<Map<String, dynamic>?>> _vendors = {};
  static final Map<String, Future<Map<String, dynamic>?>> _workers = {};

  /// When the last read of `collection/id` failed with an error worth
  /// retrying (not a refusal).
  static final Map<String, DateTime> _failedAt = {};

  /// A failed read (other than a refusal) is tried again at most this often.
  static const Duration retryAfter = Duration(seconds: 30);

  /// The clock of the retry guard, for the tests.
  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  /// Whether someone is signed in, for the tests (null: FirebaseAuth).
  @visibleForTesting
  static bool Function()? signedInOverride;

  static bool get _signedIn {
    final bool Function()? override = signedInOverride;
    if (override != null) return override();
    try {
      return FirebaseAuth.instance.currentUser != null;
    } catch (_) {
      // Firebase not set up (tests without an override): the read decides.
      return true;
    }
  }

  /// A store's owner: `users/{authorId}.isDocumentVerify == true`.
  static Future<bool> storeOwner(String? authorId) => documentsOf(authorId);

  /// A store ([VerifiedRules.store]): its own `isDocumentVerify` when the
  /// loaded store holds a bool (no read), otherwise its owner's
  /// ([storeOwner]).
  static Future<bool> store(VendorModel? vendor) {
    if (vendor == null) return Future.value(false);
    if (VerifiedRules.storeDecides(vendor.isDocumentVerify)) return Future.value(vendor.isDocumentVerify == true);
    return storeOwner(vendor.author);
  }

  /// A store known only by its id: `vendors/{vendorId}` read once, then the
  /// [store] rule (its owner read only when the store holds no flag).
  static Future<bool> storeById(String? vendorId) async {
    try {
      final Map<String, dynamic>? data = await _read(_vendors, CollectionName.vendors, vendorId);
      if (data == null) return false;
      final Object? flag = data['isDocumentVerify'];
      if (VerifiedRules.storeDecides(flag)) return flag == true;
      return await storeOwner(data['author']?.toString());
    } catch (_) {
      return false;
    }
  }

  /// A driver, provider or store owner: `users/{uid}.isDocumentVerify == true`
  /// ([VerifiedRules.documents]). Shares its read with [customerOf].
  static Future<bool> documentsOf(String? uid) =>
      _answer(_read(_users, CollectionName.users, uid, signedInOnly: true), (data) => VerifiedRules.documents(data?['isDocumentVerify']));

  /// A customer: Finance KYC approved on `users/{uid}`
  /// ([VerifiedRules.customerOf]). Shares its read with [documentsOf].
  static Future<bool> customerOf(String? uid) => _answer(_read(_users, CollectionName.users, uid, signedInOnly: true), VerifiedRules.customerOf);

  /// A worker: `providers_workers/{workerId}.isDocumentVerify == true`.
  static Future<bool> worker(String? workerId) =>
      _answer(_read(_workers, CollectionName.providersWorkers, workerId, signedInOnly: true), (data) => VerifiedRules.documents(data?['isDocumentVerify']));

  /// Forgets every answer and failure: on sign-in and sign-out
  /// ([VerifiedSelf.start] / [VerifiedSelf.stop]), so a refusal kept for a
  /// guest is read again once signed in; and in tests.
  static void reset() {
    _users.clear();
    _vendors.clear();
    _workers.clear();
    _failedAt.clear();
  }

  static Future<bool> _answer(Future<Map<String, dynamic>?> read, bool Function(Map<String, dynamic>? data) rule) async {
    try {
      return rule(await read);
    } catch (_) {
      return false;
    }
  }

  /// `collection/{id}`'s data (null: no such document, an empty id, or
  /// [signedInOnly] while signed out), read once and kept in [cache]. A
  /// failed read stays in [cache] (it rethrows): a refusal until [reset],
  /// any other failure until [retryAfter] has passed.
  static Future<Map<String, dynamic>?> _read(Map<String, Future<Map<String, dynamic>?>> cache, String collection, String? id, {bool signedInOnly = false}) {
    final String key = (id ?? '').trim();
    if (key.isEmpty) return Future.value(null);
    if (signedInOnly && !_signedIn) return Future.value(null);
    final String failKey = '$collection/$key';
    final Future<Map<String, dynamic>?>? cached = cache[key];
    final DateTime? failed = _failedAt[failKey];
    if (cached != null && (failed == null || now().difference(failed) < retryAfter)) return cached;
    _failedAt.remove(failKey);
    late final Future<Map<String, dynamic>?> read;
    read = _get(collection, key).catchError((Object error, StackTrace stack) {
      if (identical(cache[key], read) && !_refused(error)) _failedAt[failKey] = now();
      Error.throwWithStackTrace(error, stack);
    });
    cache[key] = read;
    return read;
  }

  static bool _refused(Object error) => error is FirebaseException && error.code == 'permission-denied';

  static Future<Map<String, dynamic>?> _get(String collection, String id) async {
    final snapshot = await FireStoreUtils.fireStore.collection(collection).doc(id).get();
    return snapshot.data();
  }
}
