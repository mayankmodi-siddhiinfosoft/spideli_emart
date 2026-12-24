import 'dart:convert';
import 'dart:ui' show Locale;

import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:esc_pos_utils/esc_pos_utils.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';
import 'package:vendor/app/Home_screen/order_history_export_sheet.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/controller/order_details_controller.dart';
import 'package:vendor/controller/wallet_controller.dart';
import 'package:vendor/models/currency_model.dart';
import 'package:vendor/models/order_model.dart';
import 'package:vendor/models/wallet_transaction_model.dart';
import 'package:vendor/service/localization_service.dart';
import 'package:vendor/utils/order_history_export.dart';
import 'package:vendor/utils/order_history_pdf.dart';
import 'package:vendor/utils/order_receipt_pdf.dart';
import 'package:vendor/utils/printable_generator.dart';
import 'package:vendor/utils/receipt_signature.dart';

/// The Store's documents (order receipt PDF, order history PDF, wallet
/// statement PDF, Bluetooth ticket) are written with fonts / a printer table
/// that only have Latin letters: a document made while the app is in Arabic
/// is made in English (PrintLanguage), so no label prints as "?" (the ticket
/// could not be encoded at all), and the app is in Arabic again after. In
/// French it is the French document it always was. Each document is made the
/// way the app makes it, with the app's own words.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const Locale arabic = Locale('ar');
  const Locale french = Locale('fr');
  final CurrencyModel xaf = CurrencyModel(code: 'XAF', symbol: 'FCFA', decimalDigits: 0, symbolAtRight: true);
  const ReceiptSignature signature = ReceiptSignature(name: 'Spideli SA', title: 'Direction');
  late PrintableGenerator generator;

  setUpAll(() async {
    await initializeDateFormatting();
    Get.addTranslations(LocalizationService().keys);
    generator = PrintableGenerator(PaperSize.mm80, await CapabilityProfile.load());
  });
  setUp(() => Constant.currencyModel = xaf);
  tearDown(() {
    Get.locale = null;
    Intl.defaultLocale = null;
  });

  /// The app in [locale], as the language page puts it (GetX and intl).
  void use(Locale locale) {
    Get.locale = locale;
    LocalizationService.followInIntl(locale);
  }

  void expectArabicAgain() {
    expect(Get.locale, arabic);
    expect(Intl.getCurrentLocale(), 'ar');
    expect('Order'.tr, isNot('Order'));
  }

  String textOf(List<int> bytes) {
    final PdfDocument read = PdfDocument(inputBytes: bytes);
    final String text = PdfTextExtractor(read).extractText();
    read.dispose();
    return text;
  }

  /// The words of the document: a table's header cell may wrap.
  Set<String> wordsOf(String text) => text.split(RegExp(r'\s+')).toSet();

  void expectWords(String text, List<String> labels) {
    final Set<String> words = wordsOf(text);
    for (final String label in labels) {
      for (final String word in label.split(' ')) {
        expect(words, contains(word), reason: '"$word" of "$label"');
      }
    }
  }

  Future<OrderDetailsController> order() async {
    final OrderDetailsController c = OrderDetailsController()
      ..orderModel.value = OrderModel.fromJson({
        'id': 'Xk9vQ2LmP4tR7sW1',
        'status': Constant.orderCompleted,
        'createdAt': Timestamp.fromDate(DateTime(2026, 12, 14, 9, 30)),
        'payment_method': 'cod',
        'takeAway': false,
        'products': [
          {'id': 'p1', 'name': 'Poulet DG', 'price': '2500', 'discountPrice': '0', 'quantity': 2},
        ],
        'deliveryCharge': '500',
        'tip_amount': '0',
        'discount': 0,
        'taxSetting': <dynamic>[],
        'vendor': {'title': 'Chez Mama', 'phonenumber': '+237 600 000 000', 'authorName': 'Mama Ngono', 'location': 'Akwa, Douala', 'createdAt': Timestamp.fromDate(DateTime(2026, 12, 1, 8))},
      });
    await c.calculatePrice();
    return c;
  }

  group('order receipt (OrderReceiptPdf)', () {
    test('in Arabic: the labels in English, no "?", and the app in Arabic again after', () async {
      final OrderDetailsController c = await order();
      use(arabic);
      final String text = textOf(OrderReceiptPdf.build(c, const [], signature: signature));

      expect(text, contains('Phone: +237 600 000 000'));
      expect(text, contains('Receipt - Order #'));
      expect(text, contains('Dec 14, 2026'));
      expectWords(text, [
        'Date', 'Type', 'Deliver to door', 'Status', 'Order Completed', 'Payment method', 'Cash on delivery', 'Customer', //
        'Item', 'Qty', 'Unit price', 'Total', 'Item totals', 'Delivery charge', 'Store total', 'Total paid by customer', 'Thank you for your order!',
      ]);
      expect(text, contains('Spideli SA'));
      expect(text, isNot(contains('?')));
      expectArabicAgain();
    });

    test('in French: the French receipt it always was', () async {
      final OrderDetailsController c = await order();
      use(french);
      final String text = textOf(OrderReceiptPdf.build(c, const []));

      expect(text, contains('Téléphone: +237 600 000 000'));
      expect(text, contains('Reçu - Commande #'));
      expect(text, contains('déc. 14, 2026'));
      expectWords(text, ['Statut', 'Commande terminée', 'Mode de paiement', 'Paiement à la livraison', 'Client', 'Article', 'Qté', 'Prix unitaire', 'Frais de livraison', 'Total payé par le client']);
      expect(text, isNot(contains('Receipt')));
      expect(Get.locale, french);
    });
  });

  group('order history (OrderHistoryExportFlow.pdf)', () {
    final OrderExportRange range = OrderExportRange(DateTime(2026, 12, 1), DateTime(2026, 12, 15));
    final List<OrderExportRow> rows = [
      OrderExportRow(orderId: 'Xk9vQ2LmP4tR7sW1', createdAt: DateTime(2026, 12, 3, 9), takeAway: false, status: Constant.orderCompleted, amount: 5500, currency: xaf),
      OrderExportRow(orderId: 'Yk9vQ2LmP4tR7sW2', createdAt: DateTime(2026, 12, 4, 18), takeAway: true, status: Constant.orderCancelled, amount: 3000, currency: xaf),
    ];
    final DateTime generatedAt = DateTime(2026, 12, 15, 10, 30);

    ({List<int> bytes, String fileName}) make() => OrderHistoryExportFlow.pdf(range, OrderExportStatus.all, rows, storeName: 'Chez Mama', generatedAt: generatedAt);

    test('in Arabic: the labels in English, no "?", and the app in Arabic again after', () {
      use(arabic);
      final ({List<int> bytes, String fileName}) made = make();
      final String text = textOf(made.bytes);

      expect(text, contains('Spideli Store'));
      expect(text, contains('Chez Mama'));
      expect(text, contains('01/12/2026 - 15/12/2026 (15 days)'));
      expect(text, contains('15/12/2026 10:30'));
      expectWords(text, [
        'Order history', 'Period', 'Status', 'All statuses', 'Generated on', 'Summary', 'Orders', 'Cancelled or rejected (not in the totals)', 'Total Amount', //
        "Each amount is the order's total, in the currency it was charged in.", 'Date & time', 'Order', 'Type', 'Amount', 'Deliver to door', 'Takeaway', 'Order Completed', 'Order Cancelled',
      ]);
      expect(text, isNot(contains('?')));
      expect(made.fileName, 'orders_all-statuses_2026-12-01_2026-12-15.pdf');
      expectArabicAgain();
    });

    test('in French: the French document it always was', () {
      use(french);
      final ({List<int> bytes, String fileName}) made = make();
      final String text = textOf(made.bytes);
      // As the export made it before: the app name translated, then the PDF.
      final String before = textOf(OrderHistoryPdf.build(
        range: range,
        rows: rows,
        summary: OrderExportSummary.of(rows),
        appName: 'spideli Store'.tr,
        storeName: 'Chez Mama',
        generatedAt: generatedAt,
      ));
      expect(text, before);
      expect(text, contains('Spideli Store'));
      expectWords(text, ['Historique des commandes', 'Période', 'Statut', 'Tous les statuts', 'Généré le', 'Récapitulatif', 'Commandes', 'Montant total', 'Livraison à domicile', 'À emporter', 'Commande annulée']);
      expect(made.fileName, 'orders_tous-les-statuts_2026-12-01_2026-12-15.pdf');
      expect(Get.locale, french);
    });
  });

  group('wallet statement (WalletController.statementPdf)', () {
    WalletController wallet() => WalletController()
      ..walletTransactionList.value = [
        WalletTransactionModel(id: 'w1', amount: 5500, isTopup: true, orderId: 'Xk9vQ2LmP4tR7sW1', date: Timestamp.fromDate(DateTime(2026, 12, 14, 9, 30))),
        WalletTransactionModel(id: 'w2', amount: 2000, note: 'Withdrawal', date: Timestamp.fromDate(DateTime(2026, 12, 15, 18, 5))),
      ];

    test('in Arabic: the dates in English, no "?", and the app in Arabic again after', () {
      use(arabic);
      final String text = textOf(wallet().statementPdf(signature));

      expect(text, contains('Dec 14, 2026 09:30 AM'));
      expect(text, contains('Dec 15, 2026 06:05 PM'));
      expect(text, contains('5500 FCFA'));
      expect(text, contains('-2000 FCFA'));
      expectWords(text, ['Description', 'Order ID', 'Amount', 'Date', 'Order Amount credited', 'Withdrawal']);
      expect(text.indexOf('Spideli SA'), greaterThan(text.indexOf('Withdrawal')));
      expect(text, isNot(contains('?')));
      expectArabicAgain();
    });

    test('in French: the statement it always was', () {
      use(french);
      final String text = textOf(wallet().statementPdf(ReceiptSignature.none));

      expect(text, contains('déc. 14, 2026 09:30 AM'));
      expect(text, isNot(contains('Spideli SA')));
      expect(Get.locale, french);
    });
  });

  /// The ticket as the printer prints it: its lines, each the texts of its
  /// columns by the dot a column starts at (ESC $ nL nH), the printer's
  /// commands left out (no test here prints an image).
  List<Map<int, String>> printed(List<int> bytes) {
    final List<Map<int, String>> lines = [];
    Map<int, String> line = {};
    int at = 0;
    int i = 0;
    while (i < bytes.length) {
      final int b = bytes[i];
      if (b == 0x0A) {
        lines.add(line);
        line = {};
        at = 0;
        i++;
      } else if (b == 0x1B && bytes[i + 1] == 0x24) {
        at = bytes[i + 2] + 256 * bytes[i + 3];
        i += 4;
      } else if (b == 0x1B) {
        // ESC @ and ESC 2 have no parameter, ESC p three, the others one.
        i += const {0x40: 2, 0x32: 2, 0x70: 5}[bytes[i + 1]] ?? 3;
      } else if (b == 0x1D) {
        i += 3;
      } else if (b == 0x1C) {
        i += 2;
      } else {
        line[at] = '${line[at] ?? ''}${String.fromCharCode(b)}';
        i++;
      }
    }
    if (line.isNotEmpty) lines.add(line);
    return lines;
  }

  /// What the lines print from the left edge, read on one after the other.
  String leftText(List<Map<int, String>> lines) => [for (final Map<int, String> l in lines) l[0] ?? ''].where((t) => t.isNotEmpty).join(' ');

  /// What a line prints at the right of [label].
  String? valueOf(List<Map<int, String>> lines, String label) {
    for (final Map<int, String> l in lines) {
      if (l[0] == label) return [for (final MapEntry<int, String> e in l.entries) if (e.key > 0) e.value].join(' ');
    }
    return null;
  }

  /// The values (right column) of the ticket, from the top.
  List<String> values(List<Map<int, String>> lines) => [
        for (final Map<int, String> l in lines)
          for (final MapEntry<int, String> e in l.entries)
            if (e.key > 0) e.value,
      ];

  /// The ticket's lines with the justification (ESC a: 0 left, 1 centre,
  /// 2 right) and the bold (ESC E) the printer is in when a line starts to
  /// print: the printer keeps both from line to line until it is told
  /// otherwise.
  List<({String text, int align, bool bold})> styled(List<int> bytes) {
    final List<({String text, int align, bool bold})> lines = [];
    final StringBuffer text = StringBuffer();
    int align = 0;
    bool bold = false;
    ({int align, bool bold})? start;
    int i = 0;
    while (i < bytes.length) {
      final int b = bytes[i];
      if (b == 0x0A) {
        if (start != null) lines.add((text: text.toString(), align: start.align, bold: start.bold));
        text.clear();
        start = null;
        i++;
      } else if (b == 0x1B) {
        final int command = bytes[i + 1];
        if (command == 0x61) align = bytes[i + 2] & 0x0F;
        if (command == 0x45) bold = bytes[i + 2] == 1;
        i += command == 0x24 ? 4 : const {0x40: 2, 0x32: 2, 0x70: 5}[command] ?? 3;
      } else if (b == 0x1D) {
        i += 3;
      } else if (b == 0x1C) {
        i += 2;
      } else {
        start ??= (align: align, bold: bold);
        text.writeCharCode(b);
        i++;
      }
    }
    return lines;
  }

  group('Bluetooth ticket (OrderDetailsController.ticket)', () {
    String ticketText(List<int> bytes) => latin1.decode(bytes);

    test('in Arabic: printable, the labels in English, and the app in Arabic again after', () async {
      final OrderDetailsController c = await order();
      use(arabic);
      final String text = ticketText(c.ticket(generator, signature));

      // The order's date (14 Dec 9:30), not the store's creation date (1 Dec).
      expect(text, contains('Date: Dec 14 2026, 9:30:00 AM'));
      expect(text, isNot(contains('Dec 1 2026')));
      // A column's text longer than the column goes on to the next line:
      // the labels are looked for as far as one line holds them.
      for (final String label in [
        'Phone: +237 600 000 000', 'Type', 'Deliver to door', 'Item', 'Price', 'Subtotal -> Items:', 'Subtotal-> Tax:', 'Service Charge:', 'Delivery Charge:', 'Delivery Man Tip:', //
        'Grand Total:', 'Discount:', 'Total due:', 'Total payment:', 'Change due:', 'Billing to:', 'Table: none', 'Order ID:', 'Thank you very much', 'Please do come again!',
      ]) {
        expect(text, contains(label));
      }
      expect(text, contains('5000 FCFA'));
      expect(text, contains('Spideli SA'));
      expect(text, isNot(contains('?')));
      expectArabicAgain();
    });

    test('in French: the French ticket it always was', () async {
      final OrderDetailsController c = await order();
      use(french);
      final String text = ticketText(c.ticket(generator, ReceiptSignature.none));

      expect(text, contains('Date: déc. 14 2026, 9:30:00 AM'));
      for (final String label in ['Sous-total', 'Total général :', 'Total à payer :', 'Merci beaucoup', 'Au plaisir de vous revoir !']) {
        expect(text, contains(label));
      }
      expect(text, isNot(contains('Grand Total:')));
      expect(text, isNot(contains('Spideli SA')));
      expect(Get.locale, french);
    });

    test('a price in rupees and an Arabic or emoji name: printed, not lost (17 Dec 2026)', () async {
      // esc_pos_utils encodes with latin1.encode, which threw on "₹": the ticket was never printed.
      Constant.currencyModel = CurrencyModel(code: 'INR', symbol: '\u20B9', decimalDigits: 2, symbolAtRight: false);
      final OrderDetailsController c = await order();
      c.orderModel.value.vendor!.title = 'مطعم ماما 🍗';
      c.orderModel.value.products!.first.name = 'Poulet DG 🔥';
      use(french);
      final String text = ticketText(c.ticket(generator, const ReceiptSignature(name: 'Spideli SA', title: 'Direction générale…')));

      expect(text, contains('Poulet DG ?'));
      expect(text, contains('INR'));
      expect(text, isNot(contains('\u20B9')));
      expect(text, contains('Direction générale...'));
      expect(text, contains('Total général :'));
      // A plain generator still refuses the same text: the protection is the ticket's generator.
      final CapabilityProfile profile = await CapabilityProfile.load();
      expect(() => Generator(PaperSize.mm80, profile).text('\u20B9 1'), throwsArgumentError);
      expect(generator.text('\u20B9 1'), isNotEmpty);
    });

    // ---------------- What the ticket prints (21 Dec 2026) ----------------

    const String longName = 'Poulet DG braisé aux plantains mûrs et sauce piment maison';
    const String longAddress = '12 rue de la Joie, derrière la pharmacie du marché';

    /// An order with every figure: a product sold below its list price with
    /// a long name and an add-on, another one, a coupon and a special
    /// discount, packaging, the order's own tax, delivery, a tip, the
    /// platform's fee, and a long address.
    Future<OrderDetailsController> fullOrder() async {
      final OrderDetailsController c = OrderDetailsController()
        ..orderModel.value = OrderModel.fromJson({
          'id': 'Xk9vQ2LmP4tR7sW1abcd',
          'status': Constant.orderCompleted,
          'createdAt': Timestamp.fromDate(DateTime(2026, 12, 14, 9, 30)),
          'payment_method': 'cod',
          'takeAway': false,
          'products': [
            {
              'id': 'p1',
              'name': longName,
              'price': '2500',
              'discountPrice': '2000',
              'quantity': 2,
              'addons': [
                {'name': 'Frites', 'price': '500', 'quantity': 1},
              ],
            },
            {'id': 'p2', 'name': 'Jus de bissap', 'price': '1000', 'discountPrice': '0', 'quantity': 1},
          ],
          'deliveryCharge': '500',
          'tip_amount': '200',
          'discount': 500,
          'specialDiscount': {'special_discount': 200},
          'packagingChargeEnable': true,
          'platformFee': '100',
          'taxScope': 'order',
          'taxSetting': [
            {'title': 'TVA', 'tax': '10', 'type': 'percentage', 'enable': true},
          ],
          'address': {'address': longAddress, 'locality': 'Akwa, Douala', 'landmark': 'Près de la station Total'},
          'vendor': {'title': 'Chez Mama', 'phonenumber': '+237 600 000 000', 'authorName': 'Mama Ngono', 'location': 'Akwa, Douala', 'packagingCharge': '300', 'createdAt': Timestamp.fromDate(DateTime(2026, 12, 1, 8))},
        });
      await c.calculatePrice();
      return c;
    }

    test('a long address, a long product name and the order id print in full (what did not fit a column was lost)', () async {
      final OrderDetailsController c = await fullOrder();
      final String address = c.orderModel.value.address!.getFullAddress();
      expect(address, startsWith(longAddress));

      final List<Map<int, String>> english = printed(c.ticket(generator, ReceiptSignature.none));
      expect(leftText(english), contains(longName));
      expect(leftText(english), contains('Bill Address: $address'));
      expect(leftText(english), contains('Order ID: Xk9vQ2LmP4tR7sW1abcd'));

      use(french);
      final List<Map<int, String>> lines = printed(c.ticket(generator, ReceiptSignature.none));
      // "Adresse de facturation :" alone filled the column: no address was printed.
      expect(leftText(lines), contains('Adresse de facturation : $address'));
      expect(leftText(lines), contains('Sous-total -> Articles :'));
      expect(values(lines).join(' '), contains('Livraison à domicile'));
      // A line is cut at a space, never before French's ":".
      expect([for (final Map<int, String> l in lines) l[0]], isNot(contains(':')));
    });

    test('a bullet prints ".", an unseen character nothing, and an emoji with its variation selector one "?"', () async {
      final OrderDetailsController c = await order();
      c.orderModel.value.products!.first.name = 'Menu \u2022 Midi \u2764\uFE0F';
      c.orderModel.value.vendor!.title = 'Chez\u200F Mama\uFEFF';
      c.orderModel.value.vendor!.authorName = 'Mama\u200B Ngo\u200Dno';
      final List<Map<int, String>> lines = printed(c.ticket(generator, ReceiptSignature.none));

      expect(leftText(lines), contains('Menu . Midi ?'));
      expect(leftText(lines), isNot(contains('??')));
      expect(leftText(lines), contains('Chez Mama'));
      expect(leftText(lines), contains('Bill By: Mama Ngono'));
      expect(PrintableGenerator.printable('a\u2022b \u2764\uFE0F \u{1F468}\u200D\u{1F373} \u202Bx\u202C\u2066y\u2069 Œuvre…'), 'a.b ? ?? xy OEuvre...');
    });

    test('the ticket starts by selecting the printer\'s Windows-1252 table (ESC t 16), where "é" is the byte E9', () async {
      final OrderDetailsController c = await order();
      use(french);
      final List<int> bytes = c.ticket(generator, ReceiptSignature.none);

      expect(bytes.sublist(0, 3), [0x1B, 0x74, 16]);
      expect(latin1.decode(bytes), contains('Date: d\u00E9c. 14 2026'));
      final CapabilityProfile profile = await CapabilityProfile.load();
      expect(profile.getCodePageId('CP1252'), 16);
    });

    test('an item\'s line is the unit price charged times the quantity, and its add-on at its own', () async {
      final OrderDetailsController c = await fullOrder();
      final List<Map<int, String>> lines = printed(c.ticket(generator, ReceiptSignature.none));

      // 2 x 2000 (the price charged), not 2 x 2500 (the list price).
      expect(values(lines), containsAllInOrder(['2000 FCFA x 2', '4000 FCFA', '500 FCFA', '1000 FCFA x 1', '1000 FCFA', '5500 FCFA']));
      expect(leftText(lines), contains('Frites 500 FCFA x 1'));
      expect(values(lines), isNot(contains('2500 FCFA x 2')));
    });

    test('the totals are the controller\'s, they add up to the Grand Total, and the Grand Total is the PDF receipt\'s', () async {
      final OrderDetailsController c = await fullOrder();
      String money(double value) => OrderReceiptPdf.money(value, xaf);
      final List<Map<int, String>> lines = printed(c.ticket(generator, ReceiptSignature.none));

      expect(valueOf(lines, 'Subtotal -> Items:'), money(c.subTotal.value));
      expect(valueOf(lines, 'Discount:'), '- ${money(c.couponAmount.value + c.specialDiscountAmount.value)}');
      expect(valueOf(lines, 'Packaging charge'), money(c.packagingCharge.value));
      expect(valueOf(lines, 'TVA'), money(c.orderTaxAmount.value));
      expect(valueOf(lines, 'Subtotal-> Tax:'), money(c.totalTaxAmount.value));
      expect(valueOf(lines, 'Grand Total:'), money(c.totalAmount.value));
      expect(c.subTotal.value - c.couponAmount.value - c.specialDiscountAmount.value + c.packagingCharge.value + c.totalTaxAmount.value, c.totalAmount.value);
      expect(valueOf(lines, 'Delivery Charge:'), money(c.deliveryCharges.value));
      expect(valueOf(lines, 'Delivery Man Tip:'), money(c.deliveryTips.value));
      expect(valueOf(lines, 'Platform fee'), money(c.platformFee.value));
      expect(valueOf(lines, 'Store total'), money(c.totalAmount.value));
      expect(valueOf(lines, 'Total paid by customer'), money(c.totalRejectAmount.value));
      expect([money(c.totalAmount.value), money(c.totalRejectAmount.value)], ['5580 FCFA', '6380 FCFA']);

      // The PDF receipt of the same order shows the same two totals.
      final String pdf = textOf(OrderReceiptPdf.build(c, const []));
      expect(pdf, contains('Store total'));
      expect(pdf, contains(valueOf(lines, 'Grand Total:')));
      expect(pdf, contains(valueOf(lines, 'Total paid by customer')));

      // Free delivery: neither the delivery nor the tip is in what the customer paid.
      c.orderModel.value.isFreeDelivery = true;
      await c.calculatePrice();
      final List<Map<int, String>> free = printed(c.ticket(generator, ReceiptSignature.none));
      expect(valueOf(free, 'Delivery Charge:'), 'Free');
      expect(valueOf(free, 'Delivery Man Tip:'), isNull);
      expect(valueOf(free, 'Total paid by customer'), money(c.totalRejectAmount.value));
      expect(money(c.totalRejectAmount.value), '5680 FCFA');

      // An order with no free-delivery value: calculatePrice and the PDF
      // receipt count it as free (delivery and tip left out); so does the ticket.
      c.orderModel.value.isFreeDelivery = null;
      await c.calculatePrice();
      final List<Map<int, String>> unset = printed(c.ticket(generator, ReceiptSignature.none));
      expect(valueOf(unset, 'Delivery Charge:'), 'Free');
      expect(valueOf(unset, 'Delivery Man Tip:'), isNull);
      expect(valueOf(unset, 'Total paid by customer'), '5680 FCFA');
    });

    test('each line prints in the style the ticket asks for: the order id and the separators at the left, a separator never bold', () async {
      // Texts whose bytes were dropped told esc_pos_utils the printer was at
      // the left and not bold: it was not, so the lines after the centred
      // header (separator, order id, date) and after a bold line kept that
      // style. A fresh generator, as getTicket makes one.
      final OrderDetailsController c = await fullOrder();
      final List<({String text, int align, bool bold})> lines = styled(c.ticket(PrintableGenerator(PaperSize.mm80, await CapabilityProfile.load()), signature));
      ({String text, int align, bool bold}) lineOf(String start) => lines.firstWhere((l) => l.text.startsWith(start));

      expect(lineOf('Chez Mama'), (text: 'Chez Mama', align: 1, bold: true));
      expect(lineOf('Xk9vQ2LmP4tR7sW1abcd'), (text: 'Xk9vQ2LmP4tR7sW1abcd', align: 0, bold: true));
      expect((lineOf('Date:').align, lineOf('Date:').bold), (0, false));
      expect(lines.where((l) => l.text == '-' * 32).length, greaterThan(10));
      for (int k = 0; k < lines.length; k++) {
        if (lines[k].text == '-' * 32) expect((lines[k].align, lines[k].bold), (0, false), reason: 'the separator on line $k');
      }
      expect(lineOf('Thank you very much'), (text: 'Thank you very much', align: 1, bold: true));
      expect(lineOf('Spideli SA'), (text: 'Spideli SA', align: 2, bold: true));
    });

    test('in Russian, Chinese, Japanese or Hindi: the labels and the date in English, no "?"; in German as it is', () async {
      final OrderDetailsController c = await order();
      for (final Locale locale in const [Locale('ru'), Locale('zh'), Locale('ja'), Locale('hi')]) {
        use(locale);
        expect('Type'.tr, isNot('Type'), reason: '$locale has its word');
        final String text = ticketText(c.ticket(generator, ReceiptSignature.none));

        expect(text, contains('Date: Dec 14 2026, 9:30:00 AM'), reason: '$locale');
        for (final String label in ['Type', 'Deliver to door', 'Grand Total:', 'Thank you very much']) {
          expect(text, contains(label), reason: '$locale');
        }
        expect(text, isNot(contains('?')), reason: '$locale');
        expect(Get.locale, locale);
      }

      use(const Locale('de'));
      expect(values(printed(c.ticket(generator, ReceiptSignature.none))).join(' '), contains('Lieferung an die T\u00FCr'));
    });
  });

  group('Bluetooth ticket generator (PrintableGenerator.row)', () {
    test('a column holds what esc_pos_utils prints in it, and the rest goes on the next lines (it was lost)', () async {
      final CapabilityProfile profile = await CapabilityProfile.load();
      final String word = 'x' * 80;
      for (final PaperSize paper in [PaperSize.mm58, PaperSize.mm80]) {
        for (final PosFontType? globalFont in [null, PosFontType.fontB]) {
          for (final PosStyles styles in const [PosStyles(), PosStyles(width: PosTextSize.size2), PosStyles(fontType: PosFontType.fontB), PosStyles(fontType: PosFontType.fontA, bold: true)]) {
            for (final List<int> widths in const [
              [5, 1, 5, 1],
              [6, 5, 1],
              [12],
              [4, 8],
              [3, 3, 3, 3],
            ]) {
              final Generator plain = Generator(paper, profile);
              final PrintableGenerator ours = PrintableGenerator(paper, profile);
              if (globalFont != null) {
                plain.setGlobalFont(globalFont);
                ours.setGlobalFont(globalFont);
              }
              List<PosColumn> cols() => [for (final int w in widths) PosColumn(text: word, width: w, styles: styles)];
              final String reason = 'paper ${paper.value}, global font $globalFont, ${styles.fontType} x${styles.width.value}, columns $widths';
              // esc_pos_utils prints a line of each column and drops the rest.
              final List<Map<int, String>> cut = printed(plain.row(cols()));
              final List<Map<int, String>> lines = printed(ours.row(cols()));
              expect(cut, hasLength(1), reason: reason);
              expect(lines.first, cut.first, reason: reason);
              for (final int dot in cut.first.keys) {
                expect([for (final Map<int, String> l in lines) l[dot] ?? ''].join(), word, reason: '$reason, column at $dot');
              }
            }
          }
        }
      }
    });

    test('a line break in a column\'s text starts the row\'s next line', () async {
      final PrintableGenerator g = PrintableGenerator(PaperSize.mm80, await CapabilityProfile.load());
      final List<Map<int, String>> lines = printed(g.row([
        PosColumn(text: 'Menu du jour\nPoulet DG', width: 6),
        PosColumn(text: '2000 FCFA', width: 5, styles: const PosStyles(align: PosAlign.right)),
        PosColumn(text: '', width: 1),
      ]));
      expect(lines, hasLength(2));
      expect(lines[0][0], 'Menu du jour');
      expect(lines[0].values, contains('2000 FCFA'));
      expect(lines[1], {0: 'Poulet DG'});
    });

    test('a text that starts with spaces is not cut in them (its first line was empty, the price beside nothing)', () async {
      final PrintableGenerator g = PrintableGenerator(PaperSize.mm80, await CapabilityProfile.load());
      final List<Map<int, String>> lines = printed(g.row([
        PosColumn(text: '   ${'x' * 30}', width: 6),
        PosColumn(text: '2000 FCFA', width: 5, styles: const PosStyles(align: PosAlign.right)),
        PosColumn(text: '', width: 1),
      ]));
      expect(lines, hasLength(2));
      expect(lines[0][0], '   ${'x' * 20}');
      expect(lines[0].values, contains('2000 FCFA'));
      expect(lines[1], {0: 'x' * 10});
    });
  });
}
