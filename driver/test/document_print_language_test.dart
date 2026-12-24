import 'dart:ui' show Locale;

import 'package:driver/app/real_estate_owner/re_owner_statements_screen.dart';
import 'package:driver/lang/app_en.dart';
import 'package:driver/models/currency_model.dart';
import 'package:driver/models/real_estate_records.dart';
import 'package:driver/services/localization_service.dart';
import 'package:driver/services/order_history_export_service.dart';
import 'package:driver/utils/order_history_export.dart';
import 'package:driver/utils/order_history_pdf.dart';
import 'package:driver/utils/re_statement_pdf.dart';
import 'package:driver/utils/real_estate_records_rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

/// The PDFs are written with standard fonts that only have Latin-1 letters:
/// a document made while the app is in Arabic is made in English
/// (PrintLanguage), so no label prints as "?", and the app is in Arabic again
/// after. In French it is the French document it always was. Each document
/// builder is made the way the app makes it, with the app's own words.
void main() {
  const Locale arabic = Locale('ar');
  const Locale french = Locale('fr');

  setUpAll(() => Get.addTranslations(LocalizationService().keys));
  tearDown(() => Get.locale = null);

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

  group('order history (OrderHistoryPdf)', () {
    final CurrencyModel xaf = CurrencyModel(code: 'XAF', symbol: 'FCFA', symbolAtRight: true, decimalDigits: 0);
    final ExportDateRange range = ExportDateRange(DateTime(2026, 12, 1), DateTime(2026, 12, 15));
    final List<OrderExportRow> rows = [
      OrderExportRow(type: OrderExportType.delivery, orderId: 'order-1', createdAt: DateTime(2026, 12, 3, 9), status: 'Order Completed', amount: 2500, deliveryCharge: 500, tip: 100, currency: xaf),
      OrderExportRow(type: OrderExportType.cab, orderId: 'ride-2', createdAt: DateTime(2026, 12, 4, 18), status: 'Order Cancelled', amount: 3000, currency: xaf),
    ];
    // An owner exporting one of their drivers: the driver's line too.
    const OrderExportScope scope = DriverExportScope(driverId: 'drv-1', showEarnings: true);
    final DateTime generatedAt = DateTime(2026, 12, 15, 10, 30);

    ({List<int> bytes, String fileName}) make() => OrderHistoryExportService.pdf(scope, range, OrderExportStatusFilter.all, rows, generatedAt: generatedAt);

    test('in Arabic: the labels in English, no "?", and the app in Arabic again after', () {
      Get.locale = arabic;
      final ({List<int> bytes, String fileName}) made = make();
      final String text = textOf(made.bytes);

      expect(text, contains('Order history'));
      expect(text, contains('Spideli - Driver'));
      expect(text, contains('Driver: drv-1'));
      expect(text, contains('01 Dec 2026 - 15 Dec 2026'));
      expect(text, contains('15 Dec 2026, 10:30 AM'));
      expect(text, contains('All statuses'));
      expect(text, contains('Page 1 / 1'));
      expectWords(text, ['Period', 'Status', 'Generated on', 'Summary', 'Number of orders', 'Total amount', 'Date & time', 'Order ID', 'Type', 'Delivery Charge', 'Tips', 'Amount', 'Delivery', 'Cab', 'Order Completed', 'Order Cancelled']);
      expect(text, isNot(contains('?')));
      expect(made.fileName, 'orders_2026-12-01_2026-12-15.pdf');

      expect(Get.locale, arabic);
      expect('Order history'.tr, isNot('Order history'));
    });

    test('the builder itself writes in English: its label functions run in English', () {
      Get.locale = arabic;
      final List<Locale?> seen = [];
      final OrderHistoryPdfLabels labels = OrderHistoryExportService.labels();
      final String text = textOf(OrderHistoryPdf.build(
        labels: OrderHistoryPdfLabels(
          title: labels.title,
          period: labels.period,
          generatedOn: labels.generatedOn,
          summary: labels.summary,
          numberOfOrders: labels.numberOfOrders,
          totalAmount: labels.totalAmount,
          dateTime: labels.dateTime,
          orderId: labels.orderId,
          type: labels.type,
          status: labels.status,
          deliveryCharge: labels.deliveryCharge,
          tips: labels.tips,
          amount: labels.amount,
          page: labels.page,
          types: labels.types,
          // As a screen would write it: `.tr`, no fallback.
          statusLabel: (status) {
            seen.add(Get.locale);
            return status.tr;
          },
        ),
        headerLines: const ['Spideli - Driver'],
        range: range,
        generatedAt: generatedAt,
        rows: rows,
        showEarnings: false,
      ));
      expect(seen, [const Locale('en', 'US'), const Locale('en', 'US')]);
      expectWords(text, ['Order Completed', 'Order Cancelled']);
      expect(text, isNot(contains('?')));
      expect(Get.locale, arabic);
    });

    test('in French: the French document it always was', () {
      Get.locale = french;
      final String text = textOf(make().bytes);
      // As the export made it before: the words translated, the PDF built.
      String label(String key) => pdfLabel(key, (k) => k.tr, enUS);
      final String before = textOf(OrderHistoryPdf.build(
        labels: OrderHistoryExportService.labels(),
        headerLines: ['Spideli - ${label("Driver")}', '', '${label("Driver")}: drv-1'],
        range: range,
        statusFilter: OrderHistoryExportService.statusFilterLabel(OrderExportStatusFilter.all),
        generatedAt: generatedAt,
        rows: rows,
        showEarnings: true,
      ));
      expect(text, before);
      expect(text, contains('Historique des prestations'));
      expect(text, contains('Chauffeur: drv-1'));
      expectWords(text, ['Période sélectionnée', 'Édité le', 'Montant', 'Livraison', 'Taxi', 'Commande annulée']);
      expect(text, isNot(contains('Order history')));
      expect(Get.locale, french);
    });
  });

  group('monthly statement (ReStatementPdf)', () {
    final ReLeaseRent paid = ReLeaseRent(
      id: 'l1_2026-12',
      period: '2026-12',
      propertyTitle: 'Villa Bonapriso',
      amount: 150000,
      currency: 'XAF',
      status: ReRentStatus.paid,
      paidVia: ReRentVia.spideli,
      paidAt: DateTime.utc(2026, 12, 6, 9),
    );
    final ReLeaseRent outside = ReLeaseRent(
      id: 'l2_2026-12',
      period: '2026-12',
      propertyTitle: 'Studio Akwa',
      amount: 80000,
      currency: 'XAF',
      status: ReRentStatus.paid,
      paidVia: ReRentVia.outside,
      paidAt: DateTime.utc(2026, 12, 8, 9),
    );
    const ReStatementTotals villa = ReStatementTotals(amount: 150000, commission: 7500, fee: 12000, net: 130500);
    const ReStatementTotals studio = ReStatementTotals(amount: 80000, commission: 4000, net: 76000);
    final ReStatement statement = ReStatement(
      month: '2026-12',
      properties: [
        ReStatementProperty(propertyId: 'p1', title: 'Villa Bonapriso', lines: [ReStatementLine(rent: paid, throughSpideli: true, amount: 150000, commission: 7500, fee: 12000, repairs: 0, net: 130500)], totals: const {'XAF': villa}),
        ReStatementProperty(propertyId: 'p2', title: 'Studio Akwa', lines: [ReStatementLine(rent: outside, throughSpideli: false, amount: 80000, commission: 4000, fee: 0, repairs: 0, net: 76000)], totals: const {'XAF': studio}),
      ],
      grandTotals: const {'XAF': ReStatementTotals(amount: 230000, commission: 11500, fee: 12000, net: 206500)},
      unpaid: const [ReLeaseRent(id: 'l1_2026-11', period: '2026-11', propertyTitle: 'Villa Bonapriso', amount: 150000, currency: 'XAF', status: ReRentStatus.late)],
      ownerRepairs: const [ReRepair(id: 'r1', title: 'Lock', cost: 20000, currency: 'XAF', doneOn: '2026-12-02', propertyTitle: 'Villa Bonapriso')],
    );
    final DateTime generatedAt = DateTime(2026, 12, 15, 10, 30);

    test('in Arabic: the labels in English, no "?", and the app in Arabic again after', () {
      Get.locale = arabic;
      final String text = textOf(ReOwnerStatementsScreen.pdf(statement, generatedAt: generatedAt));

      expect(text, contains('Monthly statement - December 2026'));
      expect(text, contains('15 Dec 2026, 10:30'));
      expect(text, contains('06 Dec 2026'));
      expect(text, contains('150,000 XAF'));
      expectWords(text, [
        'Month', 'Generated on', 'Paid on', 'How', 'Rent', "Spideli's commission", "The agency's fee", 'Repairs', 'Your net', 'Total', 'All your properties', //
        'Rents not paid yet', 'Property', 'State', 'Amount', 'Repairs you paid', 'Day', 'What', 'Cost', 'Through Spideli', 'Outside Spideli', 'Late', 'Page',
      ]);
      expect(text, contains('Through Spideli: your net went into your Spideli wallet at once.'));
      expect(text, isNot(contains('?')));

      expect(Get.locale, arabic);
      expect('Monthly statement'.tr, isNot('Monthly statement'));
    });

    test('the builder itself writes in English: its functions run in English', () {
      Get.locale = arabic;
      final List<Locale?> seen = [];
      final String text = textOf(ReStatementPdf.build(
        statement: statement,
        labels: ReStatementPdfLabels(
          title: 'Monthly statement',
          month: 'Month',
          owner: 'Owner',
          generatedOn: 'Generated on',
          period: 'Month',
          paidOn: 'Paid on',
          how: 'How',
          rent: 'Rent',
          commission: "Spideli's commission",
          agencyFee: "The agency's fee",
          repairs: 'Repairs',
          net: 'Your net',
          total: 'Total',
          allProperties: 'All your properties',
          unpaid: 'Rents not paid yet',
          property: 'Property',
          state: 'State',
          amount: 'Amount',
          ownerRepairs: 'Repairs you paid',
          day: 'Day',
          what: 'What',
          cost: 'Cost',
          nothing: 'Nothing this month',
          note: 'Note',
          page: 'Page',
          // As a screen would write them: `.tr`, no fallback.
          viaLabel: (via) {
            seen.add(Get.locale);
            return (via == ReRentVia.spideli ? 'Through Spideli' : 'Outside Spideli').tr;
          },
          stateLabel: (rent) => 'Waiting for confirmation'.tr,
        ),
        monthLabel: 'December 2026',
        ownerName: 'Paul Mbarga',
        generatedOn: '15 Dec 2026',
        money: (amount, currency, regionId) => '$amount $currency',
        dayText: (day) => '${day.day}/${day.month}/${day.year}',
      ));
      expect(seen, [const Locale('en', 'US'), const Locale('en', 'US')]);
      expectWords(text, ['Through Spideli', 'Outside Spideli', 'Waiting for confirmation']);
      expect(text, isNot(contains('?')));
      expect(Get.locale, arabic);
    });

    test('in French: the French document it always was', () {
      Get.locale = french;
      final String text = textOf(ReOwnerStatementsScreen.pdf(statement, generatedAt: generatedAt));
      expect(text, contains('Relevé mensuel - December 2026'));
      expectWords(text, [
        'Mois', 'Édité le', 'Payé le', 'Moyen', 'Location', 'Commission de Spideli', 'Réparations', 'Votre net', 'Total', 'Tous vos biens', //
        'Loyers pas encore payés', 'Bien', 'État', 'Montant', 'Réparations que vous avez payées', 'Jour', 'Objet', 'Coût', 'Via Spideli', 'Hors de Spideli', 'En retard',
      ]);
      // The typographic apostrophe as the font has it (pdfLatin1).
      expectWords(text, ["Frais de l'agence"]);
      for (final String english in ['Monthly statement', 'Repairs you paid', 'Through Spideli', 'Rents not paid yet']) {
        expect(text, isNot(contains(english)));
      }
      expect(Get.locale, french);
    });
  });
}
