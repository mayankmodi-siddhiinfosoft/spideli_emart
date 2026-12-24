import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:customer/models/carpool_model.dart' show CpDocUpload;
import 'package:customer/models/commodities_model.dart';
import 'package:customer/themes/ds/tokens/ds_colors.dart' show DsTone;
import 'package:customer/utils/commodities_rules.dart';
import 'package:flutter_test/flutter_test.dart';

/// Spideli Commodities (APP-SPEC-CO-COMMODITIES; design
/// .qa/specs/COMMODITIES-DESIGN.md D2-D10): the models read the website's and
/// the admin's documents leniently, and the pure rules decide the region,
/// what is published, the poster's actions, the deal labels of each side,
/// the documents' state and the website's addresses.
void main() {
  final DateTime now = DateTime(2026, 12, 22, 10);

  ComItem item(String id, {String status = 'open', DateTime? validUntil, DateTime? publishedAt, DateTime? createdAt, DateTime? updatedAt, String ownerId = 'bob'}) =>
      ComItem(id: id, status: status, validUntil: validUntil, publishedAt: publishedAt, createdAt: createdAt, updatedAt: updatedAt, ownerId: ownerId);

  group('the models (spec 2.2-2.5)', () {
    test('a post reads numbers, dates and photos leniently; the poster stays private', () {
      final ComItem i = ComItem.fromJson({
        'code': 'CMD-000123',
        'section': 'NEEDS',
        'kind': 'Service',
        'title': ' Cocoa beans ',
        'quantity': '12,5',
        'unit': 't',
        'price': 1200,
        'priceOnRequest': 'true',
        'photos': ['https://a/1.jpg', 'http://a/2.jpg', '', 42, 'https://a/3.jpg'],
        'regionId': 'yde',
        'currency': 'xaf',
        'validUntil': Timestamp.fromDate(DateTime(2027, 1, 31)),
        'createdAt': DateTime(2026, 12, 1).millisecondsSinceEpoch,
        'updatedAt': '2026-12-02T10:00:00Z',
        'publishedAt': {'_seconds': 1766000000, '_nanoseconds': 0},
        'status': 'OPEN',
        'interestCount': '3',
        'fee': {'type': 'PERCENT', 'value': '2'},
        'ownerId': 'bob',
        'refusedReason': {'not': 'text'},
      }, id: 'cmi_1');
      expect([i.id, i.code, i.centre, i.kind, i.title, i.quantity, i.unit, i.price, i.priceOnRequest], ['cmi_1', 'CMD-000123', 'needs', 'service', 'Cocoa beans', 12.5, 't', 1200, true]);
      expect(i.photos, ['https://a/1.jpg', 'https://a/3.jpg'], reason: 'https links only (http only in a build on the emulators)');
      expect([i.currency, i.status, i.interestCount, i.refusedReason], ['XAF', 'open', 3, '']);
      expect([i.validUntil, i.createdAt, i.updatedAt], [DateTime(2027, 1, 31), DateTime(2026, 12, 1), DateTime.utc(2026, 12, 2, 10).toLocal()]);
      expect(i.publishedAt, DateTime.fromMillisecondsSinceEpoch(1766000000 * 1000));
      expect([i.fee!.type, i.fee!.value, i.fee!.amount], ['percent', 2, null]);
      expect([i.isNeed, i.isService, i.cover], [true, true, 'https://a/1.jpg']);
      expect([i.ownedBy('bob'), i.ownedBy('alice'), i.ownedBy('')], [true, false, false]);
      expect(item('x', ownerId: '').ownedBy(''), isFalse, reason: 'a post without an owner is nobody\'s');
    });

    test('an empty post has safe defaults: available, product, no photo', () {
      final ComItem i = ComItem.fromJson(const {}, id: 'cmi_0');
      expect([i.centre, i.kind, i.photos, i.cover, i.price, i.quantity, i.validUntil, i.interestCount], ['available', 'product', isEmpty, '', null, null, null, 0]);
      expect(ComItem.fromJson({'section': 'other', 'kind': 'x', 'photos': 'https://a'}, id: 'y').centre, 'available');
    });

    test('an interest and a deal: statuses, the item copy (D9), the sides kept private', () {
      final ComInterest n = ComInterest.fromJson({'itemId': 'cmi_1', 'itemCode': 'CMD-1', 'itemTitle': 'Cocoa', 'userId': 'alice', 'price': '900', 'quantity': 2, 'message': 'Hi'}, id: 'cmn_1');
      expect([n.status, n.price, n.quantity, n.itemTitle], ['new', 900, 2, 'Cocoa']);
      expect(n.toStatus(), {'id': 'cmn_1', 'price': 900, 'quantity': 2, 'message': 'Hi', 'status': 'new'});
      final ComDeal d = ComDeal.fromJson({
        'itemId': 'cmi_1',
        'itemCode': 'CMD-1',
        'buyerId': 'alice',
        'sellerId': 'bob',
        'amount': '10000',
        'currency': 'xaf',
        'fee': {'type': 'fixed', 'value': 500, 'amount': 500},
        'payment': 'SPIDELI',
        'status': 'awaiting_payment',
        'feeReceived': true,
      }, id: 'cmdd_1');
      expect([d.amount, d.currency, d.payment, d.status, d.feeReceived, d.fee!.amount], [10000, 'XAF', 'spideli', 'awaiting_payment', true, 500]);
      expect([d.buyerIs('alice'), d.sellerIs('alice'), d.buyerIs('bob'), d.sellerIs('bob'), d.buyerIs('')], [true, false, false, true, false]);
      expect(d.toStatus(), {'status': 'awaiting_payment', 'amount': 10000, 'currency': 'XAF'});
    });

    test('the catalogue and the section flag', () {
      final ComProduct p = ComProduct.fromJson({'name': 'Cocoa', 'categoryId': 'agri', 'units': ['t', '', null, 'kg'], 'active': true}, id: 'p1');
      expect([p.units, p.active], [
        ['t', 'kg'],
        true,
      ]);
      expect(ComCategory.fromJson({'name': 'Agri', 'order': '2', 'active': 'true'}, id: 'agri').order, 2);
      expect([isCommoditiesFlag(' Commodities-Service '), isCommoditiesFlag('carpool-service'), isCommoditiesFlag(null)], [true, false, false]);
      expect([comNum('x'), comNum(double.nan), comInt('7.9'), comDate('nope'), comDate(''), comBool('TRUE'), comBool(1)], [null, null, 7, null, null, true, false]);
    });
  });

  group('the customer\'s region (spec 2.1; design D2)', () {
    const Map<String, String> currencies = {'yde': 'XAF', 'dla': 'XAF', 'abj': 'XOF', 'nocur': ''};
    const Map<String, String> countries = {'yde': 'CM', 'dla': 'cm', 'abj': 'CI', 'nocur': 'GA'};
    ComRegion? region(List<String> section, {List<String> user = const [], String? picked, String iso = '', String phone = ''}) => ComRules.customerRegion(
          sectionRegionIds: section,
          userRegionIds: user,
          pickedRegionId: picked,
          countryIso: iso,
          phoneCode: phone,
          currencyOf: (id) => currencies[id] ?? '',
          countryOf: (id) => countries[id],
          nameOf: (id) => id == 'yde' ? 'Yaounde' : id,
        );

    test('1 the first of the account\'s regions that the section has (with a currency)', () {
      expect(region(['abj', 'yde', 'dla'], user: ['zzz', 'dla', 'yde']), const ComRegion(id: 'dla', name: 'dla', currency: 'XAF'));
      expect(region(['abj', 'nocur'], user: ['nocur', 'abj']), const ComRegion(id: 'abj', name: 'abj', currency: 'XOF'), reason: 'a region without a currency is no candidate');
    });

    test('2 the region picker, 3 the account\'s country, 4 its dial code, 5 the only one', () {
      expect(region(['abj', 'yde'], picked: 'yde', iso: 'CI')?.id, 'yde');
      expect(region(['abj', 'yde'], picked: 'gone', iso: ' ci ')?.id, 'abj');
      expect(region(['abj', 'yde', 'dla'], iso: 'CM')?.id, 'yde', reason: 'the first of the section\'s order');
      expect(region(['abj', 'yde'], phone: '+237')?.id, 'yde');
      expect(region(['abj', 'yde'], phone: '225')?.id, 'abj');
      expect(region(['yde'], iso: 'FR', phone: '+33'), const ComRegion(id: 'yde', name: 'Yaounde', currency: 'XAF'));
    });

    test('none: no candidate, an empty section list, or several and nothing to choose', () {
      expect(region(const []), isNull, reason: 'the spec\'s literal rule: an empty list gives no region');
      expect(region(['nocur'], user: ['nocur']), isNull);
      expect(region(['abj', 'yde'], iso: 'FR', phone: '+33'), isNull);
      expect(ComRules.digits(' +237 6 '), '2376');
    });
  });

  group('posts: published, shown status and the poster\'s actions (spec 2.3, 2.6; D4, D5, D7)', () {
    test('published: open, and no end date or one still ahead', () {
      expect(ComRules.isPublished(item('a'), now), isTrue);
      expect(ComRules.isPublished(item('a', validUntil: now.add(const Duration(minutes: 1))), now), isTrue);
      expect(ComRules.isPublished(item('a', validUntil: now), now), isFalse);
      expect(ComRules.isPublished(item('a', status: 'waiting'), now), isFalse);
      final list = ComRules.published([
        item('old', publishedAt: DateTime(2026, 12, 1)),
        item('gone', validUntil: DateTime(2026, 12, 1)),
        item('new', publishedAt: DateTime(2026, 12, 20)),
        item('nodate'),
        item('created', createdAt: DateTime(2026, 12, 10)),
        item('waiting', status: 'waiting', publishedAt: DateTime(2026, 12, 21)),
      ], now);
      expect(list.map((i) => i.id), ['new', 'created', 'old', 'nodate'], reason: 'publishedAt else createdAt, newest first, undated last');
    });

    test('an open post past its end date shows as expired, with Edit and Extend', () {
      final ComItem past = item('a', validUntil: now.subtract(const Duration(days: 1)));
      expect(ComRules.displayStatus(past, now), 'expired');
      expect([ComRules.canEdit(past, now), ComRules.canExtend(past, now), ComRules.canWithdraw(past, now)], [true, true, false]);
      final Map<String, List<bool>> actions = {
        for (final String s in ComStatus.all)
          s: [ComRules.canEdit(item('a', status: s), now), ComRules.canExtend(item('a', status: s), now), ComRules.canWithdraw(item('a', status: s), now)],
      };
      expect(actions, {
        'waiting': [true, false, true],
        'open': [true, true, true],
        'in_progress': [false, false, false],
        'settled': [false, false, false],
        'cancelled': [false, false, false],
        'expired': [true, true, false],
        'refused': [true, false, false],
      });
    });

    test('My posts: updatedAt else createdAt, newest first', () {
      final list = [
        item('a', createdAt: DateTime(2026, 12, 1)),
        item('b', createdAt: DateTime(2026, 11, 1), updatedAt: DateTime(2026, 12, 5)),
        item('c'),
      ]..sort(ComRules.mineNewestFirst);
      expect(list.map((i) => i.id), ['b', 'a', 'c']);
    });

    test('the filters: kind, product and every word in the code, title, product, city or description', () {
      const ComItem cocoa = ComItem(id: 'a', code: 'CMD-000123', kind: 'product', productId: 'p1', productName: 'Cocoa', title: 'Grade 1 beans', city: 'Yaounde', description: 'Dry');
      expect(ComRules.matches(cocoa), isTrue);
      expect(ComRules.matches(cocoa, kind: 'service'), isFalse);
      expect(ComRules.matches(cocoa, kind: '', productId: 'p1'), isTrue);
      expect(ComRules.matches(cocoa, productId: 'p2'), isFalse);
      expect(ComRules.matches(cocoa, words: ' cmd-000123  yaoundé'), isTrue, reason: 'F87: accents ignored');
      expect(ComRules.matches(cocoa, words: ' cmd-000123  YAOUNDE dry'), isTrue);
      expect(ComRules.matches(cocoa, words: 'cocoa cotton'), isFalse);
    });

    test('labels and tones of the statuses; an unknown one reads as such', () {
      expect([for (final String s in ComStatus.all) ComRules.statusKey(s)], [
        'com_item_waiting',
        'com_item_open',
        'com_item_in_progress',
        'com_item_settled',
        'com_item_cancelled',
        'com_item_expired',
        'com_item_refused',
      ]);
      expect(ComRules.statusKey('frozen'), 'com_status_other');
      expect([ComRules.statusTone('open'), ComRules.statusTone('refused'), ComRules.statusTone('frozen')], [DsTone.success, DsTone.danger, DsTone.neutral]);
      expect([for (final String s in ComInterestStatus.all) ComRules.interestKey(s)], ['com_interest_new', 'com_interest_chosen', 'com_interest_declined']);
      expect(ComRules.interestKey(''), 'com_interest_new');
    });

    test('the interested count: the number only (C6)', () {
      expect([ComRules.interestCountText(0), ComRules.interestCountText(1), ComRules.interestCountText(12)], ['Nobody interested yet', '1 person interested', '12 people interested']);
    });
  });

  group('deals: each side\'s label, Pay, the fee (spec 2.5, 2.6, 2.8)', () {
    ComDeal deal(String status, {String payment = 'spideli', Map<String, dynamic>? fee, num? amount = 10000, num? sellerPaid, num? refunded}) => ComDeal.fromJson({
          'buyerId': 'alice',
          'sellerId': 'bob',
          'status': status,
          'payment': payment,
          'amount': amount,
          'fee': fee,
          'sellerPaid': sellerPaid,
          'refunded': refunded,
        }, id: 'd_$status');
    String money(num n) => '${ComRules.plain(n)} XAF';
    /// The label's key and parameters (a list: records compare maps by identity).
    List<Object> label(ComDeal d, String uid) {
      final (String key, Map<String, String> params) = ComRules.dealLabel(d, uid, money: money);
      return [key, params];
    }

    test('the buyer\'s column', () {
      expect(label(deal('awaiting_payment'), 'alice'), ['com_deal_wait_your_payment', <String, String>{}]);
      expect(label(deal('agreed', payment: 'outside', fee: {'type': 'fixed', 'value': 300}), 'alice'), ['com_deal_agreed_outside', <String, String>{}]);
      expect(label(deal('paid'), 'alice'), ['com_deal_paid_held', <String, String>{}]);
      expect(label(deal('settled'), 'alice'), ['com_deal_settled', <String, String>{}]);
      expect(label(deal('cancelled', refunded: 10000), 'alice'), ['com_deal_cancelled_refunded', {'amount': '10000 XAF'}]);
      expect(label(deal('cancelled'), 'alice'), ['com_deal_cancelled', <String, String>{}]);
    });

    test('the seller\'s column: the fee, what they receive, paid to their wallet', () {
      expect(label(deal('awaiting_payment'), 'bob'), ['com_deal_wait_buyer_payment', <String, String>{}]);
      expect(label(deal('agreed', payment: 'outside', fee: {'type': 'fixed', 'value': 300}), 'bob'), ['com_deal_agreed_fee', {'amount': '300 XAF'}]);
      expect(label(deal('agreed', payment: 'outside'), 'bob'), ['com_deal_agreed_outside', <String, String>{}], reason: 'no fee known');
      expect(label(deal('paid', fee: {'type': 'percent', 'value': 5}), 'bob'), ['com_deal_paid_receive', {'amount': '9500 XAF'}]);
      expect(label(deal('paid', fee: {'type': 'percent', 'value': 5, 'amount': 600}), 'bob'), ['com_deal_paid_receive', {'amount': '9400 XAF'}], reason: 'the deal\'s own fee amount first');
      expect(label(deal('paid'), 'bob'), ['com_deal_paid_held', <String, String>{}]);
      expect(label(deal('settled'), 'bob'), ['com_deal_settled_wallet', <String, String>{}]);
      expect(label(deal('settled', payment: 'outside'), 'bob'), ['com_deal_settled', <String, String>{}]);
      expect(label(deal('cancelled', refunded: 10000), 'bob'), ['com_deal_cancelled', <String, String>{}], reason: 'the refund is the buyer\'s');
      expect(label(deal('frozen'), 'bob').first, 'com_status_other');
      expect(ComRules.sellerReceives(deal('settled', sellerPaid: 9000)), 9000);
      expect(ComRules.feeAmount(deal('paid', amount: null, fee: {'type': 'percent', 'value': 5})), isNull);
    });

    test('Pay: only the buyer, a deal through Spideli waiting for the payment', () {
      expect(ComRules.canPay(deal('awaiting_payment'), 'alice'), isTrue);
      expect(ComRules.canPay(deal('awaiting_payment'), 'bob'), isFalse);
      expect(ComRules.canPay(deal('awaiting_payment', payment: 'outside'), 'alice'), isFalse);
      expect(ComRules.canPay(deal('paid'), 'alice'), isFalse);
    });

    test('both queries merged, each deal once, newest first', () {
      ComDeal d(String id, int day) => ComDeal(id: id, createdAt: DateTime(2026, 12, day));
      final merged = ComRules.mergeDeals([d('a', 1), d('b', 5)], [d('b', 5), d('c', 3)]);
      expect(merged.map((x) => x.id), ['b', 'c', 'a']);
      expect([ComRules.plain(12), ComRules.plain(12.5), ComRules.plain(9500.0), ComRules.plain(0.126)], ['12', '12.5', '9500', '0.13']);
    });
  });

  group('documents (spec 2.7, 3.5; design D10)', () {
    const types = ['trade_reg', 'id_card'];
    CpDocUpload up(String id, String status) => CpDocUpload(documentId: id, frontImage: 'https://f', status: status);

    test('the flag decides, the uploads of the Commodities types tell checking from refused', () {
      expect(ComRules.docState(true, const {}, types), ComDocState.approved);
      expect(ComRules.docState(null, {'trade_reg': up('trade_reg', 'uploaded')}, types), ComDocState.needed, reason: 'missing = not sent');
      expect(ComRules.docState(false, {'trade_reg': up('trade_reg', 'uploaded')}, types), ComDocState.checking);
      expect(ComRules.docState(false, {'trade_reg': up('trade_reg', 'approved'), 'id_card': up('id_card', 'rejected')}, types), ComDocState.refused);
      expect(ComRules.docState(false, {'licence': up('licence', 'rejected')}, types), ComDocState.needed, reason: 'a carpool document does not count');
      expect(ComRules.docState(false, const {'trade_reg': CpDocUpload(documentId: 'trade_reg', status: 'rejected')}, types), ComDocState.needed, reason: 'an entry without a photo is not sent');
      expect(ComRules.commoditiesUploads({'licence': up('licence', 'approved'), 'id_card': up('id_card', 'uploaded')}, types).keys, ['id_card']);
      expect([for (final s in ComDocState.values) ComRules.docStateKey(s)], [ComRules.docsNeededKey, ComRules.docsCheckingKey, ComRules.docsRefusedKey, ComRules.docsApprovedKey]);
    });

    test('the photos: JPG, PNG or WEBP, sent with their own type', () {
      expect([ComRules.photoExtension('/a/b.JPEG'), ComRules.photoExtension('c.png'), ComRules.photoExtension('d.webp'), ComRules.photoExtension('noext')], ['.jpg', '.png', '.webp', '.jpg']);
      expect([ComRules.photoExtension('e.heic'), ComRules.photoExtension('f.pdf')], [null, null]);
      expect([ComRules.contentType('.png'), ComRules.contentType('.webp'), ComRules.contentType('.jpg')], ['image/png', 'image/webp', 'image/jpeg']);
      expect(ComRules.maxPhotoBytes, 8 * 1024 * 1024);
    });
  });

  group('the website\'s pages (spec 3.6; design D1)', () {
    test('each page, no trailing slash, no empty query, ids encoded', () {
      expect(ComWebsite.itemPage('cmi_1').toString(), 'https://spideli.com/commodities/item/cmi_1');
      expect(ComWebsite.postPage(sectionId: 'sec 1').toString(), 'https://spideli.com/commodities/post?sectionId=sec+1');
      expect(ComWebsite.postPage().toString(), 'https://spideli.com/commodities/post');
      expect(ComWebsite.postPage(sectionId: ' ').toString(), 'https://spideli.com/commodities/post');
      expect(ComWebsite.editPage('cmi_1').toString(), 'https://spideli.com/commodities/post/cmi_1/edit');
      expect(ComWebsite.editPage('cmi_1', extend: true).toString(), 'https://spideli.com/commodities/post/cmi_1/edit?extend=1');
      expect(ComWebsite.myPage(tab: 'posts', withdraw: 'cmi_1').toString(), 'https://spideli.com/my-commodities?tab=posts&withdraw=cmi_1');
      expect(ComWebsite.myPage(tab: 'other').toString(), 'https://spideli.com/my-commodities');
      expect(ComWebsite.dealPayPage('cmdd_1').toString(), 'https://spideli.com/commodities/deal/cmdd_1/pay');
      expect(ComWebsite.itemPage('a/b').toString(), 'https://spideli.com/commodities/item/a%2Fb');
      expect(ComWebsite.itemPage('x', base: 'http://10.0.2.2:18091//').toString(), 'http://10.0.2.2:18091/commodities/item/x');
      expect(ComWebsite.documentsPage(base: '').toString(), 'https://spideli.com/commodities/documents');
    });
  });
}
