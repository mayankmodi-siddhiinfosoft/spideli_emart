import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:spideliworker/constant/constants.dart';
import 'package:spideliworker/controller/chat_controller.dart';
import 'package:spideliworker/controller/verification_controller.dart';
import 'package:spideliworker/lang/app_en.dart';
import 'package:spideliworker/main.dart';
import 'package:spideliworker/model/currency_model.dart';
import 'package:spideliworker/model/document_model.dart';
import 'package:spideliworker/model/user.dart';
import 'package:spideliworker/services/firebase_helper.dart';
import 'package:spideliworker/themes/ds/ds.dart';
import 'package:spideliworker/ui/booking_list/booking_details_screen.dart';
import 'package:spideliworker/ui/chat_screen/chat_screen.dart';
import 'package:spideliworker/utils/account_marks.dart';
import 'package:spideliworker/utils/account_status.dart';
import 'package:spideliworker/utils/dark_theme_provider.dart';

/// Spideli F33 in the Worker app: grey (not verified) and black (deleted
/// account) badges, nothing while loading or offline, and no call or chat
/// with a deleted customer.
void main() {
  late FakeFirebaseFirestore db;
  final List<DocumentModel> types = [DocumentModel(id: 'id1', title: 'ID card', enable: true)];
  WorkerDocumentModel upload(String status) =>
      WorkerDocumentModel(id: 'w1', type: 'worker', documents: [Documents(documentId: 'id1', frontImage: 'https://x/f.jpg', status: status)]);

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
    MyAppState.currentUser = null;
  });

  group('the worker\'s own name', () {
    late VerificationController c;

    setUp(() {
      c = VerificationController();
      MyAppState.currentUser = User(id: 'w1');
    });

    test('while loading: green from the last read flag, else nothing (never grey)', () {
      expect(c.isLoading.value, isTrue);
      MyAppState.currentUser!.isDocumentVerify = true;
      expect(c.ownMark, AccountMark.verified);
      MyAppState.currentUser!.isDocumentVerify = false;
      expect(c.ownMark, AccountMark.none);
      MyAppState.currentUser!.isDocumentVerify = null;
      expect(c.ownMark, AccountMark.none);
    });

    test('loaded: green when the flag and the documents agree, grey otherwise', () {
      c.verificationRequired.value = true;
      c.documentTypes.assignAll(types);
      c.uploaded.value = upload('approved');
      c.isDocumentVerify.value = true;
      c.isLoading.value = false;
      expect(c.ownMark, AccountMark.verified);
      c.uploaded.value = upload('rejected');
      expect(c.ownMark, AccountMark.unverified, reason: 'never contradicts the Documents tab');
      c.uploaded.value = upload('approved');
      c.isDocumentVerify.value = false;
      expect(c.ownMark, AccountMark.unverified);
    });

    test('no signed-in worker: nothing', () {
      c.isLoading.value = false;
      MyAppState.currentUser = null;
      expect(c.ownMark, AccountMark.none);
    });
  });

  group('other people', () {
    test('"My Provider": green or grey from its record, nothing until read', () {
      expect(AccountMarks.provider(null), AccountMark.none);
      expect(AccountMarks.provider(User()), AccountMark.none);
      expect(AccountMarks.provider(User(id: 'p1', isDocumentVerify: true)), AccountMark.verified);
      expect(AccountMarks.provider(User(id: 'p1', isDocumentVerify: false)), AccountMark.unverified);
    });

    test('the other person of a chat: the customer (KYC), the provider (documents), or gone', () async {
      await db.collection(USERS).doc('c1').set({'id': 'c1', 'role': 'customer', 'kycStatus': 'approved'});
      await db.collection(USERS).doc('p1').set({'id': 'p1', 'role': 'provider', 'isDocumentVerify': false, 'kycStatus': 'approved'});
      expect(await AccountMarks.chatPartner('c1', found: User(id: 'c1', role: 'customer')), AccountMark.verified);
      expect(await AccountMarks.chatPartner('p1', found: User(id: 'p1', role: 'provider')), AccountMark.unverified);
      expect(await AccountMarks.chatPartner('gone', found: User()), AccountMark.deleted);
      expect(await AccountMarks.chatPartner('admin'), AccountMark.none);
    });

    test('offline: never black', () async {
      offline();
      expect(await AccountMarks.customer('gone'), AccountMark.none);
      expect(await AccountMarks.chatPartner('gone', found: User()), AccountMark.none);
      expect(await AccountStatus.isDeletedNow('gone'), isNull);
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
      MyAppState.currentUser = User(id: 'w1', firstName: 'Awa', role: 'worker', providerId: 'p1');
    }

    final Finder black = find.byKey(const ValueKey('deleted-badge'));
    final Finder grey = find.byKey(const ValueKey('unverified-badge'));

    Map<String, dynamic> booking(String customer) => {
          'id': 'b1',
          'status': 'Order Assigned',
          'createdAt': Timestamp.fromDate(DateTime(2026, 11, 2)),
          'scheduleDateTime': Timestamp.fromDate(DateTime(2026, 11, 3)),
          'quantity': 1,
          'provider': {'id': 's1', 'title': 'Painting', 'price': '100', 'disPrice': '0', 'priceUnit': 'Fixed', 'author': 'p1', 'reviewsCount': 0, 'reviewsSum': 0},
          'author': {'id': customer, 'firstName': 'Ann', 'lastName': 'Lee'},
          'authorID': customer,
          'payment_method': 'cod',
          'paymentStatus': true,
          'taxSetting': const [],
          'workerId': 'w1',
        };

    testWidgets('a booking whose customer was deleted: black, the saved name, no call or chat', (tester) async {
      await phone(tester);
      await db.collection(PROVIDER_ORDER).doc('b1').set(booking('c-gone'));
      await db.collection(Order_Rating).doc('r1').set({'orderid': 'b1', 'driverId': 'w1', 'CustomerId': 'c-gone', 'uname': 'Ann Lee', 'rating': 4, 'comment': 'Good', 'createdAt': Timestamp.now()});
      await tester.pumpWidget(host(const Scaffold(body: SizedBox())));
      Get.to(() => const BookingDetailsScreen(), arguments: {'orderId': 'b1'});
      await settle(tester);
      expect(find.text('Ann Lee'), findsNWidgets(2), reason: 'the customer card and the review');
      expect(black, findsNWidgets(2));
      expect(find.text('Call'), findsNothing);
      expect(find.text('Chat'), findsNothing);
    });

    testWidgets('an unverified customer: grey, call and chat stay', (tester) async {
      await phone(tester);
      await db.collection(USERS).doc('c1').set({'id': 'c1', 'role': 'customer'});
      await db.collection(PROVIDER_ORDER).doc('b1').set(booking('c1'));
      await tester.pumpWidget(host(const Scaffold(body: SizedBox())));
      Get.to(() => const BookingDetailsScreen(), arguments: {'orderId': 'b1'});
      await settle(tester);
      expect(grey, findsOneWidget);
      expect(black, findsNothing);
      expect(find.text('Call'), findsOneWidget);
      expect(find.text('Chat'), findsOneWidget);
    });

    testWidgets('offline: no badge, call and chat stay', (tester) async {
      await phone(tester);
      await db.collection(PROVIDER_ORDER).doc('b1').set(booking('c-gone'));
      offline();
      await tester.pumpWidget(host(const Scaffold(body: SizedBox())));
      Get.to(() => const BookingDetailsScreen(), arguments: {'orderId': 'b1'});
      await settle(tester);
      expect(black, findsNothing);
      expect(grey, findsNothing);
      expect(find.text('Call'), findsOneWidget);
    });

    // The chat's own reads (seen markers) need a signed-in Firebase app: the
    // controller is given its state directly; [AccountMarks.chatPartner]
    // (tested above) is what fills [ChatController.receiverMark].
    Future<void> chat(WidgetTester tester, AccountMark mark) async {
      final ChatController c = Get.put<ChatController>(_QuietChat());
      c.orderId.value = 'chat-order-0001';
      c.receivedId.value = 'c1';
      c.receivedName.value = 'Ann Lee';
      c.receiverMark.value = mark;
      await tester.pumpWidget(host(const ChatScreen()));
      await settle(tester);
    }

    testWidgets('a chat with a deleted customer: black, and nothing can be sent', (tester) async {
      await phone(tester);
      await chat(tester, AccountMark.deleted);
      expect(find.text('Ann Lee'), findsOneWidget);
      expect(black, findsOneWidget);
      expect(find.text('This account was deleted'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('a chat with a customer who is there: grey, the composer stays', (tester) async {
      await phone(tester);
      await chat(tester, AccountMark.unverified);
      expect(grey, findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
    });

    testWidgets('a chat still loading, or offline: no badge, the composer stays', (tester) async {
      await phone(tester);
      await chat(tester, AccountMark.none);
      expect(black, findsNothing);
      expect(grey, findsNothing);
      expect(find.byType(TextField), findsOneWidget);
    });
  });
}

/// A chat controller that reads nothing by itself (no signed-in app here).
class _QuietChat extends ChatController {
  @override
  // ignore: must_call_super
  void onInit() {}
}
