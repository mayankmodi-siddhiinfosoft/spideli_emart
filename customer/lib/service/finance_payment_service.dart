import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/controllers/wallet_controller.dart';
import 'package:customer/payment/create_razor_pay_order_model.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateways.dart';
import 'package:customer/payment/rozorpay_conroller.dart';
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/finance_payment_rules.dart';
import 'package:customer/utils/finance_pocket_rules.dart';
import 'package:customer/utils/finance_security_rules.dart';
import 'package:customer/utils/finance_topup_rules.dart';
import 'package:customer/utils/finance_wallet_rules.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:customer/service/finance_wallet_service.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:uuid/uuid.dart';

/// The app's payment gateways for one Spideli Finance payment
/// (.claude/FINANCE-DIRECT-FIRESTORE.md section 2.3): the checkouts of the
/// shopping wallet ([WalletController]) with its per-region settings, run
/// for an amount and a currency, reporting the gateway's transaction id.
class FinanceCheckout {
  final WalletController _ctrl;

  /// The gateways the admin enabled for the user's region (FinanceGateways keys).
  final Set<String> enabled;

  FinanceCheckout._(this._ctrl, this.enabled);

  /// Loads the gateway settings of the user's Finance region (the region
  /// chosen in Spideli Finance's profile, client point 97; the shopping region
  /// when there is none). Never throws: no gateway when they cannot be read.
  /// With [website] (F14, "Add money"), MyCoolPay, MyPVIT, Sebpay and PI-SPI
  /// are offered by their settings documents as the website reads them
  /// (FinanceTopups.offeredIn), since the website takes those payments.
  static Future<FinanceCheckout> open({bool website = false}) async {
    // Not registered with Get: its onInit (the shopping wallet's history) does not run.
    final ctrl = WalletController();
    try {
      final user = await FireStoreUtils.getUserProfile(FireStoreUtils.getCurrentUid());
      if (user != null) ctrl.userModel.value = user;
      await RegionService.ensureLoaded();
      await ctrl.getPaymentSettings(regionId: FinanceRegion.currentId ?? RegionService.customerRegionId);
    } catch (e) {
      debugPrint('finance checkout: gateway settings not loaded: ${e.runtimeType}');
    }
    final enabled = <String>{
      if (ctrl.orangeMoneyModel.value.enable == true) FinanceGateways.orangeMoney,
      if (ctrl.flutterWaveModel.value.isEnable == true) FinanceGateways.flutterwave,
      if (ctrl.stripeModel.value.isEnabled == true) FinanceGateways.stripe,
      if (ctrl.payPalModel.value.isEnabled == true) FinanceGateways.paypal,
      if (ctrl.payStackModel.value.isEnable == true) FinanceGateways.payStack,
      if (ctrl.mercadoPagoModel.value.isEnabled == true) FinanceGateways.mercadoPago,
      if (ctrl.xenditModel.value.enable == true) FinanceGateways.xendit,
      if (ctrl.midTransModel.value.enable == true) FinanceGateways.midTrans,
      if (ctrl.payFastModel.value.isEnable == true) FinanceGateways.payFast,
      if (ctrl.razorPayModel.value.isEnabled == true) FinanceGateways.razorpay,
      // MyCoolPay, MyPVIT, Sebpay: only in their own country (RegionService.gatewaySettings).
      if (!website)
        for (final g in HostedGateways.all)
          if (ctrl.hostedSettings[g.method]?.enable == true) g.financeKey,
    };
    if (website) enabled.addAll(await _websiteGateways(FinanceRegion.currentId ?? RegionService.customerRegionId));
    return FinanceCheckout._(ctrl, enabled);
  }

  /// F14: the website gateways a top-up in [regionId] may use.
  static Future<Set<String>> _websiteGateways(String? regionId) async {
    final out = <String>{};
    await Future.wait([
      for (final g in HostedGateways.all)
        if (FinanceTopups.isWebsite(g.financeKey))
          FirebaseFirestore.instance.collection('settings').doc(g.settingsDoc).get().then((s) {
            // Spec section 1, as the website offers them: an empty regionIds
            // is every region (the currency then decides), not the gateway's
            // own country as the app's in-app #92 checkouts read it.
            if (FinanceTopups.offeredIn(s.data(), regionId)) out.add(g.financeKey);
          }).catchError((Object e) => debugPrint('finance top-up: ${g.settingsDoc} not read: ${e.runtimeType}')),
    ]);
    return out;
  }

  /// Runs [gateway]'s checkout for [amount] (minor units of [currency]).
  /// Returns the funding to post (the gateway and its transaction id: a
  /// generated checkout id when the gateway gives none). Throws a
  /// [FinanceException] `payment_not_completed` (with the gateway's message
  /// as `details.message`) when the payment did not go through.
  Future<FinanceFunding> pay(BuildContext context, {required String gateway, required int amount, required String currency}) async {
    if (!enabled.contains(gateway) || !FinanceGateways.chargeable(gateway, amount, currency)) throw const FinanceException('gateway_unavailable');
    final c = _ctrl;
    final done = Completer<FinanceFunding>();
    c.chargeCurrency = currency;
    c.chargeUnits = FinanceGateways.units(gateway, amount, currency);
    c.onPaid = (method, reference) async {
      if (done.isCompleted) return;
      final String ref = (reference ?? '').trim().isNotEmpty ? reference!.trim() : 'chk_${const Uuid().v4()}';
      done.complete(FinanceFunding.gateway(gateway, ref));
    };
    c.onPaymentFailed = (method, message) {
      if (!done.isCompleted) done.completeError(FinanceException('payment_not_completed', {if ((message ?? '').isNotEmpty) 'message': message}));
    };
    final String major = FinanceGateways.major(amount, currency);
    try {
      switch (gateway) {
        case FinanceGateways.stripe:
          await c.stripeMakePayment(amount: major);
        case FinanceGateways.paypal:
          if (!context.mounted) throw const FinanceException('payment_not_completed');
          c.paypalPaymentSheet(major, context);
        case FinanceGateways.payStack:
          await c.payStackPayment(major);
        case FinanceGateways.mercadoPago:
          if (!context.mounted) throw const FinanceException('payment_not_completed');
          await c.mercadoPagoMakePayment(context: context, amount: major);
        case FinanceGateways.flutterwave:
          if (!context.mounted) throw const FinanceException('payment_not_completed');
          await c.flutterWaveInitiatePayment(context: context, amount: major);
        case FinanceGateways.payFast:
          if (!context.mounted) throw const FinanceException('payment_not_completed');
          await c.payFastPayment(context: context, amount: major);
        case FinanceGateways.midTrans:
          if (!context.mounted) throw const FinanceException('payment_not_completed');
          await c.midtransMakePayment(context: context, amount: major);
        case FinanceGateways.orangeMoney:
          if (!context.mounted) throw const FinanceException('payment_not_completed');
          await c.orangeMakePayment(context: context, amount: major);
        case FinanceGateways.xendit:
          if (!context.mounted) throw const FinanceException('payment_not_completed');
          await c.xenditPayment(context, FinanceGateways.majorNum(amount, currency));
        case FinanceGateways.razorpay:
          final CreateRazorPayOrderModel? order =
              await RazorPayController().createOrderRazorPay(amount: FinanceGateways.majorNum(amount, currency).toDouble(), razorpayModel: c.razorPayModel.value);
          if (order == null) throw const FinanceException('payment_not_completed');
          c.openCheckout(amount: FinanceGateways.majorNum(amount, currency), orderId: order.id);
        case FinanceGateways.myCoolPay:
        case FinanceGateways.myPvit:
        case FinanceGateways.sebpayCm:
        case FinanceGateways.sebpayGn:
        case FinanceGateways.pispi:
          // Opened and confirmed by the server; the reference is its payment id.
          await c.hostedGatewayPayment(amount: major, method: HostedGateways.ofFinanceKey(gateway)!.method);
        default:
          throw const FinanceException('gateway_unavailable');
      }
      final funding = await done.future;
      // PayPal closes its page just after reporting the payment: let it go
      // before the next sheet opens over it.
      if (gateway == FinanceGateways.paypal) await Future<void>.delayed(const Duration(milliseconds: 400));
      return funding;
    } on FinanceException {
      ShowToastDialog.closeLoader();
      rethrow;
    } catch (e) {
      ShowToastDialog.closeLoader();
      if (done.isCompleted) {
        // The gateway reported first (a late error after its success).
        return done.future;
      }
      debugPrint('finance checkout $gateway failed: ${e.runtimeType}');
      // No answer: whether the gateway took the money is not known (F27).
      if (TransactionGuard.failureOf(e) == TransactionFailure.unconfirmed) throw const FinanceException('network');
      throw const FinanceException('payment_not_completed');
    } finally {
      c.onPaid = null;
      c.onPaymentFailed = null;
      c.chargeCurrency = null;
      c.chargeUnits = null;
    }
  }

  void close() {
    try {
      _ctrl.razorPay.clear();
    } catch (_) {
      // Already cleared.
    }
  }
}

/// Direct Firestore writes of Spideli Finance (no Cloud Functions): one
/// batch per operation, checked by the security rules, idempotent through
/// the request document's deterministic id.
abstract final class FinancePaymentService {
  static FirebaseFirestore get _db => debugDb ?? FirebaseFirestore.instance;

  /// Tests: the database instead of the app's (FinanceWalletService's too).
  @visibleForTesting
  static FirebaseFirestore? debugDb;

  static FirebaseFirestore get db => _db;

  /// The ledger transaction id of a request key (`1697000000000-abc...`):
  /// `tx_<millis>_<random>`, the same on every retry of that request.
  static String txIdOf(String requestKey) => 'tx_${requestKey.replaceAll('-', '_')}';

  /// Commits [writes] in one batch. [guard] is the path of the request
  /// document the batch creates (create-only for the rules): when the
  /// commit fails and that document exists and belongs to the user ([owner]
  /// field), an earlier attempt of the same request went through, and its
  /// data is returned. Null after a normal commit. A refusal by the rules
  /// becomes `permission_denied`, a lost connection `network`.
  static Future<Map<String, dynamic>?> commit(List<FinanceWrite> writes, {String? guard, String owner = 'userId'}) async {
    if (FinanceService.uid.isEmpty) throw const FinanceException('sign_in_required');
    try {
      await FinanceLedger.commit(writes, db: _db);
      return null;
    } catch (e) {
      if (guard != null) {
        try {
          final snap = await _db.doc(guard).get(const GetOptions(source: Source.server)).timeout(TransactionGuard.readLimit);
          final data = snap.data();
          if (snap.exists && data != null && data[owner] == FinanceService.uid) return {...data, 'id': snap.id};
        } catch (_) {
          // Unknown: report the commit's own error.
        }
      }
      throw mapError(e);
    }
  }

  /// A Firestore / network failure as a [FinanceException].
  static FinanceException mapError(Object e) {
    if (e is FinanceException) return e;
    // F27: nothing was sent, or no answer came (it may have gone through).
    if (e is OfflineException) return const FinanceException('offline');
    if (e is AlreadyDoneException) return const FinanceException('already_done');
    if (TransactionGuard.failureOf(e) == TransactionFailure.unconfirmed) return const FinanceException('network');
    if (e is FirebaseException) {
      switch (e.code) {
        case 'permission-denied':
          return const FinanceException('permission_denied');
        case 'unauthenticated':
          return const FinanceException('sign_in_required');
        // A transaction that kept meeting newer data. ('not-found' keeps its
        // code: the internal transfer retries on it; FinancePayErrors words it.)
        case 'aborted':
          return const FinanceException('state_changed');
        case 'failed-precondition':
          return const FinanceException('service_unavailable');
      }
      return FinanceException(e.code);
    }
    return const FinanceException('unknown');
  }

  /// Reads a document of the user's own (a guard, a request).
  static Future<Map<String, dynamic>?> read(String path) async {
    try {
      final snap = await _db.doc(path).get().timeout(FinanceLedger.readLimit);
      return snap.data() == null ? null : {...snap.data()!, 'id': snap.id};
    } catch (e) {
      throw mapError(e);
    }
  }

  /// Fails with `finance_restricted` when the admin restricted the user for
  /// [scope] (`users/{uid}.financeRestriction`; 'all' covers every scope).
  /// Checked before any payment is taken; the rules refuse it anyway, so a
  /// profile that cannot be read does not block here.
  static Future<void> requireAllowed(String scope) async {
    Map<String, dynamic>? profile;
    try {
      profile = (await _db.collection('users').doc(FinanceService.uid).get().timeout(FinanceLedger.readLimit)).data();
    } catch (_) {
      return;
    }
    if (FinanceRestriction.blocks(profile, scope)) throw const FinanceException('finance_restricted');
  }

  /// Fails with `insufficient_funds` unless the user's [currency] wallet
  /// holds [total]. Returns the wallet (its id, whether it exists, its balance).
  static Future<({String id, bool exists, int balance})> requireBalance(String currency, int total) async {
    final ({String id, bool exists, int balance}) w;
    try {
      w = await FinanceLedger.wallet(FinanceService.uid, currency, db: _db);
    } catch (e) {
      throw mapError(e);
    }
    if (!w.exists || w.balance < total) throw const FinanceException('insufficient_funds');
    return w;
  }

  /// The account a payment of [total] in [currency] comes out of, checked
  /// to hold it: the user's wallet, or (F17) the pocket [funding] names
  /// (their own, active, in [currency]). [fundingSource] is what the request
  /// records about a pocket (null for the wallet). The rules refuse any
  /// other account anyway; this says why first.
  static Future<({String id, bool exists, int balance, Map<String, dynamic>? fundingSource})> requireSource(
      FinanceFunding funding, String currency, int total) async {
    if (!funding.isPocket) {
      final w = await requireBalance(currency, total);
      return (id: w.id, exists: w.exists, balance: w.balance, fundingSource: null);
    }
    final String pocketId = funding.pocketId ?? '';
    final Map<String, dynamic>? account, name;
    try {
      final results = await Future.wait([
        _db.doc('financial_accounts/${FinanceLedger.pocketAccountId(pocketId)}').get(),
        _db.doc('${PocketRules.collection}/$pocketId').get(),
      ]).timeout(FinanceLedger.readLimit);
      account = results[0].data();
      name = results[1].data();
    } catch (e) {
      throw mapError(e);
    }
    final String? refused = PocketRules.payRefusal(uid: FinanceService.uid, currency: currency, total: total, account: account, name: name);
    if (refused != null) throw FinanceException(refused);
    final int balance = (account!['balance'] as num?)?.toInt() ?? 0;
    return (
      id: FinanceLedger.pocketAccountId(pocketId),
      exists: true,
      balance: balance,
      fundingSource: PocketRules.fundingSource(pocketId, (name!['name'] ?? '').toString()),
    );
  }

  // ── A payment a gateway has taken (F27) ────────────────────────────────

  /// The scope of a payment already taken ([recordCharged]).
  static const String chargedScope = 'financeCharged';

  /// What [recordCharged] needs to know, read BEFORE the gateway opens: the
  /// connection may be gone once it has taken the money. Throws when it
  /// cannot be read: nothing is charged then.
  static Future<({String regionId, String walletId, bool walletExists})> beforeCharge(String currency) async {
    await TransactionGuard.requireOnline();
    final String region = await FinanceRegion.require();
    final w = await FinanceLedger.wallet(FinanceService.uid, currency, db: _db);
    return (regionId: region, walletId: w.id, walletExists: w.exists);
  }

  /// What a gateway payment of [amount] becomes when its operation cannot be
  /// recorded: a deposit into the customer's own wallet, once per payment
  /// (`payment_receipts/{receiptId}`, which the operation creates too).
  /// [plain]: "Add money", the deposit itself.
  static List<GuardWrite> chargedWrites({
    required String uid,
    required FinanceFunding funding,
    required int amount,
    required String currency,
    required ({String regionId, String walletId, bool walletExists}) before,
    bool plain = false,
  }) =>
      FinanceLedger.guardWrites(FinanceRegion.stamp(
          WalletRules.depositWrites(
            uid: uid,
            currency: currency,
            amount: amount,
            funding: funding,
            wallet: (id: before.walletId, exists: before.walletExists),
            purposeKind: plain ? null : 'payment_receipts',
            purposeId: plain ? null : funding.receiptId,
          ),
          before.regionId));

  /// Runs [submit], the operation paid by [funding], which a gateway has
  /// ALREADY taken: the payment is first kept on the device, so a lost
  /// connection or a killed app does not lose it ([chargedWrites] are saved
  /// when the connection is back). Throws [UnconfirmedException] with `paid`.
  static Future<Map<String, dynamic>> recordCharged({
    required FinanceFunding funding,
    required int amount,
    required String currency,
    required ({String regionId, String walletId, bool walletExists}) before,
    required Future<Map<String, dynamic>> Function() submit,
    bool plain = false,
  }) async {
    FinanceException.tellGuard();
    tellCharged();
    final String receipt = funding.receiptId!;
    Future<Map<String, dynamic>> sent() async {
      final Map<String, dynamic> reply;
      try {
        reply = await submit();
      } on OfflineException {
        // "Nothing was sent" is only true of the operation: the payment is kept.
        throw const FinanceException('network');
      } on TransactionBusyException {
        throw const FinanceException('network');
      } on FinanceException catch (e) {
        // F36: the admin switched the service off once the gateway had taken
        // the money: it goes to the customer's wallet, never lost (this
        // deposit never checks the wallet's switch: it is not a new one).
        final String? off = e.serviceOffText;
        if (off == null) rethrow;
        return kept(await FinanceWalletService.depositGateway(
          funding: funding,
          currency: currency,
          amount: amount,
          purposeKind: plain ? null : 'payment_receipts',
          purposeId: plain ? null : receipt,
          regionId: before.regionId,
        ), off);
      }
      if (await _recorded(receipt)) return reply;
      // The operation was done without this payment (made already by an
      // earlier one): its money goes to the customer's wallet.
      final op = await FinanceWalletService.depositGateway(
        funding: funding,
        currency: currency,
        amount: amount,
        purposeKind: plain ? null : 'payment_receipts',
        purposeId: plain ? null : receipt,
        regionId: before.regionId,
      );
      return {'status': 'succeeded', 'reference': op['reference'] ?? '', 'instructions': "The money is now in your Spideli Finance wallet.".tr};
    }

    try {
      return await TransactionGuard.run<Map<String, dynamic>>(
        sent,
        scope: '$chargedScope|$receipt',
        id: receipt,
        label: 'Payment',
        checks: [GuardCheck('payment_receipts/$receipt')],
        writes: chargedWrites(uid: FinanceService.uid, funding: funding, amount: amount, currency: currency, before: before, plain: plain),
        limit: TransactionGuard.gatewayLimit,
        precheck: false,
        // The money is recorded; the operation it pays finishes from there.
        readBack: sent,
      );
    } on TransactionBusyException {
      // It is being saved to the wallet right now: never a second tap here.
      throw const UnconfirmedException(paid: true);
    }
  }

  /// F36: the reply of a gateway payment kept in the wallet because its
  /// service was switched off ([why], already in words) once it was taken:
  /// `kept`, so the sheet says "Payment received", not the operation's title.
  static Map<String, dynamic> kept(Map<String, dynamic> deposit, String why) => {
        'status': 'succeeded',
        'kept': true,
        'reference': deposit['reference'] ?? '',
        'instructions': '$why\n${"The money is now in your Spideli Finance wallet.".tr}',
      };

  /// Whether the gateway payment [receipt] funded anything, as the server
  /// has it. Throws when it cannot be known.
  static Future<bool> _recorded(String receipt) async {
    try {
      return (await _db.doc('payment_receipts/$receipt').get(const GetOptions(source: Source.server)).timeout(TransactionGuard.readLimit)).exists;
    } on FirebaseException catch (e) {
      // The rules may not let a receipt be read before it exists.
      if (e.code == 'permission-denied' || e.code == 'not-found') return false;
      rethrow;
    }
  }

  /// The charged payments a sheet still offers to finish (receipt ids).
  static final Set<String> onScreen = {};

  /// Tells the customer when a payment kept on the device was saved to their
  /// wallet instead of paying its operation (F27).
  static void tellCharged() => TransactionGuard.settled[chargedScope] = (p, done) async {
        if (!done || p.uid != TransactionGuard.uid() || onScreen.contains(p.id) || !await savedToWallet(p.id)) return;
        // In place of the guard's "Confirmed", which follows this.
        Future<void>.delayed(const Duration(milliseconds: 300), () {
          if (Get.overlayContext == null) return;
          ShowToastDialog.closeLoader();
          Get.dialog<void>(Builder(
            builder: (context) => AlertDialog(
              content: Text(savedMessage.tr),
              actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text('OK'.tr))],
            ),
          ));
        });
      };

  static const String savedMessage =
      'Your payment is in your Spideli Finance wallet. The operation it was for was not done: you can pay it again from the wallet.';

  /// Whether the payment [receipt] only reached the wallet ([recordCharged]).
  static Future<bool> savedToWallet(String receipt) async {
    try {
      final op = (await _db.doc('wallet_operations/$receipt').get(const GetOptions(source: Source.server)).timeout(TransactionGuard.readLimit)).data();
      final Object? purpose = op?['purpose'];
      return purpose is Map && purpose['kind'] == 'payment_receipts';
    } catch (_) {
      return false;
    }
  }

  /// What pays an operation of the gateway payment [funding]: the customer's
  /// wallet once the payment was saved there ([recordCharged]).
  static Future<FinanceFunding> payerOf(FinanceFunding funding, Future<Map<String, dynamic>?> Function(String path) read) async {
    final String? receipt = funding.receiptId;
    if (receipt == null) return funding;
    return await read('wallet_operations/$receipt') == null ? funding : const FinanceFunding.wallet();
  }
}
