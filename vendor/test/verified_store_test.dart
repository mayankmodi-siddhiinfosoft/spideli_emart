import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/lang/app_en.dart';
import 'package:vendor/models/driver_document_model.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/themes/ds/ds.dart';
import 'package:vendor/utils/account_marks.dart';
import 'package:vendor/utils/account_status.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/store_author.dart';
import 'package:vendor/utils/verified_store.dart';
import 'package:vendor/widget/store_verified_name.dart';

/// Every call fails, as a phone offline would.
class _FailingFirestore extends Fake implements FirebaseFirestore {
  /// How many reads were started.
  int calls = 0;

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    calls++;
    throw StateError('unavailable');
  }
}

/// The badge on the Store app's own store and the owner's own name: green
/// (client point 111), grey when not verified, black when deleted (F33),
/// nothing while loading. The store rule with its owner fallback and session
/// cache ([VerifiedStore], AccountStatus), the store-name widget, the
/// documents upload that keeps the admin's review keys, and the store-save
/// author rule.
void main() {
  late FakeFirebaseFirestore db;

  final UserModel owner = UserModel(id: 'o1', role: 'vendor', isDocumentVerify: true);
  final UserModel ownerPending = UserModel(id: 'o1', role: 'vendor', isDocumentVerify: false);
  final UserModel employee = UserModel(id: 'e1', role: 'employee', isDocumentVerify: false);

  VendorModel store({bool? flag, String? author = 'o1', bool ownerDeleted = false}) => VendorModel(id: 's1', author: author)
    ..isDocumentVerify = flag
    ..ownerDeleted = ownerDeleted;

  setUp(() {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    AccountStatus.db = () => db;
    AccountStatus.signedIn = () => true;
    AccountStatus.now = DateTime.now;
    AccountMarks.reset();
    Constant.userModel = null;
  });

  tearDown(() {
    Constant.userModel = null;
    AccountStatus.now = DateTime.now;
    AccountMarks.reset();
  });

  group('the owner\'s own name', () {
    test('a store owner: green when the admin approved the documents, grey otherwise', () {
      expect(VerifiedStore.ownMark(owner), AccountMark.verified);
      expect(VerifiedStore.ownMark(ownerPending), AccountMark.unverified);
      expect(VerifiedStore.ownMark(UserModel(id: 'o1', role: 'vendor')), AccountMark.unverified);
      expect(VerifiedStore.ownMark(UserModel(id: 'o1', role: 'vendor', isDocumentVerify: false, isAutoVerify: true)), AccountMark.unverified, reason: 'isAutoVerify is not verified');
    });

    test('never an employee, never a profile not loaded yet', () {
      expect(VerifiedStore.ownMark(UserModel(id: 'e1', role: 'employee', isDocumentVerify: true)), AccountMark.none);
      expect(VerifiedStore.ownMark(employee), AccountMark.none);
      expect(VerifiedStore.ownMark(UserModel(role: 'vendor', isDocumentVerify: true)), AccountMark.none, reason: 'no id: not loaded');
      expect(VerifiedStore.ownMark(UserModel()), AccountMark.none);
      expect(VerifiedStore.ownMark(null), AccountMark.none);
    });
  });

  group('the store rule', () {
    test('the store\'s own flag decides, with no read', () async {
      // The owner's record says the opposite: it must not be read.
      await db.collection('users').doc('o1').set({'isDocumentVerify': false});
      expect(VerifiedStore.known(store(flag: true), signedIn: employee), AccountMark.verified);
      expect(await VerifiedStore.of(store(flag: true), signedIn: employee), AccountMark.verified);
      await db.collection('users').doc('o1').set({'isDocumentVerify': true});
      expect(VerifiedStore.known(store(flag: false), signedIn: employee), AccountMark.unverified);
      expect(await VerifiedStore.of(store(flag: false), signedIn: employee), AccountMark.unverified);
      expect(AccountMarks.ifKnown(PersonRule.documents, 'o1'), isNull, reason: 'the owner was never read');
    });

    test('ownerDeleted (F30): black, whatever the flags say', () async {
      expect(VerifiedStore.known(store(flag: true, ownerDeleted: true), signedIn: owner), AccountMark.deleted);
      expect(await VerifiedStore.of(store(ownerDeleted: true), signedIn: employee), AccountMark.deleted);
    });

    test('no flag on the store, the owner signed in: the owner\'s own flag, no read', () async {
      // No users document at all: a read would answer deleted.
      expect(VerifiedStore.known(store(), signedIn: owner), AccountMark.verified);
      expect(await VerifiedStore.of(store(), signedIn: owner), AccountMark.verified);
      expect(VerifiedStore.known(store(), signedIn: ownerPending), AccountMark.unverified);
      expect(AccountMarks.ifKnown(PersonRule.documents, 'o1'), isNull);
    });

    test('the signed-in user defaults to Constant.userModel', () {
      Constant.userModel = owner;
      expect(VerifiedStore.known(store()), AccountMark.verified);
      Constant.userModel = ownerPending;
      expect(VerifiedStore.known(store()), AccountMark.unverified);
      Constant.userModel = employee;
      expect(VerifiedStore.known(store()), isNull);
    });

    test('no flag on the store, an employee signed in: the owner is read', () async {
      await db.collection('users').doc('o1').set({'isDocumentVerify': true});
      expect(VerifiedStore.known(store(), signedIn: employee), isNull);
      expect(await VerifiedStore.of(store(), signedIn: employee), AccountMark.verified);

      await db.collection('users').doc('o2').set({'isDocumentVerify': false});
      expect(await VerifiedStore.of(store(author: 'o2'), signedIn: employee), AccountMark.unverified);

      await db.collection('users').doc('o3').set({'isDocumentVerify': true, 'isDeleted': true});
      expect(await VerifiedStore.of(store(author: 'o3'), signedIn: employee), AccountMark.deleted);
    });

    test('an owner whose profile is gone: the store is black', () async {
      final UserModel otherVendor = UserModel(id: 'o9', role: 'vendor', isDocumentVerify: true);
      expect(VerifiedStore.known(store(), signedIn: otherVendor), isNull);
      expect(await VerifiedStore.of(store(), signedIn: otherVendor), AccountMark.deleted, reason: 'users/o1 does not exist');
    });

    test('no store, or no author (not loaded): no badge', () async {
      expect(VerifiedStore.known(null, signedIn: owner), AccountMark.none);
      expect(VerifiedStore.known(store(author: null), signedIn: owner), AccountMark.none);
      expect(VerifiedStore.known(store(author: '  '), signedIn: owner), AccountMark.none);
      expect(VerifiedStore.known(VendorModel(), signedIn: owner), AccountMark.none);
      expect(await VerifiedStore.of(null), AccountMark.none);
      expect(await VerifiedStore.owner(''), AccountMark.none);
      expect(await VerifiedStore.owner(null), AccountMark.none);
    });
  });

  group('the cached owner read', () {
    test('read once for the session; a later change is not re-read', () async {
      await db.collection('users').doc('o1').set({'isDocumentVerify': true});
      expect(await VerifiedStore.owner('o1'), AccountMark.verified);
      expect(AccountMarks.ifKnown(PersonRule.documents, 'o1'), AccountMark.verified);
      await db.collection('users').doc('o1').set({'isDocumentVerify': false});
      expect(await VerifiedStore.owner('o1'), AccountMark.verified);
      AccountMarks.reset();
      expect(AccountMarks.ifKnown(PersonRule.documents, 'o1'), isNull);
      expect(await VerifiedStore.owner('o1'), AccountMark.unverified);
    });

    test('concurrent callers share one read', () async {
      await db.collection('users').doc('o1').set({'isDocumentVerify': true});
      final Future<AccountMark> a = VerifiedStore.owner('o1');
      final Future<AccountMark> b = VerifiedStore.owner(' o1 ');
      expect(identical(a, b), isTrue);
      expect(await a, AccountMark.verified);
    });

    test('only a real true is green; a missing document is black', () async {
      await db.collection('users').doc('a').set({'isDocumentVerify': 'true'});
      await db.collection('users').doc('b').set({'isDocumentVerify': 1});
      await db.collection('users').doc('c').set({'firstName': 'Awa'});
      expect(await VerifiedStore.owner('a'), AccountMark.unverified);
      expect(await VerifiedStore.owner('b'), AccountMark.unverified);
      expect(await VerifiedStore.owner('c'), AccountMark.unverified);
      expect(await VerifiedStore.owner('missing'), AccountMark.deleted);
      expect(AccountMarks.ifKnown(PersonRule.documents, 'missing'), AccountMark.deleted, reason: 'a document that does not exist is an answer');
    });

    test('offline: no badge, never black; not kept as an answer; retried after 30 s', () async {
      DateTime clock = DateTime(2026, 12, 4, 10);
      AccountStatus.now = () => clock;
      final failing = _FailingFirestore();
      AccountStatus.db = () => failing;
      expect(await VerifiedStore.owner('o1'), AccountMark.none);
      expect(AccountMarks.ifKnown(PersonRule.documents, 'o1'), isNull);
      expect(failing.calls, 1);

      await db.collection('users').doc('o1').set({'isDocumentVerify': true});
      AccountStatus.db = () => db;
      // Within 30 s: the same failed answer, no new read.
      clock = clock.add(const Duration(seconds: 29));
      expect(await VerifiedStore.owner('o1'), AccountMark.none);
      expect(failing.calls, 1);
      // Then one new read.
      clock = clock.add(const Duration(seconds: 1));
      expect(await VerifiedStore.owner('o1'), AccountMark.verified);
      expect(AccountMarks.ifKnown(PersonRule.documents, 'o1'), AccountMark.verified);
    });

    test('the retry guard is per owner', () async {
      AccountStatus.now = () => DateTime(2026, 12, 4, 10);
      final failing = _FailingFirestore();
      AccountStatus.db = () => failing;
      expect(await VerifiedStore.owner('o1'), AccountMark.none);
      expect(await VerifiedStore.owner('o2'), AccountMark.none);
      expect(await VerifiedStore.owner('o1'), AccountMark.none);
      expect(failing.calls, 2);
    });
  });

  group('the store name widget', () {
    Widget host(Widget child) => GetMaterialApp(
      debugShowCheckedModeBanner: false,
      theme: DsTheme.light(),
      translationsKeys: const {'en_US': enUS},
      locale: const Locale('en', 'US'),
      home: Scaffold(body: Center(child: child)),
    );
    const Text name = Text('Chez Awa', maxLines: 1, overflow: TextOverflow.ellipsis);
    final Finder green = find.byKey(const ValueKey('verified-badge'));
    final Finder grey = find.byKey(const ValueKey('unverified-badge'));
    final Finder black = find.byKey(const ValueKey('deleted-badge'));

    testWidgets('the store\'s flag: green or grey on the first frame', (tester) async {
      Constant.userModel = employee;
      await tester.pumpWidget(host(StoreVerifiedName(store: store(flag: true), child: name)));
      expect(green, findsOneWidget);
      await tester.pumpWidget(host(StoreVerifiedName(store: store(flag: false), child: name)));
      expect(green, findsNothing);
      expect(grey, findsOneWidget);
      expect(find.text('Chez Awa'), findsOneWidget);
    });

    testWidgets('a store whose owner deleted the account: black', (tester) async {
      await tester.pumpWidget(host(StoreVerifiedName(store: store(flag: true, ownerDeleted: true), child: name)));
      expect(black, findsOneWidget);
      expect(green, findsNothing);
      expect(find.text('Chez Awa'), findsOneWidget);
    });

    testWidgets('no store, or one not loaded: the name alone', (tester) async {
      await tester.pumpWidget(host(const StoreVerifiedName(store: null, child: name)));
      expect(find.byType(AccountBadge), findsNothing);
      await tester.pumpWidget(host(StoreVerifiedName(store: VendorModel(), child: name)));
      expect(find.byType(AccountBadge), findsNothing);
      expect(find.text('Chez Awa'), findsOneWidget);
    });

    testWidgets('an employee on an older store: nothing while loading, then the owner\'s mark', (tester) async {
      Constant.userModel = employee;
      await tester.runAsync(() => db.collection('users').doc('o1').set({'isDocumentVerify': false}));
      await tester.pumpWidget(host(StoreVerifiedName(store: store(), child: name)));
      expect(find.byType(AccountBadge), findsNothing, reason: 'never grey while loading');
      await tester.runAsync(() => VerifiedStore.owner('o1'));
      await tester.pump();
      expect(grey, findsOneWidget);
    });

    testWidgets('an owner read already made: the badge on the first frame', (tester) async {
      Constant.userModel = employee;
      await tester.runAsync(() async {
        await db.collection('users').doc('o1').set({'isDocumentVerify': true});
        await VerifiedStore.owner('o1');
      });
      await tester.pumpWidget(host(StoreVerifiedName(store: store(), child: name)));
      expect(green, findsOneWidget);
    });

    testWidgets('offline: no badge, never black, and rebuilds do not read again within 30 s', (tester) async {
      Constant.userModel = employee;
      DateTime clock = DateTime(2026, 12, 4, 10);
      AccountStatus.now = () => clock;
      final failing = _FailingFirestore();
      AccountStatus.db = () => failing;
      await tester.pumpWidget(host(StoreVerifiedName(store: store(), child: name)));
      await tester.pump();
      expect(failing.calls, 1);
      for (int i = 0; i < 5; i++) {
        await tester.pumpWidget(host(StoreVerifiedName(store: store(), child: name)));
        await tester.pump();
      }
      expect(failing.calls, 1);
      expect(find.byType(AccountBadge), findsNothing);
      clock = clock.add(const Duration(seconds: 30));
      await tester.pumpWidget(host(StoreVerifiedName(store: store(), child: name)));
      await tester.pump();
      expect(failing.calls, 2);
      expect(black, findsNothing);
    });

    testWidgets('the same store object reloaded in place is followed', (tester) async {
      Constant.userModel = employee;
      final VendorModel s = store(flag: false);
      await tester.pumpWidget(host(StoreVerifiedName(store: s, child: name)));
      expect(grey, findsOneWidget);
      s.isDocumentVerify = true;
      await tester.pumpWidget(host(StoreVerifiedName(store: s, child: name)));
      expect(green, findsOneWidget);
      expect(grey, findsNothing);
    });
  });

  group('documents upload keeps the admin\'s review', () {
    final Timestamp reviewed = Timestamp.fromDate(DateTime(2026, 11, 10));
    final Timestamp expires = Timestamp.fromDate(DateTime(2028, 1, 1));
    Map<String, dynamic> approved() => {
      'documentId': 'd1',
      'status': 'approved',
      'frontImage': 'https://x/front1.jpg',
      'number': 'CM-123',
      'expireAt': expires,
      'reviewedAt': reviewed,
      'reviewedBy': 'admin',
    };
    Map<String, dynamic> rejected() => {
      'documentId': 'd2',
      'status': 'rejected',
      'frontImage': 'https://x/front2.jpg',
      'backImage': 'https://x/back2.jpg',
      'rejectReason': 'Blurry',
      'rejectionReason': 'Blurry',
      'reason': 'Blurry',
      'reviewedAt': reviewed,
      'number': 'P-9',
    };

    test('an entry comes back identical, extra keys and absent backImage included', () {
      expect(Documents.fromJson(approved()).toJson(), equals(approved()));
      expect(Documents.fromJson(rejected()).toJson(), equals(rejected()));
      final Map<String, dynamic> record = {'id': 'o1', 'type': 'vendor', 'documents': [approved(), rejected()]};
      expect(DriverDocumentModel.fromJson(record).toJson(), equals(record));
    });

    test('a new entry writes its four keys', () {
      expect(Documents(documentId: 'd3', status: 'uploaded', frontImage: 'f', backImage: '').toJson(), {'documentId': 'd3', 'status': 'uploaded', 'frontImage': 'f', 'backImage': ''});
    });

    test('a new upload clears the previous review, keeping the other keys', () {
      final Documents d = Documents.fromJson(rejected())
        ..status = 'uploaded'
        ..clearReview();
      expect(d.toJson(), {'documentId': 'd2', 'status': 'uploaded', 'frontImage': 'https://x/front2.jpg', 'backImage': 'https://x/back2.jpg', 'number': 'P-9'});
    });

    test('re-uploading a rejected document: the approved entry is untouched', () async {
      await db.collection('documents_verify').doc('o1').set({'id': 'o1', 'type': 'vendor', 'documents': [approved(), rejected()]});
      final Documents again = Documents.fromJson(rejected())
        ..frontImage = 'https://x/front2b.jpg'
        ..status = 'uploaded'
        ..clearReview();
      expect(await FireStoreUtils.uploadDriverDocument(again, uid: 'o1'), isTrue);

      final Map<String, dynamic> stored = (await db.collection('documents_verify').doc('o1').get()).data()!;
      expect(stored['id'], 'o1');
      expect(stored['type'], 'vendor');
      final List<dynamic> list = stored['documents'];
      expect(list, hasLength(2));
      expect(list[0], equals(approved()), reason: 'the approved entry, extra keys included, is identical');
      expect(list[1], {'documentId': 'd2', 'status': 'uploaded', 'frontImage': 'https://x/front2b.jpg', 'backImage': 'https://x/back2.jpg', 'number': 'P-9'});
    });

    test('a document uploaded for the first time is added after the others', () async {
      await db.collection('documents_verify').doc('o1').set({'id': 'o1', 'type': 'vendor', 'documents': [approved()]});
      final Documents fresh = Documents(documentId: 'd3', status: 'uploaded', frontImage: 'https://x/f3.jpg', backImage: '');
      expect(await FireStoreUtils.uploadDriverDocument(fresh, uid: 'o1'), isTrue);
      final List<dynamic> list = (await db.collection('documents_verify').doc('o1').get()).data()!['documents'];
      expect(list, hasLength(2));
      expect(list[0], equals(approved()));
      expect(list[1], fresh.toJson());
    });

    test('no record yet: one is created with the entry', () async {
      final Documents fresh = Documents(documentId: 'd1', status: 'uploaded', frontImage: 'f', backImage: 'b');
      expect(await FireStoreUtils.uploadDriverDocument(fresh, uid: 'o1'), isTrue);
      expect((await db.collection('documents_verify').doc('o1').get()).data(), {
        'id': 'o1',
        'type': 'vendor',
        'documents': [
          {'documentId': 'd1', 'status': 'uploaded', 'frontImage': 'f', 'backImage': 'b'},
        ],
      });
    });

    test('an entry without a document id is not written', () async {
      expect(await FireStoreUtils.uploadDriverDocument(Documents(status: 'uploaded', frontImage: 'f'), uid: 'o1'), isFalse);
      expect((await db.collection('documents_verify').doc('o1').get()).exists, isFalse);
    });

    test('withEntry keeps the stored entries as stored', () {
      final List<dynamic> stored = [approved(), rejected()];
      final List<dynamic> out = DriverDocumentModel.withEntry(stored, Documents(documentId: 'd2', status: 'uploaded', frontImage: 'n'));
      expect(identical(out[0], stored[0]), isTrue);
      expect(out[1], {'documentId': 'd2', 'status': 'uploaded', 'frontImage': 'n'});
      expect(stored[1], equals(rejected()), reason: 'the stored list is not changed in place');
      expect(DriverDocumentModel.withEntry(null, Documents(documentId: 'd1')), [
        {'documentId': 'd1'},
      ]);
    });
  });

  group('who a store save names as the author', () {
    test('a store being created: the signed-in owner', () {
      expect(StoreAuthor.writesAuthor(creating: true, currentAuthor: null, signedIn: owner), isTrue);
    });

    test('editing: the owner stays the owner', () {
      expect(StoreAuthor.writesAuthor(creating: false, currentAuthor: 'o1', signedIn: owner), isTrue);
      expect(StoreAuthor.writesAuthor(creating: false, currentAuthor: null, signedIn: owner), isTrue, reason: 'an older store without an author');
      expect(StoreAuthor.writesAuthor(creating: false, currentAuthor: 'o2', signedIn: owner), isFalse);
    });

    test('never an employee', () {
      expect(StoreAuthor.writesAuthor(creating: false, currentAuthor: 'o1', signedIn: employee), isFalse);
      expect(StoreAuthor.writesAuthor(creating: false, currentAuthor: null, signedIn: employee), isFalse);
      expect(StoreAuthor.writesAuthor(creating: true, currentAuthor: null, signedIn: employee), isFalse);
    });

    test('no signed-in profile: nothing is written', () {
      expect(StoreAuthor.writesAuthor(creating: true, currentAuthor: null, signedIn: null), isFalse);
      expect(StoreAuthor.writesAuthor(creating: true, currentAuthor: null, signedIn: UserModel(role: 'vendor')), isFalse);
    });
  });
}
