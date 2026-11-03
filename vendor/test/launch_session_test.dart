import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/utils/launch_session.dart';

/// Opening the app must not sign anyone out because a read failed.
void main() {
  FirebaseException failure(String code) => FirebaseException(plugin: 'cloud_firestore', code: code);

  test('offline, a timeout or a busy server say nothing about the account', () {
    for (final code in ['unavailable', 'deadline-exceeded', 'aborted', 'internal', 'resource-exhausted', 'cancelled', 'unknown']) {
      expect(LaunchSession.keepsSession(failure(code)), isTrue, reason: code);
    }
    expect(LaunchSession.keepsSession(TimeoutException('slow')), isTrue);
  });

  test('a refused session, or a profile that cannot be read at all, signs in again', () {
    expect(LaunchSession.keepsSession(failure('permission-denied')), isFalse);
    expect(LaunchSession.keepsSession(failure('unauthenticated')), isFalse);
    expect(LaunchSession.keepsSession(const FormatException('bad')), isFalse);
  });
}
