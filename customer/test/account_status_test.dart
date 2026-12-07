import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:customer/utils/account_status.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// A Firestore whose reads fail, as offline or refused.
class _Failing extends Fake implements FirebaseFirestore {
  _Failing(this.code);
  final String code;
  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => throw FirebaseException(plugin: 'cloud_firestore', code: code);
}

void main() {
  late FakeFirebaseFirestore db;

  setUp(() async {
    db = FakeFirebaseFirestore();
    AccountStatus.db = () => db;
    AccountStatus.signedIn = () => true;
    AccountStatus.reset();
    await db.collection('users').doc('kyc').set({'kycStatus': 'approved'});
    await db.collection('users').doc('level').set({'kycLevel': 'basic'});
    await db.collection('users').doc('plain').set({'firstName': 'A', 'kycLevel': 'none'});
    await db.collection('users').doc('driver').set({'isDocumentVerify': true});
    await db.collection('users').doc('soft').set({'isDeleted': true, 'kycStatus': 'approved'});
    await db.collection('providers_workers').doc('w1').set({'isDocumentVerify': false});
    await db.collection('vendors').doc('own').set({'isDocumentVerify': true, 'author': 'gone'});
    await db.collection('vendors').doc('old').set({'author': 'driver'});
    await db.collection('vendors').doc('oldGone').set({'author': 'nobody'});
    await db.collection('vendors').doc('closed').set({'isDocumentVerify': true, 'ownerDeleted': true});
  });

  group('marks', () {
    test('customer: KYC green, otherwise grey; missing or isDeleted black', () async {
      expect(await AccountStatus.customer('kyc'), AccountMark.verified);
      expect(await AccountStatus.customer('level'), AccountMark.verified);
      expect(await AccountStatus.customer('plain'), AccountMark.unverified);
      expect(await AccountStatus.customer('soft'), AccountMark.deleted);
      expect(await AccountStatus.customer('missing'), AccountMark.deleted);
    });

    test('documents: isDocumentVerify only', () async {
      expect(await AccountStatus.documents('driver'), AccountMark.verified);
      expect(await AccountStatus.documents('kyc'), AccountMark.unverified);
    });

    test('worker', () async {
      expect(await AccountStatus.worker('w1'), AccountMark.unverified);
      expect(await AccountStatus.worker('w2'), AccountMark.deleted);
    });

    test('store: its own flag, else its owner; ownerDeleted or owner gone black', () async {
      expect(await AccountStatus.storeById('own'), AccountMark.verified);
      expect(await AccountStatus.storeById('old'), AccountMark.verified);
      expect(await AccountStatus.storeById('oldGone'), AccountMark.deleted);
      expect(await AccountStatus.storeById('closed'), AccountMark.deleted);
      expect(await AccountStatus.storeById('none'), AccountMark.deleted);
    });

    test('empty, demo, signed out: no badge and no read', () async {
      expect(await AccountStatus.customer(''), AccountMark.none);
      expect(await AccountStatus.customer(null), AccountMark.none);
      expect(await AccountStatus.customer('demo_member_1'), AccountMark.none);
      expect(await AccountStatus.storeById('demoStore'), AccountMark.none);
      AccountStatus.signedIn = () => false;
      expect(await AccountStatus.customer('missing'), AccountMark.none);
    });

    test('offline or refused: never deleted', () async {
      AccountStatus.db = () => _Failing('unavailable');
      expect(await AccountStatus.customer('missing'), AccountMark.none);
      expect(await AccountStatus.storeById('none'), AccountMark.none);
      expect(await AccountStatus.worker('w2'), AccountMark.none);
      expect(await AccountStatus.isDeletedNow('missing'), isNull);
      AccountStatus.reset();
      AccountStatus.db = () => _Failing('permission-denied');
      expect(await AccountStatus.customer('missing'), AccountMark.none);
    });

    test('a failed read is tried again after the wait, a good one is kept', () async {
      DateTime clock = DateTime(2026, 12, 4, 10);
      AccountStatus.now = () => clock;
      addTearDown(() => AccountStatus.now = DateTime.now);
      AccountStatus.db = () => _Failing('unavailable');
      expect(await AccountStatus.customer('kyc'), AccountMark.none);
      AccountStatus.db = () => db;
      expect(await AccountStatus.customer('kyc'), AccountMark.none, reason: 'within the wait');
      clock = clock.add(AccountStatus.retryAfter);
      expect(await AccountStatus.customer('kyc'), AccountMark.verified);
      await db.collection('users').doc('kyc').delete();
      expect(await AccountStatus.customer('kyc'), AccountMark.verified, reason: 'kept for the session');
      expect(await AccountStatus.isDeletedNow('kyc'), isTrue, reason: 'read again now');
      expect(await AccountStatus.customer('kyc'), AccountMark.deleted);
    });

    test('several at once', () async {
      final Map<String, AccountMark> marks = await AccountStatus.customers(['kyc', 'plain', 'missing', 'demo1', '', 'soft']);
      expect(marks, {'kyc': AccountMark.verified, 'plain': AccountMark.unverified, 'missing': AccountMark.deleted, 'soft': AccountMark.deleted});
    });

    test('isDeletedNow', () async {
      expect(await AccountStatus.isDeletedNow('kyc'), isFalse);
      expect(await AccountStatus.isDeletedNow('soft'), isTrue);
      expect(await AccountStatus.isDeletedNow('w2', collection: AccountStatus.workers), isTrue);
      expect(await AccountStatus.isDeletedNow('demo'), isNull);
    });

    test('flag', () {
      expect(AccountMark.flag(null), AccountMark.none);
      expect(AccountMark.flag(true), AccountMark.verified);
      expect(AccountMark.flag(false), AccountMark.unverified);
      expect(AccountMark.flag(true, deleted: true), AccountMark.deleted);
    });
  });

  group('the badge', () {
    Future<void> pump(WidgetTester tester, Widget child, {Brightness brightness = Brightness.light}) => tester.pumpWidget(
      GetMaterialApp(
        theme: ThemeData(brightness: brightness),
        home: Scaffold(body: Center(child: child)),
      ),
    );

    testWidgets('colours, icons and labels; nothing for none', (tester) async {
      for (final (AccountMark mark, IconData? icon, Color? colour) in [
        (AccountMark.verified, Icons.verified, AccountBadge.green),
        (AccountMark.unverified, Icons.verified, AccountBadge.grey),
        (AccountMark.deleted, Icons.cancel, AccountBadge.black),
        (AccountMark.none, null, null),
      ]) {
        await pump(tester, AccountName(mark: mark, child: const Text('Ama')));
        expect(find.text('Ama'), findsOneWidget);
        if (icon == null) {
          expect(find.byType(Icon), findsNothing);
          continue;
        }
        final Icon shown = tester.widget<Icon>(find.byType(Icon));
        expect((shown.icon, shown.color), (icon, colour));
        expect(find.byKey(ValueKey('${mark.name}-badge')), findsOneWidget);
        expect(shown.semanticLabel, isNotEmpty);
      }
    });

    testWidgets('black gets a white outline on a dark background', (tester) async {
      await pump(tester, const AccountBadge(mark: AccountMark.deleted), brightness: Brightness.dark);
      expect(find.byType(Container), findsOneWidget);
      await pump(tester, const AccountBadge(mark: AccountMark.deleted));
      await tester.pumpAndSettle();
      expect(find.byType(Container), findsNothing);
    });

    testWidgets('a future: the name alone until it answers', (tester) async {
      final Completer<AccountMark> answer = Completer();
      await pump(tester, FutureAccountName(future: answer.future, child: const Text('Ama')));
      expect(find.byType(Icon), findsNothing);
      answer.complete(AccountMark.deleted);
      await tester.pump();
      expect(find.byKey(const ValueKey('deleted-badge')), findsOneWidget);
    });
  });
}
