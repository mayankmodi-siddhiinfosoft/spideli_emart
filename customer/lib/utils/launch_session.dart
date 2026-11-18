import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';

/// What a failed read means when the app opens for someone already signed in.
abstract final class LaunchSession {
  /// The server refused this session: they have to sign in again.
  static const Set<String> _refused = {'permission-denied', 'unauthenticated'};

  /// True when [error] says nothing about the account (offline, a timeout, a
  /// busy server): the session stays and the app tries again. False when the
  /// session was refused, or the profile cannot be read at all: trying again
  /// would never end.
  static bool keepsSession(Object error) => error is TimeoutException || (error is FirebaseException && !_refused.contains(error.code));

  /// Firebase Auth answers that the saved sign-in no longer holds (its
  /// password changed elsewhere, the account was disabled or deleted, the
  /// session revoked): they have to sign in again. Every read would wait on
  /// it forever, so the app checks it first. Offline or slow is not this.
  static const Set<String> _signInGone = {'user-token-expired', 'invalid-user-token', 'user-disabled', 'user-not-found', 'user-mismatch', 'invalid-credential'};

  /// The same refusals as Android reports some of them: the server's reason
  /// in the message, under `unknown` or `internal-error` (a revoked or unknown
  /// refresh token read `unknown` ... `[ INVALID_REFRESH_TOKEN ]` on the QA
  /// phone, 17 Nov 2026).
  static final RegExp _signInGoneReason = RegExp(r'\b(INVALID_REFRESH_TOKEN|TOKEN_EXPIRED|USER_DISABLED|USER_NOT_FOUND|INVALID_ID_TOKEN|CREDENTIAL_TOO_OLD_LOGIN_AGAIN)\b');

  static bool signInRefused(FirebaseAuthException e) => _signInGone.contains(e.code) || _signInGoneReason.hasMatch(e.message ?? '');
}
