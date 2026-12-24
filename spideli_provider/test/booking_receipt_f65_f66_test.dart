import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spideliprovider/model/onprovider_order_model.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/utils/booking_receipt_pdf.dart';
import 'package:spideliprovider/utils/booking_tasks_receipt.dart';
import 'package:spideliprovider/utils/receipt_signature.dart';
import 'package:spideliprovider/utils/task_job_rules.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

/// The provider's booking receipt (PDF, downloaded or shared): the booking's
/// tasks after the service line (F66) and the admin's signature at the
/// bottom (F65).
void main() {
  OnProviderOrderModel booking({bool withTasks = true, String status = 'Order Completed'}) => OnProviderOrderModel.fromJson({
    'id': 'odqa_tasks',
    'createdAt': Timestamp.fromDate(DateTime(2026, 12, 14)),
    'status': status,
    'quantity': 1,
    'discountType': '',
    'discountLabel': '0',
    'extraCharges': '',
    'taxSetting': [],
    'provider': {'title': 'Home painting', 'price': '10000', 'disPrice': '', 'priceUnit': 'Fixed', 'author': 'p1'},
    if (withTasks) ...{'hasTasks': true, 'tasksCount': 3, 'tasksDone': 1, 'tasksTotal': 12000, 'tasksPaid': 4000, 'taskPayment': 'per_task'},
  });

  const BookingTasksReceipt tasks = BookingTasksReceipt(
    tasks: [
      BookingTask(id: 't1', title: 'Paint the hallway', description: 'Two coats', price: 4000, status: BookingTask.done, paid: true, workerId: 'w', order: 0),
      BookingTask(id: 't2', title: 'Paint the living room', price: 6500, status: BookingTask.inProgress, workerId: 'w', order: 1),
      BookingTask(id: 't3', title: 'Paint the door', price: 1500, order: 2),
    ],
    workerNames: {'w': 'Wendy Fotso'},
  );
  const ReceiptSignature signature = ReceiptSignature(name: 'Spideli SA', title: 'Direction');

  String textOf(List<int> bytes) {
    final PdfDocument read = PdfDocument(inputBytes: bytes);
    final String text = PdfTextExtractor(read).extractText();
    read.dispose();
    return text;
  }

  test('the tasks come right after the service line, and the signature ends the receipt', () {
    final String text = textOf(BookingReceiptPdf.build(booking(), null, const [], signature: signature, tasks: tasks));
    final int service = text.indexOf('Home painting');
    final int heading = text.indexOf('Tasks (1 of 3 done)');
    expect(service, greaterThan(-1));
    expect(heading, greaterThan(service));
    expect(text.indexOf('Paint the door'), greaterThan(heading));
    expect(text.indexOf('Tasks still to pay'), greaterThan(text.indexOf('Paint the door')));
    // The booking's own total comes after the section and is unchanged.
    expect(text.indexOf('Total Amount'), greaterThan(text.indexOf('Tasks still to pay')));
    expect(text.indexOf('Spideli SA'), greaterThan(text.indexOf('Thank you for your booking!')));
    expect(text.indexOf('Direction'), greaterThan(text.indexOf('Spideli SA')));
  });

  test('the status reads as on the booking list, not the raw stored value', () {
    // "Order Ongoing" has no French or Arabic text; the list's chip says "On Going" ("En cours").
    final String ongoing = textOf(BookingReceiptPdf.build(booking(status: 'Order Ongoing'), null, const []));
    expect(ongoing, contains('On Going'));
    expect(ongoing, isNot(contains('Order Ongoing')));
    final String placed = textOf(BookingReceiptPdf.build(booking(status: 'Order Placed'), null, const []));
    expect(placed, contains('Pending'));
    expect(placed, isNot(contains('Order Placed')));
  });

  test('a booking without tasks and a signature switched off print as before', () {
    final String text = textOf(BookingReceiptPdf.build(booking(withTasks: false), null, const []));
    expect(text, contains('Home painting'));
    expect(text, isNot(contains('Tasks (')));
    expect(text, isNot(contains('Tasks still to pay')));
    expect(text, isNot(contains('Spideli SA')));
  });

  test("the receipt reads the booking's tasks only when it has some", () async {
    final FakeFirebaseFirestore db = FakeFirebaseFirestore();
    FireStoreUtils.firestore = db;
    await db.doc('providers_workers/w').set({'firstName': 'Wendy', 'lastName': 'Fotso'});
    for (final BookingTask t in tasks.tasks) {
      await db.doc('provider_orders/odqa_tasks/tasks/${t.id}').set(t.toJson());
    }
    final BookingTasksReceipt read = await BookingReceiptPdf.loadTasks(booking());
    expect(read.tasks.map((t) => t.title), ['Paint the hallway', 'Paint the living room', 'Paint the door']);
    expect(read.tasks.map(read.workerOf), ['Wendy Fotso', 'Wendy Fotso', 'No worker yet']);
    expect((await BookingReceiptPdf.loadTasks(booking(withTasks: false))).isShown, isFalse);
  });
}
