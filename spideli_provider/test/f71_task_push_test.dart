import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/lang/app_en.dart';
import 'package:spideliprovider/model/currency_model.dart';
import 'package:spideliprovider/model/onprovider_order_model.dart';
import 'package:spideliprovider/model/provider_service_model.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/services/booking_notifier.dart';
import 'package:spideliprovider/services/booking_push.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/push_message.dart';
import 'package:spideliprovider/services/region_service.dart';
import 'package:spideliprovider/services/send_notification.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/ui/booking_list/task_job_section.dart';
import 'package:spideliprovider/utils/dark_theme_provider.dart';
import 'package:spideliprovider/utils/task_job_rules.dart';
import 'package:spideliprovider/widgets/order_ui.dart';

/// Client point 71 (23 Dec 2026): a task started or completed told the
/// provider and the customer "configurer les notifications / La configuration
/// des notifications est en attente". Each task event now has its own
/// template, names the task, the booking number and (completed) the price,
/// never reaches the one who acted, and opens the booking's Tasks section.
void main() {
  /// A real booking id is a 20-character Firestore id; the apps show its last 8.
  const String bookingId = 'AbCdEfGhIjKlMnOpQrSt';

  OnProviderOrderModel order() => OnProviderOrderModel(
        id: bookingId,
        authorID: 'c1',
        status: 'Order Ongoing',
        workerId: 'w1',
        author: User(firstName: 'Amina', lastName: 'Bello'),
        provider: ProviderServiceModel(id: 's1', title: 'Home painting', author: 'p1', authorName: 'Paul Ngono'),
      );

  setUp(() => RegionService.globalCurrency = CurrencyModel(symbol: 'FCFA', decimal: 0, symbolatright: true));
  tearDown(() => RegionService.globalCurrency = null);

  group('who is told', () {
    const BookingPushFacts facts = BookingPushFacts(orderId: 'b1', status: BookingStatus.ongoing, customerId: 'c1', providerId: 'p1', workerId: 'w1');

    test('the provider starting or completing a task tells the customer only: never the provider who did it', () {
      for (final String event in const [BookingEvent.taskStarted, BookingEvent.taskDone]) {
        final List<BookingPush> pushes = planTaskPushes(event, facts, taskWorkerId: 'w2');
        expect(pushes.map((p) => p.recipient), [PushApp.customer], reason: event);
        expect(pushes.single.recipientId, 'c1');
        expect(pushes.single.template, event, reason: 'the template of the same name');
        expect(pushes.single.data['event'], event);
        expect(pushes.single.data['type'], bookingPushType);
      }
      expect(BookingEvent.taskStarted, 'task_started');
    });

    group('what the task screen sends', () {
      final List<Map<String, Object?>> calls = [];
      late Future<bool> Function(String, String, Map<String, dynamic>?, {String? recipientId, PushApp? recipient, Map<String, String> values}) realSend;
      setUp(() {
        calls.clear();
        realSend = BookingNotifier.sendPush;
        BookingNotifier.sendPush = (type, token, payload, {recipientId, recipient, values = const {}}) async {
          calls.add({'type': type, 'to': recipient, 'id': recipientId, 'event': payload?['event'], 'values': values});
          return true;
        };
      });
      tearDown(() => BookingNotifier.sendPush = realSend);

      test('task_started: one push, to the customer, naming the task, the booking number and the price', () async {
        await BookingNotifier.notifyTask(BookingEvent.taskStarted, order(), taskTitle: 'Paint the kitchen', taskPrice: 12000);
        expect(calls, hasLength(1));
        expect(calls.single['type'], 'task_started');
        expect(calls.single['to'], PushApp.customer);
        expect(calls.single['id'], 'c1');
        expect(calls.single['event'], 'task_started');
        final Map<String, String> values = calls.single['values'] as Map<String, String>;
        expect(values['taskTitle'], 'Paint the kitchen');
        expect(values['bookingId'], 'MnOpQrSt');
        expect(values['taskPrice'], '12000FCFA');
      });

      test('task_done carries the title, the booking number the apps show and the price', () async {
        await BookingNotifier.notifyTask(BookingEvent.taskDone, order(), taskTitle: 'Paint the kitchen', taskPrice: 12000);
        final Map<String, String> values = calls.single['values'] as Map<String, String>;
        expect(values, containsPair('taskTitle', 'Paint the kitchen'));
        expect('#${values['bookingId']}', shortBookingId(bookingId), reason: 'the number on the Booking ID line');
        expect(values, containsPair('orderId', bookingId));
        expect(values, containsPair('taskPrice', amountShow(amount: '12000', currency: RegionService.globalCurrency)));
      });
    });
  });

  // The text comes only from the admin's template: none, no push (never the
  // "La configuration des notifications est en attente" stub).
  group('the template', () {
    const String customerToken = 'fcm-token-of-the-customer-0123456789-abcdefghijklmnopqrstuvwxyz';
    late FakeFirebaseFirestore db;
    final List<http.Request> sent = [];
    setUp(() async {
      db = FakeFirebaseFirestore();
      FireStoreUtils.firestore = db;
      sent.clear();
      // A push that passes the template check downloads the service-account
      // key next: a request the test sees (no Firebase app here).
      senderId = 'spideli-870b0';
      jsonNotificationFileURL = 'https://example.invalid/key.json';
    });
    tearDown(() {
      senderId = '';
      jsonNotificationFileURL = '';
    });

    Future<void> template(String type, String subject, String message) => db.collection('dynamic_notification').doc('t-$type').set({'id': 't-$type', 'type': type, 'subject': subject, 'message': message});

    Future<List<Map<String, dynamic>>> records() async => [for (final d in (await db.collection('users').doc('c1').collection('notifications').get()).docs) d.data()];

    Future<void> startTask() => http.runWithClient(
          () => BookingNotifier.notifyTask(BookingEvent.taskStarted, order(), taskTitle: 'Paint the kitchen', taskPrice: 12000),
          () => MockClient((request) async {
            sent.add(request);
            return http.Response('{}', 500);
          }),
        );

    test('task_started without its template: nothing sent, nothing recorded; with it, the push goes out', () async {
      await db.collection('users').doc('c1').set({'id': 'c1', 'fcmToken': customerToken});
      await startTask();
      expect(sent, isEmpty);
      expect(await records(), isEmpty);

      await template('task_started', 'Task started', 'Task started: {taskTitle} – booking #{bookingId}');
      await startTask();
      expect(sent.map((r) => r.url.toString()), ['https://example.invalid/key.json']);
      expect((await records()).single['body'], 'Task started: Paint the kitchen – booking #MnOpQrSt');
    });

    test("task_done: the customer's text names the task, the booking number and the price", () async {
      // The customer has no token: only the Notification Center entry, the
      // same text the push would carry.
      await db.collection('users').doc('c1').set({'id': 'c1', 'fcmToken': ''});
      await template('task_done', 'Task completed', 'Task completed: {taskTitle} – booking #{bookingId} ({taskPrice})');
      await http.runWithClient(
        () => BookingNotifier.notifyTask(BookingEvent.taskDone, order(), taskTitle: 'Paint the kitchen', taskPrice: 12000),
        () => MockClient((request) async => http.Response('{}', 500)),
      );
      final Map<String, dynamic> record = (await records()).single;
      expect(record['title'], 'Task completed');
      expect(record['body'], 'Task completed: Paint the kitchen – booking #MnOpQrSt (12000FCFA)');
    });

    test('the stub of a missing template is never sent', () async {
      await db.collection('users').doc('c1').set({'id': 'c1', 'fcmToken': customerToken});
      final bool ok = await http.runWithClient(
        () => SendNotification.sendFcmMessage('task_done', '', const {'type': 'provider_order'}, recipientId: 'c1', recipient: PushApp.customer),
        () => MockClient((request) async {
          sent.add(request);
          return http.Response('{}', 500);
        }),
      );
      expect(ok, isFalse);
      expect(sent, isEmpty);
      expect(await records(), isEmpty);
    });
  });

  group('a received task push', () {
    test('task_started is a booking push and opens the booking, also from a sender that put it in type', () {
      final Map<String, String> sent = bookingPushData(BookingEvent.taskStarted, const BookingPushFacts(orderId: 'b1', status: BookingStatus.ongoing, customerId: 'c1'));
      expect(providerTapTarget(sent), const ProviderTapTarget(ProviderTapKind.bookingDetails, 'b1'));
      expect(isBookingPush({'event': 'task_started', 'orderId': 'b1'}), isTrue);
      expect(providerTapTarget({'type': 'task_started', 'orderId': 'b1'}), const ProviderTapTarget(ProviderTapKind.bookingDetails, 'b1'));
    });

    test('every task push opens the booking at its Tasks section; other booking pushes do not', () {
      for (final String event in const ['task_added', 'task_started', 'task_done', 'task_comment', 'task_payment_due']) {
        expect(isTaskPush({'type': bookingPushType, 'event': event, 'orderId': 'b1'}), isTrue, reason: event);
      }
      expect(isTaskPush({'type': bookingPushType, 'event': BookingEvent.serviceCompleted, 'orderId': 'b1'}), isFalse);
      expect(isTaskPush(null), isFalse);
      expect(TaskJob.eventTaskStarted, BookingEvent.taskStarted);
    });
  });

  group('the Tasks section of a booking opened from a task push', () {
    late FakeFirebaseFirestore db;
    setUp(() {
      db = FakeFirebaseFirestore();
      FireStoreUtils.firestore = db;
    });

    Map<String, dynamic> job() => {
          'id': 'b1',
          'status': 'Order Ongoing',
          'provider': {'id': 's1', 'title': 'Painting', 'price': '100', 'disPrice': '0', 'priceUnit': 'Hourly', 'author': 'p1'},
          TaskJob.hasTasks: true,
          TaskJob.taskPayment: TaskJob.payAtEnd,
          TaskJob.tasksTotal: 100.0,
          TaskJob.tasksCount: 1,
        };

    Future<double> scrolledTo(WidgetTester tester, {required bool focus}) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
      final ScrollController scroll = ScrollController();
      await tester.pumpWidget(ChangeNotifierProvider(
        create: (_) => DarkThemeProvider(),
        child: GetMaterialApp(
          theme: DsTheme.light(),
          translationsKeys: const {'en_US': enUS},
          locale: const Locale('en', 'US'),
          home: Scaffold(
            body: SingleChildScrollView(
              controller: scroll,
              // The cards above the section on the booking screen.
              child: Column(children: [const SizedBox(height: 1500), TaskJobSection(order: OnProviderOrderModel.fromJson(job()), focus: focus), const SizedBox(height: 1500)]),
            ),
          ),
        ),
      ));
      for (int i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      return scroll.offset;
    }

    testWidgets('it scrolls into view', (tester) async {
      expect(await scrolledTo(tester, focus: true), greaterThan(1000));
      expect(tester.getTopLeft(find.text('Tasks').first).dy, lessThan(844));
    });

    testWidgets('a booking opened otherwise stays at the top', (tester) async {
      expect(await scrolledTo(tester, focus: false), 0);
    });
  });
}
