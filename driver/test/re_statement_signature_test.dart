import 'package:driver/utils/re_statement_pdf.dart';
import 'package:driver/utils/real_estate_records_rules.dart';
import 'package:driver/utils/receipt_signature.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

import 'real_estate_owner_records_service_test.dart' show pdfLabels;

/// Spec F65: the owner's monthly statement (PDF) ends with the admin's
/// signature, before the page numbers.
void main() {
  String textOf(List<int> bytes) {
    final PdfDocument read = PdfDocument(inputBytes: bytes);
    final String text = PdfTextExtractor(read).extractText();
    read.dispose();
    return text;
  }

  List<int> build(ReceiptSignature signature) => ReStatementPdf.build(
    statement: const ReStatement(month: '2026-12'),
    labels: pdfLabels(),
    monthLabel: 'December 2026',
    ownerName: 'Paul Mbarga',
    generatedOn: '15 Dec 2026',
    money: (amount, currency, regionId) => '$amount $currency',
    dayText: (d) => '${d.day}/${d.month}/${d.year}',
    signature: signature,
  );

  test('the statement ends with the signature; switched off, nothing', () {
    final String text = textOf(build(const ReceiptSignature(name: 'Spideli SA', title: 'Direction')));
    expect(text.indexOf('Spideli SA'), greaterThan(text.indexOf('Through Spideli: ...')));
    expect(text, contains('Direction'));
    expect(text, contains('Page 1 / 1'));
    expect(textOf(build(ReceiptSignature.none)), isNot(contains('Spideli SA')));
  });
}
