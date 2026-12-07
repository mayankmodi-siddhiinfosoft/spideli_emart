import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/service/finance_direct.dart';
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/service/finance_payment_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/finance_website_checkouts.dart';
import 'package:customer/utils/finance_region_rules.dart' show FinanceModules;
import 'package:customer/utils/finance_topup_rules.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

/// F14: a Finance top-up with a #92 gateway, run by the website
/// (APP-SPEC-F14-FINANCE-TOPUP-GATEWAYS). The app writes the request only;
/// the website starts the gateway and, once it confirms, credits the
/// wallet and completes the request.
abstract final class FinanceTopupService {
  static FirebaseFirestore get _db => debugDb ?? FirebaseFirestore.instance;

  /// Tests: the database instead of the app's.
  @visibleForTesting
  static FirebaseFirestore? debugDb;

  static String _target(String gateway, int amount, String currency) => 'topup:$currency:$gateway:$amount';

  static bool _isFinal(Map<String, dynamic> data) => TopupStatus.of(data['status'])?.isFinal == true;

  /// The top-up of [amount] of [currency] with [gateway] (F27): the one left
  /// unfinished, else a new one, made here ([create]).
  static Future<WebsiteCheckout> open({required String gateway, required int amount, required String currency}) async {
    await TransactionGuard.requireOnline();
    final WebsiteCheckout c = await WebsiteCheckouts.attempt(
      target: _target(gateway, amount, currency),
      choice: '',
      newId: () => _db.collection(FinanceTopups.collection).doc().id,
      read: read,
      isFinal: _isFinal,
    );
    if (c.data == null) await create(id: c.id, gateway: gateway, amount: amount, currency: currency);
    return c;
  }

  /// The customer is back from the top-up's page with its [last] data.
  static void settle({required String gateway, required int amount, required String currency, required Map<String, dynamic>? last}) =>
      WebsiteCheckouts.settle(_target(gateway, amount, currency), last, _isFinal);

  /// Creates `finance_topups/{id}` for [amount] (minor units) of [currency]
  /// with [gateway] (a FinanceTopups gateway), in the customer's Finance
  /// region. [id] is the same on every try ([open]). Online only: never
  /// queued to be sent later.
  static Future<void> create({required String id, required String gateway, required int amount, required String currency}) async {
    final String uid = FinanceService.uid;
    if (uid.isEmpty) throw const FinanceException('sign_in_required');
    if (!FinanceTopups.isWebsite(gateway)) throw const FinanceException('gateway_unavailable');
    if (amount <= 0) throw const FinanceException('amount_out_of_range');
    await FinancePaymentService.requireAllowed('wallet');
    final String region = await FinanceRegion.require();
    // F36: a new top-up, refused while the wallet is switched off (one
    // already made goes on to its end).
    await FinanceRegion.requireOn(FinanceModules.wallet, regionId: region);
    // The request is in the region's own currency (the website refuses any other).
    if (FinanceRegion.currency != currency) throw FinanceException('gateway_unavailable', {'currency': currency});
    final String path = '${FinanceTopups.collection}/$id';
    try {
      await FinanceDirect.commit([FinanceWrite(path, 'create', FinanceTopups.request(uid: uid, regionId: region, gateway: gateway, amount: amount, currency: currency))]);
    } catch (e) {
      // The answer was lost: the request may be there.
      final bool made = await _mine(path, uid);
      if (!made) throw FinancePaymentService.mapError(e);
    }
  }

  /// The top-up [id], live (null while it cannot be read).
  static Stream<Map<String, dynamic>?> watch(String id) =>
      _db.collection(FinanceTopups.collection).doc(id).snapshots().map((s) => s.data() == null ? null : {...s.data()!, 'id': s.id});

  /// The top-up [id] as the server has it now, not the device's copy (null
  /// when it does not exist).
  static Future<Map<String, dynamic>?> read(String id) async {
    final s = await _db.collection(FinanceTopups.collection).doc(id).get(const GetOptions(source: Source.server));
    return s.data() == null ? null : {...s.data()!, 'id': s.id};
  }

  /// The customer's top-ups the Wallet tab may list (at the gateway, paid
  /// and waiting for the team, or failed: FinanceTopups.shown picks them),
  /// newest first.
  static Stream<List<Map<String, dynamic>>> recent() => _db
      .collection(FinanceTopups.collection)
      .where('userId', isEqualTo: FinanceService.uid)
      .where('status', whereIn: FinanceTopups.listedStatuses)
      .snapshots()
      .map((s) => s.docs.map((d) => {...d.data(), 'id': d.id}).toList()
        ..sort((a, b) => _millis(b['createdAt']).compareTo(_millis(a['createdAt']))));

  /// The customer's Finance wallet balance in [currency] now (0 without one).
  static Future<int> balance(String currency) async => (await FinanceLedger.wallet(FinanceService.uid, currency, db: _db)).balance;

  static int _millis(Object? v) => v is Timestamp ? v.millisecondsSinceEpoch : 0;

  static Future<bool> _mine(String path, String uid) async {
    try {
      final snap = await _db.doc(path).get(const GetOptions(source: Source.server)).timeout(TransactionGuard.readLimit);
      return snap.exists && snap.data()?['userId'] == uid;
    } catch (_) {
      return false;
    }
  }
}
