import 'package:customer/models/currency_model.dart';
import 'package:customer/models/parcel_order_model.dart';
import 'package:customer/utils/finance_receipt_pdf.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/finance_statement_pdf.dart';
import 'package:customer/utils/parcel_receipt_pdf.dart';
import 'package:customer/utils/receipt_signature.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

/// Spec F65: the admin's signature at the end of the customer's other PDFs
/// (the order, ride, rental and booking receipt has its own test).
void main() {
  const ReceiptSignature signature = ReceiptSignature(name: 'Spideli SA', title: 'Direction');

  List<String> pages(List<int> bytes) {
    final PdfDocument read = PdfDocument(inputBytes: bytes);
    final PdfTextExtractor extractor = PdfTextExtractor(read);
    final List<String> texts = [for (int i = 0; i < read.pages.count; i++) extractor.extractText(startPageIndex: i, endPageIndex: i)];
    read.dispose();
    return texts;
  }

  String textOf(List<int> bytes) => pages(bytes).join('\n');

  test('a Spideli Finance receipt (transfer, bill, wallet) ends with the signature', () {
    List<int> build(ReceiptSignature s) => FinanceReceiptPdf.build(title: 'Transfer receipt', lines: const [('Reference', 'LT-1'), ('Total paid', '5,000 FCFA')], label: (k) => k, signature: s);
    final String text = textOf(build(signature));
    expect(text.indexOf('Spideli SA'), greaterThan(text.indexOf('Generated on')));
    expect(text.indexOf('Direction'), greaterThan(text.indexOf('Spideli SA')));
    expect(textOf(build(ReceiptSignature.none)), isNot(contains('Spideli SA')));
  });

  test('a statement over several pages has the signature once, under the table on its last page', () {
    final rows = List.generate(
      120,
      (i) => StatementRow(at: DateTime(2026, 9, 1).add(Duration(hours: i)), reference: 'LT-$i', type: 'deposit', status: 'posted', signedAmount: i.isEven ? 1000 : -250, currency: 'XAF'),
    );
    final List<String> texts = pages(FinanceStatementPdf.build(customerName: 'Alice Ndongo', from: DateTime(2026, 9, 1), to: DateTime(2026, 9, 30), rows: rows, label: (k) => k, typeLabel: (t) => t, signature: signature));
    expect(texts.length, greaterThan(1));
    expect(texts.where((t) => t.contains('Spideli SA')).length, 1);
    expect(texts.last, contains('Spideli SA'));
    expect(texts.last.indexOf('Spideli SA'), greaterThan(texts.last.indexOf('LT-119')));
  });

  test('a parcel receipt ends with the signature', () {
    final ParcelOrderModel order = ParcelOrderModel.fromJson({'id': 'p1', 'subTotal': '1000', 'discount': '0', 'trackingNumber': 'SPD-0001'});
    final CurrencyModel xaf = CurrencyModel(code: 'XAF', symbol: 'FCFA', decimal: 0, symbolatright: true);
    final String text = textOf(ParcelReceiptPdf.build(order, xaf, const [], const [], null, null, signature: signature));
    expect(text.indexOf('Spideli SA'), greaterThan(text.indexOf('Thank you for shipping with Spideli!')));
    expect(textOf(ParcelReceiptPdf.build(order, xaf, const [], const [], null, null)), isNot(contains('Spideli SA')));
  });
}
