import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Order;
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/launch_session.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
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

/// Opening the app must not sign anyone out because a read failed: a phone
/// offline at launch used to land on the login screen with its session gone.
void main() {
  FirebaseException failure(String code) => FirebaseException(plugin: 'cloud_firestore', code: code);

  group('what a failed read means', () {
    test('offline, a timeout or a busy server say nothing about the account', () {
      for (final code in ['unavailable', 'deadline-exceeded', 'aborted', 'internal', 'resource-exhausted', 'cancelled', 'unknown']) {
        expect(LaunchSession.keepsSession(failure(code)), isTrue, reason: code);
      }
      expect(LaunchSession.keepsSession(TimeoutException('slow')), isTrue);
    });

    test('a refused session signs in again', () {
      expect(LaunchSession.keepsSession(failure('permission-denied')), isFalse);
      expect(LaunchSession.keepsSession(failure('unauthenticated')), isFalse);
    });

    test('a profile that cannot be read at all would never open: it signs in again', () {
      expect(LaunchSession.keepsSession(const FormatException('bad')), isFalse);
      expect(LaunchSession.keepsSession(TypeError()), isFalse);
    });
  });

  group('the profile at launch', () {
    test('a failed read throws: it never reads as "no account"', () async {
      FireStoreUtils.fireStore = _FailingDb();
      await expectLater(FireStoreUtils.launchProfile('u1'), throwsA(isA<FirebaseException>()));
    });

    test('no document, or one marked deleted, is no account', () async {
      final db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      expect(await FireStoreUtils.launchProfile('u1'), isNull);
      await db.collection('users').doc('u1').set({'id': 'u1', 'role': 'customer', 'active': true, 'deleted': true, 'isDeleted': true, 'deletedAt': Timestamp.now()});
      expect(await FireStoreUtils.launchProfile('u1'), isNull);
    });

    test('a profile reads back', () async {
      final db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      await db.collection('users').doc('u1').set({'id': 'u1', 'role': 'customer', 'active': true});
      final user = await FireStoreUtils.launchProfile('u1');
      expect(user?.id, 'u1');
      expect(user?.role, 'customer');
    });
  });
}
