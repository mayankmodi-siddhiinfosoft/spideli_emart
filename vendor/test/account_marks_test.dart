import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/controller/home_controller.dart';
import 'package:vendor/lang/app_en.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/themes/ds/ds.dart';
import 'package:vendor/utils/account_marks.dart';
import 'package:vendor/utils/account_status.dart';
import 'package:vendor/utils/cancellation.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/widget/cancellation_block.dart';

/// Every call fails, as a phone offline would.
class _FailingFirestore extends Fake implements FirebaseFirestore {
  int calls = 0;

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    calls++;
    throw StateError('unavailable');
  }
}

/// F33 in the Store app: the badge of a person named on a record (an order's
/// customer and driver, a dine-in guest, a chat's customer, a subscriber),
/// shared per person ([AccountMarks]), and the actions hidden for a deleted
/// account ([UnlessDeleted]).
void main() {
  late FakeFirebaseFirestore db;

  setUp(() {
    db = FakeFirebaseFirestore();
    AccountStatus.db = () => db;
    AccountStatus.signedIn = () => true;
    AccountStatus.now = DateTime.now;
    AccountMarks.reset();
  });

  tearDown(() {
    AccountStatus.now = DateTime.now;
    AccountMarks.reset();
  });

  final Finder green = find.byKey(const ValueKey('verified-badge'));
  final Finder grey = find.byKey(const ValueKey('unverified-badge'));
  final Finder black = find.byKey(const ValueKey('deleted-badge'));

  Widget host(Widget child) => GetMaterialApp(
    debugShowCheckedModeBanner: false,
    theme: DsTheme.light(),
    translationsKeys: const {'en_US': enUS},
    locale: const Locale('en', 'US'),
    home: Scaffold(body: Center(child: SizedBox(width: 320, child: child))),
  );

  group('AccountMarks', () {
    test('the customer rule (KYC) and the documents rule', () async {
      await db.collection('users').doc('c1').set({'kycStatus': 'approved', 'isDocumentVerify': false});
      await db.collection('users').doc('c2').set({'isDocumentVerify': true});
      expect(await AccountMarks.of(PersonRule.customer, 'c1'), AccountMark.verified);
      expect(await AccountMarks.of(PersonRule.customer, 'c2'), AccountMark.unverified, reason: 'a customer is never verified by isDocumentVerify');
      expect(await AccountMarks.of(PersonRule.documents, 'c2'), AccountMark.verified);
      expect(await AccountMarks.of(PersonRule.documents, 'c1'), AccountMark.unverified);
    });

    test('a missing profile or isDeleted: deleted', () async {
      await db.collection('users').doc('gone').set({'kycStatus': 'approved', 'isDeleted': true});
      expect(await AccountMarks.of(PersonRule.customer, 'missing'), AccountMark.deleted);
      expect(await AccountMarks.of(PersonRule.customer, 'gone'), AccountMark.deleted);
      expect(await AccountMarks.of(PersonRule.documents, 'missing'), AccountMark.deleted);
    });

    test('no id, a demo id, signed out: no badge', () async {
      expect(await AccountMarks.of(PersonRule.customer, null), AccountMark.none);
      expect(await AccountMarks.of(PersonRule.customer, ''), AccountMark.none);
      expect(await AccountMarks.of(PersonRule.customer, 'demo-customer'), AccountMark.none);
      AccountStatus.signedIn = () => false;
      expect(await AccountMarks.of(PersonRule.customer, 'missing'), AccountMark.none);
    });

    test('one Future per person, kept once answered', () async {
      await db.collection('users').doc('c1').set({'kycStatus': 'approved'});
      final Future<AccountMark> a = AccountMarks.of(PersonRule.customer, 'c1');
      expect(identical(a, AccountMarks.of(PersonRule.customer, ' c1 ')), isTrue);
      expect(AccountMarks.ifKnown(PersonRule.customer, 'c1'), isNull);
      await a;
      expect(identical(a, AccountMarks.of(PersonRule.customer, 'c1')), isTrue);
      expect(AccountMarks.ifKnown(PersonRule.customer, 'c1'), AccountMark.verified);
    });

    test('offline: no badge, never deleted, and not kept as an answer', () async {
      final failing = _FailingFirestore();
      AccountStatus.db = () => failing;
      expect(await AccountMarks.of(PersonRule.customer, 'c1'), AccountMark.none);
      expect(AccountMarks.ifKnown(PersonRule.customer, 'c1'), isNull);
      expect(await AccountMarks.of(PersonRule.documents, 'd1'), AccountMark.none);
    });

    test('a driver profile just read (the delivery men list)', () {
      expect(AccountMarks.driverProfile(UserModel.fromJson({'id': 'd1', 'isDocumentVerify': true})), AccountMark.verified);
      expect(AccountMarks.driverProfile(UserModel.fromJson({'id': 'd1'})), AccountMark.unverified);
      expect(AccountMarks.driverProfile(UserModel.fromJson({'id': 'd1', 'isDocumentVerify': true, 'isDeleted': true})), AccountMark.deleted);
      expect(AccountMarks.driverProfile(UserModel()), AccountMark.none, reason: 'not loaded');
      expect(AccountMarks.driverProfile(null), AccountMark.none);
    });

    test('UserModel reads isDeleted and never writes it back', () {
      final UserModel user = UserModel.fromJson({'id': 'u1', 'isDeleted': true});
      expect(user.isDeleted, isTrue);
      expect(user.toJson().containsKey('isDeleted'), isFalse);
      expect(UserModel.fromJson({'id': 'u1'}).isDeleted, isFalse);
    });
  });

  group('PersonName', () {
    const Text name = Text('Awa Diallo', maxLines: 1, overflow: TextOverflow.ellipsis);

    testWidgets('nothing while loading, then grey for a customer without KYC', (tester) async {
      await tester.runAsync(() => db.collection('users').doc('c1').set({'firstName': 'Awa'}));
      await tester.pumpWidget(host(const PersonName(id: 'c1', rule: PersonRule.customer, child: name)));
      expect(find.byType(AccountBadge), findsNothing, reason: 'never grey while loading');
      await tester.runAsync(() => AccountMarks.of(PersonRule.customer, 'c1'));
      await tester.pump();
      expect(grey, findsOneWidget);
      expect(find.text('Awa Diallo'), findsOneWidget);
    });

    testWidgets('green for a customer whose KYC is approved', (tester) async {
      await tester.runAsync(() async {
        await db.collection('users').doc('c1').set({'kycLevel': 'basic'});
        await AccountMarks.of(PersonRule.customer, 'c1');
      });
      await tester.pumpWidget(host(const PersonName(id: 'c1', rule: PersonRule.customer, child: name)));
      expect(green, findsOneWidget, reason: 'an answer already read shows on the first frame');
    });

    testWidgets('a record whose person is gone: black, the saved name kept', (tester) async {
      await tester.pumpWidget(host(const PersonName(id: 'gone', rule: PersonRule.customer, child: name)));
      await tester.runAsync(() => AccountMarks.of(PersonRule.customer, 'gone'));
      await tester.pump();
      expect(black, findsOneWidget);
      expect(find.text('Awa Diallo'), findsOneWidget);
    });

    testWidgets('offline: never black', (tester) async {
      final failing = _FailingFirestore();
      AccountStatus.db = () => failing;
      await tester.pumpWidget(host(const PersonName(id: 'gone', rule: PersonRule.documents, child: name)));
      await tester.runAsync(() => AccountMarks.of(PersonRule.documents, 'gone'));
      await tester.pump();
      expect(find.byType(AccountBadge), findsNothing);
      expect(find.text('Awa Diallo'), findsOneWidget);
    });

    testWidgets('a long name keeps its ellipsis and the badge stays whole', (tester) async {
      await tester.runAsync(() async {
        await db.collection('users').doc('c1').set({'firstName': 'Awa'});
        await AccountMarks.of(PersonRule.customer, 'c1');
      });
      await tester.pumpWidget(host(PersonName(id: 'c1', rule: PersonRule.customer, child: Text('Awa ' * 40, maxLines: 1, overflow: TextOverflow.ellipsis))));
      expect(tester.takeException(), isNull, reason: 'no overflow');
      expect(grey, findsOneWidget);
    });
  });

  group('UnlessDeleted (chat, call)', () {
    final Widget chat = DsIconButton(icon: Icons.chat_bubble_outline_rounded, semanticLabel: 'Chat', onPressed: () {});

    testWidgets('hidden for a deleted customer', (tester) async {
      await tester.pumpWidget(host(UnlessDeleted(id: 'gone', rule: PersonRule.customer, action: chat)));
      expect(find.byIcon(Icons.chat_bubble_outline_rounded), findsOneWidget, reason: 'shown while loading');
      await tester.runAsync(() => AccountMarks.of(PersonRule.customer, 'gone'));
      await tester.pump();
      expect(find.byIcon(Icons.chat_bubble_outline_rounded), findsNothing);
    });

    testWidgets('kept for a customer who is there, verified or not', (tester) async {
      await tester.runAsync(() async {
        await db.collection('users').doc('c1').set({'firstName': 'Awa'});
        await AccountMarks.of(PersonRule.customer, 'c1');
      });
      await tester.pumpWidget(host(UnlessDeleted(id: 'c1', rule: PersonRule.customer, action: chat)));
      await tester.pump();
      expect(find.byIcon(Icons.chat_bubble_outline_rounded), findsOneWidget);
    });

    testWidgets('kept when the account could not be read', (tester) async {
      AccountStatus.db = () => _FailingFirestore();
      await tester.pumpWidget(host(UnlessDeleted(id: 'gone', rule: PersonRule.customer, action: chat)));
      await tester.runAsync(() => AccountMarks.of(PersonRule.customer, 'gone'));
      await tester.pump();
      expect(find.byIcon(Icons.chat_bubble_outline_rounded), findsOneWidget);
    });
  });

  group('drivers who passed on an order', () {
    testWidgets('the saved name with its badge; no name and gone: "Deleted account"', (tester) async {
      await tester.runAsync(() => db.collection('users').doc('d1').set({'isDocumentVerify': true}));
      const List<DriverRejection> passes = [
        DriverRejection(driverId: 'd1', driverName: 'Moussa', reason: 'Too far'),
        DriverRejection(driverId: 'd2', driverName: 'Ibrahim', reason: 'Too far'),
        DriverRejection(driverId: 'd3', reason: 'Too far'),
      ];
      await tester.pumpWidget(host(const DriverPassesList(passes: passes)));
      expect(find.byType(AccountBadge), findsNothing, reason: 'nothing while loading');
      await tester.runAsync(() => Future.wait([for (final p in passes) AccountMarks.of(PersonRule.documents, p.driverId)]));
      await tester.pump();
      expect(green, findsOneWidget);
      expect(black, findsNWidgets(2));
      expect(find.textContaining('Moussa'), findsOneWidget);
      expect(find.textContaining('Ibrahim'), findsOneWidget, reason: 'a deleted driver keeps the saved name');
      expect(find.textContaining('Deleted account'), findsOneWidget);
    });
  });
  group('assigning a delivery man', () {
    Map<String, dynamic> driver(String id, {bool deleted = false, bool online = true}) => {
      'id': id,
      'firstName': id,
      'role': 'driver',
      'vendorID': 'store1',
      'active': true,
      'isActive': online,
      if (deleted) 'isDeleted': true,
    };

    test('a driver marked deleted is never among the choices', () {
      final List<UserModel> drivers = [
        UserModel.fromJson(driver('d1')),
        UserModel.fromJson(driver('d2', deleted: true)),
        UserModel.fromJson(driver('d3', online: false)),
      ];
      expect(AccountMarks.assignableDrivers(drivers).map((d) => d.id), ['d1']);
    });

    test('the Select Delivery Man list leaves out a deleted driver, and does not count him', () async {
      FireStoreUtils.fireStore = db;
      final UserModel? before = Constant.userModel;
      Constant.userModel = UserModel(id: 'o1', role: 'vendor', vendorID: 'store1');
      addTearDown(() => Constant.userModel = before);
      for (final Map<String, dynamic> d in [driver('d1'), driver('d2', deleted: true), driver('d3', online: false)]) {
        await db.collection('users').doc(d['id']).set(d);
      }
      final HomeController controller = HomeController();
      await controller.getAllDriverList();
      expect(controller.driverUserList.map((d) => d.id), ['d1']);
      expect(controller.storeDriverCount.value, 2, reason: 'd1 and the offline d3; never the deleted d2');
      expect(await FireStoreUtils.getAvalibleDrivers().then((list) => list.map((d) => d.id).toList()), ['d1']);
    });

    test('before the assignment: a fresh read stops it for a deleted account', () async {
      await db.collection('users').doc('d1').set(driver('d1'));
      await db.collection('users').doc('d2').set(driver('d2', deleted: true));
      expect(await AccountMarks.driverStillThere('d1'), isTrue);
      expect(await AccountMarks.driverStillThere('d2'), isFalse, reason: 'isDeleted');
      expect(await AccountMarks.driverStillThere('gone'), isFalse, reason: 'no profile');
    });

    test('the read is fresh, not the session cache', () async {
      await db.collection('users').doc('d1').set(driver('d1'));
      expect(await AccountMarks.of(PersonRule.documents, 'd1'), AccountMark.unverified);
      await db.collection('users').doc('d1').delete();
      expect(await AccountMarks.driverStillThere('d1'), isFalse);
    });

    test('offline or no id: the assignment goes on (the server decides)', () async {
      AccountStatus.db = () => _FailingFirestore();
      expect(await AccountMarks.driverStillThere('d1'), isTrue);
      expect(await AccountMarks.driverStillThere(''), isTrue);
      expect(await AccountMarks.driverStillThere(null), isTrue);
    });
  });
  group('a record with no name', () {
    test('"Deleted account" only for an account known to be deleted', () {
      expect(UserModel.nameOf(UserModel(firstName: 'Awa', lastName: 'Diallo')), 'Awa Diallo');
      expect(UserModel.nameOf(UserModel(firstName: 'Awa'), deleted: true), 'Awa', reason: 'a deleted account keeps its saved name');
      expect(UserModel.nameOf(null, saved: 'Awa'), 'Awa');
      expect(UserModel.nameOf(UserModel(phoneNumber: '699000000')), 'Customer', reason: 'a live customer who signed up with a phone only');
      expect(UserModel.nameOf(null), 'Customer');
      expect(UserModel.nameOf(null, unknown: 'Driver'), 'Driver');
      expect(UserModel.nameOf(null, deleted: true), 'Deleted account');
      expect(UserModel.nameOf(UserModel(firstName: ' ', lastName: ''), deleted: true), 'Deleted account');
    });

    Widget nameless(String id) => RecordName(
      id: id,
      rule: PersonRule.customer,
      text: (mark) => Text(UserModel.nameOf(UserModel(), deleted: mark.isDeleted)),
    );

    testWidgets('a live customer without a name: "Customer" with the grey badge', (tester) async {
      await tester.runAsync(() => db.collection('users').doc('c1').set({'phoneNumber': '699000000'}));
      await tester.pumpWidget(host(nameless('c1')));
      expect(find.text('Customer'), findsOneWidget, reason: 'while loading');
      await tester.runAsync(() => AccountMarks.of(PersonRule.customer, 'c1'));
      await tester.pump();
      expect(find.text('Customer'), findsOneWidget);
      expect(find.text('Deleted account'), findsNothing);
      expect(grey, findsOneWidget);
    });

    testWidgets('a deleted customer without a name: "Deleted account" with the black badge', (tester) async {
      await tester.pumpWidget(host(nameless('gone')));
      expect(find.text('Deleted account'), findsNothing, reason: 'not before the read says so');
      await tester.runAsync(() => AccountMarks.of(PersonRule.customer, 'gone'));
      await tester.pump();
      expect(find.text('Deleted account'), findsOneWidget);
      expect(black, findsOneWidget);
    });

    testWidgets('offline: never "Deleted account"', (tester) async {
      AccountStatus.db = () => _FailingFirestore();
      await tester.pumpWidget(host(nameless('gone')));
      await tester.runAsync(() => AccountMarks.of(PersonRule.customer, 'gone'));
      await tester.pump();
      expect(find.text('Customer'), findsOneWidget);
      expect(find.byType(AccountBadge), findsNothing);
    });
  });

  group('the signed-in account changes', () {
    Future<void> settle() => Future<void>.delayed(Duration.zero);

    test('a sign-out, a sign-in or another account forgets every answer', () async {
      final StreamController<String?> auth = StreamController<String?>();
      addTearDown(auth.close);
      AccountMarks.followSignIn(auth.stream);
      await db.collection('users').doc('c1').set({'kycStatus': 'approved'});

      auth.add('store-a');
      await settle();
      expect(await AccountMarks.of(PersonRule.customer, 'c1'), AccountMark.verified);
      // The same account again (a token refresh): kept.
      auth.add('store-a');
      await settle();
      expect(AccountMarks.ifKnown(PersonRule.customer, 'c1'), AccountMark.verified);

      auth.add(null);
      await settle();
      expect(AccountMarks.ifKnown(PersonRule.customer, 'c1'), isNull, reason: 'signed out');

      await AccountMarks.of(PersonRule.customer, 'c1');
      auth.add('store-b');
      await settle();
      expect(AccountMarks.ifKnown(PersonRule.customer, 'c1'), isNull, reason: 'another account signed in');
    });

    test('a second start replaces the first listener', () async {
      final StreamController<String?> first = StreamController<String?>.broadcast();
      final StreamController<String?> second = StreamController<String?>();
      addTearDown(first.close);
      addTearDown(second.close);
      AccountMarks.followSignIn(first.stream);
      AccountMarks.followSignIn(second.stream);
      expect(first.hasListener, isFalse);
      second.add('store-a');
      await settle();
      await db.collection('users').doc('c1').set({'kycStatus': 'approved'});
      await AccountMarks.of(PersonRule.customer, 'c1');
      first.add('store-b');
      await settle();
      expect(AccountMarks.ifKnown(PersonRule.customer, 'c1'), AccountMark.verified);
    });
  });
}
