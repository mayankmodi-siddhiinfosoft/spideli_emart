// Spec F66, the tasks of an on-demand booking on its receipt. The same file in
// the customer and provider apps: keep the copies identical.
import 'dart:developer';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

import 'pdf_latin1.dart';
import 'task_job_rules.dart';

/// The Tasks section of an on-demand booking's receipt, right after the
/// service line: one row per task in the tasks' order (date, task, worker,
/// status, price, paid or not), then the tasks' own totals. Tasks are paid
/// apart from the booking, so the booking's total stays as it is.
class BookingTasksReceipt {
  const BookingTasksReceipt({this.tasks = const [], this.workerNames = const {}});

  /// No section.
  static const BookingTasksReceipt none = BookingTasksReceipt();

  /// In the tasks' `order`.
  final List<BookingTask> tasks;

  /// The name of each worker that still exists, by id.
  final Map<String, String> workerNames;

  /// A booking without tasks prints as before.
  bool get isShown => tasks.isNotEmpty;

  int get count => tasks.length;

  int get done => tasks.where((t) => t.isDone).length;

  /// The sums of the tasks' price: all of them, the paid ones, the difference.
  double get total => TaskJob.priceOf(tasks);

  double get paid => TaskJob.priceOf(tasks.where((t) => t.paid));

  double get toPay => math.max(total - paid, 0);

  /// "Tasks (2 of 3 done)".
  String get heading => 'Tasks (@done of @count done)'.trParams({'done': '$done', 'count': '$count'});

  /// The booking has tasks: `hasTasks`, or a task count.
  static bool applies(Map<dynamic, dynamic>? booking) => booking?[TaskJob.hasTasks] == true || TaskJob.count(booking?[TaskJob.tasksCount]) > 0;

  /// Its worker's name; empty when that worker no longer exists, "No worker
  /// yet" when the task has none.
  String workerOf(BookingTask task) {
    final String id = (task.workerId ?? '').trim();
    if (id.isEmpty) return 'No worker yet'.tr;
    return workerNames[id] ?? '';
  }

  static String statusOf(BookingTask task) => (task.isDone
          ? 'Done'
          : task.isInProgress
          ? 'In progress'
          : 'To do')
      .tr;

  static String paidOf(BookingTask task) => (task.paid ? 'Paid' : 'Not paid').tr;

  /// The planned day, as the receipt writes dates.
  static String dayOf(BookingTask task) => task.date == null ? '' : DateFormat('MMM dd, yyyy').format(task.date!.toDate());

  /// The task's day on screen, in the app's language ("14 déc. 2026"); the
  /// PDF keeps [dayOf], the pattern of its other dates.
  static String screenDayOf(BookingTask task) => task.date == null ? '' : DateFormat.yMMMd().format(task.date!.toDate());

  /// Reads the tasks of the booking [bookingId] (fields [booking]) and the
  /// names of their workers (`providers_workers`).
  static Future<BookingTasksReceipt> load(FirebaseFirestore db, String bookingId, Map<dynamic, dynamic>? booking) async {
    if (bookingId.isEmpty || !applies(booking)) return none;
    return _read(db, (await _tasksOf(db, bookingId).get()).docs);
  }

  /// The same, again whenever a task changes: the bill on screen.
  static Stream<BookingTasksReceipt> watch(FirebaseFirestore db, String bookingId, Map<dynamic, dynamic>? booking) {
    if (bookingId.isEmpty || !applies(booking)) return Stream.value(none);
    return _tasksOf(db, bookingId).snapshots().asyncMap((snapshot) => _read(db, snapshot.docs));
  }

  static CollectionReference<Map<String, dynamic>> _tasksOf(FirebaseFirestore db, String bookingId) =>
      db.collection('provider_orders').doc(bookingId).collection(TaskJob.tasks);

  static Future<BookingTasksReceipt> _read(FirebaseFirestore db, List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) async {
    // Sorted here rather than by the query, which would leave out a task
    // without `order`.
    final List<BookingTask> tasks = [for (final doc in docs) BookingTask.fromJson(doc.data(), id: doc.id)]..sort(byOrder);
    final Map<String, String> names = {};
    for (final String id in {for (final t in tasks) (t.workerId ?? '').trim()}..remove('')) {
      try {
        final DocumentSnapshot<Map<String, dynamic>> worker = await db.collection('providers_workers').doc(id).get();
        final Map<String, dynamic>? data = worker.data();
        if (worker.exists && data != null) names[id] = '${data['firstName'] ?? ''} ${data['lastName'] ?? ''}'.trim();
      } catch (e) {
        log('Receipt task worker $id not read: $e');
      }
    }
    return BookingTasksReceipt(tasks: tasks, workerNames: names);
  }

  static int byOrder(BookingTask a, BookingTask b) => a.order != b.order ? a.order.compareTo(b.order) : a.id.compareTo(b.id);

  // ---------------- PDF ----------------

  /// Column widths: date, task, worker, status, price, payment.
  static const List<double> _columns = [0.14, 0.30, 0.17, 0.12, 0.15, 0.12];

  /// Draws the section from [top] on [page]: the heading, the table and the
  /// three totals, with the fonts of the receipts. A row never splits: a row
  /// that does not fit starts a new page, under the table's header again.
  /// [money] writes an amount as the rest of the receipt does. Returns where
  /// the next content starts.
  ({PdfPage page, double y}) drawPdf(PdfDocument document, PdfPage page, double top, {required String Function(double) money}) {
    if (!isShown) return (page: page, y: top);
    final _Pdf p = _Pdf(document, page, top);
    final double width = p.width;
    final List<double> x = [0];
    for (final double c in _columns) {
      x.add(x.last + c * width);
    }
    double cell(int i) => (x[i + 1] - x[i]) - 6;

    final List<String> titles = ['Date'.tr, 'Task'.tr, 'Worker'.tr, 'Status'.tr, 'Price'.tr, 'Payment'.tr];
    final double headerHeight = titles.asMap().entries.map((e) => p.measure(e.value, p.headerFont, cell(e.key))).reduce(math.max) + 8;
    void header() {
      p.page.graphics.drawRectangle(brush: PdfSolidBrush(PdfColor(240, 240, 240)), bounds: Rect.fromLTWH(0, p.y, width, headerHeight));
      for (int i = 0; i < titles.length; i++) {
        p.text(titles[i], p.headerFont, x[i] + 3, p.y + 4, cell(i), align: i == 4 ? PdfTextAlignment.right : PdfTextAlignment.left);
      }
      p.y += headerHeight + 2;
    }

    // Each row: its cells and its height.
    final List<({List<String> cells, double height})> rows = [
      for (final BookingTask t in tasks)
        () {
          final List<String> cells = [dayOf(t), t.title, workerOf(t), statusOf(t), money(t.price), paidOf(t)];
          double h = p.measure(t.title, p.boldFont, cell(1)) + (t.description.trim().isEmpty ? 0 : 1 + p.measure(t.description.trim(), p.smallFont, cell(1)));
          for (final int i in [0, 2, 3, 4, 5]) {
            h = math.max(h, p.measure(cells[i], p.bodyFont, cell(i)));
          }
          return (cells: cells, height: h + 6);
        }(),
    ];

    final double headingHeight = p.measure(heading, p.headingFont, width);
    // The heading never stays alone at the foot of a page.
    p.ensure(headingHeight + 4 + headerHeight + 2 + rows.first.height);
    p.text(heading, p.headingFont, 0, p.y, width);
    p.y += headingHeight + 4;
    header();
    for (int r = 0; r < rows.length; r++) {
      final ({List<String> cells, double height}) row = rows[r];
      if (p.ensure(row.height)) header();
      final BookingTask t = tasks[r];
      p.text(row.cells[0], p.bodyFont, x[0] + 3, p.y + 3, cell(0));
      final double titleHeight = p.text(t.title, p.boldFont, x[1] + 3, p.y + 3, cell(1));
      if (t.description.trim().isNotEmpty) p.text(t.description.trim(), p.smallFont, x[1] + 3, p.y + 3 + titleHeight + 1, cell(1), brush: p.muted);
      p.text(row.cells[2], p.bodyFont, x[2] + 3, p.y + 3, cell(2));
      p.text(row.cells[3], p.bodyFont, x[3] + 3, p.y + 3, cell(3));
      p.text(row.cells[4], p.bodyFont, x[4] + 3, p.y + 3, cell(4), align: PdfTextAlignment.right);
      p.text(row.cells[5], p.bodyFont, x[5] + 3, p.y + 3, cell(5));
      p.y += row.height;
      p.page.graphics.drawLine(PdfPen(PdfColor(225, 225, 225), width: 0.5), Offset(0, p.y), Offset(width, p.y));
    }
    p.y += 6;
    p.total('Tasks total'.tr, money(total));
    p.total('Tasks paid'.tr, money(paid));
    p.total('Tasks still to pay'.tr, money(toPay), bold: true);
    return (page: p.page, y: p.y);
  }
}

/// A top-to-bottom writer with the receipts' fonts.
class _Pdf {
  _Pdf(this.document, this.page, this.y);

  final PdfDocument document;
  PdfPage page;
  double y;

  final PdfFont headingFont = PdfStandardFont(PdfFontFamily.helvetica, 12, style: PdfFontStyle.bold);
  final PdfFont headerFont = PdfStandardFont(PdfFontFamily.helvetica, 9, style: PdfFontStyle.bold);
  final PdfFont bodyFont = PdfStandardFont(PdfFontFamily.helvetica, 9);
  final PdfFont boldFont = PdfStandardFont(PdfFontFamily.helvetica, 9, style: PdfFontStyle.bold);
  final PdfFont smallFont = PdfStandardFont(PdfFontFamily.helvetica, 8);
  final PdfFont totalFont = PdfStandardFont(PdfFontFamily.helvetica, 10);
  final PdfFont totalBoldFont = PdfStandardFont(PdfFontFamily.helvetica, 10, style: PdfFontStyle.bold);
  final PdfBrush muted = PdfSolidBrush(PdfColor(110, 110, 110));

  double get width => page.getClientSize().width;

  /// Starts a new page when [needed] does not fit; true when it did.
  bool ensure(double needed) {
    if (y + needed <= page.getClientSize().height) return false;
    page = document.pages.add();
    y = 0;
    return true;
  }

  /// PDF standard fonts only write Latin-1: anything else becomes "?".
  static String safe(String s) => String.fromCharCodes(pdfLatin1(s).runes.map((r) => r <= 0xFF ? r : 0x3F));

  double measure(String text, PdfFont font, double w) => text.isEmpty ? 0 : font.measureString(safe(text), layoutArea: Size(w, 0)).height;

  double text(String text, PdfFont font, double left, double top, double w, {PdfTextAlignment align = PdfTextAlignment.left, PdfBrush? brush}) {
    if (text.isEmpty) return 0;
    final double h = measure(text, font, w);
    page.graphics.drawString(safe(text), font, brush: brush, bounds: Rect.fromLTWH(left, top, w, h), format: PdfStringFormat(alignment: align));
    return h;
  }

  void total(String label, String value, {bool bold = false}) {
    final PdfFont font = bold ? totalBoldFont : totalFont;
    final double h = math.max(measure(label, font, width * 0.6), measure(value, font, width * 0.4));
    ensure(h);
    text(label, font, 0, y, width * 0.6);
    text(value, font, width * 0.6, y, width * 0.4, align: PdfTextAlignment.right);
    y += h + 3;
  }
}

/// The Tasks section on screen, in the booking's bill right after the service
/// line: per task its title (bold) and description, then date, worker and
/// status, with its price and Paid / Not paid at the end; then the three
/// totals. The app's theme only: the apps' own design kits differ.
class BookingTasksReceiptView extends StatelessWidget {
  const BookingTasksReceiptView({super.key, required this.receipt, required this.money});

  final BookingTasksReceipt receipt;

  /// An amount in the booking's currency, as the rest of the bill shows it.
  final String Function(double) money;

  @override
  Widget build(BuildContext context) {
    if (!receipt.isShown) return const SizedBox.shrink();
    final ThemeData theme = Theme.of(context);
    final TextStyle body = theme.textTheme.bodyMedium ?? const TextStyle(fontSize: 14);
    final TextStyle strong = body.copyWith(fontWeight: FontWeight.w700);
    final TextStyle small = (theme.textTheme.bodySmall ?? const TextStyle(fontSize: 12)).copyWith(color: theme.colorScheme.onSurfaceVariant);

    Widget amount(String label, double value, {bool bold = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label, style: bold ? strong : body)),
          const SizedBox(width: 12),
          Text(money(value), style: bold ? strong : body),
        ],
      ),
    );

    return Padding(
      key: const Key('booking_tasks_receipt'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(receipt.heading, style: (theme.textTheme.titleSmall ?? strong).copyWith(fontWeight: FontWeight.w700)),
          for (final BookingTask task in receipt.tasks) ...[
            const Divider(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(task.title, style: strong),
                      if (task.description.trim().isNotEmpty) Text(task.description.trim(), style: small),
                      const SizedBox(height: 2),
                      Text([BookingTasksReceipt.screenDayOf(task), receipt.workerOf(task), BookingTasksReceipt.statusOf(task)].where((s) => s.isNotEmpty).join('  ·  '), style: small),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(money(task.price), style: body),
                    Text(BookingTasksReceipt.paidOf(task), style: task.paid ? small : small.copyWith(color: theme.colorScheme.error)),
                  ],
                ),
              ],
            ),
          ],
          const Divider(height: 20),
          amount('Tasks total'.tr, receipt.total),
          amount('Tasks paid'.tr, receipt.paid),
          amount('Tasks still to pay'.tr, receipt.toPay, bold: true),
        ],
      ),
    );
  }
}

/// [BookingTasksReceiptView] following the booking's tasks as they change.
/// Nothing while they load, when the booking has none or they cannot be read.
class BookingTasksReceiptLive extends StatefulWidget {
  const BookingTasksReceiptLive({super.key, required this.db, required this.bookingId, required this.booking, required this.money});

  final FirebaseFirestore db;
  final String bookingId;

  /// The booking's document: whether it has tasks.
  final Map<dynamic, dynamic>? booking;
  final String Function(double) money;

  @override
  State<BookingTasksReceiptLive> createState() => _BookingTasksReceiptLiveState();
}

class _BookingTasksReceiptLiveState extends State<BookingTasksReceiptLive> {
  late Stream<BookingTasksReceipt> _tasks;

  @override
  void initState() {
    super.initState();
    _tasks = BookingTasksReceipt.watch(widget.db, widget.bookingId, widget.booking);
  }

  @override
  void didUpdateWidget(BookingTasksReceiptLive old) {
    super.didUpdateWidget(old);
    // A booking that gets its first task, or another booking.
    if (old.bookingId != widget.bookingId || BookingTasksReceipt.applies(old.booking) != BookingTasksReceipt.applies(widget.booking)) {
      _tasks = BookingTasksReceipt.watch(widget.db, widget.bookingId, widget.booking);
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<BookingTasksReceipt>(
    stream: _tasks,
    builder: (context, snapshot) => BookingTasksReceiptView(receipt: snapshot.data ?? BookingTasksReceipt.none, money: widget.money),
  );
}
