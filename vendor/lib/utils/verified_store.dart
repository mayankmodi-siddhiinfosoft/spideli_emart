import 'dart:developer';

import 'package:flutter/foundation.dart';
import 'package:vendor/constant/collection_name.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/verified_rules.dart';

/// Whether the green "Verified" badge goes after a store's name or the
/// signed-in owner's own name in the Store app (client point 111,
/// APP-SPEC-111-VERIFIED-BADGE.md section 1, `.qa/111/DESIGN.md` section 1).
///
/// The store: `vendors/{id}.isDocumentVerify` when the store holds a bool;
/// only when it holds none (an older store, or one created after the owner's
/// approval) the owner's `users/{author}.isDocumentVerify`. That owner is the
/// signed-in user (no read) when an owner works on its own store; for an
/// employee it is one `users/{author}` read, cached for the session.
///
/// Reads only: the app never writes `isDocumentVerify` to `vendors` or `users`.
/// Unit tested in `test/verified_store_test.dart`.
abstract final class VerifiedStore {
  /// `users/{author}` answers, per owner id. A failed read is kept for
  /// [retryAfter] ([_failedAt]), then the next caller reads again.
  static final Map<String, Future<bool>> _owners = <String, Future<bool>>{};

  /// When each owner's last read failed: rebuilt names hand back the same
  /// failed answer instead of reading again on every rebuild.
  static final Map<String, DateTime> _failedAt = <String, DateTime>{};

  /// A failed owner read is tried again at most this often, per owner.
  static const Duration retryAfter = Duration(seconds: 30);

  /// The clock of the retry guard, for the tests.
  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  /// The answers of the [_owners] reads that have finished, so a rebuilt name
  /// shows the badge at once instead of after a frame without it.
  static final Map<String, bool> _ownersRead = <String, bool>{};

  /// The signed-in user is a store owner (role vendor), not an employee.
  static bool isOwner(UserModel? user) => user != null && user.role == Constant.userRoleVendor && (user.id ?? '').isNotEmpty;

  /// The badge after the signed-in user's OWN name (home header, profile and
  /// edit-profile heroes, dine-in app bar): a store owner whose documents the
  /// admin approved. An employee's own record is never reviewed
  /// (`AccountVerification.newEmployeeDocumentVerify`), so an employee's own
  /// name never gets it; nor does `isAutoVerify` ("no verification needed").
  static bool ownName(UserModel? user) => isOwner(user) && VerifiedRules.documents(user!.isDocumentVerify);

  /// The store rule when it needs no read: the store's own flag, or the
  /// signed-in owner's flag when [signedIn] (default `Constant.userModel`) is
  /// the store's author. null: the owner `users/{author}` must be read
  /// ([owner]). A missing store or one without an author: false.
  static bool? known(VendorModel? store, {UserModel? signedIn}) {
    if (store == null) return false;
    if (VerifiedRules.storeDecides(store.isDocumentVerify)) return VerifiedRules.store(storeFlag: store.isDocumentVerify);
    final String author = (store.author ?? '').trim();
    if (author.isEmpty) return false;
    final UserModel? me = signedIn ?? Constant.userModel;
    if (isOwner(me) && me!.id == author) return VerifiedRules.store(ownerFlag: me.isDocumentVerify);
    return null;
  }

  /// The store rule, reading the owner only when [known] cannot tell.
  static Future<bool> of(VendorModel? store, {UserModel? signedIn}) async {
    final bool? answer = known(store, signedIn: signedIn);
    if (answer != null) return answer;
    return VerifiedRules.store(ownerFlag: await owner(store!.author));
  }

  /// `users/{authorId}.isDocumentVerify == true`, read once per owner for the
  /// session (concurrent callers share the read). An empty id, a missing
  /// document or a failed read (no access, offline) answers false; a failed
  /// read is not kept as an answer ([ownerIfRead] stays null) and is tried
  /// again at most once per [retryAfter].
  static Future<bool> owner(String? authorId) {
    final String id = (authorId ?? '').trim();
    if (id.isEmpty) return Future<bool>.value(false);
    final Future<bool>? cached = _owners[id];
    final DateTime? failed = _failedAt[id];
    if (cached != null && (failed == null || now().difference(failed) < retryAfter)) return cached;
    _failedAt.remove(id);
    late final Future<bool> read;
    // The handlers run after this call has stored [read], so a failure is
    // always recorded against it.
    read = _readOwner(id).then(
      (bool value) {
        if (identical(_owners[id], read)) _ownersRead[id] = value;
        return value;
      },
      onError: (Object e) {
        log("VerifiedStore.owner($id): $e");
        if (identical(_owners[id], read)) _failedAt[id] = now();
        return false;
      },
    );
    _owners[id] = read;
    return read;
  }

  /// The [owner] answer for [authorId] when its read has already finished;
  /// null when it has not been read (or the read failed).
  static bool? ownerIfRead(String? authorId) => _ownersRead[(authorId ?? '').trim()];

  static Future<bool> _readOwner(String id) async {
    final doc = await FireStoreUtils.fireStore.collection(CollectionName.users).doc(id).get();
    return VerifiedRules.documents(doc.data()?['isDocumentVerify']);
  }

  @visibleForTesting
  static void reset() {
    _owners.clear();
    _ownersRead.clear();
    _failedAt.clear();
    now = DateTime.now;
  }
}
