import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:driver/services/driver_sign_in.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/launch_session.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';

class _FailingDb extends Fake implements FirebaseFirestore {
  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => _FailingCollection();
}

class _FailingCollection extends Fake implements CollectionReference<Map<String, dynamic>> {
  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) => _FailingDoc();
}

class _FailingDoc extends Fake implements DocumentReference<Map<String, dynamic>> {
  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) => Future.error(FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'));
}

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
  test('at launch a failed read leaves the session alone', () async {
    FireStoreUtils.fireStore = _FailingDb();
    final AccountResult result = await DriverSignIn.open('d1', atLaunch: true);
    expect(result.outcome, AccountOutcome.unreachable);
  });
}
