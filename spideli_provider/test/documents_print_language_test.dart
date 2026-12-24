import 'dart:ui' show Locale;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/lang/app_ar.dart';
import 'package:spideliprovider/model/currency_model.dart';
import 'package:spideliprovider/model/onprovider_order_model.dart';
import 'package:spideliprovider/services/localization_service.dart';
import 'package:spideliprovider/utils/booking_receipt_pdf.dart';
import 'package:spideliprovider/utils/booking_tasks_receipt.dart';
import 'package:spideliprovider/utils/bookings_export.dart';
import 'package:spideliprovider/utils/bookings_history_pdf.dart';
import 'package:spideliprovider/utils/receipt_signature.dart';
import 'package:spideliprovider/utils/task_job_rules.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

/// The PDFs are written with standard fonts that only have Latin-1 letters:
/// made while the app was in Arabic, every translated label printed as "?".
/// They are made in English then, and the app is in Arabic again after;
/// French and English documents are made as before (lib/utils/print_language.dart).
void main() {
  const Locale english = LocalizationService.locale;
  const Locale french = Locale('fr');
  // What the language screen sets (LocalizationService.changeLocale).
  const Locale arabic = Locale('ar');

  setUpAll(() {
    Get.addTranslations(LocalizationService().keys);
    Get.fallbackLocale = LocalizationService.locale;
  });

  tearDown(() => Get.locale = english);

  tearDownAll(() {
    Get.clearTranslations();
    Get.locale = null;
  });

  /// The document's text, each run of spaces and line breaks as one space
  /// (a long label wraps in its table column).
  String textOf(List<int> bytes) {
    final PdfDocument read = PdfDocument(inputBytes: bytes);
    final String text = PdfTextExtractor(read).extractText();
    read.dispose();
    return text.replaceAll(RegExp(r'\s+'), ' ');
  }

  /// The text of the document [build] makes while the app is in [locale],
  /// which is still the app's language afterwards.
  String madeIn(Locale locale, List<int> Function() build) {
    Get.locale = locale;
    final String text = textOf(build());
    expect(Get.locale, locale, reason: 'the app keeps its language');
    return text;
  }

  void expectAll(String text, List<String> labels) {
    for (final String label in labels) {
      expect(text, contains(label));
    }
  }

  group('the booking receipt', () {
    OnProviderOrderModel booking() => OnProviderOrderModel.fromJson({
          'id': 'odqa_print_language',
          'createdAt': Timestamp.fromDate(DateTime(2026, 12, 14, 10, 30)),
          'scheduleDateTime': Timestamp.fromDate(DateTime(2026, 12, 15, 9)),
          'status': ORDER_STATUS_ONGOING,
          'quantity': 2,
          'discountType': '',
          'discountLabel': '0',
          'taxSetting': [],
          'payment_method': 'cod',
          'paymentStatus': false,
          'author': {'id': 'customer-1', 'firstName': 'Awa', 'lastName': 'Ngono', 'phoneNumber': '677000000', 'countryCode': '+237'},
          'extraChargesList': [
            {'amount': 2500, 'description': 'Ladder', 'paid': true},
          ],
          'provider': {'title': 'Home painting', 'price': '10000', 'disPrice': '', 'priceUnit': 'Hourly', 'author': 'p1'},
          'hasTasks': true,
          'tasksCount': 3,
          'tasksDone': 1,
          'tasksTotal': 12000,
          'tasksPaid': 4000,
          'taskPayment': 'per_task',
        });
    const BookingTasksReceipt tasks = BookingTasksReceipt(
      tasks: [
        BookingTask(id: 't1', title: 'Paint the hallway', price: 4000, status: BookingTask.done, paid: true, workerId: 'w', order: 0),
        BookingTask(id: 't2', title: 'Paint the living room', price: 6500, status: BookingTask.inProgress, workerId: 'w', order: 1),
        BookingTask(id: 't3', title: 'Paint the door', price: 1500, order: 2),
      ],
      workerNames: {'w': 'Wendy Fotso'},
    );
    const ReceiptSignature signature = ReceiptSignature(name: 'Spideli SA', title: 'Direction');
    // The receipt as the app makes it: the logo, the signature and the
    // tasks are read first, then the document is made.
    List<int> receipt() => BookingReceiptPdf.build(booking(), null, const [], signature: signature, tasks: tasks);

    test('in Arabic it is the English receipt, with no "?" for a label, and the app is in Arabic again', () {
      final String inEnglish = madeIn(english, receipt);
      final String inArabic = madeIn(arabic, receipt);
      expect(inArabic, inEnglish);
      expectAll(inArabic, [
        'Receipt - Booking', 'Booked on', 'Scheduled for', 'Status', 'On Going', 'Payment method', 'Cash on delivery', 'Payment status', 'Pending', //
        'Customer', 'Awa Ngono', 'Service', 'Hours', 'Unit price', 'Hourly', 'Tasks (1 of 3 done)', 'In progress', 'To do', 'Not paid', //
        'Tasks still to pay', 'Subtotal', 'Total Amount', 'Extra charges (Ladder)', 'Grand total', 'Thank you for your booking!', 'Spideli SA',
      ]);
      expect(inArabic, isNot(contains('?')));
      expect('Receipt'.tr, lnAr['Receipt'], reason: 'the screens are in Arabic again');
    });

    test('in French it is the French receipt, as before', () {
      final String inFrench = madeIn(french, receipt);
      expectAll(inFrench, [
        'Reçu - Réservation', 'Réservé le', 'Statut', 'En cours', 'Mode de paiement', 'Paiement à la livraison', 'Client', 'Heures', //
        'Prix unitaire', "À l'heure", 'Tâches (terminées : 1 sur 3)', 'Tâches restant à payer', 'Montant total', 'Total général', //
        'Merci pour votre réservation !',
      ]);
      expect(inFrench, isNot(contains('Booked on')));
      expect(inFrench, isNot(contains('?')));
      expect('Receipt'.tr, 'Reçu');
    });
  });

  group('the booking history', () {
    final ExportRange range = ExportRange(DateTime(2026, 12, 1), DateTime(2026, 12, 15));
    final CurrencyModel xaf = CurrencyModel(code: 'XAF', symbol: 'FCFA', decimal: 0, symbolatright: true);
    OnProviderOrderModel booking(String id, String status, {String priceUnit = 'Fixed', int day = 2}) => OnProviderOrderModel.fromJson({
          'id': id,
          'createdAt': Timestamp.fromDate(DateTime(2026, 12, day, 10)),
          'status': status,
          'quantity': 1,
          'discountType': '',
          'discountLabel': '0',
          'taxSetting': [],
          'provider': {'title': 'Plumbing', 'price': '10000', 'disPrice': '', 'priceUnit': priceUnit, 'author': 'p1'},
        });

    // As the export sheet does it: the rows (and their status words) are made
    // in the app's language, then the document.
    List<int> history() {
      final List<BookingExportRow> rows = buildBookingExportRows([
        booking('booking-0001', ORDER_STATUS_COMPLETED),
        booking('booking-0002', ORDER_STATUS_ONGOING, priceUnit: 'Hourly', day: 3),
        booking('booking-0003', ORDER_STATUS_CANCELLED, day: 4),
      ], range, currencyFor: (_) => xaf);
      return BookingsHistoryPdf.build(range: range, rows: rows, generatedAt: DateTime(2026, 12, 16, 9, 30));
    }

    test('in Arabic it is the English document, with no "?" for a label, and the app is in Arabic again', () {
      final String inEnglish = madeIn(english, history);
      final String inArabic = madeIn(arabic, history);
      expect(inArabic, inEnglish);
      expectAll(inArabic, [
        'Spideli Provider', 'Booking history', 'Period', '01 Dec 2026 - 15 Dec 2026', 'Status', 'All statuses', 'Generated on', '16 Dec 2026, 09:30', //
        'Summary', 'Number of bookings', 'Total (XAF)', '3 bookings', 'Date & Time', 'Booking ID', 'Service', 'Amount', //
        'Completed', 'On Going', 'Cancelled', 'Plumbing (Hourly)', 'Page',
      ]);
      expect(inArabic, isNot(contains('?')));
      expect('Booking history'.tr, lnAr['Booking history'], reason: 'the screens are in Arabic again');
    });

    test('in French it is the French document, as before', () {
      final String inFrench = madeIn(french, history);
      expectAll(inFrench, [
        'Historique des réservations', 'Période', 'Statut', 'Tous les statuts', 'Généré le', 'Récapitulatif', 'Nombre de réservations', //
        '3 réservations', 'Date et heure', 'Identifiant de la réservation', 'Montant', 'Terminé', 'En cours', 'Annulé', "Plumbing (À l'heure)",
      ]);
      expect(inFrench, isNot(contains('Booking history')));
      expect(inFrench, isNot(contains('?')));
    });
  });
}
