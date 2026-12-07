import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/models/order_pod.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/screen_ui/multi_vendor_service/chat_screens/widgets/chat_widgets.dart';
import 'package:customer/screen_ui/multi_vendor_service/home_screen/widgets/store_widgets.dart';
import 'package:customer/screen_ui/multi_vendor_service/verified_names.dart';
import 'package:customer/screen_ui/subscriptions/subscription_ui.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/verified_self.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/account_status.dart';
import 'package:customer/widget/pod_info_view.dart';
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

/// A Firestore whose reads fail, as offline or refused.
class _Failing extends Fake implements FirebaseFirestore {
  _Failing(this.code);
  final String code;
  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => throw FirebaseException(plugin: 'cloud_firestore', code: code);
}

/// Client point 111 and F33 on the Customer app's multi-vendor side: the
/// store badge helpers (store cards, orders and bookings read live,
/// subscriptions), the chat-type -> rule mapping of the chat header and
/// inbox, the own-name badge of the home headers and the POD delivery man:
/// green, grey (not verified), black (deleted), nothing while loading.
void main() {
  late FakeFirebaseFirestore real;
  late _CountingDb db;

  setUp(() {
    real = FakeFirebaseFirestore();
    db = _CountingDb(real);
    FireStoreUtils.fireStore = db;
    AccountStatus.db = () => db;
    AccountStatus.signedIn = () => true;
    AccountStatus.reset();
    AccountMarks.reset();
    VerifiedSelf.reset();
    Constant.userModel = null;
  });

  tearDown(() {
    VerifiedSelf.reset();
    Constant.userModel = null;
  });

  void forget() {
    AccountStatus.reset();
    AccountMarks.reset();
  }

  const AccountMark green = AccountMark.verified;
  const AccountMark grey = AccountMark.unverified;
  const AccountMark black = AccountMark.deleted;
  const AccountMark none = AccountMark.none;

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

  group('ChatVerified.mark', () {
    test('a driver and a provider: users.isDocumentVerify, green or grey', () async {
      await real.collection('users').doc('d1').set({'isDocumentVerify': true});
      await real.collection('users').doc('d2').set({'isDocumentVerify': false, 'kycStatus': 'approved'});
      await real.collection('users').doc('p1').set({'isDocumentVerify': true});
      expect(await ChatVerified.mark(chatType: Constant.userRoleDriver, receivedId: 'd1'), green);
      expect(await ChatVerified.mark(chatType: Constant.userRoleDriver, receivedId: 'd2'), grey, reason: 'a KYC approval is the customer rule, not the driver one');
      expect(await ChatVerified.mark(chatType: Constant.userRoleProvider, receivedId: 'p1'), green);
      expect(db.reads, ['users', 'users', 'users']);
    });

    test('a driver whose profile is gone or marked deleted: black', () async {
      await real.collection('users').doc('d3').set({'isDeleted': true, 'isDocumentVerify': true});
      expect(await ChatVerified.mark(chatType: Constant.userRoleDriver, receivedId: 'gone'), black);
      expect(await ChatVerified.mark(chatType: Constant.userRoleDriver, receivedId: 'd3'), black);
    });

    test('a worker: providers_workers.isDocumentVerify, never its users document; gone: black', () async {
      await real.collection('providers_workers').doc('w1').set({'isDocumentVerify': true});
      await real.collection('users').doc('w2').set({'isDocumentVerify': true});
      expect(await ChatVerified.mark(chatType: Constant.userRoleWorker, receivedId: 'w1'), green);
      expect(await ChatVerified.mark(chatType: Constant.userRoleWorker, receivedId: 'w2'), black, reason: 'no providers_workers document');
      expect(db.reads, ['providers_workers', 'providers_workers']);
    });

    test('a store: its own flag first, the owner only when the store holds none', () async {
      await real.collection('vendors').doc('s1').set({'author': 'o1', 'isDocumentVerify': false});
      await real.collection('vendors').doc('s2').set({'author': 'o1'});
      await real.collection('vendors').doc('s3').set({'author': 'o1', 'isDocumentVerify': true, 'ownerDeleted': true});
      await real.collection('users').doc('o1').set({'isDocumentVerify': true});
      expect(await ChatVerified.mark(chatType: Constant.userRoleVendor, receivedId: 'o1', storeId: 's1'), grey, reason: 'the store flag wins');
      expect(await ChatVerified.mark(chatType: Constant.userRoleVendor, receivedId: 'o1', storeId: 's2'), green, reason: 'older store: the owner');
      expect(await ChatVerified.mark(chatType: Constant.userRoleVendor, receivedId: 'o1', storeId: 's3'), black, reason: 'its owner deleted the account');
      forget();
      db.reads.clear();
      expect(await ChatVerified.mark(chatType: Constant.userRoleVendor, receivedId: 'o1'), green, reason: 'no store id: the owner');
      expect(db.reads, ['users']);
    });

    test('the receiver already read decides a driver / provider / worker without a read, never a store', () async {
      final UserModel verified = UserModel(id: 'x', isDocumentVerify: true);
      final UserModel not = UserModel(id: 'x', isDocumentVerify: false);
      expect(await ChatVerified.mark(chatType: Constant.userRoleDriver, receivedId: 'x', receiver: verified), green);
      expect(await ChatVerified.mark(chatType: Constant.userRoleProvider, receivedId: 'x', receiver: not), grey);
      expect(await ChatVerified.mark(chatType: Constant.userRoleWorker, receivedId: 'x', receiver: verified), green);
      expect(db.reads, isEmpty);
      await real.collection('vendors').doc('s1').set({'author': 'x', 'isDocumentVerify': false});
      expect(await ChatVerified.mark(chatType: Constant.userRoleVendor, receivedId: 'x', storeId: 's1', receiver: verified), grey, reason: 'the store rule, not the owner profile');
      expect(await ChatVerified.mark(chatType: Constant.userRoleCustomer, receivedId: 'x', receiver: verified), none);
    });

    test('another chat, no id or a demo id: no badge, no read', () async {
      expect(await ChatVerified.mark(chatType: Constant.userRoleCustomer, receivedId: 'c1'), none);
      expect(await ChatVerified.mark(chatType: 'support', receivedId: 'c1'), none);
      expect(await ChatVerified.mark(chatType: Constant.userRoleDriver, receivedId: ''), none);
      expect(await ChatVerified.mark(chatType: Constant.userRoleDriver, receivedId: 'demo-driver'), none);
      expect(await ChatVerified.mark(chatType: Constant.userRoleWorker), none);
      expect(await ChatVerified.mark(chatType: Constant.userRoleVendor, receivedId: ' ', storeId: ''), none);
      expect(db.reads, isEmpty);
    });

    test('offline or refused: no badge, never black', () async {
      AccountStatus.db = () => _Failing('unavailable');
      expect(await ChatVerified.mark(chatType: Constant.userRoleDriver, receivedId: 'gone'), none);
      expect(await ChatVerified.mark(chatType: Constant.userRoleVendor, receivedId: 'o1', storeId: 'gone'), none);
      AccountStatus.db = () => _Failing('permission-denied');
      forget();
      expect(await ChatVerified.mark(chatType: Constant.userRoleWorker, receivedId: 'gone'), none);
    });
  });

  group('storeMarkOf: an order or booking store is read live', () {
    test('by vendorID, never trusting the checkout snapshot', () async {
      await real.collection('vendors').doc('s1').set({'author': 'o1', 'isDocumentVerify': false});
      final VendorModel snapshot = VendorModel(id: 's1', author: 'o1')..isDocumentVerify = true;
      expect(await storeMarkOf(vendorId: 's1', snapshot: snapshot), grey);
      expect(db.reads, ['vendors']);
    });

    test('without a vendorID: the snapshot id; without both: none; a store gone: black', () async {
      await real.collection('vendors').doc('s2').set({'author': 'o2', 'isDocumentVerify': true});
      expect(await storeMarkOf(vendorId: ' ', snapshot: VendorModel(id: 's2')), green);
      expect(await storeMarkOf(vendorId: null, snapshot: null), none);
      expect(await storeMarkOf(vendorId: 'missing'), black);
    });

    test('one Future per store for every row; a failed read is not kept', () async {
      await real.collection('vendors').doc('s1').set({'isDocumentVerify': true});
      expect(identical(storeMarkOf(vendorId: 's1'), storeMarkOf(vendorId: 's1')), isTrue);
      AccountStatus.db = () => _Failing('unavailable');
      final Future<AccountMark> failed = storeMarkOf(vendorId: 'other');
      expect(await failed, none);
      await Future<void>.delayed(Duration.zero);
      expect(identical(storeMarkOf(vendorId: 'other'), failed), isFalse, reason: 'asked again on the next build');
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

    final Finder greenBadge = find.byKey(const ValueKey('verified-badge'));
    final Finder greyBadge = find.byKey(const ValueKey('unverified-badge'));
    final Finder blackBadge = find.byKey(const ValueKey('deleted-badge'));

    testWidgets('MarkedRichName: no mark is the same Text as before; a mark ends with its badge', (tester) async {
      const TextStyle style = TextStyle(fontSize: 22);
      await tester.pumpWidget(host(const MarkedRichName(name: 'Chez Awa', mark: AccountMark.none, maxLines: 2, overflow: TextOverflow.ellipsis, style: style)));
      final Text plain = tester.widget<Text>(find.text('Chez Awa'));
      expect(plain.data, 'Chez Awa');
      expect(plain.maxLines, 2);
      expect(plain.overflow, TextOverflow.ellipsis);
      expect(plain.style, style);
      expect(badge, findsNothing);

      // No line cap: one Text.rich ending with the badge.
      await tester.pumpWidget(host(const MarkedRichName(name: 'Chez Awa', mark: AccountMark.verified, style: style, size: 20)));
      final Text rich = tester.widget<Text>(find.byType(Text).first);
      expect(rich.data, isNull);
      expect(rich.textSpan!.toPlainText(), startsWith('Chez Awa'));
      expect(rich.style, style);
      expect(greenBadge, findsOneWidget);
      expect(tester.widget<Icon>(badge).size, 20);

      // A line cap: the name keeps its own Text (lines, ellipsis, style), the badge after it.
      await tester.pumpWidget(host(const MarkedRichName(name: 'Chez Awa', mark: AccountMark.unverified, maxLines: 2, overflow: TextOverflow.ellipsis, style: style, size: 20)));
      final Text capped = tester.widget<Text>(find.text('Chez Awa'));
      expect(capped.maxLines, 2);
      expect(capped.overflow, TextOverflow.ellipsis);
      expect(capped.style, style);
      expect(find.byType(AccountName), findsOneWidget);
      expect(greyBadge, findsOneWidget);
      expect(tester.widget<Icon>(badge).size, 20);

      await tester.pumpWidget(host(const MarkedRichName(name: 'Chez Awa', mark: AccountMark.deleted, maxLines: 2)));
      expect(blackBadge, findsOneWidget);
      expect(find.byIcon(Icons.cancel), findsOneWidget);
    });

    testWidgets('MarkedRichName: a long store name with maxLines 2 keeps the badge inside the box', (tester) async {
      const String longName = 'Restaurant Le Grand Palais de la Cuisine Camerounaise et Africaine du Centre-Ville de Douala';
      await tester.pumpWidget(
        host(
          const SizedBox(
            key: ValueKey('box'),
            width: 320,
            child: MarkedRichName(name: longName, mark: AccountMark.verified, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 20), size: 20),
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

    testWidgets('StoreMarkBuilder: the store document at once, the owner when it holds none, null is none', (tester) async {
      Widget probe(VendorModel? v) => StoreMarkBuilder(vendor: v, builder: (context, mark) => Text(mark.name));
      await tester.pumpWidget(host(probe(VendorModel(id: 's1', author: 'o1')..isDocumentVerify = true)));
      expect(find.text('verified'), findsOneWidget);
      await tester.pumpWidget(host(probe(VendorModel(id: 's1', author: 'o1')..isDocumentVerify = false)));
      expect(find.text('unverified'), findsOneWidget);
      await tester.pumpWidget(host(probe(VendorModel(id: 's1', author: 'o1')..ownerDeleted = true)));
      expect(find.text('deleted'), findsOneWidget);
      await tester.pumpWidget(host(probe(null)));
      expect(find.text('none'), findsOneWidget);
      expect(db.reads, isEmpty);

      await real.collection('users').doc('o1').set({'isDocumentVerify': true});
      await tester.pumpWidget(host(probe(VendorModel(id: 's2', author: 'o1'))));
      expect(find.text('none'), findsOneWidget, reason: 'nothing while the owner is read');
      await settle(tester);
      expect(find.text('verified'), findsOneWidget);
      expect(db.reads, ['users']);
    });

    testWidgets('StoreTitleBlock: green after a verified store name, grey after one that is not', (tester) async {
      await tester.pumpWidget(host(StoreTitleBlock(vendorModel: VendorModel(id: 's1', title: 'Chez Awa')..isDocumentVerify = true)));
      expect(find.text('Chez Awa'), findsOneWidget);
      expect(greenBadge, findsOneWidget);
      expect(tester.getTopLeft(badge).dx, greaterThan(tester.getTopLeft(find.text('Chez Awa')).dx));
      expect(tester.widget<Icon>(badge).size, 18);

      await tester.pumpWidget(host(StoreTitleBlock(vendorModel: VendorModel(id: 's1', title: 'Chez Awa')..isDocumentVerify = false, compact: true)));
      await settle(tester);
      expect(find.text('Chez Awa'), findsOneWidget);
      expect(greyBadge, findsOneWidget);
      expect(greenBadge, findsNothing);
      expect(db.reads, isEmpty);
    });

    testWidgets('StoreVerifiedBadge in SubUi.row: after the value, green or grey', (tester) async {
      await tester.pumpWidget(
        host(Builder(builder: (context) => SubUi.row(context, 'Store', 'Chez Awa', valueTrailing: StoreVerifiedBadge(vendor: VendorModel(id: 's1')..isDocumentVerify = true)))),
      );
      expect(greenBadge, findsOneWidget);
      expect(find.textContaining('Chez Awa'), findsOneWidget);

      await tester.pumpWidget(
        host(Builder(builder: (context) => SubUi.row(context, 'Store', 'Chez Awa', valueTrailing: StoreVerifiedBadge(vendor: VendorModel(id: 's1')..isDocumentVerify = false)))),
      );
      expect(greyBadge, findsOneWidget);

      await tester.pumpWidget(host(Builder(builder: (context) => SubUi.row(context, 'Store', 'Chez Awa'))));
      expect(find.text('Chez Awa'), findsOneWidget, reason: 'without a trailing widget the row is the plain Text it was');
    });

    testWidgets('GapBadge: nothing (no gap) for none', (tester) async {
      await tester.pumpWidget(host(const Center(child: GapBadge(mark: AccountMark.none))));
      expect(tester.getSize(find.byType(GapBadge)), Size.zero);
      await tester.pumpWidget(host(const Center(child: GapBadge(mark: AccountMark.deleted))));
      expect(blackBadge, findsOneWidget);
    });

    testWidgets('SelfVerifiedName follows VerifiedSelf.mark live: nothing while loading, grey, green', (tester) async {
      await tester.pumpWidget(host(const SelfVerifiedName(name: 'Awa Diop', size: 14)));
      expect(find.text('Awa Diop'), findsOneWidget);
      expect(badge, findsNothing);
      VerifiedSelf.mark.value = AccountMark.unverified;
      await tester.pump();
      expect(greyBadge, findsOneWidget);
      VerifiedSelf.mark.value = AccountMark.verified;
      await tester.pump();
      expect(greenBadge, findsOneWidget);
      expect(tester.widget<Icon>(badge).size, 14);
      VerifiedSelf.mark.value = AccountMark.none;
      await tester.pump();
      expect(badge, findsNothing);
      expect(find.textContaining('Awa Diop'), findsOneWidget);
    });

    test('VerifiedSelf.start: the loaded profile seeds green or grey; signed out none', () {
      Constant.userModel = UserModel.fromJson({'id': 'c1', 'kycStatus': 'pending'});
      VerifiedSelf.start('c1');
      expect(VerifiedSelf.mark.value, grey);
      Constant.userModel = UserModel.fromJson({'id': 'c1', 'kycStatus': 'approved'});
      VerifiedSelf.start('c1');
      expect(VerifiedSelf.mark.value, green);
      VerifiedSelf.start('other');
      expect(VerifiedSelf.mark.value, none, reason: 'not loaded yet: nothing');
      VerifiedSelf.stop();
      expect(VerifiedSelf.mark.value, none);
    });

    testWidgets('SelfVerifiedName(rich: false, onDark): the name keeps one line, the badge sits on a white disc', (tester) async {
      VerifiedSelf.mark.value = AccountMark.verified;
      await tester.pumpWidget(
        host(const SelfVerifiedName(name: 'Awa Diop', maxLines: 1, overflow: TextOverflow.ellipsis, size: 18, onDark: true, rich: false)),
      );
      expect(find.text('Awa Diop'), findsOneWidget);
      expect(badge, findsOneWidget);
      expect(tester.widget<Text>(find.text('Awa Diop')).maxLines, 1);
      // onDark reaches the badge: the icon sits on a white circular disc.
      expect(tester.widget<AccountBadge>(find.byType(AccountBadge)).onDark, isTrue);
      final Finder disc = find.ancestor(
        of: badge,
        matching: find.byWidgetPredicate((w) => w is DecoratedBox && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color == Colors.white && (w.decoration as BoxDecoration).shape == BoxShape.circle),
      );
      expect(disc, findsOneWidget);
    });

    testWidgets('ReviewerName: the kept name, then the reviewer\'s mark; deleted without a name: "Deleted account"', (tester) async {
      await real.collection('users').doc('c1').set({'kycStatus': 'approved'});
      await tester.pumpWidget(host(const ReviewerName(customerId: 'c1', savedName: 'Awa')));
      expect(find.text('Awa'), findsOneWidget);
      expect(badge, findsNothing, reason: 'nothing while loading');
      await settle(tester);
      expect(greenBadge, findsOneWidget);

      await tester.pumpWidget(host(const ReviewerName(customerId: 'gone', savedName: 'Moussa')));
      await settle(tester);
      expect(find.text('Moussa'), findsOneWidget, reason: 'the name the review kept stays');
      expect(blackBadge, findsOneWidget);

      await tester.pumpWidget(host(const ReviewerName(customerId: 'gone', savedName: '')));
      await settle(tester);
      expect(find.text('Deleted account'), findsOneWidget);
    });

    testWidgets('ReviewerName offline: the name, never black', (tester) async {
      AccountStatus.db = () => _Failing('unavailable');
      await tester.pumpWidget(host(const ReviewerName(customerId: 'gone', savedName: 'Moussa')));
      await settle(tester);
      expect(find.text('Moussa'), findsOneWidget);
      expect(blackBadge, findsNothing);
      expect(badge, findsNothing);
    });

    testWidgets('ChatClosedNote: in place of the composer for a deleted account, no text field', (tester) async {
      await tester.pumpWidget(host(const ChatClosedNote(text: 'This account was deleted')));
      expect(find.text('This account was deleted'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('PodInfoBlock: the delivery man\'s badge; a deleted one is black and cannot be called; OTP Verified stays', (tester) async {
      final OrderPod? pod = OrderPod.tryParse({
        'method': 'otp',
        'status': 'verified',
        'deliveredBy': {'id': 'drv-1', 'name': 'Ravi Kumar', 'phone': '+91 98765 43210', 'photo': ''},
      });
      await tester.pumpWidget(host(PodInfoBlock(pod: pod)));
      expect(find.text('Ravi Kumar'), findsOneWidget);
      expect(find.text('OTP Verified'), findsOneWidget);
      expect(badge, findsNothing);
      expect(find.bySemanticsLabel('Call Now'), findsOneWidget);

      await tester.pumpWidget(host(PodInfoBlock(pod: pod, deliveredByMark: AccountMark.verified)));
      expect(find.text('Ravi Kumar'), findsOneWidget);
      expect(find.text('OTP Verified'), findsOneWidget);
      expect(greenBadge, findsOneWidget);
      expect(tester.getCenter(badge).dx, greaterThan(tester.getCenter(find.text('Ravi Kumar')).dx));

      await tester.pumpWidget(host(PodInfoBlock(pod: pod, deliveredByMark: AccountMark.deleted)));
      expect(find.text('Ravi Kumar'), findsOneWidget);
      expect(blackBadge, findsOneWidget);
      expect(find.bySemanticsLabel('Call Now'), findsNothing, reason: 'no call to a deleted account');
    });
  });
}
