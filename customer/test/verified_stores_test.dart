import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/models/order_pod.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/screen_ui/multi_vendor_service/home_screen/widgets/store_widgets.dart';
import 'package:customer/screen_ui/multi_vendor_service/verified_names.dart';
import 'package:customer/screen_ui/subscriptions/subscription_ui.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/verified_lookup.dart';
import 'package:customer/service/verified_self.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/widget/pod_info_view.dart';
import 'package:customer/widget/verified_badge.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// [real], counting the documents read (one `collection()` call per read).
class _CountingDb extends Fake implements FirebaseFirestore {
  _CountingDb(this.real);

  final FakeFirebaseFirestore real;
  final List<String> reads = [];

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) {
    reads.add(path);
    return real.collection(path);
  }
}

/// Client point 111 on the Customer app's multi-vendor side: the store badge
/// helpers (store cards, orders and bookings read live, subscriptions), the
/// chat-type -> rule mapping of the chat header and inbox, the own-name badge
/// of the home headers and the POD delivery man.
void main() {
  late FakeFirebaseFirestore real;
  late _CountingDb db;

  setUp(() {
    real = FakeFirebaseFirestore();
    db = _CountingDb(real);
    FireStoreUtils.fireStore = db;
    VerifiedLookup.reset();
    VerifiedSelf.reset();
    Constant.userModel = null;
  });

  tearDown(() {
    VerifiedSelf.reset();
    VerifiedLookup.reset();
    Constant.userModel = null;
  });

  group('ChatVerified.peerOf: the rule follows the chat type', () {
    test('driver, store, provider, worker; anything else is none', () {
      expect(ChatVerified.peerOf(Constant.userRoleDriver), ChatPeer.driver);
      expect(ChatVerified.peerOf(Constant.userRoleVendor), ChatPeer.store);
      expect(ChatVerified.peerOf('store'), ChatPeer.store);
      expect(ChatVerified.peerOf('restaurant'), ChatPeer.store);
      expect(ChatVerified.peerOf(' Vendor '), ChatPeer.store);
      expect(ChatVerified.peerOf(Constant.userRoleProvider), ChatPeer.provider);
      expect(ChatVerified.peerOf(Constant.userRoleWorker), ChatPeer.worker);
      expect(ChatVerified.peerOf('DRIVER'), ChatPeer.driver);
      expect(ChatVerified.peerOf(Constant.userRoleCustomer), ChatPeer.none);
      expect(ChatVerified.peerOf(''), ChatPeer.none);
      expect(ChatVerified.peerOf(null), ChatPeer.none);
    });
  });

  group('ChatVerified.lookup', () {
    test('a driver and a provider: users.isDocumentVerify', () async {
      await real.collection('users').doc('d1').set({'isDocumentVerify': true});
      await real.collection('users').doc('d2').set({'isDocumentVerify': false, 'kycStatus': 'approved'});
      await real.collection('users').doc('p1').set({'isDocumentVerify': true});
      expect(await ChatVerified.lookup(chatType: Constant.userRoleDriver, receivedId: 'd1'), isTrue);
      expect(await ChatVerified.lookup(chatType: Constant.userRoleDriver, receivedId: 'd2'), isFalse, reason: 'a KYC approval is the customer rule, not the driver one');
      expect(await ChatVerified.lookup(chatType: Constant.userRoleProvider, receivedId: 'p1'), isTrue);
      expect(db.reads, ['users', 'users', 'users']);
    });

    test('a worker: providers_workers.isDocumentVerify, never its users document', () async {
      await real.collection('providers_workers').doc('w1').set({'isDocumentVerify': true});
      await real.collection('users').doc('w2').set({'isDocumentVerify': true});
      expect(await ChatVerified.lookup(chatType: Constant.userRoleWorker, receivedId: 'w1'), isTrue);
      expect(await ChatVerified.lookup(chatType: Constant.userRoleWorker, receivedId: 'w2'), isFalse);
      expect(db.reads, ['providers_workers', 'providers_workers']);
    });

    test('a store: its own flag first, the owner only when the store holds none', () async {
      await real.collection('vendors').doc('s1').set({'author': 'o1', 'isDocumentVerify': false});
      await real.collection('vendors').doc('s2').set({'author': 'o1'});
      await real.collection('users').doc('o1').set({'isDocumentVerify': true});
      expect(await ChatVerified.lookup(chatType: Constant.userRoleVendor, receivedId: 'o1', storeId: 's1'), isFalse, reason: 'the store flag wins');
      expect(await ChatVerified.lookup(chatType: Constant.userRoleVendor, receivedId: 'o1', storeId: 's2'), isTrue, reason: 'older store: the owner');
      VerifiedLookup.reset();
      db.reads.clear();
      expect(await ChatVerified.lookup(chatType: Constant.userRoleVendor, receivedId: 'o1'), isTrue, reason: 'no store id: the owner');
      expect(db.reads, ['users']);
    });

    test('the receiver already read decides a driver / provider / worker without a read, never a store', () async {
      final UserModel verified = UserModel(id: 'x', isDocumentVerify: true);
      final UserModel not = UserModel(id: 'x', isDocumentVerify: false);
      expect(await ChatVerified.lookup(chatType: Constant.userRoleDriver, receivedId: 'x', receiver: verified), isTrue);
      expect(await ChatVerified.lookup(chatType: Constant.userRoleProvider, receivedId: 'x', receiver: not), isFalse);
      expect(await ChatVerified.lookup(chatType: Constant.userRoleWorker, receivedId: 'x', receiver: verified), isTrue);
      expect(db.reads, isEmpty);
      await real.collection('vendors').doc('s1').set({'author': 'x', 'isDocumentVerify': false});
      expect(await ChatVerified.lookup(chatType: Constant.userRoleVendor, receivedId: 'x', storeId: 's1', receiver: verified), isFalse, reason: 'the store rule, not the owner profile');
      expect(await ChatVerified.lookup(chatType: Constant.userRoleCustomer, receivedId: 'x', receiver: verified), isFalse);
    });

    test('another chat or no id: never verified, no read', () async {
      expect(await ChatVerified.lookup(chatType: Constant.userRoleCustomer, receivedId: 'c1'), isFalse);
      expect(await ChatVerified.lookup(chatType: 'support', receivedId: 'c1'), isFalse);
      expect(await ChatVerified.lookup(chatType: Constant.userRoleDriver, receivedId: ''), isFalse);
      expect(await ChatVerified.lookup(chatType: Constant.userRoleWorker), isFalse);
      expect(await ChatVerified.lookup(chatType: Constant.userRoleVendor, receivedId: ' ', storeId: ''), isFalse);
      expect(db.reads, isEmpty);
    });
  });

  group('verifiedStoreOf: an order or booking store is read live', () {
    test('by vendorID, never trusting the checkout snapshot', () async {
      await real.collection('vendors').doc('s1').set({'author': 'o1', 'isDocumentVerify': false});
      final VendorModel snapshot = VendorModel(id: 's1', author: 'o1')..isDocumentVerify = true;
      expect(await verifiedStoreOf(vendorId: 's1', snapshot: snapshot), isFalse);
      expect(db.reads, ['vendors']);
    });

    test('without a vendorID: the snapshot id; without both: false', () async {
      await real.collection('vendors').doc('s2').set({'author': 'o2', 'isDocumentVerify': true});
      expect(await verifiedStoreOf(vendorId: ' ', snapshot: VendorModel(id: 's2')), isTrue);
      expect(await verifiedStoreOf(vendorId: null, snapshot: null), isFalse);
      expect(await verifiedStoreOf(vendorId: 'missing'), isFalse);
    });
  });

  group('podDeliveryManVerified', () {
    OrderPod? pod(String? id) => OrderPod.tryParse({
      'method': 'otp',
      'status': 'verified',
      if (id != null) 'deliveredBy': {'id': id, 'name': 'Ravi Kumar'},
    });

    test('only the order\'s own verified driver', () {
      expect(podDeliveryManVerified(pod: pod('drv-1'), driver: UserModel(id: 'drv-1', isDocumentVerify: true)), isTrue);
      expect(podDeliveryManVerified(pod: pod('drv-1'), driver: UserModel(id: 'drv-1', isDocumentVerify: false)), isFalse);
      expect(podDeliveryManVerified(pod: pod('drv-1'), driver: UserModel(id: 'drv-2', isDocumentVerify: true)), isFalse, reason: 'someone else delivered');
      expect(podDeliveryManVerified(pod: pod(null), driver: UserModel(id: 'drv-1', isDocumentVerify: true)), isFalse);
      expect(podDeliveryManVerified(pod: pod(''), driver: UserModel(id: '', isDocumentVerify: true)), isFalse);
      expect(podDeliveryManVerified(pod: pod('drv-1'), driver: null), isFalse);
      expect(podDeliveryManVerified(pod: null, driver: UserModel(id: 'drv-1', isDocumentVerify: true)), isFalse);
    });
  });

  group('widgets', () {
    Widget host(Widget child) => GetMaterialApp(
      debugShowCheckedModeBanner: false,
      theme: DsTheme.light(),
      translationsKeys: const {'en_US': enUS},
      locale: const Locale('en', 'US'),
      home: Scaffold(body: Center(child: SizedBox(width: 320, child: child))),
    );

    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    final Finder badge = find.byIcon(Icons.verified);

    testWidgets('VerifiedRichName: not verified is the same Text as before; verified ends with the badge', (tester) async {
      const TextStyle style = TextStyle(fontSize: 22);
      await tester.pumpWidget(host(const VerifiedRichName(name: 'Chez Awa', verified: false, maxLines: 2, overflow: TextOverflow.ellipsis, style: style)));
      final Text plain = tester.widget<Text>(find.text('Chez Awa'));
      expect(plain.data, 'Chez Awa');
      expect(plain.maxLines, 2);
      expect(plain.overflow, TextOverflow.ellipsis);
      expect(plain.style, style);
      expect(badge, findsNothing);

      // No line cap: one Text.rich ending with the badge.
      await tester.pumpWidget(host(const VerifiedRichName(name: 'Chez Awa', verified: true, style: style, size: 20)));
      final Text rich = tester.widget<Text>(find.byType(Text).first);
      expect(rich.data, isNull);
      expect(rich.textSpan!.toPlainText(), startsWith('Chez Awa'));
      expect(rich.style, style);
      expect(badge, findsOneWidget);
      expect(tester.widget<Icon>(badge).size, 20);

      // A line cap: the name keeps its own Text (lines, ellipsis, style), the badge after it.
      await tester.pumpWidget(host(const VerifiedRichName(name: 'Chez Awa', verified: true, maxLines: 2, overflow: TextOverflow.ellipsis, style: style, size: 20)));
      final Text capped = tester.widget<Text>(find.text('Chez Awa'));
      expect(capped.maxLines, 2);
      expect(capped.overflow, TextOverflow.ellipsis);
      expect(capped.style, style);
      expect(find.byType(VerifiedName), findsOneWidget);
      expect(badge, findsOneWidget);
      expect(tester.widget<Icon>(badge).size, 20);
    });

    testWidgets('VerifiedRichName: a long store name with maxLines 2 keeps the badge inside the box', (tester) async {
      const String longName = 'Restaurant Le Grand Palais de la Cuisine Camerounaise et Africaine du Centre-Ville de Douala';
      await tester.pumpWidget(
        host(
          const SizedBox(
            key: ValueKey('box'),
            width: 320,
            child: VerifiedRichName(name: longName, verified: true, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 20), size: 20),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(tester.renderObject<RenderParagraph>(find.text(longName)).didExceedMaxLines, isTrue);
      final Rect box = tester.getRect(find.byKey(const ValueKey('box')));
      final Rect icon = tester.getRect(badge);
      expect(icon.width, 20);
      expect(icon.left, greaterThanOrEqualTo(box.left));
      expect(icon.right, lessThanOrEqualTo(box.right));
      expect(icon.top, greaterThanOrEqualTo(box.top));
      expect(icon.bottom, lessThanOrEqualTo(box.bottom));
    });

    testWidgets('StoreVerifiedBuilder: the store flag at once, the owner when it holds none, null is false', (tester) async {
      Widget probe(VendorModel? v) => StoreVerifiedBuilder(vendor: v, builder: (context, verified) => Text(verified ? 'yes' : 'no'));
      await tester.pumpWidget(host(probe(VendorModel(id: 's1', author: 'o1')..isDocumentVerify = true)));
      expect(find.text('yes'), findsOneWidget);
      await tester.pumpWidget(host(probe(VendorModel(id: 's1', author: 'o1')..isDocumentVerify = false)));
      expect(find.text('no'), findsOneWidget);
      await tester.pumpWidget(host(probe(null)));
      expect(find.text('no'), findsOneWidget);
      expect(db.reads, isEmpty);

      await real.collection('users').doc('o1').set({'isDocumentVerify': true});
      await tester.pumpWidget(host(probe(VendorModel(id: 's2', author: 'o1'))));
      expect(find.text('no'), findsOneWidget, reason: 'never verified while the owner is read');
      await settle(tester);
      expect(find.text('yes'), findsOneWidget);
      expect(db.reads, ['users']);
    });

    testWidgets('StoreTitleBlock: the badge right after a verified store name only', (tester) async {
      await tester.pumpWidget(host(StoreTitleBlock(vendorModel: VendorModel(id: 's1', title: 'Chez Awa')..isDocumentVerify = true)));
      expect(find.text('Chez Awa'), findsOneWidget);
      expect(badge, findsOneWidget);
      expect(tester.getTopLeft(badge).dx, greaterThan(tester.getTopLeft(find.text('Chez Awa')).dx));
      expect(tester.widget<Icon>(badge).size, 18);

      await tester.pumpWidget(host(StoreTitleBlock(vendorModel: VendorModel(id: 's1', title: 'Chez Awa')..isDocumentVerify = false, compact: true)));
      await settle(tester);
      expect(find.text('Chez Awa'), findsOneWidget);
      expect(badge, findsNothing);
      expect(db.reads, isEmpty);
    });

    testWidgets('StoreVerifiedBadge in SubUi.row: after the value, nothing when not verified', (tester) async {
      await tester.pumpWidget(
        host(Builder(builder: (context) => SubUi.row(context, 'Store', 'Chez Awa', valueTrailing: StoreVerifiedBadge(vendor: VendorModel(id: 's1')..isDocumentVerify = true)))),
      );
      expect(badge, findsOneWidget);
      expect(find.textContaining('Chez Awa'), findsOneWidget);

      await tester.pumpWidget(
        host(Builder(builder: (context) => SubUi.row(context, 'Store', 'Chez Awa', valueTrailing: StoreVerifiedBadge(vendor: VendorModel(id: 's1')..isDocumentVerify = false)))),
      );
      expect(badge, findsNothing);

      await tester.pumpWidget(host(Builder(builder: (context) => SubUi.row(context, 'Store', 'Chez Awa'))));
      expect(find.text('Chez Awa'), findsOneWidget, reason: 'without a trailing widget the row is the plain Text it was');
    });

    testWidgets('SelfVerifiedName follows VerifiedSelf.customer live', (tester) async {
      await tester.pumpWidget(host(const SelfVerifiedName(name: 'Awa Diop', size: 14)));
      expect(find.text('Awa Diop'), findsOneWidget);
      expect(badge, findsNothing);
      VerifiedSelf.customer.value = true;
      await tester.pump();
      expect(badge, findsOneWidget);
      expect(tester.widget<Icon>(badge).size, 14);
      VerifiedSelf.customer.value = false;
      await tester.pump();
      expect(badge, findsNothing);
      expect(find.text('Awa Diop'), findsOneWidget);
    });

    testWidgets('SelfVerifiedName(rich: false, onDark): the name keeps one line, the badge sits on a white disc', (tester) async {
      VerifiedSelf.customer.value = true;
      await tester.pumpWidget(
        host(const SelfVerifiedName(name: 'Awa Diop', maxLines: 1, overflow: TextOverflow.ellipsis, size: 18, onDark: true, rich: false)),
      );
      expect(find.text('Awa Diop'), findsOneWidget);
      expect(badge, findsOneWidget);
      expect(tester.widget<Text>(find.text('Awa Diop')).maxLines, 1);
      // onDark reaches the badge: the icon sits on a white circular disc.
      expect(tester.widget<VerifiedBadge>(find.byType(VerifiedBadge)).onDark, isTrue);
      final Finder disc = find.ancestor(
        of: badge,
        matching: find.byWidgetPredicate((w) => w is DecoratedBox && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color == Colors.white && (w.decoration as BoxDecoration).shape == BoxShape.circle),
      );
      expect(disc, findsOneWidget);
    });

    testWidgets('PodInfoBlock: the badge after the delivery man only when asked; OTP Verified stays', (tester) async {
      final OrderPod? pod = OrderPod.tryParse({
        'method': 'otp',
        'status': 'verified',
        'deliveredBy': {'id': 'drv-1', 'name': 'Ravi Kumar', 'phone': '+91 98765 43210', 'photo': ''},
      });
      await tester.pumpWidget(host(PodInfoBlock(pod: pod)));
      expect(find.text('Ravi Kumar'), findsOneWidget);
      expect(find.text('OTP Verified'), findsOneWidget);
      expect(badge, findsNothing);

      await tester.pumpWidget(host(PodInfoBlock(pod: pod, deliveredByVerified: true)));
      expect(find.text('Ravi Kumar'), findsOneWidget);
      expect(find.text('OTP Verified'), findsOneWidget);
      expect(badge, findsOneWidget);
      expect(tester.getCenter(badge).dx, greaterThan(tester.getCenter(find.text('Ravi Kumar')).dx));
    });
  });
}
