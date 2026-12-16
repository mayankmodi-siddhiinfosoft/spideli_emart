import 'package:customer/models/currency_model.dart';
import 'package:customer/utils/booking_tasks_receipt.dart';
import 'package:customer/utils/order_receipt_pdf.dart';
import 'package:customer/utils/receipt_signature.dart';
import 'package:customer/utils/task_job_rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

/// The customer's receipts (orders, rides, rentals, on-demand bookings: one
/// PDF builder): the admin's signature at the bottom (F65), and an on-demand
/// booking's tasks after its service line (F66).
void main() {
  final CurrencyModel xaf = CurrencyModel(code: 'XAF', symbol: 'FCFA', decimal: 0, symbolatright: true);
  const ReceiptSignature signature = ReceiptSignature(name: 'Spideli SA', title: 'Direction');
  const BookingTasksReceipt tasks = BookingTasksReceipt(
    tasks: [
      BookingTask(id: 't1', title: 'Paint the hallway', description: 'Two coats', price: 4000, status: BookingTask.done, paid: true, workerId: 'w', order: 0),
      BookingTask(id: 't2', title: 'Paint the living room', price: 6500, status: BookingTask.inProgress, workerId: 'w', order: 1),
      BookingTask(id: 't3', title: 'Paint the door', price: 1500, order: 2),
    ],
    workerNames: {'w': 'Wendy Fotso'},
  );

  ReceiptData receipt({BookingTasksReceipt tasks = BookingTasksReceipt.none, String item = 'Home painting'}) => ReceiptData(
    orderId: 'odqa_tasks',
    orderLabel: 'Booking #odqa_tasks',
    date: DateTime(2026, 12, 14),
    partyTitle: 'Provider',
    partyName: 'Paul Ngono',
    partyAddress: '',
    partyPhone: '',
    logoUrl: null,
    customerName: 'Amina Diallo',
    customerPhone: '',
    customerAddress: '',
    details: const [],
    items: [ReceiptItem(name: item, notes: const [], qty: 1, unit: 10000)],
    totals: [ReceiptTotal('Item totals', 10000)],
    totalPaid: 10000,
    currency: xaf,
    status: 'Order Completed',
    tasks: tasks,
  );

  String textOf(List<int> bytes) {
    final PdfDocument read = PdfDocument(inputBytes: bytes);
    final String text = PdfTextExtractor(read).extractText();
    read.dispose();
    return text;
  }

  test('an on-demand receipt: the tasks after the service line, the signature at the end', () {
    final String text = textOf(OrderReceiptPdf.build(receipt(tasks: tasks), const [], signature: signature));
    final int service = text.indexOf('Home painting');
    final int heading = text.indexOf('Tasks (1 of 3 done)');
    expect(heading, greaterThan(service));
    expect(text.indexOf('Tasks still to pay'), greaterThan(text.indexOf('Paint the door')));
    expect(text.indexOf('Total paid'), greaterThan(text.indexOf('Tasks still to pay')), reason: "the booking's own total, unchanged, after the section");
    expect(text.indexOf('Spideli SA'), greaterThan(text.indexOf('Thank you for your order!')));
    expect(text, contains('Direction'));
    expect(text, contains('Wendy Fotso'));
    expect(text, contains('No worker yet'));
  });

  test('any other receipt carries the signature and no tasks', () {
    final String text = textOf(OrderReceiptPdf.build(receipt(item: 'Rice 5 kg'), const [], signature: signature));
    expect(text, contains('Rice 5 kg'));
    expect(text, isNot(contains('Tasks (')));
    expect(text, contains('Spideli SA'));
  });

  test('switched off: the receipt is as before', () {
    final String text = textOf(OrderReceiptPdf.build(receipt(), const []));
    expect(text, isNot(contains('Spideli SA')));
    expect(text, contains('Thank you for your order!'));
  });
}
