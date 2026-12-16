import 'package:flutter_test/flutter_test.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/controller/order_details_controller.dart';
import 'package:vendor/models/currency_model.dart';
import 'package:vendor/models/order_model.dart';
import 'package:vendor/utils/order_receipt_pdf.dart';
import 'package:vendor/utils/receipt_signature.dart';

/// Spec F65: the store's PDF receipt ends with the admin's signature.
void main() {
  setUp(() => Constant.currencyModel = CurrencyModel(code: 'XAF', symbol: 'FCFA', decimalDigits: 0, symbolAtRight: true));

  String textOf(List<int> bytes) {
    final PdfDocument read = PdfDocument(inputBytes: bytes);
    final String text = PdfTextExtractor(read).extractText();
    read.dispose();
    return text;
  }

  OrderDetailsController order() => OrderDetailsController()
    ..orderModel.value = OrderModel.fromJson({'id': 'Xk9vQ2LmP4tR7sW1', 'status': Constant.orderCompleted, 'products': <dynamic>[], 'deliveryCharge': '0', 'tip_amount': '0'});

  test('the receipt ends with the signature; switched off, as before', () {
    final String text = textOf(OrderReceiptPdf.build(order(), const [], signature: const ReceiptSignature(name: 'Spideli SA', title: 'Direction')));
    expect(text.indexOf('Spideli SA'), greaterThan(text.indexOf('Thank you for your order!')));
    expect(text, contains('Direction'));
    expect(textOf(OrderReceiptPdf.build(order(), const [])), isNot(contains('Spideli SA')));
  });
}
