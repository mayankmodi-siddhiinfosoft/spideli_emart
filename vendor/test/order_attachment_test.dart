import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:vendor/lang/app_ar.dart';
import 'package:vendor/lang/app_en.dart';
import 'package:vendor/lang/app_fr.dart';
import 'package:vendor/models/order_model.dart';
import 'package:vendor/themes/ds/ds.dart';
import 'package:vendor/utils/order_attachment.dart';
import 'package:vendor/widget/order_attachment_view.dart';

const String _url = 'https://firebasestorage.googleapis.com/v0/b/spideli/o/order_attachments%2Fu1%2F1765114092082_ab12cd34.pdf?alt=media&token=t';

const Map<String, dynamic> _pdf = {'url': _url, 'name': 'Ordonnance.pdf', 'type': 'application/pdf', 'size': 482133, 'uploadedAt': '2026-12-07T13:28:12.082Z'};

/// Spec F52: the store sees the customer's Attached Document (a
/// prescription) on the order, before it accepts or rejects it.
void main() {
  test('the order brings its document; no store save writes it again', () {
    final OrderModel order = OrderModel.fromJson({'id': 'o1', 'status': 'Order Placed', 'attachment': _pdf});
    expect(order.attachment?.toJson(), _pdf);
    expect(order.toJson().containsKey('attachment'), isFalse);
    expect(OrderModel.fromJson({'id': 'o2'}).attachment, isNull);
    expect(OrderModel.fromJson({'id': 'o3', 'attachment': {'name': 'no link'}}).attachment, isNull);
  });

  test('shown on the new order before Accept and Reject, and at the top of its details', () {
    final String home = File('lib/app/Home_screen/home_screen.dart').readAsStringSync();
    final String card = home.substring(home.indexOf('Widget _orderCard('));
    final int tile = card.indexOf('OrderAttachmentTile(document: orderModel.attachment!)');
    expect(tile, greaterThan(card.indexOf('_StatusTrack(status: orderModel.status)')));
    expect(tile, lessThan(card.indexOf('child: actions ?? const SizedBox.shrink()')));
    final String details = File('lib/app/Home_screen/order_details_screen.dart').readAsStringSync();
    final String column = details.substring(details.indexOf('final List<Widget> primaryColumn = ['));
    expect(column.indexOf('OrderAttachmentTile(document: order.attachment!)'), lessThan(column.indexOf('child: customer')));
  });

  group('the document on the order', () {
    final Future<bool> Function(Uri url) realLaunch = OrderAttachmentOpener.launch;
    late List<Uri> launched;
    late bool opens;

    setUp(() {
      EasyLoading.instance.animationDuration = Duration.zero;
      launched = [];
      opens = true;
      OrderAttachmentOpener.launch = (Uri url) async {
        launched.add(url);
        return opens;
      };
    });

    tearDown(() {
      OrderAttachmentOpener.launch = realLaunch;
      Get.reset();
    });

    Future<void> pump(WidgetTester tester, Map<String, dynamic> json, {Locale locale = const Locale('en', 'US')}) => tester.pumpWidget(
      GetMaterialApp(
        theme: DsTheme.light(),
        translationsKeys: const {'en_US': enUS, 'fr_FR': trFR, 'ar_AR': lnAr},
        locale: locale,
        builder: EasyLoading.init(),
        home: Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: OrderAttachmentTile(document: OrderAttachment.fromJson(json)!))),
      ),
    );

    testWidgets('"Attached Document: Ordonnance.pdf · Open" opens the PDF', (tester) async {
      await pump(tester, _pdf);
      expect(find.text('Attached Document'), findsOneWidget);
      expect(find.text('Ordonnance.pdf'), findsOneWidget);
      await tester.tap(find.text('Open'));
      await tester.pump();
      expect(launched, [Uri.parse(_url)]);
      // A tap anywhere on it opens it too.
      await tester.tap(find.text('Ordonnance.pdf'));
      await tester.pump();
      expect(launched.length, 2);
    });

    testWidgets('a PDF the phone cannot open says so', (tester) async {
      opens = false;
      await pump(tester, _pdf);
      await tester.tap(find.text('Open'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text(OrderAttachmentRules.notOpenedMessage), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('a photo opens in the app, to zoom in', (tester) async {
      await pump(tester, {..._pdf, 'url': _url.replaceFirst('.pdf', '.jpg'), 'name': 'prescription.jpg', 'type': 'image/jpeg'});
      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(OrderAttachmentPhoto), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(launched, isEmpty);
      await tester.tap(find.byTooltip('Close'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.byType(OrderAttachmentPhoto), findsNothing);
    });

    testWidgets('in French', (tester) async {
      await pump(tester, _pdf, locale: const Locale('fr', 'FR'));
      expect(find.text('Document joint'), findsOneWidget);
      expect(find.text('Ouvrir'), findsOneWidget);
    });

    testWidgets('in Arabic', (tester) async {
      await pump(tester, _pdf, locale: const Locale('ar', 'AR'));
      expect(find.text('مستند مرفق'), findsOneWidget);
      expect(find.text('فتح'), findsOneWidget);
    });
  });

  test('its texts in English, French and Arabic', () {
    for (final String key in const [OrderAttachmentRules.title, OrderAttachmentRules.notOpenedMessage, OrderAttachmentRules.openKey]) {
      expect((enUS.containsKey(key), trFR.containsKey(key), lnAr.containsKey(key)), (true, true, true), reason: key);
    }
    expect((enUS[OrderAttachmentRules.openKey], trFR[OrderAttachmentRules.title], trFR[OrderAttachmentRules.openKey]), ('Open', 'Document joint', 'Ouvrir'));
  });
}
