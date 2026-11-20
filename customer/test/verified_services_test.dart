import 'package:customer/lang/app_en.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/cab_service_screens/widget/cab_ride_options_widgets.dart';
import 'package:customer/screen_ui/cab_service_screens/widget/service_verified.dart';
import 'package:customer/screen_ui/on_demand_service/my_booking_on_demand_screen.dart';
import 'package:customer/service/verified_self.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/widget/verified_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// The green "Verified" badge on the Cab, Intercity, Parcel, Rental and On
/// Demand screens (client point 111): which driver source decides
/// ([ServiceVerified.driver]), the wrapping / centred name with its badge
/// ([ServiceVerified.nameText]), the customer's own badge in the service
/// home headers ([SelfVerifiedBadge]) and the ride sheet's driver card
/// ([CabDriverIdentity.verified]).
void main() {
  group('ServiceVerified.driver: the fresh users/{driverId} first, the order snapshot until then', () {
    UserModel user(String? id, bool? verified) => UserModel(id: id, isDocumentVerify: verified);

    test('the fresh profile of this order\'s driver decides', () {
      expect(ServiceVerified.driver(fresh: user('d1', true), snapshot: user('d1', false), driverId: 'd1'), isTrue);
      expect(ServiceVerified.driver(fresh: user('d1', false), snapshot: user('d1', true), driverId: 'd1'), isFalse, reason: 'a revocation after accept wins over the frozen snapshot');
      expect(ServiceVerified.driver(fresh: user('d1', null), snapshot: user('d1', true), driverId: 'd1'), isFalse);
    });

    test('before the fresh profile arrives (empty UserModel / null): the snapshot', () {
      expect(ServiceVerified.driver(fresh: UserModel(), snapshot: user('d1', true), driverId: 'd1'), isTrue);
      expect(ServiceVerified.driver(fresh: UserModel(), snapshot: user('d1', false), driverId: 'd1'), isFalse);
      expect(ServiceVerified.driver(fresh: null, snapshot: user('d1', true), driverId: 'd1'), isTrue);
      expect(ServiceVerified.driver(fresh: user('  ', true), snapshot: user('d1', false), driverId: 'd1'), isFalse);
    });

    test('a fresh profile of another person is ignored', () {
      expect(ServiceVerified.driver(fresh: user('d2', true), snapshot: user('d1', false), driverId: 'd1'), isFalse);
      expect(ServiceVerified.driver(fresh: user('d2', false), snapshot: user('d1', true), driverId: 'd1'), isTrue);
    });

    test('without a driverId on the order, the snapshot\'s id names the driver', () {
      expect(ServiceVerified.driver(fresh: user('d1', true), snapshot: user('d1', false)), isTrue);
      expect(ServiceVerified.driver(fresh: user('d2', true), snapshot: user('d1', false)), isFalse);
      expect(ServiceVerified.driver(fresh: user('d1', true)), isTrue, reason: 'nothing names another driver');
    });

    test('nothing known: not verified', () {
      expect(ServiceVerified.driver(), isFalse);
      expect(ServiceVerified.driver(fresh: UserModel(), snapshot: UserModel()), isFalse);
      expect(ServiceVerified.driver(snapshot: UserModel.fromJson({'id': 'd1'})), isFalse, reason: 'an absent flag parses as false');
    });
  });

  Widget host(Widget child, {TextDirection direction = TextDirection.ltr}) => GetMaterialApp(
    debugShowCheckedModeBanner: false,
    theme: DsTheme.light(),
    translationsKeys: const {'en_US': enUS},
    locale: const Locale('en', 'US'),
    fallbackLocale: const Locale('en', 'US'),
    home: Directionality(
      textDirection: direction,
      child: Scaffold(body: Center(child: child)),
    ),
  );

  const String name = 'Awa Ndiaye';
  final Finder badgeIcon = find.byIcon(Icons.verified);

  group('ServiceVerified.nameText', () {
    testWidgets('not verified: the same plain Text as before', (tester) async {
      await tester.pumpWidget(host(ServiceVerified.nameText(name, verified: false, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis)));
      expect(badgeIcon, findsNothing);
      final Text text = tester.widget(find.text(name));
      expect(text.data, name);
      expect(text.textAlign, TextAlign.center);
      expect(text.maxLines, 2);
      expect(text.overflow, TextOverflow.ellipsis);
    });

    testWidgets('verified: the badge inside the same paragraph, after the name, style kept', (tester) async {
      const TextStyle style = TextStyle(fontSize: 20, color: Colors.white);
      await tester.pumpWidget(host(SizedBox(width: 300, child: ServiceVerified.nameText(name, verified: true, style: style, textAlign: TextAlign.center, maxLines: 2, size: 20, onDark: true))));
      expect(tester.takeException(), isNull);
      expect(badgeIcon, findsOneWidget);
      expect(find.descendant(of: find.byType(RichText), matching: badgeIcon), findsOneWidget);
      final Text text = tester.widget(find.textContaining(name));
      expect(text.data, isNull);
      expect(text.textSpan!.toPlainText(), startsWith(name));
      expect(text.style, style);
      expect(text.textAlign, TextAlign.center);
      expect(text.maxLines, 2);
      final VerifiedBadge badge = tester.widget(find.byType(VerifiedBadge));
      expect(badge.size, 20);
      expect(badge.onDark, isTrue);
    });

    testWidgets('a long name wraps and the badge stays inside the width', (tester) async {
      const String longName = 'Awa Ndiaye Mbarga Tchoupo Fotsing Nkengfack Abessolo';
      await tester.pumpWidget(host(SizedBox(key: const ValueKey('box'), width: 160, child: ServiceVerified.nameText(longName, verified: true))));
      expect(tester.takeException(), isNull);
      final Rect box = tester.getRect(find.byKey(const ValueKey('box')));
      final Rect badge = tester.getRect(badgeIcon);
      expect(badge.left, greaterThanOrEqualTo(box.left));
      expect(badge.right, lessThanOrEqualTo(box.right));
    });

    testWidgets('right to left: the badge ends the line on the left', (tester) async {
      await tester.pumpWidget(host(ServiceVerified.nameText(name, verified: true), direction: TextDirection.rtl));
      // The Icon renders as a RichText too: take the name's paragraph.
      final Rect paragraph = tester.getRect(find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().contains(name)));
      final Rect badge = tester.getRect(badgeIcon);
      expect(badge.left - paragraph.left, lessThan(paragraph.right - badge.right));
    });
  });

  group('SelfVerifiedBadge: the signed-in customer, live', () {
    tearDown(VerifiedSelf.reset);

    testWidgets('nothing (no gap) while not verified; the badge as soon as VerifiedSelf says so', (tester) async {
      VerifiedSelf.customer.value = false;
      await tester.pumpWidget(host(const SelfVerifiedBadge(size: 14, onDark: true)));
      expect(badgeIcon, findsNothing);
      expect(tester.getSize(find.byType(SelfVerifiedBadge)), Size.zero);

      VerifiedSelf.customer.value = true;
      await tester.pump();
      expect(badgeIcon, findsOneWidget);
      final VerifiedBadge badge = tester.widget(find.byType(VerifiedBadge));
      expect(badge.size, 14);
      expect(badge.onDark, isTrue);

      VerifiedSelf.customer.value = false;
      await tester.pump();
      expect(badgeIcon, findsNothing);
    });

    testWidgets('after the name in the header row', (tester) async {
      VerifiedSelf.customer.value = true;
      await tester.pumpWidget(
        host(
          const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: Text(name)),
              SelfVerifiedBadge(),
            ],
          ),
        ),
      );
      expect(tester.getRect(badgeIcon).left, greaterThanOrEqualTo(tester.getRect(find.text(name)).right));
    });
  });

  group('CabDriverIdentity.verified', () {
    Widget card({bool? verified}) => SizedBox(
      width: 360,
      child: verified == null
          ? const CabDriverIdentity(name: name, photoUrl: '', vehicle: null, rating: '4.5')
          : CabDriverIdentity(name: name, photoUrl: '', vehicle: null, rating: '4.5', verified: verified),
    );

    testWidgets('by default and when false: the name alone', (tester) async {
      await tester.pumpWidget(host(card()));
      expect(badgeIcon, findsNothing);
      expect(find.text(name), findsOneWidget);
      await tester.pumpWidget(host(card(verified: false)));
      expect(badgeIcon, findsNothing);
      expect(find.text(name), findsOneWidget);
    });

    testWidgets('verified: the badge after the driver name, before the rating', (tester) async {
      await tester.pumpWidget(host(card(verified: true)));
      expect(tester.takeException(), isNull);
      expect(badgeIcon, findsOneWidget);
      expect(find.textContaining(name), findsOneWidget);
      expect(tester.getRect(badgeIcon).right, lessThan(tester.getRect(find.byIcon(Icons.star_rounded)).left));
    });
  });

  group('BookingPersonValue: the booking list\'s Provider and Worker rows', () {
    testWidgets('not verified: the plain name, no badge', (tester) async {
      await tester.pumpWidget(host(const BookingPersonValue(name: name)));
      expect(find.text(name), findsOneWidget);
      expect(badgeIcon, findsNothing);
    });

    testWidgets('a worker known to be verified: the badge after the name at once', (tester) async {
      await tester.pumpWidget(host(const BookingPersonValue(name: name, verified: true)));
      expect(badgeIcon, findsOneWidget);
      expect(tester.getRect(badgeIcon).left, greaterThanOrEqualTo(tester.getRect(find.text(name)).right));
    });

    testWidgets('the provider: the name at once, the badge when the lookup says so', (tester) async {
      await tester.pumpWidget(host(BookingPersonValue(name: name, verifiedFuture: Future<bool>.delayed(const Duration(milliseconds: 10), () => true))));
      expect(find.text(name), findsOneWidget);
      expect(badgeIcon, findsNothing);
      await tester.pump(const Duration(milliseconds: 20));
      expect(badgeIcon, findsOneWidget);
    });

    testWidgets('a lookup that says no (or fails to false): no badge', (tester) async {
      await tester.pumpWidget(host(BookingPersonValue(name: name, verifiedFuture: Future<bool>.value(false))));
      await tester.pump();
      expect(badgeIcon, findsNothing);
    });

    testWidgets('a long name stays within the row\'s value width and keeps the badge visible', (tester) async {
      const String longName = 'Awa Ndiaye Mbarga Tchoupo Fotsing Nkengfack Abessolo Essomba';
      await tester.pumpWidget(host(const BookingPersonValue(name: longName, verified: true)));
      expect(tester.takeException(), isNull);
      final Rect value = tester.getRect(find.byType(BookingPersonValue));
      expect(value.width, lessThanOrEqualTo(180));
      final Rect badge = tester.getRect(badgeIcon);
      expect(badge.left, greaterThanOrEqualTo(value.left));
      expect(badge.right, lessThanOrEqualTo(value.right));
    });
  });
}
