import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:spideliprovider/utils/booking_tasks_receipt.dart';
import 'package:spideliprovider/utils/task_job_rules.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

/// Spec F66: the tasks of an on-demand booking on its receipt. The same test
/// in the customer and provider apps.
void main() {
  final Timestamp day = Timestamp.fromDate(DateTime(2026, 12, 14));

  // The spec's test: one done and paid, one in progress, one to do without a worker.
  Future<FakeFirebaseFirestore> booking() async {
    final FakeFirebaseFirestore db = FakeFirebaseFirestore();
    await db.doc('providers_workers/wendy').set({'firstName': 'Wendy', 'lastName': 'Fotso'});
    final CollectionReference<Map<String, dynamic>> tasks = db.collection('provider_orders/b1/tasks');
    await tasks.doc('t2').set({'title': 'Paint the living room', 'description': 'Walls and ceiling', 'date': day, 'price': 6500, 'workerId': 'wendy', 'status': 'in_progress', 'paid': false, 'order': 1});
    await tasks.doc('t1').set({'title': 'Paint the hallway', 'description': 'Two coats', 'date': day, 'price': 4000, 'workerId': 'wendy', 'status': 'done', 'paid': true, 'order': 0});
    await tasks.doc('t3').set({'title': 'Paint the door', 'description': '', 'price': '1500', 'workerId': null, 'status': 'pending', 'paid': false, 'order': 2});
    return db;
  }

  test('a booking has the section when it has tasks', () {
    expect(BookingTasksReceipt.applies({'hasTasks': true}), isTrue);
    expect(BookingTasksReceipt.applies({'tasksCount': 2}), isTrue);
    expect(BookingTasksReceipt.applies({'tasksCount': '3'}), isTrue);
    expect(BookingTasksReceipt.applies({'hasTasks': false, 'tasksCount': 0}), isFalse);
    expect(BookingTasksReceipt.applies(null), isFalse);
  });

  test('the tasks in their order, their workers, and their own totals', () async {
    final BookingTasksReceipt r = await BookingTasksReceipt.load(await booking(), 'b1', {'hasTasks': true});
    expect(r.tasks.map((t) => t.title), ['Paint the hallway', 'Paint the living room', 'Paint the door']);
    expect(r.heading, 'Tasks (1 of 3 done)');
    expect(r.total, 12000);
    expect(r.paid, 4000);
    expect(r.toPay, 8000);
    expect(r.tasks.map(r.workerOf), ['Wendy Fotso', 'Wendy Fotso', 'No worker yet']);
    expect(r.tasks.map(BookingTasksReceipt.statusOf), ['Done', 'In progress', 'To do']);
    expect(r.tasks.map(BookingTasksReceipt.paidOf), ['Paid', 'Not paid', 'Not paid']);
    expect(BookingTasksReceipt.dayOf(r.tasks.first), 'Dec 14, 2026');
    expect(BookingTasksReceipt.dayOf(r.tasks.last), '', reason: 'no date');

    // On screen the day is in the app's language; the PDF keeps its pattern.
    expect(BookingTasksReceipt.screenDayOf(r.tasks.first), 'Dec 14, 2026');
    expect(BookingTasksReceipt.screenDayOf(r.tasks.last), '', reason: 'no date');
    await initializeDateFormatting('fr');
    Intl.defaultLocale = 'fr';
    addTearDown(() => Intl.defaultLocale = null);
    expect(BookingTasksReceipt.screenDayOf(r.tasks.first), '14 déc. 2026');
  });

  test('a worker that no longer exists leaves the cell empty', () async {
    final FakeFirebaseFirestore db = await booking();
    await db.doc('providers_workers/wendy').delete();
    final BookingTasksReceipt r = await BookingTasksReceipt.load(db, 'b1', {'hasTasks': true});
    expect(r.tasks.map(r.workerOf), ['', '', 'No worker yet']);
  });

  test('a task without `order` is still on the receipt', () async {
    final FakeFirebaseFirestore db = await booking();
    await db.doc('provider_orders/b1/tasks/t0').set({'title': 'Clean up', 'price': 500, 'status': 'pending', 'paid': false});
    final BookingTasksReceipt r = await BookingTasksReceipt.load(db, 'b1', {'tasksCount': 4});
    expect(r.count, 4);
    expect(r.tasks.first.title, 'Clean up', reason: 'no order counts as the first');
  });

  test('a booking without tasks has no section', () async {
    final FakeFirebaseFirestore db = await booking();
    expect((await BookingTasksReceipt.load(db, 'b1', {'hasTasks': false})).isShown, isFalse);
    expect((await BookingTasksReceipt.load(db, 'empty', {'hasTasks': true})).isShown, isFalse);
  });

  group('on the PDF', () {
    String money(double v) => '${v.toStringAsFixed(0)} FCFA';
    List<String> pagesOf(List<int> bytes) {
      final PdfDocument read = PdfDocument(inputBytes: bytes);
      final List<String> pages = [for (int i = 0; i < read.pages.count; i++) PdfTextExtractor(read).extractText(startPageIndex: i, endPageIndex: i)];
      read.dispose();
      return pages;
    }

    test('the heading, one row per task and the three totals', () async {
      final BookingTasksReceipt r = await BookingTasksReceipt.load(await booking(), 'b1', {'hasTasks': true});
      final PdfDocument document = PdfDocument();
      final PdfPage page = document.pages.add();
      final ({PdfPage page, double y}) end = r.drawPdf(document, page, 200, money: money);
      expect(end.y, greaterThan(200));
      final List<int> bytes = document.saveSync();
      document.dispose();
      final String text = pagesOf(bytes).single;
      for (final String s in [
        'Tasks (1 of 3 done)', 'Date', 'Task', 'Worker', 'Status', 'Price', 'Payment', //
        'Paint the hallway', 'Two coats', 'Wendy Fotso', 'Done', '4000 FCFA', 'Paid', //
        'Paint the living room', 'In progress', 'Not paid', 'Paint the door', 'No worker yet', 'To do', //
        'Tasks total', '12000 FCFA', 'Tasks paid', 'Tasks still to pay', '8000 FCFA',
      ]) {
        expect(text, contains(s));
      }
      expect(text.indexOf('Paint the hallway'), lessThan(text.indexOf('Paint the living room')));
      expect(text.indexOf('Paint the living room'), lessThan(text.indexOf('Paint the door')));
    });

    test('a long list goes on over the next pages, under its header, without cutting a row', () {
      final BookingTasksReceipt r = BookingTasksReceipt(
        tasks: [for (int i = 0; i < 60; i++) BookingTask(id: 't$i', title: 'Task number $i', description: 'Room $i, two coats of white paint', price: 1000, order: i)],
      );
      final PdfDocument document = PdfDocument();
      final ({PdfPage page, double y}) end = r.drawPdf(document, document.pages.add(), 300, money: money);
      expect(document.pages.count, greaterThan(1));
      expect(end.page, same(document.pages[document.pages.count - 1]));
      final List<int> bytes = document.saveSync();
      document.dispose();
      final List<String> pages = pagesOf(bytes);
      final List<List<String>> lines = [for (final String p in pages) p.split('\n').map((l) => l.trim()).toList()];
      for (int i = 0; i < 60; i++) {
        // Title and description on the same page: the row was not cut.
        final List<int> withTitle = [for (int p = 0; p < lines.length; p++) if (lines[p].contains('Task number $i')) p];
        expect(withTitle.length, 1, reason: 'task $i once');
        expect(lines[withTitle.single], contains('Room $i, two coats of white paint'), reason: 'task $i whole on one page');
      }
      for (final String p in pages) {
        expect(p, contains('Payment'), reason: 'every page of the table has its header');
      }
      expect(pages.last, contains('Tasks still to pay'));
    });

    test('nothing for a booking without tasks', () {
      final PdfDocument document = PdfDocument();
      final ({PdfPage page, double y}) end = BookingTasksReceipt.none.drawPdf(document, document.pages.add(), 120, money: money);
      expect(end.y, 120);
      expect(document.pages.count, 1);
      document.dispose();
    });
  });

  test('the same done count as the booking fields', () {
    final Map<String, dynamic> stored = TaskJob.fieldsAfterWrite({}, after: const BookingTask(id: 'a', price: 10, status: BookingTask.done));
    expect(BookingTasksReceipt.applies(stored), isTrue);
  });
  group('on screen', () {
    String money(double v) => '${v.toStringAsFixed(0)} FCFA';
    Widget app(Widget child) => MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child)));

    testWidgets('the bill shows the tasks and their totals, and follows a task that changes', (tester) async {
      final FakeFirebaseFirestore db = await booking();
      await tester.pumpWidget(app(BookingTasksReceiptLive(db: db, bookingId: 'b1', booking: const {'hasTasks': true}, money: money)));
      await tester.pumpAndSettle();
      expect(find.text('Tasks (1 of 3 done)'), findsOneWidget);
      final double hallway = tester.getTopLeft(find.text('Paint the hallway')).dy;
      final double door = tester.getTopLeft(find.text('Paint the door')).dy;
      expect(hallway, lessThan(door));
      expect(find.text('Two coats'), findsOneWidget);
      expect(find.textContaining('No worker yet'), findsOneWidget);
      expect(find.textContaining('Wendy Fotso'), findsNWidgets(2));
      expect(find.text('Not paid'), findsNWidgets(2));
      expect(find.text('12000 FCFA'), findsOneWidget);
      expect(find.text('8000 FCFA'), findsOneWidget);
      expect(find.text('Tasks still to pay'), findsOneWidget);

      await db.doc('provider_orders/b1/tasks/t2').update({'status': 'done', 'paid': true});
      await tester.pumpAndSettle();
      expect(find.text('Tasks (2 of 3 done)'), findsOneWidget);
      expect(find.text('1500 FCFA'), findsNWidgets(2), reason: 'the door, and what is still to pay');
    });

    testWidgets('a booking without tasks shows nothing', (tester) async {
      await tester.pumpWidget(app(BookingTasksReceiptLive(db: FakeFirebaseFirestore(), bookingId: 'b1', booking: const {'hasTasks': false}, money: money)));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('booking_tasks_receipt')), findsNothing);
    });
  });
}
