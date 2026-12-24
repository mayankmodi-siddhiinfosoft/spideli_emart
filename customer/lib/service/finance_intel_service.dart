import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/service/finance_group_service.dart';
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/utils/finance_intel_rules.dart';
import 'package:customer/utils/finance_region_rules.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

/// Economic intelligence, markets, investor matching and the AI coach for
/// the customer app (.claude/FINANCE-APP-CONTRACT.md section 17,
/// .claude/FINANCE-DIRECT-FIRESTORE.md section 3.11). Every figure is read
/// from what the ADMIN published from approved, licensed sources
/// (indicators, rates, opportunities, market data, news). The customer
/// writes only their own documents, directly (checked by the security
/// rules): `investor_profiles/{uid}`, `investor_watchlists/{uid}` and
/// `opportunity_interests/{opportunityId}_{uid}`. The coach runs on a
/// server (no AI key in the app) and is turned off until one exists.
abstract final class FinanceIntelService {
  static FirebaseFirestore get _db => debugDb ?? FirebaseFirestore.instance;

  /// Tests: the database instead of the app's.
  @visibleForTesting
  static FirebaseFirestore? debugDb;
  static String get _uid => FinanceService.uid;
  static DateTime? Function(dynamic) get _toDate => FinanceGroupService.toDate;

  /// The intelligence settings of the customer's Finance region
  /// (`finance_settings/{regionId}_intelligence`), or null.
  static Future<IntelligenceConfig?> config() async {
    final raw = await FinanceRegion.settings(FinanceModules.intelligence);
    return IntelligenceConfig.parse(raw, regionCurrency: FinanceRegion.currency);
  }

  /// F36: the whole service is closed while the admin has switched
  /// intelligence off in the customer's region (`service_off`): no profile,
  /// interest, watch or coach question is sent. Taking back what the
  /// customer gave never is refused: an interest already shared, a watched
  /// security, the coach's consent, its history.
  static Future<void> requireOn() => FinanceRegion.requireOn(FinanceModules.intelligence);

  // ── Indicators and exchange rates ──────────────────────────────────────

  /// The published indicators of [country] that carry their source, period and update time.
  static Stream<List<Indicator>> indicators(String country) =>
      _db.collection('economic_indicators').where('published', isEqualTo: true).where('country', isEqualTo: country).limit(100).snapshots().map((s) {
        final docs = s.docs.toList()..sort((a, b) => _order(a.data()).compareTo(_order(b.data())));
        return docs.map((d) => Indicator.fromMap({...d.data(), 'id': d.id}, _toDate)).where((i) => i.complete).toList();
      });

  /// Past values of an indicator, oldest first: (period, value).
  static Stream<List<(String, double)>> indicatorHistory(String indicatorId) => _db
      .collection('economic_indicator_history')
      .where('indicatorId', isEqualTo: indicatorId)
      .orderBy('periodEnd', descending: true)
      .limit(40)
      .snapshots()
      .map((s) => [
            for (final d in s.docs.reversed)
              if (d.data()['value'] is num) (d.data()['period']?.toString() ?? '', (d.data()['value'] as num).toDouble()),
          ]);

  /// The newest rate of each [quotes] currency with [base], in both
  /// directions: the panel posts one per pair (`USD_XAF`, `XAF_INR`; spec
  /// F47), and [FxConverter.latest] inverts the one out of [base]. Read pair
  /// by pair, as the wallet's conversion reads its rate.
  static Stream<List<FxRate>> rates(String base, List<String> quotes) => _pairs([
        for (final q in quotes) ...['${q}_$base', '${base}_$q'],
      ], 1);

  /// One pair over time, from both of its directions, oldest first
  /// ([FxConverter.history]).
  static Stream<List<FxRate>> rateHistory(String from, String to) =>
      _pairs(['${from}_$to', '${to}_$from'], 90).map((all) => FxConverter.history(all, from, to));

  /// The newest [limit] snapshots of each pair in [pairs], together, kept
  /// current. An error of any pair is the stream's.
  static Stream<List<FxRate>> _pairs(List<String> pairs, int limit) {
    late final StreamController<List<FxRate>> out;
    final List<StreamSubscription<QuerySnapshot<Map<String, dynamic>>>> subscriptions = [];
    final Map<String, List<FxRate>> byPair = {};
    out = StreamController<List<FxRate>>(
      onListen: () {
        for (final pair in pairs.toSet()) {
          subscriptions.add(_db
              .collection('exchange_rate_snapshots')
              .where('pair', isEqualTo: pair)
              .orderBy('observedAt', descending: true)
              .limit(limit)
              .snapshots()
              .listen((s) {
            byPair[pair] = s.docs.map((d) => FxRate.fromMap(d.data(), _toDate)).whereType<FxRate>().toList();
            // Once every pair has answered, so a screen never shows half.
            if (byPair.length == pairs.toSet().length) out.add([for (final rates in byPair.values) ...rates]);
          }, onError: out.addError));
        }
        if (pairs.isEmpty) out.add(const []);
      },
      onCancel: () async {
        for (final s in subscriptions) {
          await s.cancel();
        }
      },
    );
    return out.stream;
  }

  // ── Opportunities and matching ─────────────────────────────────────────

  static Stream<List<Opportunity>> opportunities() => _db
      .collection('investment_opportunities')
      .where('published', isEqualTo: true)
      .limit(100)
      .snapshots()
      .map((s) => s.docs.map((d) => Opportunity.fromMap({...d.data(), 'id': d.id}, _toDate)).toList());

  static Stream<Opportunity?> opportunity(String id) =>
      _db.collection('investment_opportunities').doc(id).snapshots().map((s) => s.data() == null ? null : Opportunity.fromMap({...s.data()!, 'id': s.id}, _toDate));

  static Stream<Map<String, dynamic>?> investorProfile() => _db.collection('investor_profiles').doc(_uid).snapshots().map((s) => s.data());

  /// Saves the user's own investor profile (values from the admin's [config]).
  static Future<void> saveInvestorProfile(
    MatchingConfig config, {
    required String currency,
    required List<String> sectors,
    required List<String> countries,
    required List<String> types,
    required int minTicket,
    required int maxTicket,
    required int maxRisk,
    required int maxHorizonMonths,
  }) =>
      _guard(() async {
        final String uid = _signedIn();
        final String? problem = IntelPlans.profileProblem(config, currency: currency, minTicket: minTicket, maxTicket: maxTicket);
        if (problem != null) throw FinanceException(problem);
        await requireOn();
        await _commit(IntelPlans.investorProfile(
          uid,
          config,
          currency: currency,
          sectors: sectors,
          countries: countries,
          types: types,
          minTicket: minTicket,
          maxTicket: maxTicket,
          maxRisk: maxRisk,
          maxHorizonMonths: maxHorizonMonths,
        ));
      });

  /// The user's own answer to an opportunity, live: true (interest shared),
  /// false (not for me), null (no answer yet, or it cannot be read).
  static Stream<bool?> myInterest(String opportunityId) {
    final String uid = FinanceService.uid;
    if (uid.isEmpty) return Stream<bool?>.value(null);
    return _db
        .collection('opportunity_interests')
        .doc('${opportunityId}_$uid')
        .snapshots()
        .map<bool?>((s) => s.data() == null ? null : s.data()!['interested'] == true)
        .handleError((Object _) {});
  }

  /// Tells the project owner the user is interested (their name and email
  /// go with it), or hides the opportunity. No money moves. F36: sharing an
  /// interest is refused while intelligence is switched off; withdrawing
  /// one (the name and email are removed) or hiding the opportunity never is.
  static Future<void> respond(String opportunityId, bool interested, {String message = ''}) => _guard(() async {
        final String uid = _signedIn();
        if (interested) await requireOn();
        final snap = await _db.collection('investment_opportunities').doc(opportunityId).get().timeout(FinanceLedger.readLimit);
        final o = snap.data() == null ? null : Opportunity.fromMap({...snap.data()!, 'id': snap.id}, _toDate);
        if (o == null || !o.isOpen(DateTime.now())) throw const FinanceException('opportunity_closed');
        final user = Constant.userModel;
        await _commit(IntelPlans.respond(
          opportunityId: opportunityId,
          uid: uid,
          interested: interested,
          message: message,
          name: user?.fullName() ?? '',
          email: user?.email ?? '',
        ));
      });

  // ── Markets (published by the admin from licensed feeds) ──────────────

  /// Every published security (stocks, ETFs, bonds, indices), live: each
  /// price change of the feed arrives as it is published.
  static Stream<List<MarketSecurity>> securities() => _db
      .collection('market_securities')
      .where('published', isEqualTo: true)
      .limit(500)
      .snapshots()
      .map((s) => s.docs.map((d) => MarketSecurity.fromMap({...d.data(), 'id': d.id}, _toDate)).whereType<MarketSecurity>().toList()..sort(MarketSecurity.byName));

  /// One security, live; null when it is no longer published.
  static Stream<MarketSecurity?> security(String id) =>
      _gone(_db.collection('market_securities').doc(id).snapshots().map((s) => s.data() == null ? null : MarketSecurity.fromMap({...s.data()!, 'id': s.id}, _toDate)));

  /// The closing prices of a security, oldest first (the last 120).
  static Stream<List<(DateTime, double)>> priceHistory(String securityId) => _db
      .collection('market_price_history')
      .where('securityId', isEqualTo: securityId)
      .orderBy('date', descending: true)
      .limit(120)
      .snapshots()
      .map((s) => closingPrices(s.docs.map((d) => d.data()).toList(), _toDate));

  static Stream<List<IpoListing>> ipos() => _db
      .collection('ipo_listings')
      .where('published', isEqualTo: true)
      .limit(200)
      .snapshots()
      .map((s) => s.docs.map((d) => IpoListing.fromMap({...d.data(), 'id': d.id}, _toDate)).whereType<IpoListing>().toList()..sort(IpoListing.compare));

  static Stream<IpoListing?> ipo(String id) =>
      _gone(_db.collection('ipo_listings').doc(id).snapshots().map((s) => s.data() == null ? null : IpoListing.fromMap({...s.data()!, 'id': s.id}, _toDate)));

  static Stream<List<StockCollection>> collections() => _db
      .collection('stock_collections')
      .where('published', isEqualTo: true)
      .limit(100)
      .snapshots()
      .map((s) => s.docs.map((d) => StockCollection.fromMap({...d.data(), 'id': d.id})).whereType<StockCollection>().toList()
        ..sort((a, b) => a.order != b.order ? a.order.compareTo(b.order) : a.title.compareTo(b.title)));

  /// The published news the index-free read of [news] looks through for the
  /// newest (as many as [securities] reads).
  static const int newsReadLimit = 500;

  /// The latest published news and analyses, newest first
  /// ([FinanceNews.shown] of them), kept current.
  ///
  /// Read newest first by Firestore, which needs the composite index
  /// `finance_news (published ASC, publishedAt DESC)`. Point 75: where that
  /// index is missing (it was never deployed on live), Firestore refuses the
  /// read (`failed-precondition`); the published news are then read without
  /// an order ([newsReadLimit] at most), sorted here and kept current too.
  /// Every failure goes to the device log with its code and message; any
  /// other one (a refusal of the rules, say) is the stream's error, which the
  /// screen shows with Try again.
  static Stream<List<FinanceNews>> news() {
    final Query<Map<String, dynamic>> published = _db.collection('finance_news').where('published', isEqualTo: true);
    StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? reading;
    late final StreamController<List<FinanceNews>> out;
    // A StreamController, not an async* function: cancelling one of those
    // while it waits in `await for` leaves the listener open.
    void read(Query<Map<String, dynamic>> query, {required bool ordered}) {
      reading = query.snapshots().listen(
        (s) => out.add(FinanceNews.latest([for (final d in s.docs) {...d.data(), 'id': d.id}], _toDate)),
        onError: (Object e, StackTrace st) {
          _logFailed(ordered ? 'finance_news (newest first)' : 'finance_news (without the index)', e);
          // Closed meanwhile (this may run once the failed listener is gone).
          if (!out.hasListener) return;
          if (ordered && e is FirebaseException && e.code == 'failed-precondition') {
            read(published.limit(newsReadLimit), ordered: false);
          } else {
            out.addError(e, st);
          }
        },
        cancelOnError: true,
      );
    }

    out = StreamController<List<FinanceNews>>(
      onListen: () => read(published.orderBy('publishedAt', descending: true).limit(FinanceNews.shown), ordered: true),
      onCancel: () => reading?.cancel(),
    );
    return out.stream;
  }

  /// The ids of the user's watchlist (`investor_watchlists/{uid}`).
  static Stream<List<String>> watchlist() => _db.collection('investor_watchlists').doc(_uid).snapshots().map((s) => MarketPlans.watchlist(s.data()));

  /// Adds [securityId] to the user's watchlist ([watch]) or removes it.
  static Future<void> setWatched(String securityId, bool watch) => _guard(() async {
        final String uid = _signedIn();
        final current = MarketPlans.watchlist((await _db.collection('investor_watchlists').doc(uid).get().timeout(FinanceLedger.readLimit)).data());
        final String? problem = MarketPlans.watchProblem(current, securityId, watch);
        if (problem != null) throw FinanceException(problem);
        // Taking a security off the watchlist never is refused.
        if (watch) await requireOn();
        await _commit(MarketPlans.save(uid, MarketPlans.toggled(current, securityId, watch)));
      });

  // ── Coach ──────────────────────────────────────────────────────────────

  static Stream<CoachConsent?> consent() => _db.collection('coach_consents').doc(_uid).snapshots().map((s) => CoachConsent.fromMap(s.data()));

  static Future<void> acceptConsent(int version, bool shareSummary) async {
    await requireOn();
    await FinanceService.call('coachAcceptConsent', {'version': version, 'shareSummary': shareSummary});
  }

  static Future<void> setShareSummary(bool shareSummary) => FinanceService.call('coachUpdateConsent', {'shareSummary': shareSummary});

  static Future<void> withdrawConsent({required bool deleteHistory}) => FinanceService.call('coachWithdrawConsent', {'deleteHistory': deleteHistory});

  static Stream<List<Map<String, dynamic>>> sessions() => _db
      .collection('financial_coach_sessions')
      .where('userId', isEqualTo: _uid)
      .orderBy('updatedAt', descending: true)
      .limit(30)
      .snapshots()
      .map((s) => s.docs.map((d) => {...d.data(), 'id': d.id}).toList());

  static Stream<List<Map<String, dynamic>>> messages(String sessionId) => _db
      .collection('financial_coach_sessions')
      .doc(sessionId)
      .collection('messages')
      .orderBy('createdAt')
      .limitToLast(200)
      .snapshots()
      .map((s) => s.docs.map((d) => {...d.data(), 'id': d.id}).toList());

  /// Sends [text]; the server stores the question and the answer. Returns the session id.
  static Future<String> send({String? sessionId, required String topic, required String text}) async {
    await requireOn();
    final r = await FinanceService.call('coachSendMessage', {'sessionId': ?sessionId, 'topic': topic, 'text': text});
    return (r['sessionId'] ?? sessionId).toString();
  }

  static Future<void> deleteSession(String sessionId) => FinanceService.call('coachDeleteSession', {'sessionId': sessionId});

  static Future<void> feedback(String sessionId, String messageId, bool helpful) =>
      FinanceService.call('coachFeedback', {'sessionId': sessionId, 'messageId': messageId, 'helpful': helpful});
}

/// The admin's display order (`order`, lowest first; unset last).
int _order(Map<String, dynamic> m) => m['order'] is num ? (m['order'] as num).toInt() : 1 << 30;

String _signedIn() {
  final String uid = FinanceService.uid;
  if (uid.isEmpty) throw const FinanceException('sign_in_required');
  return uid;
}

/// [writes] all or nothing, online only: never a batch, which would be
/// queued offline and sent later (F27).
Future<void> _commit(List<FinanceWrite> writes) => FinanceLedger.commit(writes, db: FinanceIntelService._db);

/// [action], with a refusal of the security rules as
/// `FinanceException('permission_denied')`.
Future<T> _guard<T>(Future<T> Function() action) async {
  try {
    return await action();
  } on FirebaseException catch (e, st) {
    if (e.code == 'permission-denied') Error.throwWithStackTrace(const FinanceException('permission_denied'), st);
    rethrow;
  }
}

/// Why [what] could not be read ([e]), in the device log (logcat, release
/// builds too): the Firestore code and message, so a missing index
/// (`failed-precondition`, whose message carries the console link that
/// creates it) is told apart from a refusal of the rules (`permission-denied`).
void _logFailed(String what, Object e) {
  final String why = e is FirebaseException ? '${e.code}: ${e.message ?? ''}' : '${e.runtimeType}: $e';
  debugPrint('finance markets: $what not read ($why)');
}

/// A published document read by its id: one the admin unpublished (the
/// rules no longer let it be read) is gone (null), not an error.
Stream<T?> _gone<T>(Stream<T?> source) => source.transform(StreamTransformer<T?, T?>.fromHandlers(
      handleError: (e, st, sink) => e is FirebaseException && e.code == 'permission-denied' ? sink.add(null) : sink.addError(e, st),
    ));
