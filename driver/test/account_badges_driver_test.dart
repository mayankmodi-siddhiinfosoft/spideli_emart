import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:driver/lang/app_en.dart';
import 'package:driver/lang/app_fr.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/utils/account_status.dart';
import 'package:driver/utils/driver_verified_badge.dart';
import 'package:driver/widget/account_mark_of.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// A Firestore whose reads fail, as offline.
class _Offline extends Fake implements FirebaseFirestore {
  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
}

/// Spideli F33 in the Driver app: the driver's own grey / green badge, and the
/// black badge of a customer, store or company driver named in a record.
void main() {
  late FakeFirebaseFirestore db;

  setUp(() async {
    db = FakeFirebaseFirestore();
    AccountStatus.db = () => db;
    AccountStatus.signedIn = () => true;
    AccountStatus.reset();
    await db.collection('users').doc('kyc').set({'firstName': 'Awa', 'kycStatus': 'approved'});
    await db.collection('users').doc('plain').set({'firstName': 'Ben', 'kycLevel': 'none'});
    await db.collection('users').doc('soft').set({'firstName': 'Cleo', 'isDeleted': true});
    await db.collection('users').doc('driverOk').set({'isDocumentVerify': true});
    await db.collection('users').doc('driverSoft').set({'isDocumentVerify': true, 'isDeleted': true});
    await db.collection('vendors').doc('closed').set({'title': 'Shop', 'isDocumentVerify': true, 'ownerDeleted': true});
    await db.collection('vendors').doc('open').set({'title': 'Shop', 'isDocumentVerify': false});
  });

  Widget host(Widget child) => GetMaterialApp(
    debugShowCheckedModeBanner: false,
    theme: DsTheme.light(),
    translationsKeys: const {'en_US': enUS, 'fr_FR': trFR},
    locale: const Locale('en', 'US'),
    fallbackLocale: const Locale('en', 'US'),
    home: Scaffold(body: Center(child: child)),
  );

  final Finder green = find.byKey(const ValueKey('verified-badge'));
  final Finder grey = find.byKey(const ValueKey('unverified-badge'));
  final Finder black = find.byKey(const ValueKey('deleted-badge'));

  group("the driver's own badge (dashboards, edit profile)", () {
    test('nothing while the profile is not loaded; green or grey once it is', () {
      expect(DriverVerifiedBadge.mark(null), AccountMark.none);
      expect(DriverVerifiedBadge.mark(UserModel()), AccountMark.none, reason: 'the empty model a controller starts with');
      expect(DriverVerifiedBadge.mark(UserModel(id: 'd1', isDocumentVerify: true)), AccountMark.verified);
      expect(DriverVerifiedBadge.mark(UserModel(id: 'd1', isDocumentVerify: false)), AccountMark.unverified);
      expect(DriverVerifiedBadge.mark(UserModel(id: 'd1')), AccountMark.unverified);
    });

    testWidgets('grey for a driver not verified, nothing while loading', (tester) async {
      await tester.pumpWidget(host(AccountName(mark: DriverVerifiedBadge.mark(UserModel()), child: const Text('Driver'))));
      expect(find.text('Driver'), findsOneWidget);
      expect(grey, findsNothing);
      expect(green, findsNothing);

      await tester.pumpWidget(host(AccountName(mark: DriverVerifiedBadge.mark(UserModel(id: 'd1', isDocumentVerify: false)), child: const Text('Driver'))));
      expect(grey, findsOneWidget);
      expect(green, findsNothing);
    });

    testWidgets('the Text.rich span of the drawer: grey, and nothing for none', (tester) async {
      Widget rich(AccountMark mark) => host(Text.rich(TextSpan(children: [const TextSpan(text: 'Driver'), AccountBadge.span(mark, size: 18)])));
      await tester.pumpWidget(rich(DriverVerifiedBadge.mark(UserModel(id: 'd1'))));
      expect(grey, findsOneWidget);
      await tester.pumpWidget(rich(DriverVerifiedBadge.mark(null)));
      expect(grey, findsNothing);
      expect(black, findsNothing);
    });
  });

  group('a name from a record', () {
    testWidgets('a customer whose profile is gone: black, the saved name kept', (tester) async {
      await tester.pumpWidget(host(const RecordName(id: 'gone', name: 'Dina Saved')));
      expect(black, findsNothing, reason: 'nothing while loading');
      await tester.pumpAndSettle();
      expect(find.text('Dina Saved'), findsOneWidget);
      expect(black, findsOneWidget);
    });

    testWidgets('isDeleted, nothing saved: "Deleted account" and black', (tester) async {
      await tester.pumpWidget(host(const RecordName(id: 'soft', name: ' ')));
      await tester.pumpAndSettle();
      expect(find.text('Deleted account'), findsOneWidget);
      expect(black, findsOneWidget);
    });

    testWidgets('a customer: green with KYC, grey without (never the documents rule)', (tester) async {
      await tester.pumpWidget(host(const Column(children: [RecordName(id: 'kyc', name: 'Awa'), RecordName(id: 'plain', name: 'Ben'), RecordName(id: 'driverOk', name: 'Dan')])));
      await tester.pumpAndSettle();
      expect(green, findsOneWidget);
      expect(grey, findsNWidgets(2));
      expect(black, findsNothing);
    });

    testWidgets('a store: ownerDeleted black, its own flag grey', (tester) async {
      await tester.pumpWidget(
        host(const Column(children: [RecordName(id: 'closed', kind: AccountKind.store, name: 'Closed'), RecordName(id: 'open', kind: AccountKind.store, name: 'Open')])),
      );
      await tester.pumpAndSettle();
      expect(black, findsOneWidget);
      expect(grey, findsOneWidget);
    });

    testWidgets('offline: never black, no badge at all', (tester) async {
      AccountStatus.db = () => _Offline();
      await tester.pumpWidget(host(const Column(children: [RecordName(id: 'gone', name: 'Dina'), RecordBadge(id: 'gone', kind: AccountKind.store)])));
      await tester.pumpAndSettle();
      expect(find.text('Dina'), findsOneWidget);
      expect(black, findsNothing);
      expect(grey, findsNothing);
      expect(green, findsNothing);
    });

    testWidgets('a demo or empty id: no badge, no read', (tester) async {
      await tester.pumpWidget(host(const Column(children: [RecordName(id: 'demo_customer', name: 'Demo'), RecordName(id: '', name: 'Empty')])));
      await tester.pumpAndSettle();
      expect(find.byType(AccountBadge), findsNothing);
    });

    testWidgets('a rebuild of the list does not read again', (tester) async {
      int reads = 0;
      AccountStatus.db = () {
        reads++;
        return db;
      };
      Widget list(int n) => host(Column(children: [Text('$n'), const RecordName(id: 'kyc', name: 'Awa')]));
      await tester.pumpWidget(list(1));
      await tester.pumpAndSettle();
      await tester.pumpWidget(list(2));
      await tester.pumpWidget(list(3));
      await tester.pumpAndSettle();
      expect(reads, 1);
      expect(green, findsOneWidget);
    });
  });

  group('the company owner\'s drivers', () {
    testWidgets('the loaded profile gives green or grey at once; a deleted driver black', (tester) async {
      await tester.pumpWidget(
        host(
          Column(
            children: [
              CompanyDriverName(driver: UserModel(id: 'driverOk', firstName: 'Ok', isDocumentVerify: true)),
              CompanyDriverName(driver: UserModel(id: 'driverSoft', firstName: 'Soft', isDocumentVerify: true)),
            ],
          ),
        ),
      );
      expect(green, findsNWidgets(2), reason: 'shown from the list before the server answers');
      await tester.pumpAndSettle();
      expect(green, findsOneWidget);
      expect(black, findsOneWidget);
    });

    testWidgets('offline: the list\'s own mark stays, never black', (tester) async {
      AccountStatus.db = () => _Offline();
      await tester.pumpWidget(host(CompanyDriverName(driver: UserModel(id: 'driverSoft', firstName: 'Soft', isDocumentVerify: false))));
      await tester.pumpAndSettle();
      expect(grey, findsOneWidget);
      expect(black, findsNothing);
    });
  });

  group('actions with a deleted account are hidden', () {
    Widget chat(String id) => host(UnlessDeleted(id: id, child: const Icon(Icons.chat_bubble_outline_rounded)));
    final Finder chatButton = find.byIcon(Icons.chat_bubble_outline_rounded);

    testWidgets('deleted: no chat or call', (tester) async {
      await tester.pumpWidget(chat('gone'));
      expect(chatButton, findsOneWidget, reason: 'shown while loading');
      await tester.pumpAndSettle();
      expect(chatButton, findsNothing);
    });

    testWidgets('there (verified or not): shown', (tester) async {
      await tester.pumpWidget(chat('plain'));
      await tester.pumpAndSettle();
      expect(chatButton, findsOneWidget);
    });

    testWidgets('offline: shown, never hidden for a lost connection', (tester) async {
      AccountStatus.db = () => _Offline();
      await tester.pumpWidget(chat('gone'));
      await tester.pumpAndSettle();
      expect(chatButton, findsOneWidget);
    });

    testWidgets('a deleted store: its call button hidden', (tester) async {
      await tester.pumpWidget(host(const UnlessDeleted(id: 'closed', kind: AccountKind.store, child: Icon(Icons.call_rounded))));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.call_rounded), findsNothing);
    });
  });

  group('before money goes to a person (company cash)', () {
    test('deleted now: says so and stops, even when the cache said otherwise', () async {
      expect(await AccountStatus.documents('driverOk'), AccountMark.verified);
      await db.collection('users').doc('driverOk').delete();
      final List<String> said = [];
      expect(await stopIfDeletedNow('driverOk', say: said.add), isTrue);
      expect(said, ['This account was deleted']);
      expect(await AccountStatus.documents('driverOk'), AccountMark.deleted, reason: 'the fresh read is kept');
    });

    test('isDeleted: stops', () async {
      final List<String> said = [];
      expect(await stopIfDeletedNow('driverSoft', say: said.add), isTrue);
      expect(said, hasLength(1));
    });

    test('there: goes on, nothing said', () async {
      final List<String> said = [];
      expect(await stopIfDeletedNow('plain', say: said.add), isFalse);
      expect(said, isEmpty);
    });

    test('offline or unknown: goes on (the server decides)', () async {
      AccountStatus.db = () => _Offline();
      final List<String> said = [];
      expect(await stopIfDeletedNow('gone', say: said.add), isFalse);
      expect(await stopIfDeletedNow('', say: said.add), isFalse);
      expect(said, isEmpty);
    });
  });
}
