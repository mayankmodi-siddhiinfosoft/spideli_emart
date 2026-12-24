import 'package:customer/models/banner_model.dart';
import 'package:customer/themes/ds/motion/ds_motion_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Client point 76 (APP-SPEC-F76-BANNER-NO-LINK): the admin's "No link"
/// saves `redirect_type` "" and `redirect_id` ""; older banners have no
/// `redirect_type`. Such a banner opens nothing, and its tile has no tap.
void main() {
  BannerModel banner(Map<String, dynamic> json) => BannerModel.fromJson({'id': 'b1', 'photo': 'https://x/b.png', ...json});

  test('no link, missing type, unknown type or empty id: opens nothing', () {
    expect(banner({'redirect_type': '', 'redirect_id': ''}).opensSomething, isFalse);
    expect(banner({}).opensSomething, isFalse);
    expect(banner({'redirect_type': 'coupon', 'redirect_id': 'c1'}).opensSomething, isFalse);
    expect(banner({'redirect_type': 'store', 'redirect_id': ''}).opensSomething, isFalse);
    expect(banner({'redirect_type': 'product', 'redirect_id': '  '}).opensSomething, isFalse);
    expect(banner({'redirect_type': 'external_link'}).opensSomething, isFalse);
  });

  test('a store, a product or a link with its id opens it', () {
    expect(banner({'redirect_type': 'store', 'redirect_id': 'v1'}).opensSomething, isTrue);
    expect(banner({'redirect_type': 'product', 'redirect_id': 'p1'}).opensSomething, isTrue);
    expect(banner({'redirect_type': 'external_link', 'redirect_id': 'https://spideli.com'}).opensSomething, isTrue);
  });

  testWidgets('a tile without a tap has no gesture: tapping it does nothing', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Center(child: DsPressable(child: SizedBox(width: 200, height: 100, key: ValueKey('tile'))))));
    expect(find.descendant(of: find.byType(DsPressable), matching: find.byType(GestureDetector)), findsNothing);
    await tester.tap(find.byKey(const ValueKey('tile')), warnIfMissed: false);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
