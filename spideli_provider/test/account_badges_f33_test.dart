import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/controller/assign_worker_controller.dart';
import 'package:spideliprovider/controller/worker_document_review_controller.dart';
import 'package:spideliprovider/controller/worker_verification_controller.dart';
import 'package:spideliprovider/lang/app_en.dart';
import 'package:spideliprovider/main.dart';
import 'package:spideliprovider/model/currency_model.dart';
import 'package:spideliprovider/model/document_model.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/model/worker_verification.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/ui/booking_list/booking_details_screen.dart';
import 'package:spideliprovider/ui/chat_screen/chat_screen.dart';
import 'package:spideliprovider/ui/worker/worker_list.dart';
import 'dart:async';
import 'package:spideliprovider/utils/account_marks.dart';
import 'package:spideliprovider/utils/account_status.dart';
import 'package:spideliprovider/utils/dark_theme_provider.dart';

/// Spideli F33 in the Provider app: grey (not verified) and black (deleted
/// account) badges, nothing while loading or offline, and no action with a
/// deleted person.
void main() {
  late FakeFirebaseFirestore db;
  const String img = 'https://firebasestorage.googleapis.com/v0/b/x/o/workerDocument%2Fw1%2Ff.jpg?alt=media&token=t';
  final List<DocumentType> types = [DocumentType(id: 'id', title: 'ID card')];
  Map<String, UploadedDocument> uploads(String? status) =>
      status == null ? {} : WorkerVerificationRules.uploadsFrom([{'documentId': 'id', 'frontImage': img, 'backImage': '', 'status': status}]);

  Future<void> flush() async {
    for (int i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// No connection: every read fails.
  void offline() => AccountStatus.db = () => throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');

  setUp(() {
    db = FakeFirebaseFirestore();
    FireStoreUtils.firestore = db;
    AccountStatus.db = () => db;
    AccountStatus.signedIn = () => true;
    AccountStatus.reset();
    AccountMarks.reset();
  });

  tearDown(() {
    AccountStatus.reset();
    AccountMarks.reset();
  });

  group('grey, and nothing while loading', () {
    test('the provider\'s own name', () {
      expect(AccountMarks.own(User()), AccountMark.none, reason: 'not read yet');
      expect(AccountMarks.own(User(id: 'p1', isDocumentVerify: true)), AccountMark.verified);
      expect(AccountMarks.own(User(id: 'p1', isDocumentVerify: false)), AccountMark.unverified);
      expect(AccountMarks.own(User(id: 'p1')), AccountMark.unverified);
    });

    test('the workers list: the flag and the status, as point 111', () {
      WorkerVerificationController list({String? status, bool? flag, bool loading = false, bool failed = false}) {
        final v = WorkerVerificationController();
        v.isLoading.value = loading;
        v.loadFailed.value = failed;
        v.types.value = types;
        v.verificationRequired.value = true;
        v.uploads.value = {'w1': uploads(status)};
        v.workers.value = [User(id: 'w1', isDocumentVerify: flag)];
        return v;
      }

      final User w = User(id: 'w1', isDocumentVerify: true);
      expect(list(status: 'approved', flag: true).markOf(w), AccountMark.verified);
      expect(list(status: 'uploaded', flag: true).markOf(w), AccountMark.unverified);
      expect(list(status: 'approved', flag: false).markOf(w), AccountMark.unverified);
      expect(list(status: 'approved', flag: true, loading: true).markOf(w), AccountMark.none);
      expect(list(status: 'approved', flag: true, failed: true).markOf(w), AccountMark.none);
    });

    test('the document review screen', () {
      WorkerDocumentReviewController review({String? status, bool? flag, bool loading = false, bool notYours = false}) {
        final c = WorkerDocumentReviewController('w1');
        c.isLoading.value = loading;
        c.notYourWorker.value = notYours;
        c.types.value = types;
        c.verificationRequired.value = true;
        c.uploads.value = uploads(status);
        c.worker.value = User(id: 'w1', isDocumentVerify: flag);
        return c;
      }

      expect(review(status: 'approved', flag: true).badge, AccountMark.verified);
      expect(review(status: 'rejected', flag: true).badge, AccountMark.unverified);
      expect(review(status: 'approved', flag: true, loading: true).badge, AccountMark.none);
      expect(review(status: 'approved', flag: true, notYours: true).badge, AccountMark.none);
    });

    test('the assign list: grey only when the status is known', () {
      final a = AssignWorkerController();
      expect(a.markOf(User(id: 'w1', isDocumentVerify: true)), AccountMark.none, reason: 'loading');
      a.isLoading.value = false;
      a.refusals.value = <String, WorkerAssignmentRefusal?>{'w1': null, 'w2': WorkerAssignmentRefusal.pendingReview, 'w3': WorkerAssignmentRefusal.unknown};
      expect(a.markOf(User(id: 'w1', isDocumentVerify: true)), AccountMark.verified);
      expect(a.markOf(User(id: 'w1', isDocumentVerify: false)), AccountMark.unverified);
      expect(a.markOf(User(id: 'w2', isDocumentVerify: true)), AccountMark.unverified);
      expect(a.markOf(User(id: 'w3', isDocumentVerify: true)), AccountMark.none, reason: 'could not be read');
      expect(a.markOf(User(id: 'w4', isDocumentVerify: true)), AccountMark.none, reason: 'not computed');
    });
  });

  group('black: deleted accounts', () {
    test('a worker deleted while the list is open: black once the server says so', () async {
      final v = WorkerVerificationController();
      v.isLoading.value = false;
      v.types.value = types;
      v.workers.value = const [];
      final User gone = User(id: 'w9', firstName: 'Sam');
      expect(v.markOf(gone), AccountMark.none, reason: 'asked, not answered yet');
      await flush();
      expect(v.markOf(gone), AccountMark.deleted);
    });

    test('offline: never black', () async {
      offline();
      final v = WorkerVerificationController();
      v.isLoading.value = false;
      v.workers.value = const [];
      v.markOf(User(id: 'w9'));
      await flush();
      expect(v.markOf(User(id: 'w9')), AccountMark.none);
      expect(await AccountMarks.customer('c1'), AccountMark.none);
      expect(await AccountMarks.worker('w1'), AccountMark.none);
      expect(await AccountMarks.chatPartner('c1'), AccountMark.none);
      expect(await AccountStatus.isDeletedNow('c1'), isNull);
    });

    test('the other person of a chat: a customer, a worker, or gone from both', () async {
      await db.collection(USERS).doc('c1').set({'id': 'c1', 'role': 'customer', 'kycStatus': 'approved'});
      await db.collection(USERS).doc('c2').set({'id': 'c2', 'role': 'customer'});
      await db.collection(WORKERS).doc('w1').set({'id': 'w1', 'providerId': 'p1', 'isDocumentVerify': false});
      expect(await AccountMarks.chatPartner('c1', found: User(id: 'c1', role: 'customer')), AccountMark.verified);
      expect(await AccountMarks.chatPartner('c2', found: User(id: 'c2', role: 'customer')), AccountMark.unverified);
      expect(await AccountMarks.chatPartner('w1', found: User(id: 'w1', role: 'worker', providerId: 'p1')), AccountMark.unverified);
      // Not found when the chat opened: a worker is still a worker.
      expect(await AccountMarks.chatPartner('w1', found: User()), AccountMark.unverified);
      expect(await AccountMarks.chatPartner('gone', found: User()), AccountMark.deleted);
      expect(await AccountMarks.chatPartner('admin'), AccountMark.none);
      expect(await AccountMarks.chatPartner('demo-1'), AccountMark.none);
    });

    test('a new account starts with no answer kept: reset on every sign-in change', () async {
      await db.collection(USERS).doc('c1').set({'id': 'c1', 'kycStatus': 'approved'});
      expect(await AccountMarks.customer('c1'), AccountMark.verified);
      await db.collection(USERS).doc('c1').delete();
      expect(await AccountMarks.customer('c1'), AccountMark.verified, reason: 'kept for the session');
      final StreamController<String?> uids = StreamController<String?>();
      AccountMarks.followSignIn(uids.stream);
      uids.add('p1');
      await flush();
      expect(await AccountMarks.customer('c1'), AccountMark.deleted, reason: 'signed in: read again');
      await db.collection(USERS).doc('c1').set({'id': 'c1'});
      uids.add('p1');
      await flush();
      expect(await AccountMarks.customer('c1'), AccountMark.deleted, reason: 'the same account: kept');
      uids.add(null);
      await flush();
      expect(await AccountMarks.customer('c1'), AccountMark.unverified, reason: 'signed out: forgotten');
      await uids.close();
    });

    test('the saved name stays; none saved: "Deleted account"', () {
      expect(AccountMarks.nameOr('Ann Lee', AccountMark.deleted), 'Ann Lee');
      expect(AccountMarks.nameOr(' ', AccountMark.deleted), 'Deleted account');
      expect(AccountMarks.nameOr('', AccountMark.none), '');
    });
  });

  group('screens', () {
    Widget host(Widget home) => ChangeNotifierProvider(
          create: (_) => DarkThemeProvider(),
          child: GetMaterialApp(
            debugShowCheckedModeBanner: false,
            theme: DsTheme.light(),
            translationsKeys: const {'en_US': enUS},
            locale: const Locale('en', 'US'),
            builder: EasyLoading.init(),
            home: home,
          ),
        );

    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> phone(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
      currencyData = CurrencyModel(code: 'XAF', symbol: 'FCFA', decimal: 0, symbolatright: true);
      addTearDown(() => currencyData = null);
      MyAppState.currentUser = User(id: 'p1', firstName: 'Paul', role: 'provider');
      addTearDown(() => MyAppState.currentUser = null);
      isSubscriptionModelApplied = false;
    }

    final Finder black = find.byKey(const ValueKey('deleted-badge'));
    final Finder grey = find.byKey(const ValueKey('unverified-badge'));

    Map<String, dynamic> booking({required String customer, String worker = ''}) => {
          'id': 'b1',
          'status': worker.isEmpty ? ORDER_STATUS_ACCEPTED : ORDER_STATUS_ASSIGNED,
          'createdAt': Timestamp.fromDate(DateTime(2026, 11, 2)),
          'scheduleDateTime': Timestamp.fromDate(DateTime(2026, 11, 3)),
          'quantity': 1,
          'provider': {'id': 's1', 'title': 'Painting', 'price': '100', 'disPrice': '0', 'priceUnit': 'Fixed', 'author': 'p1'},
          'author': {'id': customer, 'firstName': 'Ann', 'lastName': 'Lee'},
          'authorID': customer,
          'payment_method': 'cod',
          'paymentStatus': true,
          'taxSetting': const [],
          'workerId': worker,
          if (worker.isNotEmpty)
            'assignmentLog': [
              {'workerId': worker, 'workerName': 'Sam Painter', 'assignedBy': 'p1'},
            ],
        };

    testWidgets('a booking whose customer and worker were deleted: black, the saved names, no call or chat', (tester) async {
      await phone(tester);
      await db.collection(PROVIDER_ORDER).doc('b1').set(booking(customer: 'c-gone', worker: 'w-gone'));
      await db.collection(Order_Rating).doc('r1').set({'orderid': 'b1', 'VendorId': 'p1', 'CustomerId': 'c-gone', 'uname': 'Ann Lee', 'rating': 4, 'comment': 'Good', 'createdAt': Timestamp.now()});
      await tester.pumpWidget(host(const Scaffold(body: SizedBox())));
      Get.to(() => const BookingDetailsScreen(), arguments: {'orderId': 'b1'});
      await settle(tester);
      expect(find.text('Ann Lee'), findsNWidgets(2), reason: 'the customer card and the review');
      expect(find.text('Sam Painter'), findsOneWidget);
      expect(black, findsNWidgets(3));
      expect(find.text('Call'), findsNothing);
      expect(find.text('Chat'), findsNothing);
    });

    testWidgets('an unverified customer: grey, and the call stays', (tester) async {
      await phone(tester);
      await db.collection(USERS).doc('c1').set({'id': 'c1', 'role': 'customer', 'kycLevel': 'none'});
      await db.collection(PROVIDER_ORDER).doc('b1').set(booking(customer: 'c1'));
      await tester.pumpWidget(host(const Scaffold(body: SizedBox())));
      Get.to(() => const BookingDetailsScreen(), arguments: {'orderId': 'b1'});
      await settle(tester);
      expect(find.text('Ann Lee'), findsOneWidget);
      expect(grey, findsOneWidget);
      expect(black, findsNothing);
      expect(find.text('Call'), findsOneWidget);
    });

    testWidgets('offline: no badge at all, the call stays', (tester) async {
      await phone(tester);
      await db.collection(PROVIDER_ORDER).doc('b1').set(booking(customer: 'c-gone'));
      offline();
      await tester.pumpWidget(host(const Scaffold(body: SizedBox())));
      Get.to(() => const BookingDetailsScreen(), arguments: {'orderId': 'b1'});
      await settle(tester);
      expect(find.text('Ann Lee'), findsOneWidget);
      expect(black, findsNothing);
      expect(grey, findsNothing);
      expect(find.text('Call'), findsOneWidget);
    });

    testWidgets('a chat with a deleted customer: black, and nothing can be sent', (tester) async {
      await phone(tester);
      await tester.pumpWidget(host(const Scaffold(body: SizedBox())));
      Get.to(() => const ChatScreen(), arguments: {'orderId': 'chat-order-0001', 'receivedId': 'c-gone', 'receivedName': 'Ann Lee', 'senderId': 'p1', 'chatType': 'provider'});
      await settle(tester);
      expect(find.text('Ann Lee'), findsOneWidget);
      expect(black, findsOneWidget);
      expect(find.text('This account was deleted'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('a chat with a customer who is there: the composer stays', (tester) async {
      await phone(tester);
      await db.collection(USERS).doc('c1').set({'id': 'c1', 'firstName': 'Ann', 'lastName': 'Lee', 'role': 'customer', 'kycStatus': 'approved'});
      await tester.pumpWidget(host(const Scaffold(body: SizedBox())));
      Get.to(() => const ChatScreen(), arguments: {'orderId': 'chat-order-0001', 'receivedId': 'c1', 'receivedName': 'Ann Lee', 'senderId': 'p1', 'chatType': 'provider'});
      await settle(tester);
      expect(find.byKey(const ValueKey('verified-badge')), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
    });

    testWidgets('the workers list: a worker deleted meanwhile turns black, only Delete stays', (tester) async {
      await phone(tester);
      await db.collection(WORKERS).doc('w1').set({'id': 'w1', 'firstName': 'Sam', 'lastName': 'Painter', 'providerId': 'p1', 'salary': '0', 'isDocumentVerify': false});
      await tester.pumpWidget(host(const AllWorkersScreen()));
      await settle(tester);
      expect(find.text('Sam Painter'), findsOneWidget);
      expect(grey, findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^Documents: ')), findsOneWidget);
      // Deleted elsewhere (the website, the admin) while the list is open.
      await db.collection(WORKERS).doc('w1').delete();
      await settle(tester);
      expect(find.text('Sam Painter'), findsOneWidget, reason: 'the list read once keeps the row');
      expect(black, findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^Documents: ')), findsNothing);
      expect(find.byIcon(Icons.delete_outline_rounded), findsOneWidget);
      await tester.tap(find.text('Sam Painter'));
      await settle(tester);
      expect(find.byType(AllWorkersScreen), findsOneWidget, reason: 'no edit screen opened');
    });

    testWidgets('before assigning: a worker deleted meanwhile is refused with "This account was deleted"', (tester) async {
      await phone(tester);
      EasyLoading.instance.animationDuration = Duration.zero;
      await db.collection(WORKERS).doc('w1').set({'id': 'w1', 'providerId': 'p1'});
      await tester.pumpWidget(host(const Scaffold(body: SizedBox())));
      bool? refused;
      await tester.runAsync(() async => refused = await AccountMarks.refuseDeleted('w1', collection: AccountStatus.workers));
      expect(refused, isFalse);
      await tester.runAsync(() async => refused = await AccountMarks.refuseDeleted('w-gone', collection: AccountStatus.workers));
      expect(refused, isTrue);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('This account was deleted'), findsOneWidget);
      // Offline: not known, the assignment goes on (the server decides).
      offline();
      await tester.runAsync(() async => refused = await AccountMarks.refuseDeleted('w-gone', collection: AccountStatus.workers));
      expect(refused, isFalse);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2600)));
      await tester.pumpAndSettle();
    });
  });
}
