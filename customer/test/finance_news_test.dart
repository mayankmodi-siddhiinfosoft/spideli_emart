// Client point 75: Spideli Finance > Markets > News said "Something went
// wrong / Could not load the news." on live. Its read (the published news,
// newest first by publishedAt) needs the composite index finance_news
// (published ASC, publishedAt DESC), which was never deployed there, so
// Firestore refused it before running it (failed-precondition). Neither
// fake_cloud_firestore nor the emulator ever asks for an index: [_Live] does,
// as the live project. The app keeps the ordered read and, refused so, reads
// the published news without an order (500 at most), the newest 60 sorted on
// the phone, still live. A date written as text or as a number no longer
// hides an item. Every failed read is in the device log with its code; any
// refusal other than the missing index still shows the error with Try again.
import 'dart:async';
import 'dart:math' show Random;

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/finance/intelligence_screens.dart';
import 'package:customer/service/finance_group_service.dart';
import 'package:customer/service/finance_intel_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_intel_rules.dart';
import 'package:customer/utils/finance_region_rules.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/foundation.dart' show DebugPrintCallback;
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Firestore as the live project answers. A query with an equality filter
/// and an order on another field needs a composite index; the collections of
/// [noIndexes] have none (finance_news's was never deployed), so such a read
/// is refused before it runs, as live refuses it (`failed-precondition`).
/// The collections of [denied] are refused by the security rules. Everything
/// else is [real]'s. With [cached], a refused listener first gets what the
/// phone's cache holds, as on a phone that read the news before (Firestore
/// keeps what it read), and only then the refusal.
class _Live extends Fake implements FirebaseFirestore {
  _Live(this.real, {this.noIndexes = const {}, Set<String>? denied, this.cached = false}) : denied = denied ?? {};

  final FakeFirebaseFirestore real;
  final Set<String> noIndexes;
  final Set<String> denied;
  final bool cached;

  /// Every query read or listened to, in order, as Firestore plans it.
  final List<String> reads = [];

  /// The listeners open now: one left open keeps reading.
  int listening = 0;

  FirebaseException? _refusal(_LiveQuery q) {
    if (noIndexes.contains(q.path) && q.needsIndex) {
      return FirebaseException(
        plugin: 'cloud_firestore',
        code: 'failed-precondition',
        message: 'The query requires an index. You can create it here: https://console.firebase.google.com/v1/r/project/demo/firestore/indexes?create_composite=demo',
      );
    }
    if (denied.contains(q.path)) return FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied', message: 'Missing or insufficient permissions.');
    return null;
  }

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => _LiveCollection(this, real.collection(path));

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => real.doc(path);
}

// ignore: subtype_of_sealed_class
/// A query of [_Live]: the real one ([inner]) and what Firestore plans it
/// by, its equality filters, its orders and its limit. Each step returns a
/// new one carrying them.
class _LiveQuery extends Fake implements Query<Map<String, dynamic>> {
  _LiveQuery(this.db, this.path, this.inner, {this.equal = const [], this.orders = const [], this.max});

  final _Live db;
  final String path;
  final Query<Map<String, dynamic>> inner;
  final List<(String, Object)> equal;
  final List<(String, bool)> orders;
  final int? max;

  /// An equality filter and an order on another field: no automatic index
  /// serves it.
  bool get needsIndex => equal.isNotEmpty && orders.any((o) => !equal.any((e) => e.$1 == o.$1));

  _LiveQuery _next(Query<Map<String, dynamic>> inner, {(String, Object)? equal, (String, bool)? order, int? max}) =>
      _LiveQuery(db, path, inner, equal: [...this.equal, ?equal], orders: [...orders, ?order], max: max ?? this.max);

  @override
  String toString() => [
        path,
        for (final (field, value) in equal) 'where $field == $value',
        for (final (field, descending) in orders) 'order by $field ${descending ? 'desc' : 'asc'}',
        if (max != null) 'limit $max',
      ].join(' ');

  @override
  Query<Map<String, dynamic>> where(
    Object field, {
    Object? isEqualTo,
    Object? isNotEqualTo,
    Object? isLessThan,
    Object? isLessThanOrEqualTo,
    Object? isGreaterThan,
    Object? isGreaterThanOrEqualTo,
    Object? arrayContains,
    Iterable<Object?>? arrayContainsAny,
    Iterable<Object?>? whereIn,
    Iterable<Object?>? whereNotIn,
    bool? isNull,
  }) =>
      _next(
        inner.where(
          field,
          isEqualTo: isEqualTo,
          isNotEqualTo: isNotEqualTo,
          isLessThan: isLessThan,
          isLessThanOrEqualTo: isLessThanOrEqualTo,
          isGreaterThan: isGreaterThan,
          isGreaterThanOrEqualTo: isGreaterThanOrEqualTo,
          arrayContains: arrayContains,
          arrayContainsAny: arrayContainsAny,
          whereIn: whereIn,
          whereNotIn: whereNotIn,
          isNull: isNull,
        ),
        equal: isEqualTo == null ? null : ('$field', isEqualTo),
      );

  @override
  Query<Map<String, dynamic>> orderBy(Object field, {bool descending = false}) => _next(inner.orderBy(field, descending: descending), order: ('$field', descending));

  @override
  Query<Map<String, dynamic>> limit(int limit) => _next(inner.limit(limit), max: limit);

  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> snapshots({bool includeMetadataChanges = false, ListenSource source = ListenSource.defaultSource}) {
    db.reads.add('$this');
    final FirebaseException? refused = db._refusal(this);
    if (refused != null && db.cached) {
      return () async* {
        yield await inner.get();
        throw refused;
      }();
    }
    if (refused != null) return Stream<QuerySnapshot<Map<String, dynamic>>>.error(refused);
    return Stream<QuerySnapshot<Map<String, dynamic>>>.multi((listener) {
      db.listening++;
      final reading = inner.snapshots(includeMetadataChanges: includeMetadataChanges, source: source).listen(listener.add, onError: listener.addError, onDone: listener.close);
      listener.onCancel = () {
        db.listening--;
        return reading.cancel();
      };
    });
  }

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) {
    db.reads.add('$this');
    final FirebaseException? refused = db._refusal(this);
    return refused != null ? Future<QuerySnapshot<Map<String, dynamic>>>.error(refused) : inner.get(options);
  }
}

// ignore: subtype_of_sealed_class
class _LiveCollection extends _LiveQuery implements CollectionReference<Map<String, dynamic>> {
  _LiveCollection(_Live db, this.ref) : super(db, ref.path, ref);

  final CollectionReference<Map<String, dynamic>> ref;

  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) => ref.doc(path);
}

/// [FinanceIntelService.news] listened to, as the News tab listens: each
/// list it gives (as ids) and each error.
class _Watch {
  _Watch() {
    _sub = FinanceIntelService.news().listen((l) => lists.add([for (final n in l) n.id]), onError: errors.add);
  }

  late final StreamSubscription<List<FinanceNews>> _sub;
  final List<List<String>> lists = [];
  final List<Object> errors = [];

  Future<void> close() => _sub.cancel();
}

Matcher _code(String code) => isA<FirebaseException>().having((e) => e.code, 'code', code);

const String _home = 'yaounde';

/// The news read newest first by Firestore (as the app has always read
/// them), and the read without an order that needs no composite index.
const String _ordered = 'finance_news where published == true order by publishedAt desc limit 60';
const String _indexFree = 'finance_news where published == true limit 500';

void main() {
  late FakeFirebaseFirestore real;

  /// A news item as the admin panel publishes it (publishedAt a Timestamp).
  Future<void> publish(String id, DateTime at, {bool published = true, String title = '', String category = 'economy'}) => real.doc('finance_news/$id').set({
        'published': published,
        'title': title.isEmpty ? 'News $id' : title,
        'summary': 'What happened ($id).',
        'source': 'BEAC',
        'url': 'https://www.beac.int/$id',
        'category': category,
        'country': 'CM',
        'publishedAt': Timestamp.fromDate(at),
      });

  setUp(() => real = FakeFirebaseFirestore());
  tearDown(() => FinanceIntelService.debugDb = null);

  group('the news read', () {
    final List<String> logged = [];
    late DebugPrintCallback before;

    setUp(() {
      logged.clear();
      before = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) => logged.add(message ?? '');
    });
    tearDown(() => debugPrint = before);

    Future<void> seedFour() async {
      await publish('a', DateTime(2026, 12, 10, 9));
      await publish('b', DateTime(2026, 12, 12, 9));
      await publish('c', DateTime(2026, 12, 11, 9));
      await publish('draft', DateTime(2026, 12, 13, 9), published: false);
    }

    test('on live, without the finance_news index: the news load newest first, drafts left out, and stay live; the refusal is in the device log', () async {
      final db = _Live(real, noIndexes: {'finance_news'});
      FinanceIntelService.debugDb = db;
      await seedFour();
      final w = _Watch();
      addTearDown(w.close);
      await pumpEventQueue();

      expect(w.errors, isEmpty, reason: 'not "Could not load the news."');
      expect(w.lists.last, ['b', 'c', 'a']);
      expect(db.reads, [_ordered, _indexFree], reason: 'the ordered read first; refused for want of the index, the read without an order');
      expect(logged, hasLength(1));
      expect(logged.single, allOf(contains('finance_news'), contains('failed-precondition'), contains('The query requires an index. You can create it here: https://console.firebase.google.com/')));

      await publish('d', DateTime(2026, 12, 14, 9));
      await pumpEventQueue();
      expect(w.lists.last, ['d', 'b', 'c', 'a'], reason: 'a new item comes on top, without reopening the tab');
      await real.doc('finance_news/b').update({'published': false});
      await pumpEventQueue();
      expect(w.lists.last, ['d', 'c', 'a'], reason: 'an unpublished item goes');
      expect(db.reads, hasLength(2), reason: 'one listener, kept open');
      expect(w.errors, isEmpty);
      expect(db.listening, 1);
      unawaited(w.close());
      await pumpEventQueue();
      expect(db.listening, 0, reason: 'closing the tab closes the read without an order');
    });

    test('on live, read before: the news from the phone\'s cache, then the refusal; the news stay, the read without an order takes over', () async {
      final db = _Live(real, noIndexes: {'finance_news'}, cached: true);
      FinanceIntelService.debugDb = db;
      await seedFour();
      final w = _Watch();
      addTearDown(w.close);
      await pumpEventQueue();

      expect(w.errors, isEmpty, reason: 'not "Could not load the news." once a list was shown');
      expect(w.lists, [
        ['b', 'c', 'a'],
        ['b', 'c', 'a'],
      ], reason: 'from the cache, then from the read without an order');
      expect(db.reads, [_ordered, _indexFree]);
      await publish('d', DateTime(2026, 12, 14, 9));
      await pumpEventQueue();
      expect(w.lists.last, ['d', 'b', 'c', 'a']);
    });

    test('with the index (as on the emulator): the ordered read alone, newest first, live, nothing logged', () async {
      final db = _Live(real);
      FinanceIntelService.debugDb = db;
      await seedFour();
      final w = _Watch();
      addTearDown(w.close);
      await pumpEventQueue();

      expect(w.lists.last, ['b', 'c', 'a']);
      await real.doc('finance_news/b').update({'published': false});
      await pumpEventQueue();
      expect(w.lists.last, ['c', 'a']);
      expect(db.reads, [_ordered]);
      expect(w.errors, isEmpty);
      expect(logged, isEmpty);
      expect(db.listening, 1);
      unawaited(w.close());
      await pumpEventQueue();
      expect(db.listening, 0, reason: 'closing the tab closes the ordered read');
    });

    test('refused by the security rules: the refusal reaches the screen (Try again), with its code in the device log; nothing else is tried', () async {
      final db = _Live(real, denied: {'finance_news'});
      FinanceIntelService.debugDb = db;
      await seedFour();
      final w = _Watch();
      addTearDown(w.close);
      await pumpEventQueue();

      expect(w.lists, isEmpty);
      expect(w.errors, [_code('permission-denied')]);
      expect(db.reads, [_ordered]);
      expect(logged, [allOf(contains('finance_news'), contains('permission-denied'), contains('Missing or insufficient permissions.'))]);
    });

    test('without the index and refused by the rules: both failures are in the device log; the refusal reaches the screen', () async {
      final db = _Live(real, noIndexes: {'finance_news'}, denied: {'finance_news'});
      FinanceIntelService.debugDb = db;
      await seedFour();
      final w = _Watch();
      addTearDown(w.close);
      await pumpEventQueue();

      expect(w.lists, isEmpty);
      expect(w.errors, [_code('permission-denied')]);
      expect(db.reads, [_ordered, _indexFree]);
      expect(logged, hasLength(2));
      expect(logged.first, allOf(contains('finance_news'), contains('failed-precondition')));
      expect(logged.last, allOf(contains('finance_news'), contains('permission-denied')));
    });

    test('on live: the newest 60 of the published news, whichever way the date is written; an unreadable item never hides the others', () async {
      final db = _Live(real, noIndexes: {'finance_news'});
      FinanceIntelService.debugDb = db;
      // 65 news, one an hour from 1 December, written in no order.
      final hours = [for (int h = 0; h < 65; h++) h]..shuffle(Random(75));
      for (final h in hours) {
        await publish('h$h', DateTime(2026, 12, 1).add(Duration(hours: h)));
      }
      final Map<String, dynamic> item = {'published': true, 'title': 'Cocoa prices rise', 'source': 'Reuters', 'url': 'https://www.reuters.com/x', 'category': 'markets'};
      // Dated as text, in epoch milliseconds and in epoch seconds.
      await real.doc('finance_news/text').set({...item, 'publishedAt': '2026-12-15T08:00:00Z'});
      await real.doc('finance_news/millis').set({...item, 'publishedAt': DateTime.utc(2026, 12, 16, 10).millisecondsSinceEpoch});
      await real.doc('finance_news/seconds').set({...item, 'publishedAt': DateTime.utc(2026, 12, 14, 7).millisecondsSinceEpoch ~/ 1000});
      // Hidden, as before: no readable date (and never one taken from
      // updatedAt or createdAt), no source, no title, not published as true.
      final Timestamp latest = Timestamp.fromDate(DateTime(2026, 12, 17));
      await real.doc('finance_news/bad_date').set({...item, 'publishedAt': '10/12/2026'});
      await real.doc('finance_news/no_date').set({...item, 'updatedAt': latest, 'createdAt': latest});
      await real.doc('finance_news/no_source').set({...item, 'source': ' ', 'publishedAt': latest});
      await real.doc('finance_news/no_title').set({...item, 'title': '', 'publishedAt': latest});
      await real.doc('finance_news/text_published').set({...item, 'published': 'true', 'publishedAt': latest});
      final w = _Watch();
      addTearDown(w.close);
      await pumpEventQueue();

      expect(w.errors, isEmpty);
      final List<String> ids = w.lists.last;
      expect(ids, hasLength(60), reason: 'the newest 60 of the 68 readable');
      expect(ids.take(4), ['millis', 'text', 'seconds', 'h64']);
      expect(ids.last, 'h8');
      expect(ids, [
        'millis',
        'text',
        'seconds',
        for (int h = 64; h >= 8; h--) 'h$h',
      ]);
      for (final hidden in ['bad_date', 'no_date', 'no_source', 'no_title', 'text_published']) {
        expect(ids, isNot(contains(hidden)));
      }
    });

    test('a date written as ISO-8601 text or as epoch seconds or milliseconds dates the item; updatedAt or createdAt never do', () {
      final DateTime moment = DateTime.utc(2026, 12, 10, 9);
      FinanceNews? read(Object? publishedAt, [Map<String, dynamic> extra = const {}]) => FinanceNews.fromMap({
            'id': 'n1',
            'published': true,
            'title': 'BEAC keeps its rate',
            'source': 'BEAC',
            'publishedAt': ?publishedAt,
            ...extra,
          }, FinanceGroupService.toDate);

      for (final Object written in [
        Timestamp.fromDate(moment),
        '2026-12-10T09:00:00Z',
        ' 2026-12-10T09:00:00.000Z ',
        '2026-12-10T10:00:00+01:00',
        1796893200000, // epoch milliseconds
        1796893200, // epoch seconds
        1796893200.0,
        '1796893200', // epoch seconds as text (ISO alone would read the year 179691)
        '1796893200000',
      ]) {
        final DateTime? at = read(written)?.publishedAt;
        expect(at, isNotNull, reason: '$written (${written.runtimeType}) hides the item');
        expect(at!.isAtSameMomentAs(moment), isTrue, reason: '$written read as $at');
      }
      for (final String day in ['2026-12-10', '20261210']) {
        expect(read(day)!.publishedAt!.isAtSameMomentAs(DateTime(2026, 12, 10)), isTrue, reason: '$day, text without a zone: the local day');
      }

      for (final Object? unreadable in [
        null,
        '',
        'not a date',
        '10/12/2026',
        '99999-01-01', // after any Timestamp
        0,
        -5,
        double.nan,
        double.infinity,
        1e300,
        253402300800000, // epoch milliseconds of the year 10000
        true,
        {'seconds': 1796893200},
      ]) {
        expect(read(unreadable), isNull, reason: '$unreadable');
      }
      final Timestamp changed = Timestamp.fromDate(moment);
      expect(read(null, {'updatedAt': changed, 'createdAt': changed}), isNull, reason: 'never dated by when the document was changed or created');
    });
  });

  group('Markets > News', () {
    String tr(Locale locale, String text) => switch (locale.languageCode) {
          'fr' => frFR[text]!,
          'ar' => arAR[text]!,
          _ => enUS[text]!,
        };

    Widget host(Widget home, Locale locale) => GetMaterialApp(
          theme: DsTheme.light(),
          translationsKeys: {'en_US': enUS, 'fr_FR': frFR, 'ar_AR': arAR},
          locale: locale,
          builder: EasyLoading.init(
            builder: (context, child) => Directionality(textDirection: locale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr, child: child!),
          ),
          home: home,
        );

    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    void sized(WidgetTester tester) {
      tester.view.physicalSize = const Size(420, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
    }

    Finder text(String s) => find.text(s, findRichText: true);

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Preferences.initPref();
      TransactionGuard.reset();
      EasyLoading.instance.animationDuration = Duration.zero;
      FireStoreUtils.fireStore = real;
      FinanceService.debugUid = 'me';
      FinanceService.debugDb = real;
      TransactionGuard.db = () => real;
      TransactionGuard.uid = () => 'me';
      NetworkMonitor.probe = () async => true;
      FinanceRegion.uidSource = () => 'me';
      await real.doc('users/me').set({'id': 'me', 'regionIds': [_home]});
      Constant.userModel = UserModel(id: 'me', regionIds: [_home]);
      await real.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'isActive': true});
      await real.doc('regions/$_home').set({'id': _home, 'name': 'Yaounde', 'currencyId': 'xaf', 'financeEnabled': true, 'publish': true});
      await RegionService.ensureLoaded(force: true);
      await FinanceRegion.choose(_home);
      // The admin offers stocks and news (the News chip of the client's screenshot).
      await real.doc('finance_settings/${_home}_${FinanceModules.intelligence}').set({
        'regionId': _home,
        'module': FinanceModules.intelligence,
        'markets': {'enabled': true, 'stocks': true, 'news': true},
      });
      await publish('older', DateTime(2026, 12, 10, 9), title: 'BEAC keeps its policy rate');
      await publish('newer', DateTime(2026, 12, 12, 9), title: 'Cocoa prices rise in Douala', category: 'analysis');
    });

    tearDown(() {
      FinanceService.debugUid = null;
      FinanceService.debugDb = null;
      TransactionGuard.reset();
      Constant.userModel = null;
    });

    for (final Locale locale in const [Locale('en', 'US'), Locale('fr', 'FR'), Locale('ar', 'AR')]) {
      testWidgets('on live, without the index: the news, newest first, not "Could not load the news." (${locale.languageCode})', (tester) async {
        sized(tester);
        final db = _Live(real, noIndexes: {'finance_news'});
        FinanceIntelService.debugDb = db;
        await tester.pumpWidget(host(const IntelligenceScreen(view: IntelligenceView.markets), locale));
        await settle(tester);
        await tester.tap(text(tr(locale, 'News')));
        await settle(tester);

        expect(text(tr(locale, 'Could not load the news.')), findsNothing);
        expect(text('Cocoa prices rise in Douala'), findsOneWidget);
        expect(text('BEAC keeps its policy rate'), findsOneWidget);
        expect(tester.getTopLeft(text('Cocoa prices rise in Douala')).dy, lessThan(tester.getTopLeft(text('BEAC keeps its policy rate')).dy), reason: 'newest first');
        expect(db.reads.where((r) => r.startsWith('finance_news')), [_ordered, _indexFree]);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('refused by the rules: "Could not load the news." with Try again, which reads them again once allowed', (tester) async {
      sized(tester);
      const Locale en = Locale('en', 'US');
      final db = _Live(real, denied: {'finance_news'});
      FinanceIntelService.debugDb = db;
      await tester.pumpWidget(host(const IntelligenceScreen(view: IntelligenceView.markets), en));
      await settle(tester);
      await tester.tap(text('News'));
      await settle(tester);

      expect(text('Could not load the news.'), findsOneWidget);
      expect(text('Something went wrong'), findsOneWidget);
      expect(text('Cocoa prices rise in Douala'), findsNothing);
      expect(db.reads.where((r) => r.startsWith('finance_news')), [_ordered], reason: 'only a missing index leads to the read without an order');

      db.denied.clear();
      await tester.tap(text('Try again'));
      await settle(tester);
      expect(text('Could not load the news.'), findsNothing);
      expect(text('Cocoa prices rise in Douala'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
