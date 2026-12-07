import 'package:customer/lang/app_en.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/cab_service_screens/widget/cab_ride_options_widgets.dart';
import 'package:customer/screen_ui/cab_service_screens/widget/service_verified.dart';
import 'package:customer/screen_ui/on_demand_service/my_booking_on_demand_screen.dart';
import 'package:customer/service/verified_self.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/account_status.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// The green "Verified" badge on the Cab, Intercity, Parcel, Rental and On
/// Demand screens (client point 111): which driver source decides
/// ([ServiceVerified.driver]), the wrapping / centred name with its badge
/// ([ServiceVerified.nameText]), the customer's own badge in the service
/// home headers ([SelfVerifiedBadge]) and the ride sheet's driver card
/// ([CabDriverIdentity.mark]).
void main() {
  group('ServiceVerified.driver: the server read and the fresh users/{driverId}; never the order snapshot', () {
    UserModel user(String? id, bool? verified) => UserModel(id: id, isDocumentVerify: verified);
    const AccountMark none = AccountMark.none;
    const AccountMark green = AccountMark.verified;
    const AccountMark grey = AccountMark.unverified;
    const AccountMark black = AccountMark.deleted;

    test('the fresh profile of this order\'s driver decides: green or grey', () {
      expect(ServiceVerified.driver(fresh: user('d1', true), snapshot: user('d1', false), driverId: 'd1'), green);
      expect(ServiceVerified.driver(fresh: user('d1', false), snapshot: user('d1', true), driverId: 'd1', looked: green), grey, reason: 'a revocation shows live');
      expect(ServiceVerified.driver(fresh: user('d1', null), snapshot: user('d1', true), driverId: 'd1'), grey);
    });

    test('before the fresh profile arrives: the server read, nothing while it runs (never the frozen snapshot)', () {
      expect(ServiceVerified.driver(fresh: UserModel(), snapshot: user('d1', true), driverId: 'd1'), none);
      expect(ServiceVerified.driver(fresh: null, snapshot: user('d1', true), driverId: 'd1', looked: grey), grey);
      expect(ServiceVerified.driver(fresh: user('  ', true), snapshot: user('d1', false), driverId: 'd1', looked: green), green);
    });

    test('a deleted account wins over everything', () {
      expect(ServiceVerified.driver(fresh: user('d1', true), driverId: 'd1', looked: black), black);
      expect(ServiceVerified.driver(snapshot: user('d1', true), looked: black), black);
    });

    test('a fresh profile of another person is ignored', () {
      expect(ServiceVerified.driver(fresh: user('d2', true), snapshot: user('d1', false), driverId: 'd1'), none);
      expect(ServiceVerified.driver(fresh: user('d2', true), snapshot: user('d1', false), driverId: 'd1', looked: grey), grey);
    });

    test('without a driverId on the order, the snapshot\'s id names the driver', () {
      expect(ServiceVerified.driver(fresh: user('d1', true), snapshot: user('d1', false)), green);
      expect(ServiceVerified.driver(fresh: user('d2', true), snapshot: user('d1', false)), none);
      expect(ServiceVerified.driver(fresh: user('d1', true)), green, reason: 'nothing names another driver');
      expect(ServiceVerified.driverIdOf(snapshot: user('d1', null)), 'd1');
      expect(ServiceVerified.driverIdOf(snapshot: user('d1', null), driverId: ' d2 '), 'd2');
    });

    test('nothing known: no badge', () {
      expect(ServiceVerified.driver(), none);
      expect(ServiceVerified.driver(fresh: UserModel(), snapshot: UserModel()), none);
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
    testWidgets('no mark (loading, offline): the same plain Text as before', (tester) async {
      await tester.pumpWidget(host(ServiceVerified.nameText(name, mark: AccountMark.none, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis)));
      expect(badgeIcon, findsNothing);
      final Text text = tester.widget(find.text(name));
      expect(text.data, name);
      expect(text.textAlign, TextAlign.center);
      expect(text.maxLines, 2);
      expect(text.overflow, TextOverflow.ellipsis);
    });

    testWidgets('verified: the badge inside the same paragraph, after the name, style kept', (tester) async {
      const TextStyle style = TextStyle(fontSize: 20, color: Colors.white);
      await tester.pumpWidget(host(SizedBox(width: 300, child: ServiceVerified.nameText(name, mark: AccountMark.verified, style: style, textAlign: TextAlign.center, maxLines: 2, size: 20, onDark: true))));
      expect(tester.takeException(), isNull);
      expect(badgeIcon, findsOneWidget);
      expect(find.descendant(of: find.byType(RichText), matching: badgeIcon), findsOneWidget);
      final Text text = tester.widget(find.textContaining(name));
      expect(text.data, isNull);
      expect(text.textSpan!.toPlainText(), startsWith(name));
      expect(text.style, style);
      expect(text.textAlign, TextAlign.center);
      expect(text.maxLines, 2);
      final AccountBadge badge = tester.widget(find.byType(AccountBadge));
      expect(badge.size, 20);
      expect(badge.onDark, isTrue);
    });

    testWidgets('grey and black: the same paragraph, their own badge', (tester) async {
      await tester.pumpWidget(host(ServiceVerified.nameText(name, mark: AccountMark.unverified)));
      expect(find.byKey(const ValueKey('unverified-badge')), findsOneWidget);
      await tester.pumpWidget(host(ServiceVerified.nameText(name, mark: AccountMark.deleted)));
      expect(find.byKey(const ValueKey('deleted-badge')), findsOneWidget);
      expect(find.byIcon(Icons.cancel), findsOneWidget);
    });

    testWidgets('a long name wraps and the badge stays inside the width', (tester) async {
      const String longName = 'Awa Ndiaye Mbarga Tchoupo Fotsing Nkengfack Abessolo';
      await tester.pumpWidget(host(SizedBox(key: const ValueKey('box'), width: 160, child: ServiceVerified.nameText(longName, mark: AccountMark.verified))));
      expect(tester.takeException(), isNull);
      final Rect box = tester.getRect(find.byKey(const ValueKey('box')));
      final Rect badge = tester.getRect(badgeIcon);
      expect(badge.left, greaterThanOrEqualTo(box.left));
      expect(badge.right, lessThanOrEqualTo(box.right));
    });

    testWidgets('right to left: the badge ends the line on the left', (tester) async {
      await tester.pumpWidget(host(ServiceVerified.nameText(name, mark: AccountMark.verified), direction: TextDirection.rtl));
      // The Icon renders as a RichText too: take the name's paragraph.
      final Rect paragraph = tester.getRect(find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().contains(name)));
      final Rect badge = tester.getRect(badgeIcon);
      expect(badge.left - paragraph.left, lessThan(paragraph.right - badge.right));
    });
  });

  group('SelfVerifiedBadge: the signed-in customer, live', () {
    tearDown(VerifiedSelf.reset);

    testWidgets('nothing (no gap) until loaded; grey while not verified; green as soon as VerifiedSelf says so', (tester) async {
      VerifiedSelf.mark.value = AccountMark.none;
      await tester.pumpWidget(host(const SelfVerifiedBadge(size: 14, onDark: true)));
      expect(badgeIcon, findsNothing);
      expect(tester.getSize(find.byType(SelfVerifiedBadge)), Size.zero);

      VerifiedSelf.mark.value = AccountMark.unverified;
      await tester.pump();
      expect(find.byKey(const ValueKey('unverified-badge')), findsOneWidget);

      VerifiedSelf.mark.value = AccountMark.verified;
      await tester.pump();
      expect(find.byKey(const ValueKey('verified-badge')), findsOneWidget);
      final AccountBadge badge = tester.widget(find.byType(AccountBadge));
      expect(badge.size, 14);
      expect(badge.onDark, isTrue);

      VerifiedSelf.mark.value = AccountMark.none;
      await tester.pump();
      expect(badgeIcon, findsNothing);
    });

    testWidgets('after the name in the header row', (tester) async {
      VerifiedSelf.mark.value = AccountMark.verified;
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

  group('CabDriverIdentity.mark', () {
    Widget card({AccountMark? mark}) => SizedBox(
      width: 360,
      child: mark == null
          ? const CabDriverIdentity(name: name, photoUrl: '', vehicle: null, rating: '4.5')
          : CabDriverIdentity(name: name, photoUrl: '', vehicle: null, rating: '4.5', mark: mark),
    );

    testWidgets('by default and for none: the name alone', (tester) async {
      await tester.pumpWidget(host(card()));
      expect(badgeIcon, findsNothing);
      expect(find.text(name), findsOneWidget);
      await tester.pumpWidget(host(card(mark: AccountMark.none)));
      expect(badgeIcon, findsNothing);
      expect(find.text(name), findsOneWidget);
    });

    testWidgets('verified: the badge after the driver name, before the rating', (tester) async {
      await tester.pumpWidget(host(card(mark: AccountMark.verified)));
      expect(tester.takeException(), isNull);
      expect(badgeIcon, findsOneWidget);
      expect(find.textContaining(name), findsOneWidget);
      expect(tester.getRect(badgeIcon).right, lessThan(tester.getRect(find.byIcon(Icons.star_rounded)).left));
    });
  });

  group('BookingPersonValue: the booking list\'s Provider and Worker rows', () {
    testWidgets('no mark: the plain name, no badge', (tester) async {
      await tester.pumpWidget(host(const BookingPersonValue(name: name)));
      expect(find.text(name), findsOneWidget);
      expect(badgeIcon, findsNothing);
    });

    testWidgets('a worker known to be verified: the badge after the name at once', (tester) async {
      await tester.pumpWidget(host(const BookingPersonValue(name: name, mark: AccountMark.verified)));
      expect(badgeIcon, findsOneWidget);
      expect(tester.getRect(badgeIcon).left, greaterThanOrEqualTo(tester.getRect(find.text(name)).right));
    });

    testWidgets('the provider: the name at once, the badge when the lookup says so', (tester) async {
      await tester.pumpWidget(host(BookingPersonValue(name: name, markFuture: Future<AccountMark>.delayed(const Duration(milliseconds: 10), () => AccountMark.unverified))));
      expect(find.text(name), findsOneWidget);
      expect(badgeIcon, findsNothing, reason: 'nothing while loading');
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.byKey(const ValueKey('unverified-badge')), findsOneWidget);
    });

    testWidgets('a lookup that could not read (none): no badge', (tester) async {
      await tester.pumpWidget(host(BookingPersonValue(name: name, markFuture: Future<AccountMark>.value(AccountMark.none))));
      await tester.pump();
      expect(badgeIcon, findsNothing);
    });

    testWidgets('a deleted provider: black after the kept name; no name kept: "Deleted account"', (tester) async {
      await tester.pumpWidget(host(BookingPersonValue(name: name, markFuture: Future<AccountMark>.value(AccountMark.deleted))));
      await tester.pump();
      expect(find.text(name), findsOneWidget);
      expect(find.byKey(const ValueKey('deleted-badge')), findsOneWidget);
      await tester.pumpWidget(host(BookingPersonValue(name: '', markFuture: Future<AccountMark>.value(AccountMark.deleted))));
      await tester.pump();
      expect(find.text('Deleted account'), findsOneWidget);
    });

    testWidgets('a long name stays within the row\'s value width and keeps the badge visible', (tester) async {
      const String longName = 'Awa Ndiaye Mbarga Tchoupo Fotsing Nkengfack Abessolo Essomba';
      await tester.pumpWidget(host(const BookingPersonValue(name: longName, mark: AccountMark.verified)));
      expect(tester.takeException(), isNull);
      final Rect value = tester.getRect(find.byType(BookingPersonValue));
      expect(value.width, lessThanOrEqualTo(180));
      final Rect badge = tester.getRect(badgeIcon);
      expect(badge.left, greaterThanOrEqualTo(value.left));
      expect(badge.right, lessThanOrEqualTo(value.right));
    });
  });
}
