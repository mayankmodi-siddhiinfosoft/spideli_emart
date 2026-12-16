import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:spideliworker/constant/constants.dart';
import 'package:spideliworker/model/onprovider_order_model.dart';
import 'package:spideliworker/model/provider_service_model.dart';
import 'package:spideliworker/model/user.dart';
import 'package:spideliworker/services/firebase_helper.dart';
import 'package:spideliworker/services/push_message.dart';
import 'package:spideliworker/services/send_notification.dart';
import 'package:spideliworker/ui/booking_list/job_actions.dart';

void main() {
  OnProviderOrderModel order({String? workerId = 'w1', String status = 'Order Assigned'}) => OnProviderOrderModel(
        id: 'o1',
        authorID: 'c1',
        status: status,
        workerId: workerId,
        provider: ProviderServiceModel(id: 's1', title: 'Deep cleaning', author: 'p1', authorName: 'Paul Ngono'),
        author: User(firstName: 'Amina', lastName: 'Bello'),
      );

  group('JobActions.pushData (worker actions, contract payload)', () {
    test('start: service_intransit with the status after the action', () {
      expect(JobActions.pushData(order(), OnDemandEvent.serviceInTransit, status: 'Order Ongoing'), {
        'type': 'provider_order',
        'event': 'service_intransit',
        'orderId': 'o1',
        'status': 'Order Ongoing',
        'serviceId': 's1',
        'serviceName': 'Deep cleaning',
        'customerId': 'c1',
        'providerId': 'p1',
        'workerId': 'w1',
        'senderRole': 'worker',
      });
    });

    test('stop time / extra charges keep the order status', () {
      expect(JobActions.pushData(order(status: 'Order Ongoing'), OnDemandEvent.stopTime)['status'], 'Order Ongoing');
      expect(JobActions.pushData(order(status: 'Order Ongoing'), OnDemandEvent.serviceCharges)['event'], 'service_charges');
    });

    test('the signed-in worker stands in for a booking without workerId', () {
      expect(JobActions.pushData(order(workerId: null), OnDemandEvent.serviceCompleted, currentWorkerId: 'w9')['workerId'], 'w9');
      expect(JobActions.pushData(order(workerId: ''), OnDemandEvent.serviceCompleted)['workerId'], isNull);
      expect(JobActions.pushData(order(), OnDemandEvent.serviceCompleted, currentWorkerId: 'w9')['workerId'], 'w1');
    });

    test('a tapped worker push opens the booking it is about', () {
      final Map<String, String> data = JobActions.pushData(order(), OnDemandEvent.serviceCompleted, status: 'Order Completed');
      expect(pushRouteFor(data), PushRoute.booking);
      expect(decodeNotificationPayload(null), isEmpty);
    });
  });

  // Client report, 15 Dec 2026: a worker completing a task sent "configurer les
  // notifications / La configuration des notifications est en attente" to the
  // provider and the customer: the placeholder of a template the admin has
  // not created. The text comes only from the template, its placeholders
  // filled; no template, no push.
  group('the text of a worker push', () {
    test('the placeholders of a job push and of a task push', () {
      expect(JobActions.pushValues(order()), {
        'bookingId': 'o1',
        'orderId': 'o1',
        'serviceName': 'Deep cleaning',
        'customerName': 'Amina Bello',
        'providerName': 'Paul Ngono',
      });
      expect(JobActions.pushValues(order(), taskTitle: ' Paint the kitchen ')['taskTitle'], 'Paint the kitchen');
      expect(onDemandPushValues(bookingId: 'o1', customerName: ' ', providerName: 'null')['customerName'], '');
      expect(onDemandPushValues(bookingId: 'o1', providerName: 'null')['providerName'], '');
    });

    const String customerToken = 'fcm-token-of-the-customer-0123456789-abcdefghijklmnopqrstuvwxyz';
    const String providerToken = 'fcm-token-of-the-provider-0123456789-abcdefghijklmnopqrstuvwxyz';
    late FakeFirebaseFirestore db;
    final List<http.Request> sent = [];
    setUp(() {
      db = FakeFirebaseFirestore();
      FireStoreUtils.firestore = db;
      sent.clear();
      // A push that gets past the template check goes on to download the
      // service-account key: a request the test sees (no Firebase app here).
      senderId = 'spideli-870b0';
      jsonNotificationFileURL = 'https://example.invalid/key.json';
    });
    tearDown(() {
      senderId = '';
      jsonNotificationFileURL = '';
    });

    Future<bool> push(String type, String token, {PushRecipient recipient = PushRecipient.customer, String? customerId, Map<String, String> values = const {}}) {
      return http.runWithClient(
        () => SendNotification.sendFcmMessage(type, token, {'type': 'provider_order', 'event': type, 'orderId': 'o1'}, recipient: recipient, customerId: customerId, values: values),
        () => MockClient((request) async {
          sent.add(request);
          return http.Response('{}', 500);
        }),
      );
    }

    Future<List<Map<String, dynamic>>> records() async => [for (final d in (await db.collection('users').doc('c1').collection('notifications').get()).docs) d.data()];

    Future<void> template(String type, String subject, String message) => db.collection('dynamic_notification').doc('t-$type').set({'id': 't-$type', 'type': type, 'subject': subject, 'message': message});

    test('no template: nothing to the customer or the provider, nothing recorded, never the placeholder', () async {
      expect(await push(OnDemandEvent.taskDone, customerToken, customerId: 'c1'), isFalse);
      expect(await push(OnDemandEvent.taskDone, providerToken, recipient: PushRecipient.provider), isFalse);
      // A customer without a usable token: no record either.
      expect(await push(OnDemandEvent.taskDone, '', customerId: 'c1'), isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(sent, isEmpty);
      expect(await records(), isEmpty);
    });

    test('with a template the push goes out (what the test above would see)', () async {
      await template('task_done', 'Task done', 'Task "{taskTitle}" is done.');
      await push(OnDemandEvent.taskDone, providerToken, recipient: PushRecipient.provider);
      expect(sent.map((r) => r.url.toString()), ['https://example.invalid/key.json']);
    });

    test("a template's placeholders are filled; the customer's record has the same text", () async {
      await template('task_done', 'Task done: {taskTitle}', '"{taskTitle}" of your {serviceName} booking is done ({providerName}). {unknown}');
      // No usable token: only the record, so no request leaves the test.
      expect(await push(OnDemandEvent.taskDone, '', customerId: 'c1', values: JobActions.pushValues(order(), taskTitle: 'Paint the kitchen')), isFalse);
      await Future<void>.delayed(Duration.zero);
      final List<Map<String, dynamic>> stored = await records();
      expect(stored, hasLength(1));
      expect(stored.single['title'], 'Task done: Paint the kitchen');
      // A placeholder the push has no value for stays as written.
      expect(stored.single['body'], '"Paint the kitchen" of your Deep cleaning booking is done (Paul Ngono). {unknown}');
    });

    group('what the job and task actions send', () {
      final List<Map<String, Object?>> calls = [];
      late Future<bool> Function(String, String, Map<String, dynamic>?, {PushRecipient recipient, String? customerId, Map<String, String> values}) realSend;
      late String? Function() realWorker;
      setUp(() async {
        calls.clear();
        realSend = JobActions.sendPush;
        realWorker = JobActions.signedInWorkerId;
        JobActions.signedInWorkerId = () => 'w1';
        JobActions.sendPush = (type, token, payload, {recipient = PushRecipient.customer, customerId, values = const {}}) async {
          calls.add({'type': type, 'token': token, 'to': recipient, 'customerId': customerId, 'values': values, 'event': payload?['event']});
          return true;
        };
        await db.collection('users').doc('c1').set({'id': 'c1', 'fcmToken': customerToken});
        await db.collection('users').doc('p1').set({'id': 'p1', 'fcmToken': providerToken});
      });
      tearDown(() {
        JobActions.sendPush = realSend;
        JobActions.signedInWorkerId = realWorker;
      });

      Future<void> settle() async {
        for (int i = 0; i < 20; i++) {
          await Future<void>.delayed(Duration.zero);
        }
      }

      test('a task marked done: the customer and the provider, each with the task and the booking', () async {
        JobActions.notifyTask(order(), OnDemandEvent.taskDone, toProvider: true, taskTitle: 'Paint the kitchen');
        await settle();
        final Map<String, String> values = {...JobActions.pushValues(order()), 'taskTitle': 'Paint the kitchen'};
        expect(calls, [
          {'type': 'task_done', 'token': customerToken, 'to': PushRecipient.customer, 'customerId': 'c1', 'values': values, 'event': 'task_done'},
          {'type': 'task_done', 'token': providerToken, 'to': PushRecipient.provider, 'customerId': null, 'values': values, 'event': 'task_done'},
        ]);
      });

      test('the job started: the customer, with the booking', () async {
        JobActions.notifyCustomer(order(), OnDemandEvent.serviceInTransit, status: 'Order Ongoing');
        await settle();
        expect(calls, [
          {'type': 'service_intransit', 'token': customerToken, 'to': PushRecipient.customer, 'customerId': 'c1', 'values': JobActions.pushValues(order()), 'event': 'service_intransit'},
        ]);
      });
    });
  });
}
