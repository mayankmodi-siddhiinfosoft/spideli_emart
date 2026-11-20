import 'package:driver/lang/app_ar.dart';
import 'package:driver/lang/app_de.dart';
import 'package:driver/lang/app_en.dart';
import 'package:driver/lang/app_fr.dart';
import 'package:driver/lang/app_hi.dart';
import 'package:driver/lang/app_ja.dart';
import 'package:driver/lang/app_pt.dart';
import 'package:driver/lang/app_ru.dart';
import 'package:driver/lang/app_zh.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/utils/verified_rules.dart';
import 'package:driver/widget/verified_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// The green "Verified" badge after a verified person's name (client point
/// 111, APP-SPEC-111-VERIFIED-BADGE.md): who is verified ([VerifiedRules]),
/// and how [VerifiedBadge] / [VerifiedName] / [VerifiedBadge.span] sit next
/// to the name.
void main() {
  group('who is verified', () {
    test('customer: Finance KYC approved, or a level other than "none"', () {
      expect(VerifiedRules.customer(kycStatus: 'approved'), isTrue);
      expect(VerifiedRules.customer(kycStatus: 'APPROVED'), isTrue);
      expect(VerifiedRules.customer(kycStatus: ' approved '), isTrue);
      expect(VerifiedRules.customer(kycLevel: 'basic'), isTrue);
      expect(VerifiedRules.customer(kycLevel: 'full'), isTrue);
      expect(VerifiedRules.customer(kycLevel: 'business'), isTrue);
      expect(VerifiedRules.customer(kycLevel: 'none'), isFalse);
      expect(VerifiedRules.customer(kycLevel: 'NONE'), isFalse);
      expect(VerifiedRules.customer(kycLevel: ''), isFalse);
      expect(VerifiedRules.customer(kycLevel: '  '), isFalse);
      expect(VerifiedRules.customer(kycStatus: null, kycLevel: null), isFalse);
      expect(VerifiedRules.customer(), isFalse);
      expect(VerifiedRules.customer(kycStatus: 'rejected', kycLevel: ''), isFalse);
      expect(VerifiedRules.customer(kycStatus: 'submitted'), isFalse);
    });

    test('customer, from a users document', () {
      expect(VerifiedRules.customerOf({'kycStatus': 'approved', 'kycLevel': 'basic'}), isTrue);
      expect(VerifiedRules.customerOf({'isDocumentVerify': true}), isFalse, reason: 'never isDocumentVerify');
      expect(VerifiedRules.customerOf({'accountType': 'business'}), isFalse, reason: 'a business account alone is not KYC');
      expect(VerifiedRules.customerOf({}), isFalse);
      expect(VerifiedRules.customerOf(null), isFalse);
    });

    test('documents: only a real true', () {
      expect(VerifiedRules.documents(true), isTrue);
      expect(VerifiedRules.documents(false), isFalse);
      expect(VerifiedRules.documents(null), isFalse);
      expect(VerifiedRules.documents('true'), isFalse);
      expect(VerifiedRules.documents(1), isFalse);
    });

    test('store: its own flag; the owner only when the store holds none', () {
      expect(VerifiedRules.store(storeFlag: true), isTrue);
      expect(VerifiedRules.store(storeFlag: true, ownerFlag: false), isTrue);
      expect(VerifiedRules.store(storeFlag: false), isFalse);
      expect(VerifiedRules.store(storeFlag: false, ownerFlag: true), isFalse, reason: 'the store flag wins');
      expect(VerifiedRules.store(ownerFlag: true), isTrue);
      expect(VerifiedRules.store(ownerFlag: false), isFalse);
      expect(VerifiedRules.store(), isFalse);
      expect(VerifiedRules.store(storeFlag: 'true', ownerFlag: false), isFalse);
      expect(VerifiedRules.storeDecides(true), isTrue);
      expect(VerifiedRules.storeDecides(false), isTrue);
      expect(VerifiedRules.storeDecides(null), isFalse);
      expect(VerifiedRules.storeDecides('true'), isFalse);
    });
  });

  test('"Verified" (tooltip and screen-reader label) is translated in every language of the app', () {
    for (final MapEntry<String, Map<String, String>> map in {'en': enUS, 'ar': lnAr, 'de': deGR, 'fr': trFR, 'hi': hiIN, 'ja': jaJP, 'pt': ptPO, 'ru': ruRU, 'zh': zhCH}.entries) {
      expect(map.value['Verified']?.trim(), isNotEmpty, reason: map.key);
      if (map.key != 'en') expect(map.value['Verified'], isNot('Verified'), reason: map.key);
    }
  });

  Widget host(Widget child) => GetMaterialApp(
    debugShowCheckedModeBanner: false,
    theme: DsTheme.light(),
    translationsKeys: const {'en_US': enUS, 'fr_FR': trFR},
    locale: const Locale('en', 'US'),
    fallbackLocale: const Locale('en', 'US'),
    home: Scaffold(body: Center(child: child)),
  );

  const String name = 'Awa Ndiaye';
  const String longName = 'Awa Ndiaye Mbarga Tchoupo Fotsing Nkengfack Abessolo';
  final Finder badgeIcon = find.byIcon(Icons.verified);

  group('the badge next to a name', () {
    testWidgets('not verified: the name exactly as it was, nothing added', (tester) async {
      const Text text = Text(name);
      await tester.pumpWidget(host(const VerifiedName(verified: false, child: text)));
      expect(badgeIcon, findsNothing);
      expect(find.byKey(const ValueKey('verified-badge')), findsNothing);
      expect(find.descendant(of: find.byType(VerifiedName), matching: find.byType(Row)), findsNothing);
      Widget? built;
      tester.element(find.byType(VerifiedName)).visitChildElements((child) => built = child.widget);
      expect(identical(built, text), isTrue, reason: 'the same widget tree as the name alone');
    });

    testWidgets('verified: one green badge right after the name', (tester) async {
      await tester.pumpWidget(host(const VerifiedName(verified: true, child: Text(name))));
      expect(badgeIcon, findsOneWidget);
      expect(find.byKey(const ValueKey('verified-badge')), findsOneWidget);
      final Icon icon = tester.widget(badgeIcon);
      expect(icon.color, const Color(0xFF0FBF00));
      expect(VerifiedBadge.color, const Color(0xFF0FBF00));
      expect(icon.size, 16);
      expect(tester.getRect(badgeIcon).left, greaterThanOrEqualTo(tester.getRect(find.text(name)).right));
    });

    testWidgets('a long name shrinks with its ellipsis and the badge stays whole', (tester) async {
      await tester.pumpWidget(host(const SizedBox(key: ValueKey('box'), width: 200, child: VerifiedName(verified: true, child: Text(longName, maxLines: 1, overflow: TextOverflow.ellipsis)))));
      expect(tester.takeException(), isNull);
      final Rect box = tester.getRect(find.byKey(const ValueKey('box')));
      final Rect badge = tester.getRect(badgeIcon);
      expect(box.width, 200);
      expect(badge.width, 16);
      expect(badge.left, greaterThanOrEqualTo(box.left));
      expect(badge.right, lessThanOrEqualTo(box.right));
      expect(tester.renderObject<RenderParagraph>(find.text(longName)).didExceedMaxLines, isTrue);
    });

    testWidgets('a long name capped at two lines (the profile heroes): the ellipsis never takes the badge', (tester) async {
      const String twoLines = '$longName $longName';
      await tester.pumpWidget(
        host(
          const SizedBox(
            key: ValueKey('box'),
            width: 200,
            child: VerifiedName(verified: true, size: 18, onDark: true, child: Text(twoLines, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 18))),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(tester.renderObject<RenderParagraph>(find.text(twoLines)).didExceedMaxLines, isTrue);
      final Rect box = tester.getRect(find.byKey(const ValueKey('box')));
      final Rect badge = tester.getRect(find.byKey(const ValueKey('verified-badge')));
      expect(badge.width, 18);
      expect(badge.left, greaterThanOrEqualTo(box.left));
      expect(badge.right, lessThanOrEqualTo(box.right));
      expect(badge.top, greaterThanOrEqualTo(box.top));
      expect(badge.bottom, lessThanOrEqualTo(box.bottom));
      expect(badge.left, greaterThanOrEqualTo(tester.getRect(find.text(twoLines)).right));
    });

    testWidgets('right to left (Arabic): after the name in reading order, so on its left', (tester) async {
      await tester.pumpWidget(host(const Directionality(textDirection: TextDirection.rtl, child: VerifiedName(verified: true, child: Text(name)))));
      expect(tester.getRect(badgeIcon).right, lessThanOrEqualTo(tester.getRect(find.text(name)).left));
    });

    testWidgets('screen readers and the tooltip say "Verified"', (tester) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      await tester.pumpWidget(host(const VerifiedBadge()));
      expect(find.bySemanticsLabel('Verified'), findsOneWidget);
      expect(tester.widget<Tooltip>(find.byKey(const ValueKey('verified-badge'))).message, 'Verified');
      semantics.dispose();
    });

    testWidgets('on a dark background the icon sits on a white disc', (tester) async {
      bool isDisc(Widget w) => w is DecoratedBox && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).shape == BoxShape.circle && (w.decoration as BoxDecoration).color == Colors.white;
      await tester.pumpWidget(host(const VerifiedBadge(size: 20, onDark: true)));
      final Finder disc = find.descendant(of: find.byType(VerifiedBadge), matching: find.byWidgetPredicate(isDisc));
      expect(disc, findsOneWidget);
      expect(tester.getSize(disc), const Size(20, 20));
      expect(find.descendant(of: disc, matching: badgeIcon), findsOneWidget);
      expect(tester.widget<Icon>(badgeIcon).size, closeTo(17.2, 0.001));
      expect(tester.widget<Icon>(badgeIcon).color, const Color(0xFF0FBF00));

      await tester.pumpWidget(host(const VerifiedBadge(size: 20)));
      expect(find.descendant(of: find.byType(VerifiedBadge), matching: find.byWidgetPredicate(isDisc)), findsNothing);
      expect(tester.widget<Icon>(badgeIcon).size, 20);
    });

    testWidgets('inside a Text.rich, after the name', (tester) async {
      await tester.pumpWidget(host(Text.rich(TextSpan(children: [const TextSpan(text: name), VerifiedBadge.span(size: 18)]), maxLines: 2, textAlign: TextAlign.center)));
      expect(tester.takeException(), isNull);
      expect(badgeIcon, findsOneWidget);
      expect(tester.widget<Icon>(badgeIcon).size, 18);
      expect(tester.widget<Icon>(badgeIcon).color, const Color(0xFF0FBF00));
    });
  });
}
