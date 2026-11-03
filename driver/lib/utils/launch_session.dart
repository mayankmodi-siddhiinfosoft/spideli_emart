import 'dart:async';

import 'package:firebase_core/firebase_core.dart';

/// What a failed read means when the app opens for someone already signed in.
abstract final class LaunchSession {
  /// The server refused this session: they have to sign in again.
  static const Set<String> _refused = {'permission-denied', 'unauthenticated'};

  /// True when [error] says nothing about the account (offline, a timeout, a
  /// busy server): the session stays and the app tries again. False when the
  /// session was refused, or the profile cannot be read at all: trying again
  /// would never end.
  static bool keepsSession(Object error) => error is TimeoutException || (error is FirebaseException && !_refused.contains(error.code));
}
