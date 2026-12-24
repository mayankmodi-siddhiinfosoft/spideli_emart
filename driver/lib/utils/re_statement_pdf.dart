import 'dart:ui';

import 'package:driver/models/real_estate_records.dart';
import 'package:driver/utils/pdf_latin1.dart';
import 'package:driver/utils/print_language.dart';
import 'package:driver/utils/real_estate_records_rules.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';
import 'package:driver/utils/receipt_signature.dart';

/// The texts of the statement's PDF, already translated by the caller (a
/// translation the PDF font cannot draw falls back to English: `pdfLabel`).
class ReStatementPdfLabels {
  final String title;
  final String month;
  final String owner;
  final String generatedOn;
  final String period;
  final String paidOn;
  final String how;
  final String rent;
  final String commission;
  final String agencyFee;
  final String repairs;
  final String net;
  final String total;
  final String allProperties;
  final String unpaid;
  final String property;
  final String state;
  final String amount;
  final String ownerRepairs;
  final String day;
  final String what;
  final String cost;
  final String nothing;
  final String note;
  final String page;

  /// "Through Spideli" / "Outside Spideli".
  final String Function(String via) viaLabel;

  /// A rent's state ("To pay", "Late", "Waiting for confirmation").
  final String Function(ReLeaseRent rent) stateLabel;

  const ReStatementPdfLabels({
    required this.title,
    required this.month,
    required this.owner,
    required this.generatedOn,
    required this.period,
    required this.paidOn,
    required this.how,
    required this.rent,
    required this.commission,
    required this.agencyFee,
    required this.repairs,
    required this.net,
    required this.total,
    required this.allProperties,
    required this.unpaid,
    required this.property,
    required this.state,
    required this.amount,
    required this.ownerRepairs,
    required this.day,
    required this.what,
    required this.cost,
    required this.nothing,
    required this.note,
    required this.page,
    required this.viaLabel,
    required this.stateLabel,
  });
}

/// Spideli Real Estate, RE9 (APP-SPEC-RE9-STATEMENTS section 3): the owner's
/// monthly statement as a PDF (A4, Helvetica, the order history's style),
/// to print or keep: the paid rents by property with their parts and
/// totals per currency, the totals of every property, the unpaid rents, the
/// repairs the owner paid, and the note.
abstract final class ReStatementPdf {
  /// "statement-2026-12.pdf".
  static String fileName(String month) => 'statement-$month.pdf';

  /// Builds the document and returns its bytes. [money] writes an amount in
  /// a currency as the app does (with a symbol the font can draw).
  ///
  /// Made in a language the PDF fonts can print ([PrintLanguage]): English
  /// while the app is in Arabic, for [money], [dayText] and the [labels]'
  /// functions. The caller makes the other texts in the same way.
  static List<int> build({
    required ReStatement statement,
    required ReStatementPdfLabels labels,
    required String monthLabel,
    required String ownerName,
    required String generatedOn,
    required String Function(num amount, String currency, String regionId) money,
    required String Function(DateTime day) dayText,
    ReceiptSignature signature = ReceiptSignature.none,
  }) =>
      PrintLanguage.run(() => _build(
            statement: statement,
            labels: labels,
            monthLabel: monthLabel,
            ownerName: ownerName,
            generatedOn: generatedOn,
            money: money,
            dayText: dayText,
            signature: signature,
          ));

  static List<int> _build({
    required ReStatement statement,
    required ReStatementPdfLabels labels,
    required String monthLabel,
    required String ownerName,
    required String generatedOn,
    required String Function(num amount, String currency, String regionId) money,
    required String Function(DateTime day) dayText,
    required ReceiptSignature signature,
  }) {
    final PdfDocument document = PdfDocument();
    document.pageSettings.size = PdfPageSize.a4;
    final _Writer w = _Writer(document);

    w.line('${labels.title} - $monthLabel', w.titleFont);
    if (ownerName.trim().isNotEmpty) w.pair(labels.owner, ownerName.trim());
    w.pair(labels.month, monthLabel);
    w.pair(labels.generatedOn, generatedOn);
    w.gap(6);
    w.rule();
    w.gap(8);

    final List<_Column> rentColumns = [
      _Column(labels.period, 0.13),
      _Column(labels.paidOn, 0.12),
      _Column(labels.how, 0.13),
      _Column(labels.rent, 0.13, right: true),
      _Column(labels.commission, 0.12, right: true),
      _Column(labels.agencyFee, 0.12, right: true),
      _Column(labels.repairs, 0.12, right: true),
      _Column(labels.net, 0.13, right: true),
    ];

    if (statement.isEmpty) {
      w.line(labels.nothing, w.bodyFont);
    }

    for (final ReStatementProperty p in statement.properties) {
      w.line(p.title, w.headingFont);
      final List<List<String>> rows = [
        for (final ReStatementLine l in p.lines)
          [
            l.rent.period,
            // In UTC, as the statement's months (RE9 D31).
            l.rent.paidAt == null ? '' : dayText(l.rent.paidAt!.toUtc()),
            labels.viaLabel(l.rent.paidVia),
            money(l.amount, l.rent.currency, l.rent.regionId),
            money(l.commission, l.rent.currency, l.rent.regionId),
            money(l.fee, l.rent.currency, l.rent.regionId),
            money(l.repairs, l.rent.currency, l.rent.regionId),
            money(l.net, l.rent.currency, l.rent.regionId),
          ],
      ];
      final String region = p.lines.isEmpty ? '' : p.lines.first.rent.regionId;
      for (final MapEntry<String, ReStatementTotals> e in p.totals.entries) {
        final ReStatementTotals x = e.value;
        rows.add([labels.total, '', e.key, money(x.amount, e.key, region), money(x.commission, e.key, region), money(x.fee, e.key, region), money(x.repairs, e.key, region), money(x.net, e.key, region)]);
      }
      w.table(rentColumns, rows, boldRows: {for (int i = p.lines.length; i < rows.length; i++) i});
      w.gap(10);
    }

    if (statement.properties.length > 1) {
      w.line(labels.allProperties, w.headingFont);
      final String region = statement.properties.first.lines.isEmpty ? '' : statement.properties.first.lines.first.rent.regionId;
      w.table([
        _Column('', 0.13),
        _Column('', 0.12),
        _Column('', 0.13),
        _Column(labels.rent, 0.13, right: true),
        _Column(labels.commission, 0.12, right: true),
        _Column(labels.agencyFee, 0.12, right: true),
        _Column(labels.repairs, 0.12, right: true),
        _Column(labels.net, 0.13, right: true),
      ], [
        for (final MapEntry<String, ReStatementTotals> e in statement.grandTotals.entries)
          [labels.total, '', e.key, money(e.value.amount, e.key, region), money(e.value.commission, e.key, region), money(e.value.fee, e.key, region), money(e.value.repairs, e.key, region), money(e.value.net, e.key, region)],
      ], boldRows: {for (int i = 0; i < statement.grandTotals.length; i++) i});
      w.gap(10);
    }

    if (statement.unpaid.isNotEmpty) {
      w.line(labels.unpaid, w.headingFont);
      w.table([
        _Column(labels.period, 0.16),
        _Column(labels.property, 0.40),
        _Column(labels.state, 0.24),
        _Column(labels.amount, 0.20, right: true),
      ], [
        for (final ReLeaseRent r in statement.unpaid) [r.period, r.propertyTitle, labels.stateLabel(r), money(r.amount, r.currency, r.regionId)],
      ]);
      w.gap(10);
    }

    if (statement.ownerRepairs.isNotEmpty) {
      w.line(labels.ownerRepairs, w.headingFont);
      w.table([
        _Column(labels.day, 0.18),
        _Column(labels.property, 0.32),
        _Column(labels.what, 0.30),
        _Column(labels.cost, 0.20, right: true),
      ], [
        for (final ReRepair r in statement.ownerRepairs) [r.doneOn, r.propertyTitle, r.title, money(r.cost, r.currency, r.regionId)],
      ]);
      w.gap(10);
    }

    w.rule();
    w.gap(6);
    w.line(labels.note, w.smallFont);

    // The admin's signature (F65), before the page numbers so they count a
    // page it may add.
    final ({PdfPage page, double y}) signed = signature.drawPdf(document, w.page, w.y);
    w.page = signed.page;
    w.y = signed.y;

    final int count = document.pages.count;
    for (int i = 0; i < count; i++) {
      final PdfPage page = document.pages[i];
      final Size size = page.getClientSize();
      page.graphics.drawString(
        _Writer.safe('${labels.page} ${i + 1} / $count'),
        w.smallFont,
        brush: w.muted,
        bounds: Rect.fromLTWH(0, size.height - _Writer.footerHeight + 6, size.width, _Writer.footerHeight - 6),
        format: PdfStringFormat(alignment: PdfTextAlignment.right),
      );
    }
    final List<int> bytes = document.saveSync();
    document.dispose();
    return bytes;
  }

}

class _Column {
  final String title;
  final double share;
  final bool right;

  const _Column(this.title, this.share, {this.right = false});
}

/// Top-to-bottom writer with page breaks (as the order history's PDF).
class _Writer {
  final PdfDocument document;
  late PdfPage page;
  double y = 0;

  static const double footerHeight = 18;
  static const double _pad = 3;

  final PdfFont titleFont = PdfStandardFont(PdfFontFamily.helvetica, 16, style: PdfFontStyle.bold);
  final PdfFont headingFont = PdfStandardFont(PdfFontFamily.helvetica, 11.5, style: PdfFontStyle.bold);
  final PdfFont bodyFont = PdfStandardFont(PdfFontFamily.helvetica, 10);
  final PdfFont cellFont = PdfStandardFont(PdfFontFamily.helvetica, 8);
  final PdfFont cellBoldFont = PdfStandardFont(PdfFontFamily.helvetica, 8, style: PdfFontStyle.bold);
  final PdfFont smallFont = PdfStandardFont(PdfFontFamily.helvetica, 8);
  final PdfBrush muted = PdfSolidBrush(PdfColor(110, 110, 110));
  final PdfBrush headerFill = PdfSolidBrush(PdfColor(240, 240, 240));
  final PdfPen rulePen = PdfPen(PdfColor(200, 200, 200), width: 0.7);
  final PdfPen rowPen = PdfPen(PdfColor(225, 225, 225), width: 0.5);

  _Writer(this.document) {
    page = document.pages.add();
  }

  double get width => page.getClientSize().width;
  double get height => page.getClientSize().height - footerHeight;

  bool ensure(double needed) {
    if (y + needed > height) {
      page = document.pages.add();
      y = 0;
      return true;
    }
    return false;
  }

  void gap(double value) => y += value;

  /// Standard fonts only encode Latin-1; anything else becomes "?".
  static String safe(String s) => String.fromCharCodes(pdfLatin1(s).runes.map((r) => r <= 0xFF ? r : 0x3F));

  double measure(String text, PdfFont font, double w) => text.isEmpty ? 0 : font.measureString(safe(text), layoutArea: Size(w, 0)).height;

  double textAt(String text, PdfFont font, double x, double top, double w, {PdfTextAlignment align = PdfTextAlignment.left, PdfBrush? brush}) {
    if (text.isEmpty) return 0;
    final double h = measure(text, font, w);
    page.graphics.drawString(safe(text), font, brush: brush, bounds: Rect.fromLTWH(x, top, w, h), format: PdfStringFormat(alignment: align));
    return h;
  }

  void line(String text, PdfFont font) {
    final double h = measure(text, font, width);
    ensure(h);
    textAt(text, font, 0, y, width);
    y += h + 3;
  }

  void pair(String label, String value) {
    final double labelW = width * 0.30;
    final double valueW = width - labelW;
    final double h = [measure(label, bodyFont, labelW), measure(value, bodyFont, valueW)].reduce((a, b) => a > b ? a : b);
    ensure(h);
    textAt(label, bodyFont, 0, y, labelW, brush: muted);
    textAt(value, bodyFont, labelW, y, valueW);
    y += h + 3;
  }

  void rule() {
    ensure(2);
    page.graphics.drawLine(rulePen, Offset(0, y), Offset(width, y));
  }

  void table(List<_Column> columns, List<List<String>> rows, {Set<int> boldRows = const {}}) {
    final List<double> xs = [];
    double x = 0;
    for (final _Column c in columns) {
      xs.add(x);
      x += width * c.share;
    }
    double cellW(int i) => width * columns[i].share - 2 * _pad;
    double rowHeight(List<String> cells, PdfFont font) {
      double h = 0;
      for (int i = 0; i < columns.length; i++) {
        final double ch = measure(cells[i], font, cellW(i));
        if (ch > h) h = ch;
      }
      return h + 2 * _pad;
    }

    final List<String> titles = [for (final c in columns) c.title];
    final bool hasHeader = titles.any((s) => s.isNotEmpty);
    void header() {
      if (!hasHeader) return;
      final double h = rowHeight(titles, cellBoldFont);
      page.graphics.drawRectangle(brush: headerFill, bounds: Rect.fromLTWH(0, y, width, h));
      for (int i = 0; i < columns.length; i++) {
        textAt(columns[i].title, cellBoldFont, xs[i] + _pad, y + _pad, cellW(i), align: columns[i].right ? PdfTextAlignment.right : PdfTextAlignment.left);
      }
      y += h;
    }

    ensure((hasHeader ? rowHeight(titles, cellBoldFont) : 0) + (rows.isEmpty ? 0 : rowHeight(rows.first, cellFont)));
    header();
    for (int r = 0; r < rows.length; r++) {
      final PdfFont font = boldRows.contains(r) ? cellBoldFont : cellFont;
      final double h = rowHeight(rows[r], font);
      if (ensure(h)) header();
      for (int i = 0; i < columns.length; i++) {
        textAt(rows[r][i], font, xs[i] + _pad, y + _pad, cellW(i), align: columns[i].right ? PdfTextAlignment.right : PdfTextAlignment.left);
      }
      y += h;
      page.graphics.drawLine(rowPen, Offset(0, y), Offset(width, y));
    }
  }
}
