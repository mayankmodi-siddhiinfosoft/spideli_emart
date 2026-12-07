import 'package:vendor/constant/constant.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/utils/account_marks.dart';
import 'package:vendor/utils/account_status.dart';

/// Which badge goes after a store's name or the signed-in owner's own name in
/// the Store app: green verified (client point 111), grey not verified, black
/// deleted (F33, APP-SPEC-F33-BADGES.md), nothing while loading.
///
/// The store: deleted when `vendors/{id}.ownerDeleted` (F30) or its owner's
/// profile is gone; otherwise `vendors/{id}.isDocumentVerify` when the store
/// holds a bool; only when it holds none (an older store) the owner's
/// `users/{author}.isDocumentVerify`. That owner is the signed-in user (no
/// read) when an owner works on its own store; for an employee it is one
/// server read of `users/{author}` (AccountStatus), kept for the session.
///
/// Reads only. Unit tested in `test/verified_store_test.dart`.
abstract final class VerifiedStore {
  /// The signed-in user is a store owner (role vendor), not an employee.
  static bool isOwner(UserModel? user) => user != null && user.role == Constant.userRoleVendor && (user.id ?? '').isNotEmpty;

  /// The badge after the signed-in user's OWN name (home header, profile and
  /// edit-profile heroes, dine-in app bar): green when the admin approved a
  /// store owner's documents, grey otherwise. An employee never gets one (F33:
  /// employees have no badge), nor does a profile not loaded yet (no id).
  /// `isAutoVerify` ("no verification needed") is not verified.
  static AccountMark ownMark(UserModel? user) => isOwner(user) ? AccountMark.flag(user!.isDocumentVerify == true) : AccountMark.none;

  /// The store's mark when it needs no read: deleted by the store's own
  /// `ownerDeleted`, the store's own flag, or the signed-in owner's flag when
  /// [signedIn] (default `Constant.userModel`) is the store's author. null:
  /// the owner `users/{author}` must be read ([of]). No store, or one without
  /// an author (not loaded): no badge.
  static AccountMark? known(VendorModel? store, {UserModel? signedIn}) {
    if (store == null) return AccountMark.none;
    if (store.ownerDeleted) return AccountMark.deleted;
    if (store.isDocumentVerify is bool) return AccountMark.flag(store.isDocumentVerify);
    final String author = (store.author ?? '').trim();
    if (author.isEmpty) return AccountMark.none;
    final UserModel? me = signedIn ?? Constant.userModel;
    if (isOwner(me) && me!.id == author) return AccountMark.flag(me.isDocumentVerify == true);
    return null;
  }

  /// [known], or the owner's answer when it has already been read; null
  /// while it has not.
  static AccountMark? knownNow(VendorModel? store, {UserModel? signedIn}) =>
      known(store, signedIn: signedIn) ?? AccountMarks.ifKnown(PersonRule.documents, store!.author);

  /// The store's mark, reading the owner only when [known] cannot tell. An
  /// owner whose profile is gone: deleted. A failed read: no badge.
  static Future<AccountMark> of(VendorModel? store, {UserModel? signedIn}) async {
    final AccountMark? answer = known(store, signedIn: signedIn);
    if (answer != null) return answer;
    return owner(store!.author);
  }

  /// `users/{authorId}` read once per owner for the session (concurrent
  /// callers share the read), with the documents rule.
  static Future<AccountMark> owner(String? authorId) => AccountMarks.of(PersonRule.documents, authorId);
}
