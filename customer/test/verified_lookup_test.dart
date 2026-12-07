import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/service/account_marks.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/verified_lookup.dart';
import 'package:customer/service/verified_self.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/account_status.dart';
import 'package:customer/widget/verified_badge.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// [real], counting the documents read (one `collection()` call per read),
/// or failing every read and listener while [failing] (a guest without
/// access, offline).
class _CountingDb extends Fake implements FirebaseFirestore {
  _CountingDb(this.real);

  final FakeFirebaseFirestore real;
  final List<String> reads = [];
  bool failing = false;

  /// The error code of a failing read: refused, or 'unavailable' (offline).
  String failCode = 'permission-denied';

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) {
    reads.add(failing ? '$path (failed)' : path);
    return failing ? _FailingCollection(failCode) : real.collection(path);
  }
}

// ignore: subtype_of_sealed_class
class _FailingCollection extends Fake implements CollectionReference<Map<String, dynamic>> {
  _FailingCollection(this.code);

  final String code;

  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) => _FailingDoc(code);
}

// ignore: subtype_of_sealed_class
class _FailingDoc extends Fake implements DocumentReference<Map<String, dynamic>> {
  _FailingDoc(this.code);

  final String code;

  FirebaseException get _error => FirebaseException(plugin: 'cloud_firestore', code: code);

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) => Future.error(_error);

  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> snapshots({bool includeMetadataChanges = false, ListenSource source = ListenSource.defaultSource}) => Stream.error(_error);
}

/// Client point 111 in the Customer app: the session caches behind the store,
/// provider, driver, customer and worker badges ([VerifiedLookup]), the
/// signed-in customer's own live badge ([VerifiedSelf]) and the widgets that
/// wait for them.
void main() {
  late FakeFirebaseFirestore real;
  late _CountingDb db;

  Future<void> flush() async {
    for (int i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  setUp(() {
    real = FakeFirebaseFirestore();
    db = _CountingDb(real);
    FireStoreUtils.fireStore = db;
    VerifiedLookup.reset();
    VerifiedLookup.signedInOverride = () => true;
    VerifiedLookup.now = DateTime.now;
    VerifiedSelf.reset();
    Constant.userModel = null;
  });

  tearDown(() {
    VerifiedSelf.reset();
    VerifiedLookup.reset();
    VerifiedLookup.signedInOverride = null;
    VerifiedLookup.now = DateTime.now;
    Constant.userModel = null;
  });

  group('VerifiedLookup', () {
    test('a store holding its own flag decides without a read', () async {
      expect(await VerifiedLookup.store(VendorModel(id: 's1', author: 'o1')..isDocumentVerify = true), isTrue);
      await real.collection('users').doc('o1').set({'isDocumentVerify': true});
      expect(await VerifiedLookup.store(VendorModel(id: 's2', author: 'o1')..isDocumentVerify = false), isFalse, reason: 'the store flag wins over the owner');
      expect(db.reads, isEmpty);
    });

    test('an older store: its owner is read once, then cached for the session', () async {
      await real.collection('users').doc('o1').set({'isDocumentVerify': true});
      final VendorModel older = VendorModel(id: 's1', author: 'o1');
      expect(await VerifiedLookup.store(older), isTrue);
      expect(await VerifiedLookup.store(older), isTrue);
      expect(await VerifiedLookup.storeOwner('o1'), isTrue);
      expect(db.reads, ['users']);
      await real.collection('users').doc('o1').update({'isDocumentVerify': false});
      expect(await VerifiedLookup.store(older), isTrue, reason: 'answered from the cache, no new read');
      expect(db.reads, ['users']);
    });

    test('two names asking at once share one read', () async {
      await real.collection('users').doc('o1').set({'isDocumentVerify': true});
      expect(await Future.wait([VerifiedLookup.storeOwner('o1'), VerifiedLookup.documentsOf('o1'), VerifiedLookup.customerOf('o1')]), [true, true, false]);
      expect(db.reads, ['users']);
    });

    test('an owner not verified, without the field or without a document: no badge', () async {
      await real.collection('users').doc('o2').set({'isDocumentVerify': false});
      await real.collection('users').doc('o3').set({'firstName': 'Old'});
      await real.collection('users').doc('o4').set({'isDocumentVerify': 'true'});
      for (final String owner in ['o2', 'o3', 'o4', 'missing']) {
        expect(await VerifiedLookup.store(VendorModel(id: 's', author: owner)), isFalse, reason: owner);
      }
    });

    test('storeById: the store document once, its owner only when it holds no flag', () async {
      await real.collection('vendors').doc('s1').set({'author': 'o9', 'isDocumentVerify': true});
      await real.collection('vendors').doc('s2').set({'author': 'o1'});
      await real.collection('vendors').doc('s3').set({'author': 'o1', 'isDocumentVerify': false});
      await real.collection('users').doc('o1').set({'isDocumentVerify': true});
      expect(await VerifiedLookup.storeById('s1'), isTrue);
      expect(db.reads, ['vendors']);
      expect(await VerifiedLookup.storeById('s2'), isTrue);
      expect(db.reads, ['vendors', 'vendors', 'users']);
      expect(await VerifiedLookup.storeById('s2'), isTrue);
      expect(await VerifiedLookup.storeById('s3'), isFalse);
      expect(db.reads, ['vendors', 'vendors', 'users', 'vendors']);
      expect(await VerifiedLookup.storeById('missing'), isFalse);
    });

    test('a driver or provider and a customer share one users read', () async {
      await real.collection('users').doc('p1').set({'isDocumentVerify': true, 'kycStatus': 'approved'});
      await real.collection('users').doc('c1').set({'isDocumentVerify': true, 'kycLevel': 'none'});
      await real.collection('users').doc('c2').set({'kycLevel': 'basic'});
      expect(await VerifiedLookup.documentsOf('p1'), isTrue);
      expect(await VerifiedLookup.customerOf('p1'), isTrue);
      expect(db.reads, ['users']);
      expect(await VerifiedLookup.customerOf('c1'), isFalse, reason: 'kycLevel "none", and never isDocumentVerify');
      expect(await VerifiedLookup.customerOf('c2'), isTrue);
      expect(await VerifiedLookup.documentsOf('c2'), isFalse);
      expect(db.reads, ['users', 'users', 'users']);
    });

    test('a worker: providers_workers/{id}.isDocumentVerify', () async {
      await real.collection('providers_workers').doc('w1').set({'isDocumentVerify': true});
      await real.collection('providers_workers').doc('w2').set({'isDocumentVerify': false});
      expect(await VerifiedLookup.worker('w1'), isTrue);
      expect(await VerifiedLookup.worker('w2'), isFalse);
      expect(await VerifiedLookup.worker('w3'), isFalse);
      expect(db.reads, ['providers_workers', 'providers_workers', 'providers_workers']);
    });

    test('no id: false without a read', () async {
      expect(await VerifiedLookup.store(null), isFalse);
      expect(await VerifiedLookup.store(VendorModel(id: 's1')), isFalse);
      expect(await VerifiedLookup.storeOwner(null), isFalse);
      expect(await VerifiedLookup.storeOwner(''), isFalse);
      expect(await VerifiedLookup.storeById(' '), isFalse);
      expect(await VerifiedLookup.documentsOf(null), isFalse);
      expect(await VerifiedLookup.customerOf(''), isFalse);
      expect(await VerifiedLookup.worker(null), isFalse);
      expect(db.reads, isEmpty);
    });

    Future<void> seedAll() async {
      await real.collection('users').doc('o1').set({'isDocumentVerify': true, 'kycStatus': 'approved'});
      await real.collection('vendors').doc('s1').set({'isDocumentVerify': true});
      await real.collection('providers_workers').doc('w1').set({'isDocumentVerify': true});
    }

    test('signed out (a guest): users and workers answer false without a read; stores are still read', () async {
      await seedAll();
      await real.collection('vendors').doc('s2').set({'author': 'o1'});
      VerifiedLookup.signedInOverride = () => false;
      expect(await VerifiedLookup.storeOwner('o1'), isFalse);
      expect(await VerifiedLookup.store(VendorModel(id: 's2', author: 'o1')), isFalse);
      expect(await VerifiedLookup.documentsOf('o1'), isFalse);
      expect(await VerifiedLookup.customerOf('o1'), isFalse);
      expect(await VerifiedLookup.worker('w1'), isFalse);
      expect(db.reads, isEmpty);
      // vendors is readable by anyone; its owner fallback is not read.
      expect(await VerifiedLookup.storeById('s1'), isTrue);
      expect(await VerifiedLookup.storeById('s2'), isFalse);
      expect(db.reads, ['vendors', 'vendors']);
      // Signed in: read.
      VerifiedLookup.signedInOverride = () => true;
      expect(await VerifiedLookup.storeOwner('o1'), isTrue);
      expect(db.reads, ['vendors', 'vendors', 'users']);
    });

    test('a refused read (permission-denied) is false and kept until reset', () async {
      await seedAll();
      db.failing = true;
      expect(await VerifiedLookup.storeOwner('o1'), isFalse);
      expect(await VerifiedLookup.customerOf('o1'), isFalse);
      expect(await VerifiedLookup.storeById('s1'), isFalse);
      expect(await VerifiedLookup.worker('w1'), isFalse);
      expect(db.reads, ['users (failed)', 'vendors (failed)', 'providers_workers (failed)']);
      db.failing = false;
      db.reads.clear();
      VerifiedLookup.now = () => DateTime.now().add(const Duration(hours: 1));
      expect(await VerifiedLookup.storeOwner('o1'), isFalse);
      expect(await VerifiedLookup.storeById('s1'), isFalse);
      expect(await VerifiedLookup.worker('w1'), isFalse);
      expect(db.reads, isEmpty, reason: 'a refusal is not read again, however late');
      VerifiedLookup.reset();
      expect(await VerifiedLookup.storeOwner('o1'), isTrue);
      expect(await VerifiedLookup.customerOf('o1'), isTrue);
      expect(await VerifiedLookup.storeById('s1'), isTrue);
      expect(await VerifiedLookup.worker('w1'), isTrue);
      expect(db.reads, ['users', 'vendors', 'providers_workers']);
    });

    test('sign-in and sign-out (VerifiedSelf start / stop) forget a refusal', () async {
      await seedAll();
      db.failing = true;
      expect(await VerifiedLookup.storeOwner('o1'), isFalse);
      db.failing = false;
      VerifiedSelf.start('c1');
      expect(await VerifiedLookup.storeOwner('o1'), isTrue);
      db.failing = true;
      VerifiedSelf.stop();
      expect(await VerifiedLookup.worker('w1'), isFalse);
      db.failing = false;
      VerifiedSelf.stop();
      expect(await VerifiedLookup.worker('w1'), isTrue);
    });

    test('any other failed read (offline) is false and tried again at most once per 30 s per id', () async {
      await seedAll();
      DateTime clock = DateTime(2026, 11, 18, 10);
      VerifiedLookup.now = () => clock;
      db.failing = true;
      db.failCode = 'unavailable';
      expect(await VerifiedLookup.storeOwner('o1'), isFalse);
      expect(await VerifiedLookup.storeById('s1'), isFalse);
      expect(await VerifiedLookup.worker('w1'), isFalse);
      expect(db.reads, ['users (failed)', 'vendors (failed)', 'providers_workers (failed)']);
      // Rebuilds within 30 s: no new read.
      clock = clock.add(const Duration(seconds: 29));
      expect(await VerifiedLookup.storeOwner('o1'), isFalse);
      expect(await VerifiedLookup.customerOf('o1'), isFalse);
      expect(await VerifiedLookup.storeById('s1'), isFalse);
      expect(await VerifiedLookup.worker('w1'), isFalse);
      expect(db.reads.length, 3);
      // Another id is not held back by o1's failure.
      expect(await VerifiedLookup.storeOwner('o2'), isFalse);
      expect(db.reads.length, 4);
      // After 30 s: one new read each, which now succeeds and is kept.
      db.failing = false;
      db.reads.clear();
      clock = clock.add(const Duration(seconds: 1));
      expect(await VerifiedLookup.storeOwner('o1'), isTrue);
      expect(await VerifiedLookup.customerOf('o1'), isTrue);
      expect(await VerifiedLookup.storeById('s1'), isTrue);
      expect(await VerifiedLookup.worker('w1'), isTrue);
      expect(db.reads, ['users', 'vendors', 'providers_workers']);
      clock = clock.add(const Duration(minutes: 5));
      expect(await VerifiedLookup.storeOwner('o1'), isTrue);
      expect(db.reads.length, 3);
    });
  });

  group('VerifiedSelf', () {
    test('seeded from the signed-in profile, then kept live by users/{uid}', () async {
      await real.collection('users').doc('c1').set({'kycLevel': 'basic'});
      Constant.userModel = UserModel.fromJson({'id': 'c1', 'kycLevel': 'basic'});
      VerifiedSelf.start('c1');
      expect(VerifiedSelf.customer.value, isTrue, reason: 'seeded before the first snapshot');
      await flush();
      expect(VerifiedSelf.customer.value, isTrue);

      await real.collection('users').doc('c1').set({'kycLevel': 'none', 'kycStatus': 'rejected'});
      await flush();
      expect(VerifiedSelf.customer.value, isFalse);
      expect(Constant.userModel!.kycLevel, 'none');
      expect(Constant.userModel!.kycStatus, 'rejected');
      expect(Constant.userModel!.kycVerified, isFalse);

      await real.collection('users').doc('c1').update({'kycStatus': 'approved'});
      await flush();
      expect(VerifiedSelf.customer.value, isTrue, reason: 'an admin approval shows without reopening the app');
      expect(Constant.userModel!.kycVerified, isTrue);
    });

    test('a profile of someone else is neither the seed nor updated', () async {
      await real.collection('users').doc('c1').set({'kycStatus': 'approved'});
      Constant.userModel = UserModel.fromJson({'id': 'other', 'kycStatus': 'approved'});
      VerifiedSelf.start('c1');
      expect(VerifiedSelf.customer.value, isFalse);
      await flush();
      expect(VerifiedSelf.customer.value, isTrue);
      await real.collection('users').doc('c1').update({'kycStatus': 'rejected'});
      await flush();
      expect(Constant.userModel!.kycStatus, 'approved');
    });

    test('stop (sign out, account deleted): false, and no longer listening', () async {
      await real.collection('users').doc('c1').set({'kycStatus': 'approved'});
      VerifiedSelf.start('c1');
      await flush();
      expect(VerifiedSelf.customer.value, isTrue);
      VerifiedSelf.stop();
      expect(VerifiedSelf.customer.value, isFalse);
      await real.collection('users').doc('c1').update({'kycLevel': 'full'});
      await flush();
      expect(VerifiedSelf.customer.value, isFalse);
    });

    test('a new start replaces the previous listener', () async {
      await real.collection('users').doc('c1').set({'kycStatus': 'approved'});
      await real.collection('users').doc('c2').set({'kycLevel': ''});
      VerifiedSelf.start('c1');
      await flush();
      VerifiedSelf.start('c2');
      await flush();
      expect(VerifiedSelf.customer.value, isFalse);
      await real.collection('users').doc('c1').update({'kycLevel': 'full'});
      await flush();
      expect(VerifiedSelf.customer.value, isFalse, reason: 'c1 is no longer followed');
    });

    test('a listener error keeps the last value; no uid is false', () async {
      Constant.userModel = UserModel.fromJson({'id': 'c1', 'kycStatus': 'approved'});
      db.failing = true;
      VerifiedSelf.start('c1');
      await flush();
      expect(VerifiedSelf.customer.value, isTrue);
      VerifiedSelf.start('');
      expect(VerifiedSelf.customer.value, isFalse);
    });
  });

  group('the widgets that wait for an answer', () {
    Widget host(Widget child) => GetMaterialApp(
      debugShowCheckedModeBanner: false,
      theme: DsTheme.light(),
      translationsKeys: const {'en_US': enUS},
      locale: const Locale('en', 'US'),
      home: Scaffold(body: Center(child: child)),
    );

    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    final Finder badge = find.byIcon(Icons.verified);

    testWidgets('FutureVerifiedBadge: only once the answer is true', (tester) async {
      await tester.pumpWidget(host(FutureVerifiedBadge(future: Future.value(true))));
      await settle(tester);
      expect(badge, findsOneWidget);
      await tester.pumpWidget(host(FutureVerifiedBadge(future: Future.value(false))));
      await settle(tester);
      expect(badge, findsNothing);
      await tester.pumpWidget(host(const FutureVerifiedBadge(future: null)));
      await settle(tester);
      expect(badge, findsNothing);
      await tester.pumpWidget(host(FutureVerifiedBadge(future: Future<bool>.error(StateError('offline'))..ignore())));
      await settle(tester);
      expect(badge, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('FutureVerifiedName: the name at once, the badge when the answer comes', (tester) async {
      final Completer<bool> answer = Completer<bool>();
      await tester.pumpWidget(host(FutureVerifiedName(future: answer.future, child: const Text('Chez Awa'))));
      expect(find.text('Chez Awa'), findsOneWidget);
      expect(badge, findsNothing, reason: 'never a badge while loading');
      answer.complete(true);
      await settle(tester);
      expect(find.text('Chez Awa'), findsOneWidget);
      expect(badge, findsOneWidget);
    });

    testWidgets('StoreAccountName (F33): the store document at once (green, grey, black); the owner when the store holds none', (tester) async {
      AccountStatus.db = () => db;
      AccountStatus.signedIn = () => true;
      AccountStatus.reset();
      AccountMarks.reset();
      final Finder green = find.byKey(const ValueKey('verified-badge'));
      final Finder grey = find.byKey(const ValueKey('unverified-badge'));
      final Finder black = find.byKey(const ValueKey('deleted-badge'));
      await tester.pumpWidget(host(StoreAccountName(vendor: VendorModel(id: 's1', author: 'o1')..isDocumentVerify = true, child: const Text('Chez Awa'))));
      expect(green, findsOneWidget, reason: 'decided without waiting');
      await tester.pumpWidget(host(StoreAccountName(vendor: VendorModel(id: 's1', author: 'o1')..isDocumentVerify = false, child: const Text('Chez Awa'))));
      expect(grey, findsOneWidget, reason: 'not verified: grey, at once');
      await tester.pumpWidget(host(StoreAccountName(vendor: VendorModel(id: 's1', author: 'o1')..ownerDeleted = true, child: const Text('Chez Awa'))));
      expect(black, findsOneWidget, reason: 'its owner deleted the account');
      await tester.pumpWidget(host(const StoreAccountName(vendor: null, child: Text('Chez Awa'))));
      expect(find.text('Chez Awa'), findsOneWidget);
      expect(badge, findsNothing);
      expect(db.reads, isEmpty);

      await real.collection('users').doc('o1').set({'isDocumentVerify': true});
      await tester.pumpWidget(host(StoreAccountName(vendor: VendorModel(id: 's2', author: 'o1'), child: const Text('Older store'))));
      expect(badge, findsNothing, reason: 'never a badge while the owner is read');
      await settle(tester);
      expect(find.text('Older store'), findsOneWidget);
      expect(green, findsOneWidget);
      expect(db.reads, ['users']);

      await tester.pumpWidget(host(StoreAccountName(vendor: VendorModel(id: 's3', author: 'gone'), child: const Text('Orphan store'))));
      await settle(tester);
      expect(black, findsOneWidget, reason: 'an older store whose owner is gone');
      AccountStatus.reset();
      AccountMarks.reset();
    });
  });
}
