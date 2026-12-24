import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/onprovider_order_model.dart';
import 'package:customer/models/provider_serivce_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/on_demand_service/task_job_section.dart';
import 'package:customer/screen_ui/widgets/order_ui.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/on_demand_notifier.dart';
import 'package:customer/service/push_message.dart';
import 'package:customer/service/send_notification.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/on_demand_push.dart';
import 'package:customer/utils/push_tap.dart';
import 'package:customer/utils/task_job_rules.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Client point 71 (23 Dec 2026): a task started or completed by the worker
/// told the customer "configurer les notifications / La configuration des
/// notifications est en attente". The customer now receives task_started and
/// task_done from the Worker and Provider apps; a tap opens the booking at its
/// Tasks section; the texts use the same placeholders in the three apps.
void main() {
  /// A real booking id is a 20-character Firestore id; the apps show its last 8.
  const String bookingId = 'AbCdEfGhIjKlMnOpQrSt';

  group('a received task push', () {
    test('task_started (sent by the Worker or Provider app) is a booking push and opens the booking', () {
      final Map<String, String> fromWorker = {'type': 'provider_order', 'event': 'task_started', 'orderId': 'o1', 'senderRole': 'worker'};
      expect(PushTap.targetOf(fromWorker), PushTapTarget.onDemandBooking);
      expect(PushTap.targetOf({'event': 'task_started', 'orderId': 'o1'}), PushTapTarget.onDemandBooking);
      expect(PushTap.targetOf({'type': 'task_started', 'orderId': 'o1'}), PushTapTarget.onDemandBooking);
      expect(OnDemandPush.events, contains(OnDemandPush.taskStarted));
      expect(OnDemandPush.taskStarted, TaskJob.eventTaskStarted);
    });

    test('every task push opens the booking at its Tasks section; other booking pushes do not', () {
      for (final String event in const ['task_added', 'task_started', 'task_done', 'task_comment', 'task_payment_due']) {
        expect(OnDemandPush.isTaskPush({'type': 'provider_order', 'event': event, 'orderId': 'o1'}), isTrue, reason: event);
      }
      expect(OnDemandPush.isTaskPush({'type': 'provider_order', 'event': 'service_completed', 'orderId': 'o1'}), isFalse);
      expect(OnDemandPush.isTaskPush(const {}), isFalse);
    });
  });

  group('the placeholders (the same names in the three apps)', () {
    OnProviderOrderModel order() => OnProviderOrderModel(
          id: bookingId,
          authorID: 'c1',
          workerId: 'w1',
          author: UserModel(firstName: 'Amina', lastName: 'Bello'),
          provider: ProviderServiceModel(id: 's1', title: 'Home painting', author: 'p1', authorName: 'Paul Ngono'),
        );

    test('{bookingId} is the number the customer sees after "#", {orderId} the whole id', () {
      final Map<String, String> values = OnDemandNotifier.valuesFor(order(), taskTitle: 'Paint the kitchen');
      expect('#${values['bookingId']}', OrderUi.shortId(bookingId));
      expect(values['bookingId'], 'MnOpQrSt');
      expect(values['orderId'], bookingId);
      expect(values['taskTitle'], 'Paint the kitchen');
      expect(OnDemandPush.values(bookingId: 'o1')['bookingId'], 'o1', reason: 'a short id stays whole');
    });

    test('{taskPrice} when given', () {
      expect(OnDemandPush.values(bookingId: bookingId, taskTitle: 'Walls', taskPrice: ' 12000 FCFA ')['taskPrice'], '12000 FCFA');
      expect(OnDemandPush.values(bookingId: bookingId, taskTitle: 'Walls').containsKey('taskPrice'), isFalse);
    });
  });

  // The customer's own task push (a comment) never sends the stub either.
  group('no template, no push', () {
    late FakeFirebaseFirestore db;
    final List<http.Request> sent = [];
    setUp(() {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      sent.clear();
      Constant.senderId = 'spideli-870b0';
      Constant.jsonNotificationFileURL = 'https://example.invalid/key.json';
    });
    tearDown(() {
      Constant.senderId = '';
      Constant.jsonNotificationFileURL = '';
    });

    Future<bool> push(String type) => http.runWithClient(
          () => SendNotification.sendFcmMessage(type, 'fcm-token-of-the-provider-0123456789-abcdefghijklmnop', {'type': 'provider_order', 'event': type}, recipient: PushRecipient.provider, requireTemplate: true),
          () => MockClient((request) async {
            sent.add(request);
            return http.Response('{}', 500);
          }),
        );

    test('a task push without its template sends nothing; with it, it goes out', () async {
      for (final String type in const ['task_started', 'task_done', 'task_comment']) {
        expect(await push(type), isFalse, reason: type);
      }
      expect(sent, isEmpty);
      await db.collection('dynamic_notification').doc('t1').set({'id': 't1', 'type': 'task_comment', 'subject': 'New comment on a task', 'message': 'New comment on the task {taskTitle} – booking #{bookingId}'});
      await push('task_comment');
      expect(sent.map((r) => r.url.toString()), ['https://example.invalid/key.json']);
    });
  });

  group('the Tasks section of a booking opened from a task push', () {
    setUp(() {
      FireStoreUtils.fireStore = FakeFirebaseFirestore();
      Constant.currencyModel = CurrencyModel(symbol: 'FCFA', decimal: 0, symbolatright: true);
    });

    Future<double> scrolledTo(WidgetTester tester, {required bool focus}) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
      final ScrollController scroll = ScrollController();
      final OnProviderOrderModel job = OnProviderOrderModel.fromJson({
        'id': 'b1',
        'status': 'Order Ongoing',
        'provider': {'title': 'Painting', 'price': '100', 'disPrice': '0', 'priceUnit': 'Hourly', 'author': 'p1'},
        TaskJob.hasTasks: true,
        TaskJob.taskPayment: TaskJob.payAtEnd,
        TaskJob.tasksTotal: 100.0,
        TaskJob.tasksCount: 1,
      });
      await tester.pumpWidget(GetMaterialApp(
        theme: DsTheme.light(),
        translationsKeys: const {'en_US': enUS},
        locale: const Locale('en', 'US'),
        home: Scaffold(
          body: SingleChildScrollView(
            controller: scroll,
            // The cards above the section on the booking screen.
            child: Column(children: [const SizedBox(height: 1500), TaskJobSection(order: job, focus: focus), const SizedBox(height: 1500)]),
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
