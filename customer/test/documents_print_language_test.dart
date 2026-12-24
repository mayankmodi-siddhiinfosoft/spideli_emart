import 'dart:io' show Directory, File;
import 'dart:ui' show Locale;

import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/cab_order_details_controller.dart';
import 'package:customer/controllers/on_demand_order_details_controller.dart';
import 'package:customer/controllers/order_details_controller.dart';
import 'package:customer/controllers/rental_order_details_controller.dart';
import 'package:customer/models/cab_order_model.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/onprovider_order_model.dart';
import 'package:customer/models/order_model.dart';
import 'package:customer/models/parcel_order_model.dart';
import 'package:customer/models/rental_order_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/finance/finance_ui.dart';
import 'package:customer/service/finance_transfer_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/localization_service.dart';
import 'package:customer/utils/finance_receipt_pdf.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/finance_statement_pdf.dart';
import 'package:customer/utils/finance_transfer_rules.dart';
import 'package:customer/utils/order_history_export.dart';
import 'package:customer/utils/order_history_export_service.dart';
import 'package:customer/utils/order_history_pdf.dart';
import 'package:customer/utils/order_receipt_pdf.dart';
import 'package:customer/utils/parcel_receipt_pdf.dart';
import 'package:customer/utils/print_language.dart';
import 'package:customer/utils/receipt_signature.dart';
import 'package:customer/utils/ride_receipt_pdf.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart' show BuildContext, Builder, ListTile, Scaffold, SizedBox;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_easyloading/flutter_easyloading.dart' show EasyLoading;
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
// The receipt sheet saves in the app's documents directory: the test gives its own.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart' show PathProviderPlatform;
import 'package:sqflite/sqflite.dart' show databaseFactory, databaseFactorySqflitePlugin;
import 'package:syncfusion_flutter_pdf/pdf.dart';

/// The customer's PDFs (Spideli Finance receipts and statement, order
/// history, order / ride / rental / booking receipts, parcel receipt) are written with
/// the standard PDF fonts, which only have Latin-1 letters: a document made
/// while the app is in Arabic is made in English (PrintLanguage), so no label
/// prints as "?", and the app is in Arabic again after. In French it is the
/// French document it always was. Each document is made the way the app
/// makes it, with the app's own words.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const Locale arabic = Locale('ar');
  const Locale french = Locale('fr');
  final CurrencyModel xaf = CurrencyModel(code: 'XAF', symbol: 'FCFA', decimal: 0, symbolatright: true);
  const ReceiptSignature signature = ReceiptSignature(name: 'Spideli SA', title: 'Direction');

  setUpAll(() async {
    await initializeDateFormatting();
    Get.addTranslations(LocalizationService().keys);
    // The receipts read the regions and currencies first: none here, so their
    // amounts are in the app's currency.
    FireStoreUtils.fireStore = FakeFirebaseFirestore();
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

  /// The words of the document: a label may wrap.
  Set<String> wordsOf(String text) => text.split(RegExp(r'\s+')).toSet();

  void expectWords(String text, List<String> labels) {
    final Set<String> words = wordsOf(text);
    for (final String label in labels) {
      for (final String word in label.split(' ')) {
        expect(words, contains(word), reason: '"$word" of "$label"');
      }
    }
  }

  /// "Generated on" is the minute the document is made.
  String withoutTimes(String text) => text.replaceAll(RegExp(r'\d{4}-\d{2}-\d{2} \d{2}:\d{2}'), '<time>');

  group('Spideli Finance receipt (FinanceTransferService.receiptPdf)', () {
    // As a transfer's page writes them (TransferDetailScreen).
    String title() => "Transfer receipt".tr;
    List<(String, String)> lines() => [
          ("Reference".tr, 'LT-2026-0001'),
          ("Status".tr, PaymentFlow.label('completed').tr),
          ("Date".tr, FinanceUi.date(DateTime(2026, 12, 14, 9, 30))),
          ("To".tr, 'Amina Diallo'),
          ("Amount".tr, FinanceMoney.format(5000, 'XAF')),
          ("Fee".tr, "Free".tr),
          ("Total paid".tr, FinanceMoney.format(5000, 'XAF')),
        ];

    test('in Arabic: the labels and the date in English, no "?", and the app in Arabic again after', () {
      use(arabic);
      final String text = textOf(FinanceTransferService.receiptPdf(title: title, lines: lines, signature: signature));

      expect(text, contains('Transfer receipt'));
      expect(text, contains('14 Dec 2026, 09:30'));
      expect(text, contains('5 000 XAF'));
      expectWords(text, ['Spideli Finance', 'Reference', 'Status', 'Completed', 'Date', 'To', 'Amount', 'Fee', 'Free', 'Total paid', 'Generated on', 'This receipt reflects the transaction as recorded by Spideli Finance.']);
      expect(text, contains('Spideli SA'));
      expect(text, isNot(contains('?')));
      expectArabicAgain();
    });

    test('in French: the French receipt it always was', () {
      use(french);
      final String text = textOf(FinanceTransferService.receiptPdf(title: title, lines: lines));
      // As it was made before: its texts written, then the PDF.
      final String before = textOf(FinanceReceiptPdf.build(title: title(), lines: lines(), label: (k) => k.tr));
      expect(withoutTimes(text), withoutTimes(before));
      expect(text, contains('Reçu de transfert'));
      expect(text, contains('14 déc. 2026, 09:30'));
      expectWords(text, ['Référence', 'Statut', 'Terminé', 'Montant', 'Frais', 'Gratuit', 'Total payé', 'Généré le']);
      expect(Get.locale, french);
    });
  });

  group('Spideli Finance statement (FinanceStatementPdf)', () {
    final List<StatementRow> rows = [
      StatementRow(at: DateTime(2026, 12, 3, 9, 15), reference: 'LT-1', type: 'deposit', status: 'posted', signedAmount: 10000, currency: 'XAF'),
      StatementRow(at: DateTime(2026, 12, 4, 18), reference: 'LT-2', type: 'withdrawal', status: 'reversed', signedAmount: -2500, currency: 'XAF'),
    ];
    // As the statement is shared (FinanceService.shareStatement).
    List<int> make({ReceiptSignature signature = ReceiptSignature.none}) => FinanceStatementPdf.build(
          customerName: 'Amina Diallo',
          from: DateTime(2026, 12, 1),
          to: DateTime(2026, 12, 15),
          rows: rows,
          label: (k) => k.tr,
          typeLabel: (t) => LedgerView.typeLabel(t).tr,
          signature: signature,
        );

    test('in Arabic: the labels in English, no "?", and the app in Arabic again after', () {
      use(arabic);
      final String text = textOf(make(signature: signature));

      expect(text, contains('Dec 01, 2026 - Dec 15, 2026'));
      expectWords(text, [
        'Spideli Finance', 'Account statement', 'Customer', 'Period', 'Generated on', 'Summary', 'Number of transactions', 'Money in', 'Money out', //
        'Amounts are as recorded by Spideli Finance. A reversed transaction and its reversal are both listed.', 'Date & time', 'Reference', 'Type', 'Status', 'Amount', 'Deposit', 'Withdrawal', 'Completed', 'Reversed',
      ]);
      expect(text, contains('Spideli SA'));
      expect(text, isNot(contains('?')));
      expectArabicAgain();
    });

    test('in French: the French statement it always was', () {
      use(french);
      final String text = textOf(make());

      expectWords(text, ['Relevé de compte', 'Client', 'Période', 'Généré le', 'Résumé', 'Nombre de transactions', 'Argent entrant', 'Argent sortant', 'Dépôt', 'Retrait', 'Terminé', 'Inversé']);
      expect(text, isNot(contains('Account statement')));
      expect(text, isNot(contains('Dec ')), reason: 'the period in French, not English (22 Dec emulator check)');
      expect(text, contains('1 déc. 2026'));
      expect(Get.locale, french);
    });
  });

  group('order history (OrderHistoryExportService.pdf)', () {
    final ExportPeriod period = ExportPeriod(DateTime(2026, 12, 1), DateTime(2026, 12, 15));
    // As the ride history loads them (in the document's language).
    final List<OrderExportRow> rows = [
      OrderExportRow(createdAt: DateTime(2026, 12, 3, 9), orderId: 'ride-0000-0001', type: 'Ride', status: 'Order Completed', amount: 2500, currency: xaf),
      OrderExportRow(createdAt: DateTime(2026, 12, 4, 18), orderId: 'ride-0000-0002', type: 'Intercity ride', status: 'Order Cancelled', amount: 3000, currency: xaf),
    ];
    final DateTime generatedAt = DateTime(2026, 12, 15, 10, 30);

    setUp(() {
      Constant.userModel = UserModel(firstName: 'Amina', lastName: 'Diallo');
      Constant.sectionConstantModel = SectionModel(name: 'Cab', names: const {'en': 'Cab', 'fr': 'Taxi'});
    });
    tearDown(() {
      Constant.userModel = null;
      Constant.sectionConstantModel = null;
    });

    ({List<int> bytes, String fileName}) make() => OrderHistoryExportService.pdf(OrderHistoryKind.rides, period, ExportStatusFilter.all, rows, generatedAt: generatedAt);

    test('in Arabic: the labels in English, no "?", and the app in Arabic again after', () {
      use(arabic);
      final ({List<int> bytes, String fileName}) made = make();
      final String text = textOf(made.bytes);

      expect(text, contains('Spideli'));
      expect(text, contains('Ride History - Cab'));
      expect(text, contains('Amina Diallo'));
      expect(text, contains('Dec 01, 2026 - Dec 15, 2026'));
      expect(text, contains('2026-12-15 10:30'));
      expectWords(text, [
        'Customer', 'Period', 'Status', 'All statuses', 'Generated on', 'Summary', 'Number of orders', 'Total', //
        'Cancelled or rejected orders are listed but not included in the totals:', 'Date & time', 'Order', 'Type', 'Amount', 'Ride', 'Intercity ride', 'Order Completed', 'Order Cancelled',
      ]);
      expect(text, isNot(contains('?')));
      expect(made.fileName, 'orders_all-statuses_2026-12-01_2026-12-15.pdf');
      expectArabicAgain();
    });

    test('in French: the French document it always was', () {
      use(french);
      final ({List<int> bytes, String fileName}) made = make();
      final String text = textOf(made.bytes);
      // As the export made it before: the header written, then the PDF.
      final String app = OrderHistoryExport.label('spideli');
      final String before = textOf(OrderHistoryPdf.build(
        OrderHistoryPdfHeader(
          appName: app.capitalizeFirst ?? app,
          customerName: 'Amina Diallo',
          title: OrderHistoryExport.label('Ride History'),
          serviceName: 'Taxi',
          period: period,
          statusLabel: ExportStatusFilter.all.printLabel,
          generatedAt: generatedAt,
        ),
        rows,
        OrderHistoryExport.summarize(rows),
      ));
      expect(text, before);
      expect(text, contains('Historique des courses - Taxi'));
      expectWords(text, ['Client', 'Période', 'Statut', 'Tous les statuts', 'Généré le', 'Résumé', 'Nombre de commandes', 'Commande terminée', 'Commande annulée']);
      expect(made.fileName, OrderHistoryExport.fileName(period, ExportStatusFilter.all));
      expect(made.fileName, 'orders_tous-les-statuts_2026-12-01_2026-12-15.pdf');
      expect(Get.locale, french);
    });
  });

  group('order, ride and booking receipts (OrderReceiptPdf)', () {
    setUpAll(() {
      // The order controller reads the local cart (sqflite), which has no
      // platform in tests: an empty cart database, already at its version.
      databaseFactory = databaseFactorySqflitePlugin;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('com.tekartik.sqflite'), (call) async {
        switch (call.method) {
          case 'getDatabasesPath':
            return '/tmp';
          case 'openDatabase':
            return {'id': 1};
          case 'query':
            final String sql = '${(call.arguments as Map)['sql']}';
            return sql.contains('user_version') ? {'columns': ['user_version'], 'rows': [[3]]} : {'columns': <String>[], 'rows': <List<Object?>>[]};
        }
        return null;
      });
    });

    Future<OrderDetailsController> shopping() async {
      final OrderDetailsController c = OrderDetailsController()
        ..orderModel.value = OrderModel.fromJson({
          'id': 'Xk9vQ2LmP4tR7sW1',
          'status': 'Order Completed',
          'createdAt': Timestamp.fromDate(DateTime(2026, 12, 14, 9, 30)),
          'payment_method': 'cod',
          'takeAway': false,
          'products': [
            {'id': 'p1', 'name': 'Poulet DG', 'price': '2500', 'discountPrice': '0', 'quantity': 2},
          ],
          'deliveryCharge': '500',
          'tip_amount': '0',
          'discount': 0,
          'vendor': {'title': 'Chez Mama', 'phonenumber': '+237 600 000 000'},
          'author': {'firstName': 'Amina', 'lastName': 'Diallo', 'countryCode': '+237', 'phoneNumber': '650 000 000'},
        });
      await c.calculatePrice();
      return c;
    }

    CabOrderDetailsController ride() => CabOrderDetailsController()
      ..cabOrder.value = CabOrderModel.fromJson({
        'id': 'Rd9vQ2LmP4tR7sW1',
        'status': 'Order Completed',
        'rideType': 'ride',
        'createdAt': Timestamp.fromDate(DateTime(2026, 12, 14, 9, 30)),
        'sourceLocationName': 'Akwa, Douala',
        'destinationLocationName': 'Bonapriso, Douala',
        'distance': '7.5',
        'duration': '25 min',
        'roundTrip': true,
        'scheduleReturnDateTime': Timestamp.fromDate(DateTime(2026, 12, 14, 18)),
        'paymentMethod': 'cod',
        'subTotal': '3000',
        'discount': '0',
        'sectionId': 'cab',
        'driverId': 'd1',
        'driver': {
          'id': 'd1',
          'firstName': 'Kofi',
          'lastName': 'Mensah',
          'vehicleDetails': {
            'cab': {'carBrand': 'Toyota', 'carModel': 'Corolla', 'carPlateNumber': 'lt 123 ab'},
          },
        },
        'vehicleType': {'name': 'Sedan'},
      })
      ..calculateTotalAmount();

    OnDemandOrderDetailsController booking() => OnDemandOrderDetailsController()
      ..onProviderOrder.value = OnProviderOrderModel.fromJson({
        'id': 'Bk9vQ2LmP4tR7sW1',
        'status': 'Order Completed',
        'createdAt': Timestamp.fromDate(DateTime(2026, 12, 14, 9, 30)),
        'scheduleDateTime': Timestamp.fromDate(DateTime(2026, 12, 16, 15)),
        'payment_method': 'cod',
        'quantity': 1,
        'provider': {'title': 'Home painting', 'priceUnit': 'Hourly'},
        'author': {'firstName': 'Amina', 'lastName': 'Diallo'},
      })
      ..price.value = 10000
      ..totalAmount.value = 10000;

    /// As the receipt sheet makes it ([OrderReceiptPdf.showOptions]): what
    /// the PDF prints, made in the language the PDF can print.
    String printed(ReceiptData Function() make, {ReceiptSignature signature = ReceiptSignature.none}) =>
        textOf(OrderReceiptPdf.build(PrintLanguage.run(make), const [], signature: signature));

    test('an order in Arabic: the PDF in English, no "?"; the sheet and the share text still in Arabic', () async {
      final OrderDetailsController c = await shopping();
      use(arabic);
      final ReceiptData Function() make = await OrderReceiptPdf.fromOrder(c);
      final String text = printed(make, signature: signature);

      expect(text, contains('Phone: +237 600 000 000'));
      expect(text, contains('Receipt - Order #'));
      expect(text, contains('Dec 14, 2026'));
      expectWords(text, [
        'Date', 'Type', 'Delivery', 'Status', 'Order Completed', 'Payment method', 'Cash on delivery', 'Customer', 'Amina Diallo', //
        'Item', 'Qty', 'Unit price', 'Total', 'Poulet DG', 'Item totals', 'Delivery charge', 'Total paid', 'Thank you for your order!',
      ]);
      expect(text, contains('Spideli SA'));
      expect(text, isNot(contains('?')));

      final ReceiptData shown = make();
      expect(shown.documentTitle, 'Receipt'.tr);
      expect(shown.documentTitle, isNot('Receipt'));
      expect(shown.orderLabel, startsWith('Order'.tr));
      expectArabicAgain();
    });

    // The sheet itself, as the order screen's "Receipt" button opens it: its
    // rows, the share text and the toast in Arabic, the PDF it shares and the
    // one it downloads in English. The files are real (runAsync).
    testWidgets('the receipt sheet of an order in Arabic: the sheet, the share text and the toast in Arabic, the PDF shared and downloaded in English', (tester) async {
      EasyLoading.instance.animationDuration = Duration.zero;
      final Directory documents = Directory.systemTemp.createTempSync('receipt_sheet_');
      final PathProviderPlatform paths = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _Documents(documents.path);
      // The admin's signature (F65), read when the PDF is made.
      final FakeFirebaseFirestore settings = FakeFirebaseFirestore();
      final signatureDb = ReceiptSignature.db;
      ReceiptSignature.db = () => settings;
      const MethodChannel shareSheet = MethodChannel('dev.fluttercommunity.plus/share');
      Map<Object?, Object?>? shared;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(shareSheet, (call) async {
        shared = call.arguments as Map<Object?, Object?>;
        return 'dev.fluttercommunity.plus/share/success';
      });
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(shareSheet, null);
        PathProviderPlatform.instance = paths;
        ReceiptSignature.db = signatureDb;
        documents.deleteSync(recursive: true);
      });
      final OrderDetailsController c = (await tester.runAsync(() async {
        await settings.doc(ReceiptSignature.path).set({'enabled': true, 'name': 'Spideli SA', 'title': 'Direction'});
        return shopping();
      }))!;
      use(arabic);
      late BuildContext context;
      await tester.pumpWidget(GetMaterialApp(
        builder: EasyLoading.init(),
        home: Scaffold(body: Builder(builder: (ctx) {
          context = ctx;
          return const SizedBox.expand();
        })),
      ));

      /// Frames for the loader and the toast, real time for the files, until [done].
      Future<void> settle(bool Function() done) async {
        for (int i = 0; i < 200 && !done(); i++) {
          await tester.pump(const Duration(milliseconds: 50));
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        }
        expect(done(), isTrue);
      }

      /// Opens the sheet and taps its row [label], which makes and writes the
      /// PDF; true once the row's work is over.
      Future<bool Function()> tap(String label) async {
        await tester.runAsync(() => OrderReceiptPdf.showOptions(context, () => OrderReceiptPdf.fromOrder(c)));
        await tester.pumpAndSettle();
        final ListTile row = tester.widget<ListTile>(find.ancestor(of: find.text(label), matching: find.byType(ListTile)));
        bool over = false;
        await tester.runAsync(() async {
          (row.onTap! as Future<void> Function())().whenComplete(() => over = true);
        });
        return () => over;
      }

      final File pdf = File('${documents.path}/receipt_Xk9vQ2LmP4tR7sW1.pdf');
      void expectEnglish(String text) {
        expect(text, contains('Receipt - Order #'));
        expect(text, contains('Dec 14, 2026'));
        expectWords(text, ['Date', 'Type', 'Delivery', 'Status', 'Order Completed', 'Payment method', 'Cash on delivery', 'Customer', 'Item totals', 'Total paid', 'Thank you for your order!']);
        expect(text, contains('Spideli SA'));
        expect(text, isNot(contains('?')));
      }

      final bool Function() shareDone = await tap('${"Share".tr} ${"Receipt".tr} ${"(WhatsApp, email...)".tr}');
      await settle(() => shareDone() && !EasyLoading.isShow);
      expect(shared?['subject'], '${"Receipt".tr} ${"Order".tr} #Xk9vQ2LmP4tR7sW1');
      expect(shared?['paths'], [pdf.path]);
      expectEnglish(textOf(pdf.readAsBytesSync()));
      pdf.deleteSync();

      final String saved = '${"Receipt".tr} ${"saved".tr}';
      final bool Function() downloadDone = await tap('${"Download".tr} ${"Receipt".tr} (PDF)');
      await settle(() => downloadDone() && find.text(saved).evaluate().isNotEmpty);
      expectEnglish(textOf(pdf.readAsBytesSync()));
      expectArabicAgain();
      // The toast runs out on the real clock.
      await settle(() => !EasyLoading.isShow);
      await tester.pumpAndSettle();
    });

    test('an order in French: the French receipt it always was', () async {
      final OrderDetailsController c = await shopping();
      use(french);
      final ReceiptData Function() make = await OrderReceiptPdf.fromOrder(c);
      final String text = printed(make);

      // As it was made before: the receipt's texts written, then the PDF.
      expect(text, textOf(OrderReceiptPdf.build(make(), const [])));
      expect(text, contains('Téléphone: +237 600 000 000'));
      expect(text, contains('Reçu - Commande #'));
      expect(text, contains('déc. 14, 2026'));
      expectWords(text, ['Statut', 'Commande terminée', 'Mode de paiement', 'Paiement à la livraison', 'Client', 'Article', 'Qté', 'Prix unitaire', 'Total des articles', 'Frais de livraison', 'Total payé', 'Merci pour votre commande !']);
      expect(Get.locale, french);
    });

    test('a ride in Arabic: its own dates and labels in English, no "?"', () async {
      final CabOrderDetailsController c = ride();
      use(arabic);
      final String text = printed(await RideReceiptPdf.fromCabOrder(c));

      expect(text, contains('Spideli'));
      expect(text, contains('Ride #'));
      expect(text, contains('Dec 14, 2026 06:00 PM'));
      expect(text, contains('7.50 KM'));
      expectWords(text, [
        'Cab ride', 'Vehicle type', 'Sedan', 'Status', 'Order Completed', 'Payment method', 'Cash on delivery', 'Driver', 'Name', 'Kofi Mensah', 'Vehicle', 'Toyota Corolla', //
        'Plate number', 'LT 123 AB', 'Route', 'Pickup', 'Destination', 'Distance', 'Duration', 'Round trip', 'Yes', 'Return', 'Subtotal', 'Total paid',
      ]);
      expect(text, isNot(contains('?')));
      expectArabicAgain();
    });

    test('a ride in French after one in Arabic: its dates in French again', () async {
      final CabOrderDetailsController c = ride();
      use(arabic);
      printed(await RideReceiptPdf.fromCabOrder(c));
      use(french);
      final String text = printed(await RideReceiptPdf.fromCabOrder(c));

      expect(text, contains('déc. 14, 2026 06:00 PM'));
      expectWords(text, ['Course en taxi', 'Type de véhicule', 'Chauffeur', 'Nom', 'Véhicule', "Numéro d'immatriculation", 'Itinéraire', 'Ramassage', 'Durée', 'Aller-retour', 'Oui', 'Retour', 'Sous-total', 'Total payé']);
      expect(Get.locale, french);
    });

    RentalOrderDetailsController rental() => RentalOrderDetailsController()
      ..order.value = RentalOrderModel.fromJson({
        'id': 'Rt9vQ2LmP4tR7sW1',
        'status': 'Order Completed',
        'createdAt': Timestamp.fromDate(DateTime(2026, 12, 14, 9, 30)),
        'bookingDateTime': Timestamp.fromDate(DateTime(2026, 12, 15, 8)),
        'startTime': Timestamp.fromDate(DateTime(2026, 12, 15, 8, 10)),
        'endTime': Timestamp.fromDate(DateTime(2026, 12, 15, 12, 10)),
        'sourceLocationName': 'Akwa, Douala',
        'paymentMethod': 'cod',
        'subTotal': '8000',
        'discount': '0',
        'sectionId': 'rental',
        'driverId': 'd1',
        'driver': {'id': 'd1', 'firstName': 'Kofi', 'lastName': 'Mensah'},
        'rentalVehicleType': {'name': 'Sedan'},
        'rentalPackageModel': {'name': 'Half day', 'includedHours': '4', 'includedDistance': '40', 'baseFare': '8000', 'extraKmFare': '100', 'extraMinuteFare': '10'},
        'startKitoMetersReading': '1000',
        'endKitoMetersReading': '1030',
      })
      ..calculateTotalAmount();

    test('a car rental in Arabic: its own dates and labels in English, no "?"', () async {
      final RentalOrderDetailsController c = rental();
      use(arabic);
      final String text = printed(await RideReceiptPdf.fromRentalOrder(c), signature: signature);

      expect(text, contains('Receipt - Rental #'));
      expect(text, contains('Dec 15, 2026 08:00 AM'));
      expect(text, contains('Dec 15, 2026 12:10 PM'));
      expect(text, contains('4 Hr'));
      expectWords(text, [
        'Car rental', 'Status', 'Order Completed', 'Payment method', 'Cash on delivery', 'Driver', 'Name', 'Kofi Mensah', 'Rental Details', 'Pickup', 'Booking date', 'Start', 'End', //
        'Vehicle type', 'Sedan', 'Rental Package', 'Half day', 'Including Hours', 'Including', 'Extra', 'Subtotal', 'Total paid',
      ]);
      expect(text, contains('Spideli SA'));
      expect(text, isNot(contains('?')));
      expectArabicAgain();
    });

    test('a car rental in French: the French receipt it always was', () async {
      final RentalOrderDetailsController c = rental();
      use(french);
      final ReceiptData Function() make = await RideReceiptPdf.fromRentalOrder(c);
      final String text = printed(make);

      expect(text, textOf(OrderReceiptPdf.build(make(), const [])));
      expect(text, contains('déc. 15, 2026 08:00 AM'));
      expectWords(text, ['Location', 'Location de voiture', 'Chauffeur', 'Nom', 'Détails de la location', 'Ramassage', 'Date de réservation', 'Démarrer', 'Fin', 'Forfait de location', 'Heures incluses', 'Incluant', 'Supplément', 'Sous-total', 'Total payé']);
      expect(Get.locale, french);
    });

    test('an on-demand booking in Arabic: the booking date and labels in English, no "?"', () async {
      final OnDemandOrderDetailsController c = booking();
      use(arabic);
      final String text = printed(await OrderReceiptPdf.fromProviderOrder(c));

      expect(text, contains('Booking #'));
      expect(text, contains('Dec 16, 2026 03:00 PM'));
      expect(text, contains('Unit: Hourly'));
      expectWords(text, ['Booking date', 'Status', 'Order Completed', 'Payment method', 'Cash on delivery', 'Customer', 'Home painting', 'Item totals', 'Total paid']);
      expect(text, isNot(contains('?')));
      expectArabicAgain();
    });

    test('an on-demand booking in French: the French receipt it always was', () async {
      final OnDemandOrderDetailsController c = booking();
      use(french);
      final ReceiptData Function() make = await OrderReceiptPdf.fromProviderOrder(c);
      final String text = printed(make);

      expect(text, textOf(OrderReceiptPdf.build(make(), const [])));
      expect(text, contains('déc. 16, 2026 03:00 PM'));
      expectWords(text, ['Réservation', 'Date de réservation', 'Statut', 'Mode de paiement', 'Total des articles', 'Total payé']);
      expect(Get.locale, french);
    });
  });

  group('parcel receipt (ParcelReceiptPdf)', () {
    final ParcelOrderModel order = ParcelOrderModel.fromJson({
      'id': 'Pc9vQ2LmP4tR7sW1',
      'subTotal': '1000',
      'discount': '0',
      'trackingNumber': 'SPD-0001',
      'createdAt': Timestamp.fromDate(DateTime(2026, 12, 14, 9, 30)),
      'status': 'Order Placed',
      'payment_method': 'cod',
      'parcelWeight': '2 kg',
    });

    test('in Arabic: the labels in English, no "?", and the app in Arabic again after', () {
      use(arabic);
      final String text = textOf(ParcelReceiptPdf.build(order, xaf, const [], const [], null, null, signature: signature));

      expect(text, contains('Parcel receipt'));
      expect(text, contains('Dec 14, 2026'));
      expectWords(text, [
        'Order', 'Date', 'Status', 'Order Placed', 'Payment method', 'Cash on delivery', 'Sender', 'Receiver', 'Shipment', 'Type', 'Pickup', 'Delivery', //
        'Carrier', 'Spideli drivers', 'Weight', 'Total', 'Thank you for shipping with Spideli!',
      ]);
      expect(text, contains('Spideli SA'));
      expect(text, isNot(contains('?')));
      expectArabicAgain();
    });

    test('in French: the French receipt it always was', () {
      use(french);
      final String text = textOf(ParcelReceiptPdf.build(order, xaf, const [], const [], null, null));

      expect(text, contains('Reçu du colis'));
      expect(text, contains('déc. 14, 2026'));
      expectWords(text, ['Commande', 'Statut', 'Commande passée', 'Mode de paiement', 'Paiement à la livraison', 'Expéditeur', 'Destinataire', 'Expédition', 'Transporteur', 'Chauffeurs Spideli', 'Poids', "Merci d'expédier avec Spideli !"]);
      expect(Get.locale, french);
    });
  });
}

/// The app's documents directory (path_provider), a temporary one.
class _Documents extends PathProviderPlatform {
  _Documents(this.path);

  final String path;

  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}
