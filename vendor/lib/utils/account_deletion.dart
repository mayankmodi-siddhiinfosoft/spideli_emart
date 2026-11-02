import 'dart:developer';

import 'package:firebase_auth/firebase_auth.dart';

/// What deleting an account came to.
enum AccountDeletionOutcome {
  /// The account's data and its sign-in are both gone: its email or phone
  /// number can be used for a new account.
  deleted,

  /// Nothing was deleted: the sign-in is too old for Firebase to remove, so
  /// the user signs in again and deletes from there.
  signInAgain,

  /// The data could not be deleted; the account still works as it did.
  failed,

  /// The data is gone but the sign-in could not be removed: its email stays
  /// taken until support deletes the sign-in.
  signInKept,
}

/// Deleting an account deletes its Firebase sign-in too, so its email or
/// phone number can be used for a new account.
///
/// Two rules decide the order:
/// * the account's data can only be deleted while signed in (the Firestore
///   rules let `users/{uid}` be deleted by its own user), so the sign-in goes
///   last - deleting it signs the phone out;
/// * Firebase removes a sign-in only when it is recent
///   (`requires-recent-login` after about five minutes).
///
/// So the sign-in's age is checked before anything is deleted. Deleting the
/// data first and then the sign-in, unchecked, left accounts whose data was
/// gone and whose sign-in was not: logging in said the account did not
/// exist, signing up said the email was already in use.
abstract final class AccountDeletion {
  /// The oldest sign-in that may start a deletion. Firebase allows five
  /// minutes; the rest is left for deleting the data.
  static const Duration maxSignInAge = Duration(minutes: 3);

  /// Whether a sign-in at [authTime] is recent enough, measured by a token
  /// issued at [issuedAt]: both are the server's times, so a phone whose
  /// clock is wrong cannot change the answer.
  static bool isRecent({required DateTime? authTime, required DateTime? issuedAt}) {
    if (authTime == null || issuedAt == null) return false;
    final Duration age = issuedAt.difference(authTime);
    return !age.isNegative && age < maxSignInAge;
  }

  /// Whether the signed-in user may delete their account now, read from a
  /// token fetched just now.
  static Future<bool> signInIsRecent() async {
    final User? user = FirebaseAuth.instance.currentUser;
    if (user == null) return false;
    try {
      final IdTokenResult token = await user.getIdTokenResult(true);
      return isRecent(authTime: token.authTime, issuedAt: token.issuedAtTime);
    } catch (e) {
      log('AccountDeletion.signInIsRecent: $e');
      return false;
    }
  }

  /// Deletes the signed-in user's Firebase sign-in; when Firebase refuses,
  /// [fallback] (the `deleteUser` Cloud Function) gets its turn. True only
  /// when the sign-in is really gone - also when Firebase no longer has it
  /// (`user-not-found`: removed on a server already).
  static Future<bool> deleteSignIn({Future<bool> Function()? fallback}) {
    final User? user = FirebaseAuth.instance.currentUser;
    if (user == null) return Future.value(false);
    return deleteSignInWith(delete: user.delete, fallback: fallback);
  }

  /// [deleteSignIn] with the deletion passed in.
  static Future<bool> deleteSignInWith({required Future<void> Function() delete, Future<bool> Function()? fallback}) async {
    try {
      await delete();
      return true;
    } on FirebaseAuthException catch (e) {
      // Removed already (the website's delete-user can remove it too): the
      // email is free, and the fallback would only fail on a missing sign-in.
      if (e.code == 'user-not-found') return true;
      log('AccountDeletion.deleteSignIn: $e');
    } catch (e) {
      log('AccountDeletion.deleteSignIn: $e');
    }
    if (fallback == null) return false;
    try {
      return await fallback();
    } catch (e) {
      log('AccountDeletion.deleteSignIn fallback: $e');
      return false;
    }
  }

  /// Whether the account is gone after [outcome]: the phone is then signed
  /// out and shows the login screen.
  static bool accountGone(AccountDeletionOutcome outcome) => outcome == AccountDeletionOutcome.deleted || outcome == AccountDeletionOutcome.signInKept;

  /// What to tell the user after [outcome] (a translation key).
  static String messageFor(AccountDeletionOutcome outcome) => switch (outcome) {
    AccountDeletionOutcome.deleted => 'Account deleted successfully',
    AccountDeletionOutcome.signInAgain => 'For your security, please sign in again, then delete your account. Nothing has been deleted.',
    AccountDeletionOutcome.failed => 'Your account could not be deleted. Please try again.',
    AccountDeletionOutcome.signInKept => 'Your account data was deleted, but your sign-in could not be removed. Please contact support.',
  };
}
