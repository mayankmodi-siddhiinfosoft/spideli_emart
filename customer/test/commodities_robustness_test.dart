import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/models/commodities_model.dart';
import 'package:customer/screen_ui/commodities/commodities_widgets.dart';
import 'package:customer/screen_ui/finance/finance_topup_screen.dart';
import 'package:customer/service/commodities_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/commodities_rules.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Spideli Commodities (APP-SPEC-CO-COMMODITIES; design
/// .qa/specs/COMMODITIES-DESIGN.md D1, D2, D10), the review of 22 Dec 2026:
/// data of the wrong shape never throws, "Valid until" is the day the
/// customer chose whatever the phone's time zone, a website page's status
/// never closes the page on the phone's cache, and a second tap opens no
/// second page.
void main() {
  group('lenient data (the models never throw)', () {
    test('a date out of DateTime\'s range, from any shape, is no date', () {
      for (final Object v in [9007199254740991, 1e300, -1e300, '99999999999999999', {'seconds': 1e15}, {'_seconds': '1e14'}]) {
        expect(comDate(v), isNull, reason: '$v');
      }
      expect(comDate(1766361600000), DateTime.fromMillisecondsSinceEpoch(1766361600000));
      expect(comDate(1766361600000.4), DateTime.fromMillisecondsSinceEpoch(1766361600000));
      expect(comDate({'seconds': 1766361600, 'nanoseconds': 5000000}), DateTime.fromMillisecondsSinceEpoch(1766361600005));
      expect([comDate(double.nan), comDate(''), comDate('soon'), comDate(const []), comDate(true)], everyElement(isNull));
    });

    test('a post, an interest and a deal of every wrong type read as empty, never throw', () {
      final Map<String, dynamic> junk = {
        'code': {'a': 1},
        'section': 7,
        'kind': ['service'],
        'title': null,
        'quantity': 'lots',
        'price': 'NaN',
        'priceOnRequest': 'yes',
        'photos': 'https://x.test/a.jpg',
        'validUntil': 1e300,
        'createdAt': {'seconds': 'x'},
        'updatedAt': '45/13/2026',
        'interestCount': 1e300,
        'fee': 'percent',
        'amount': {'v': 1},
        'units': 'kg',
        'order': 'first',
        'active': 1,
        'status': ['open'],
      };
      final ComItem i = ComItem.fromJson(junk, id: 'x');
      expect([i.code, i.centre, i.kind, i.title, i.quantity, i.price, i.priceOnRequest, i.photos, i.validUntil, i.createdAt, i.updatedAt, i.fee, i.status],
          ['', 'available', 'product', '', null, null, false, isEmpty, null, null, null, null, '']);
      expect(i.interestCount, isA<int>());
      final ComInterest n = ComInterest.fromJson(junk, id: 'n');
      expect([n.price, n.quantity, n.status, n.createdAt], [null, null, 'new', null]);
      final ComDeal d = ComDeal.fromJson(junk, id: 'd');
      expect([d.amount, d.fee, d.status, ComRules.feeAmount(d), ComRules.sellerReceives(d)], [null, null, '', null, null]);
      expect(ComProduct.fromJson(junk, id: 'p').units, isEmpty);
      expect([ComCategory.fromJson(junk, id: 'c').order, ComCategory.fromJson(junk, id: 'c').active], [0, false]);
    });

    test('a documents record whose list is not a list holds no document', () {
      for (final Object? v in [null, 'trade_reg', {'documentId': 'trade_reg'}, 3]) {
        expect(ComService.uploadsOf({'documents': v}), isEmpty, reason: '$v');
      }
      final uploads = ComService.uploadsOf({
        'documents': [
          'trade_reg',
          null,
          {'documentId': 'id_card', 'frontImage': 'https://x.test/f.jpg', 'status': 'uploaded'},
        ],
      });
      expect(uploads.keys, ['id_card']);
      expect(ComRules.docState(false, ComService.uploadsOf({'documents': 'x'}), ['id_card']), ComDocState.needed);
    });

    test('amounts never end on a dot', () {
      expect([ComRules.plain(12.001), ComRules.plain(12.1), ComRules.plain(99.999), ComRules.plain(1200), ComRules.plain(0.5), ComRules.plain(-3.004)], ['12', '12.1', '100', '1200', '0.5', '-3']);
    });
  });

  group('the region ladder (spec 2.1; design D2)', () {
    ComRegion? region({List<String> section = const ['in', 'cm'], List<String> mine = const [], String iso = '', String phone = ''}) => ComRules.customerRegion(
          sectionRegionIds: section,
          userRegionIds: mine,
          countryIso: iso,
          phoneCode: phone,
          currencyOf: (id) => const {'in': 'inr', 'cm': 'XAF', 'nocur': ''}[id] ?? '',
          countryOf: (id) => const {'in': 'IN', 'cm': 'cm', 'nocur': 'CM'}[id],
        );

    test('the dial code however the account writes it: +237, 237, 00237', () {
      for (final String p in ['+237', '237', ' 00237 ', '+00237']) {
        expect(region(phone: p)?.id, 'cm', reason: p);
      }
      expect(region(phone: '+91')?.currency, 'INR');
      expect(region(phone: '000'), isNull, reason: 'zeros only are no code');
    });

    test('a region without a currency never counts, even when it is the account\'s own', () {
      expect(region(section: ['nocur', 'in'], mine: ['nocur'], iso: 'CM')?.id, 'in', reason: 'design D2 rung 5: the only candidate');
      expect(region(section: ['nocur', 'in', 'cm'], mine: ['nocur'], iso: 'IN')?.id, 'in');
      expect(region(section: ['nocur', 'cm'], mine: [' nocur ', ' cm ']), const ComRegion(id: 'cm', name: 'cm', currency: 'XAF'));
      expect(region(section: ['nocur']), isNull, reason: 'the only region, but no currency');
    });
  });

  group('"Valid until" is the day the customer chose (spec 2.3)', () {
    test('23:59:59 UTC of the day is that day in every time zone; another time is the phone\'s day', () {
      expect(comUntilDay(DateTime.utc(2026, 12, 30, 23, 59, 59)), comDay(DateTime(2026, 12, 30)));
      expect(comUntilDay(DateTime.utc(2026, 12, 30, 23, 59, 59).toLocal()), comDay(DateTime(2026, 12, 30)));
      expect(comUntilDay(DateTime.utc(2026, 12, 31, 23, 59)), comDay(DateTime(2026, 12, 31)));
      expect(comUntilDay(DateTime(2026, 12, 30, 10)), comDay(DateTime(2026, 12, 30)));
      expect(comUntilDay(DateTime(2026, 12, 30, 23, 59, 59)).isNotEmpty, isTrue);
    });
  });

  group('a website page\'s status is the server\'s, never the cache\'s (D1)', () {
    late _CacheDb db;

    setUp(() {
      db = _CacheDb();
      FireStoreUtils.fireStore = db;
      ComService.uidSource = () => 'alice';
      ComService.now = () => DateTime(2026, 12, 22, 10);
    });

    test('each query carries exactly the rules\' filter, nothing more (D4: the rules are not filters)', () async {
      Future<List<String>> filtersOf(Future<void> Function() read) async {
        db.filters.clear();
        await read();
        return [...db.filters];
      }

      expect(await filtersOf(() => ComService.watchPublished('sec', regionId: 'yde').first), ['com_items.sectionId==sec', 'com_items.status==open', 'com_items.regionId==yde']);
      expect(await filtersOf(() => ComService.watchPublished('sec').first), ['com_items.sectionId==sec', 'com_items.status==open'], reason: 'no region known: every region');
      expect(await filtersOf(() => ComService.watchMine().first), ['com_items.ownerId==alice']);
      expect(await filtersOf(() => ComService.watchMyInterests().first), ['com_interests.userId==alice']);
      expect(await filtersOf(() => ComService.interestFor('m1').first), ['com_interests.userId==alice', 'com_interests.itemId==m1']);
      expect(await filtersOf(() => ComService.watchMyDeals().first), unorderedEquals(['com_deals.buyerId==alice', 'com_deals.sellerId==alice']));
    });

    test('a post the cache still holds but the server deleted is not the new post', () async {
      db.cached['com_items'] = {
        'old': {'ownerId': 'alice', 'status': 'open'},
        'deleted': {'ownerId': 'alice', 'status': 'open', 'code': 'CMD-000009'},
      };
      db.server['com_items'] = {
        'old': {'ownerId': 'alice', 'status': 'open'},
      };
      final FinanceTopupScreen b = comPostBrowser(sectionId: 'sec', before: {'old'});
      expect(await b.status!.first, isNull, reason: 'the page stays open');
      expect(db.metadataAsked, [true], reason: 'asked for the server\'s confirmation, even when nothing changed');
      expect((await ComService.watchMine().first).map((i) => i.id), containsAll(['old', 'deleted']), reason: 'the lists still show the cache at once');
    });

    test('Edit, Withdraw, Pay and I\'m interested follow the server\'s document', () async {
      db.cached['com_items'] = {
        'm1': {'ownerId': 'alice', 'status': 'cancelled'},
      };
      db.server['com_items'] = {
        'm1': {'ownerId': 'alice', 'status': 'open'},
      };
      db.cached['com_deals'] = {
        'd1': {'buyerId': 'alice', 'status': 'paid'},
      };
      db.server['com_deals'] = {
        'd1': {'buyerId': 'alice', 'status': 'awaiting_payment', 'payment': 'spideli'},
      };
      db.cached['com_interests'] = {
        'cmn_1': {'userId': 'alice', 'itemId': 'm1', 'status': 'new'},
      };
      db.server['com_interests'] = {};
      final ComItem m1 = ComItem.fromJson({'ownerId': 'alice', 'status': 'open'}, id: 'm1');
      final FinanceTopupScreen withdraw = comWithdrawBrowser(m1);
      final Map<String, dynamic>? first = await withdraw.status!.first;
      expect([first?['status'], withdraw.isFinal!(first)], ['open', false]);
      final FinanceTopupScreen edit = comEditBrowser(m1, before: {'status': 'open', 'updatedAt': null, 'validUntil': null});
      final Map<String, dynamic>? edited = await edit.status!.first;
      expect(edit.isFinal!(edited), isFalse);
      final FinanceTopupScreen pay = comPayBrowser(ComDeal.fromJson(db.server['com_deals']!['d1']!, id: 'd1'));
      final Map<String, dynamic>? paid = await pay.status!.first;
      expect([paid?['status'], pay.isFinal!(paid)], ['awaiting_payment', false]);
      final FinanceTopupScreen interest = comInterestBrowser(m1);
      expect(await interest.status!.first, isNull);
      expect(db.metadataAsked, everyElement(isTrue));
      expect((await ComService.watchItem('m1').first)?.status, 'cancelled', reason: 'the post\'s own page still shows the cache at once');
    });
  });

  group('a second tap opens no second page (D1)', () {
    late FakeFirebaseFirestore fake;
    final List<FinanceTopupScreen> opened = [];
    Completer<Map<String, dynamic>?>? page;

    setUp(() async {
      fake = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = fake;
      ComService.uidSource = () => 'alice';
      ComService.now = () => DateTime(2026, 12, 22, 10);
      NetworkMonitor.probe = () async => true;
      NetworkMonitor.offline.value = false;
      TransactionGuard.reset();
      opened.clear();
      page = null;
      websiteIdToken = () async => 'tok';
      openWebsitePage = (browser) async {
        opened.add(browser);
        return page?.future;
      };
    });

    tearDown(() {
      websiteIdToken = () async => null;
      openWebsitePage = (browser) async => await Get.to<Map<String, dynamic>?>(() => browser);
    });

    Future<void> idle(WidgetTester tester) async {
      bool over = false;
      EasyLoading.dismiss(animation: false).whenComplete(() => over = true);
      for (int i = 0; i < 100 && !(over && !EasyLoading.isShow); i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      }
      expect(over && !EasyLoading.isShow, isTrue, reason: 'no loader or toast left');
    }

    testWidgets('two taps on Pay: one page; once it is prepared, or refused, a new tap works', (tester) async {
      EasyLoading.instance
        ..animationDuration = Duration.zero
        ..displayDuration = const Duration(milliseconds: 1);
      await tester.pumpWidget(GetMaterialApp(builder: EasyLoading.init(), home: const Scaffold()));
      await idle(tester);
      final Map<String, dynamic> d1 = {'buyerId': 'alice', 'sellerId': 'zed', 'status': 'awaiting_payment', 'payment': 'spideli', 'amount': 10000, 'currency': 'XAF'};
      await tester.runAsync(() async {
        await fake.doc('com_deals/d1').set(d1);
        await fake.doc('com_deals/d2').set({...d1, 'status': 'settled'});
      });
      final ComDeal deal = ComDeal.fromJson(d1, id: 'd1');
      await tester.runAsync(() async {
        final List<Map<String, dynamic>?> both = await Future.wait([openComPay(deal), openComPay(deal)]);
        expect(both, [null, null]);
      });
      await idle(tester);
      expect(opened, hasLength(1), reason: 'the second tap opened nothing');

      // Refused (the deal is done): nothing opens, and the next tap still works.
      opened.clear();
      await tester.runAsync(() => openComPay(ComDeal.fromJson(d1, id: 'd2')));
      await idle(tester);
      expect(opened, isEmpty);
      page = Completer<Map<String, dynamic>?>();
      late Future<Map<String, dynamic>?> open;
      await tester.runAsync(() async {
        open = openComPay(deal);
        for (int i = 0; i < 50 && opened.isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      expect(opened, hasLength(1), reason: 'the guard was released after the refusal');
      page!.complete({'status': 'paid'});
      await tester.runAsync(() async => expect(await open, {'status': 'paid'}));
      await idle(tester);
      expect(tester.takeException(), isNull);
    });
  });
}

// -----------------------------------------------------------------------------
// A Firestore whose listeners first give the phone's cache, then the server
// (only what the service calls: collection, doc, where, snapshots).
// -----------------------------------------------------------------------------

class _CacheDb implements FirebaseFirestore {
  /// Collection -> id -> data, as the cache and the server hold them.
  final Map<String, Map<String, Map<String, dynamic>>> cached = {};
  final Map<String, Map<String, Map<String, dynamic>>> server = {};

  /// `includeMetadataChanges` of each listener.
  final List<bool> metadataAsked = [];

  /// The filters of each query, as `collection.field==value`.
  final List<String> filters = [];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #collection) return _Col(this, invocation.positionalArguments.first as String);
    return super.noSuchMethod(invocation);
  }
}

// ignore: subtype_of_sealed_class
class _Col implements CollectionReference<Map<String, dynamic>> {
  final _CacheDb db;
  @override
  final String path;

  _Col(this.db, this.path);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #where) {
      db.filters.add('$path.${invocation.positionalArguments.first}==${invocation.namedArguments[#isEqualTo]}');
      if (invocation.namedArguments.keys.any((k) => k != #isEqualTo && invocation.namedArguments[k] != null)) db.filters.add('$path: not an equality');
      return this;
    }
    if (invocation.memberName == #doc) return _Doc(db, path, invocation.positionalArguments.first as String);
    if (invocation.memberName == #snapshots) {
      db.metadataAsked.add(invocation.namedArguments[#includeMetadataChanges] == true);
      _QuerySnap of(Map<String, Map<String, dynamic>>? docs, bool cache) =>
          _QuerySnap([for (final MapEntry<String, Map<String, dynamic>> e in (docs ?? const {}).entries) _Snap(e.key, e.value, cache)], cache);
      return Stream<QuerySnapshot<Map<String, dynamic>>>.fromIterable([of(db.cached[path], true), of(db.server[path], false)]);
    }
    return super.noSuchMethod(invocation);
  }
}

// ignore: subtype_of_sealed_class
class _Doc implements DocumentReference<Map<String, dynamic>> {
  final _CacheDb db;
  final String col;
  @override
  final String id;

  _Doc(this.db, this.col, this.id);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #snapshots) {
      db.metadataAsked.add(invocation.namedArguments[#includeMetadataChanges] == true);
      return Stream<DocumentSnapshot<Map<String, dynamic>>>.fromIterable([_Snap(id, db.cached[col]?[id], true), _Snap(id, db.server[col]?[id], false)]);
    }
    return super.noSuchMethod(invocation);
  }
}

class _Meta implements SnapshotMetadata {
  @override
  final bool isFromCache;

  _Meta(this.isFromCache);

  @override
  bool get hasPendingWrites => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _Snap implements QueryDocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic>? _data;
  final bool cache;

  _Snap(this.id, this._data, this.cache);

  @override
  Map<String, dynamic> data() => _data!;

  @override
  bool get exists => _data != null;

  @override
  SnapshotMetadata get metadata => _Meta(cache);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _QuerySnap implements QuerySnapshot<Map<String, dynamic>> {
  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;
  final bool cache;

  _QuerySnap(this.docs, this.cache);

  @override
  SnapshotMetadata get metadata => _Meta(cache);

  @override
  int get size => docs.length;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
