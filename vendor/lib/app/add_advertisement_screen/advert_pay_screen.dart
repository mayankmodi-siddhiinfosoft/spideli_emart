import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/models/advertisement_model.dart';
import 'package:vendor/models/currency_model.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/service/advert_service.dart';
import 'package:vendor/themes/ds/ds.dart';
import 'package:vendor/utils/advert_payment_rules.dart';
import 'package:vendor/utils/transaction_guard.dart';
import 'package:vendor/utils/count_words.dart';

// Client point #113 (.qa/specs/APP-SPEC-113-ADVERT-PAYMENT.md 4 items 1-4):
// the price of an approved, unpaid advert and Pay. 23 Dec 2026, the client:
// the app pays through the website's server API
// (.qa/specs/APP-PAYMENT-API-PROPOSAL.md), never by opening a spideli.com
// page or writing a request. Until it exists (AdvertPay.available false),
// Pay shows the price and "coming soon": nothing is written and no wallet
// is touched. Once it is wired: the payment methods (the store wallet with
// its balance, the #92 gateways of the store's region and currency,
// FlutterWave / Razorpay, the others greyed), then AdvertPay.start. The
// app never writes `paymentStatus` or `payment` and never debits a wallet.

/// [amount] in the currency of [regionId] (the app's money format), or in
/// [code] when the region's currency is another.
String advertMoney(num amount, {String? regionId, String? code}) {
  final CurrencyModel? c = AdvertService.currencyOf(regionId);
  final String want = (code ?? '').trim().toUpperCase();
  if (c != null && (want.isEmpty || (c.code ?? '').trim().toUpperCase() == want)) return Constant.amountShow(amount: '$amount', currency: c);
  return '$amount${want.isEmpty ? '' : ' $want'}';
}

/// "10 days × 2 000 FCFA" (spec 6 step 2).
String advertDaysTimesPrice(AdvertQuote q) {
  final String price = advertMoney(q.pricePerDay, regionId: q.regionId, code: q.currency);
  if (q.days == 1) return '1 day × @price'.trParams({'price': price});
  // Arabic: "5 أيام", "12 يوم" (CountWords; the French and English singular is only 1).
  return (CountWords.singular(q.days) ? '@days day × @price' : '@days days × @price').trParams({'days': '${q.days}', 'price': price});
}

/// What the store reads of a paid advert: "Paid · 20 000 FCFA · MyCoolPay",
/// or "Paid" alone when the admin marked it paid by hand.
String advertPaidText(AdvertisementModel ad) {
  final AdvertPaid? p = AdvertPaid.of(ad.payment);
  final String amount = p?.amount == null ? '' : advertMoney(p!.amount!, regionId: (ad.payment?['regionId'] ?? '').toString(), code: p.currency);
  final String method = p == null ? '' : p.methodLabel.tr;
  return ['Paid'.tr, amount, method].where((e) => e.trim().isNotEmpty).join(' · ');
}

/// Pay on [ad] of [store] at [quote] (spec 4 item 4). While paying in the
/// app is off (AdvertPay.available), the price and "coming soon" only.
/// Otherwise the store chooses a method, then [payAdvertInApp] runs.
/// Returns the result (null: coming soon, left, or not started).
Future<AdvertPayOutcome?> showAdvertPaySheet(BuildContext context, {required AdvertisementModel ad, required VendorModel store, required AdvertQuote quote}) async {
  if (!AdvertPay.available) {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AdvertPayComingSoonSheet(quote: quote),
    );
    return null;
  }
  final String? method = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => AdvertPaySheet(ad: ad, store: store, quote: quote),
  );
  if (method == null) return null;
  return payAdvertInApp(ad: ad, quote: quote, method: method);
}

/// Pays [ad] at [quote] by [method] through the server API (AdvertPay.start)
/// and tells the result. Returns it (null when the payment could not be
/// started: nothing was charged).
Future<AdvertPayOutcome?> payAdvertInApp({required AdvertisementModel ad, required AdvertQuote quote, required String method}) async {
  Map<String, dynamic>? last;
  try {
    last = await AdvertPay.start(ad: ad, method: method);
  } catch (e) {
    debugPrint('advert payment: not started: ${e.runtimeType}');
    TransactionGuard.show(e, refused: "Could not start the payment. You were not charged.");
    return null;
  }
  final Map<String, dynamic>? advert = last?['advert'] is Map ? Map<String, dynamic>.from(last!['advert'] as Map) : null;
  final Map<String, dynamic>? request = last?['checkout'] is Map ? Map<String, dynamic>.from(last!['checkout'] as Map) : null;
  final AdvertPayOutcome outcome = AdvertCheckouts.outcome(advert, request);
  await showAdvertPayResult(outcome, amount: advertMoney(quote.total, regionId: quote.regionId, code: quote.currency), failureReason: request?['failureReason']?.toString());
  return outcome;
}

/// The result once the payment is over or left.
Future<void> showAdvertPayResult(AdvertPayOutcome outcome, {required String amount, String? failureReason}) async {
  final BuildContext? context = Get.overlayContext ?? Get.context;
  if (context == null) return;
  final bool ok = outcome == AdvertPayOutcome.paid || outcome == AdvertPayOutcome.receivedNotMarked;
  final bool bad = outcome == AdvertPayOutcome.failed || outcome == AdvertPayOutcome.notStarted;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) {
      final c = context.dsColors;
      final t = context.dsText;
      return DsSheet(
        title: AdvertCheckouts.title(outcome).tr,
        actions: DsButton.primary(label: "Done".tr, expand: true, onPressed: () => Navigator.of(context).pop()),
        child: Column(
          key: const ValueKey('advert-pay-result'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              DsIconWell(
                icon: ok ? Icons.check_circle_rounded : (bad ? Icons.error_outline_rounded : Icons.hourglass_top_rounded),
                tone: ok ? DsTone.success : (bad ? DsTone.danger : DsTone.info),
                size: 44,
              ),
              const DsGap(DsSpace.md),
              Expanded(child: Text(amount, style: t.title)),
            ]),
            const DsGap(DsSpace.lg),
            Text(AdvertCheckouts.message(outcome).tr, style: t.body),
            if (outcome == AdvertPayOutcome.failed && (failureReason ?? '').trim().isNotEmpty) ...[
              const DsGap(DsSpace.sm),
              Text('${"Reason".tr}: ${failureReason!.trim()}', style: t.caption.withColor(c.textSecondary)),
            ],
          ],
        ),
      );
    },
  );
}

/// The price of an advert: "10 days × 2 000 FCFA" and its total.
class AdvertPriceCard extends StatelessWidget {
  final AdvertQuote quote;

  const AdvertPriceCard({super.key, required this.quote});

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    return DsCard.outlined(
      padding: const EdgeInsets.all(DsSpace.md),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text("Price".tr, style: t.labelSm),
            const DsGap(DsSpace.xs),
            Text(advertDaysTimesPrice(quote), key: const ValueKey('advert-pay-days'), style: t.bodySm),
          ]),
        ),
        const DsGap(DsSpace.md),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text("Total".tr, style: t.labelSm),
          const DsGap(DsSpace.xs),
          Text(advertMoney(quote.total, regionId: quote.regionId, code: quote.currency), key: const ValueKey('advert-pay-total'), style: t.titleSm),
        ]),
      ]),
    );
  }
}

/// Pay while paying in the app is off (AdvertPay.available): the advert's
/// price and "coming soon". Nothing is written, no wallet is touched.
class AdvertPayComingSoonSheet extends StatelessWidget {
  final AdvertQuote quote;

  const AdvertPayComingSoonSheet({super.key, required this.quote});

  @override
  Widget build(BuildContext context) {
    return DsSheet(
      title: "Pay for the advertisement".tr,
      actions: DsButton.primary(key: const ValueKey('advert-pay-done'), label: "Done".tr, expand: true, onPressed: () => Navigator.of(context).pop()),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AdvertPriceCard(quote: quote),
          const DsGap(DsSpace.lg),
          DsInlineAlert(key: const ValueKey('advert-pay-coming-soon'), tone: DsTone.info, icon: Icons.schedule_rounded, message: AdvertPay.comingSoon.tr),
        ],
      ),
    );
  }
}

/// The price and the methods (once paying in the app is on); pops with the
/// chosen method.
class AdvertPaySheet extends StatefulWidget {
  final AdvertisementModel ad;
  final VendorModel store;
  final AdvertQuote quote;

  /// The settings documents and the store wallet (tests give their own).
  final Future<Map<String, Map<String, dynamic>?>> Function()? settings;
  final Future<num?> Function()? balance;

  const AdvertPaySheet({super.key, required this.ad, required this.store, required this.quote, this.settings, this.balance});

  @override
  State<AdvertPaySheet> createState() => AdvertPaySheetState();
}

class AdvertPaySheetState extends State<AdvertPaySheet> {
  bool _loading = true;
  num? _balance;
  List<AdvertPayOption> _options = const [];
  String? _method;

  AdvertQuote get _q => widget.quote;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    Map<String, Map<String, dynamic>?> settings = const {};
    num? balance;
    List<AdvertPayOption>? offered;
    try {
      final results = await Future.wait<Object?>([
        (widget.settings ?? AdvertService.paySettings)(),
        (widget.balance ?? () => AdvertService.storeBalance(widget.store.id ?? ''))(),
      ]);
      settings = results[0] as Map<String, Map<String, dynamic>?>;
      balance = results[1] as num?;
    } catch (e) {
      debugPrint('advert payment: methods not read: ${e.runtimeType}');
    }
    try {
      // The server's list once its API is wired; until then the app's own.
      offered = await AdvertPay.methods(ad: widget.ad);
    } catch (e) {
      debugPrint('advert payment: server methods not read: ${e.runtimeType}');
    }
    if (!mounted) return;
    final List<AdvertPayOption> options = offered ?? AdvertPayMethods.options(settings: settings, regionId: _q.regionId, currency: _q.currency, walletBalance: balance, total: _q.total);
    setState(() {
      _loading = false;
      _balance = balance;
      _options = options;
      _method = AdvertPayMethods.firstUsable(options);
    });
  }

  String _money(num n) => advertMoney(n, regionId: _q.regionId, code: _q.currency);

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return DsSheet(
      title: "Pay for the advertisement".tr,
      actions: DsButton.primary(
        key: const ValueKey('advert-pay-go'),
        label: 'Pay @amount'.trParams({'amount': _money(_q.total)}),
        icon: Icons.lock_outline_rounded,
        expand: true,
        onPressed: _method == null ? null : () => Navigator.of(context).pop(_method),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AdvertPriceCard(quote: _q),
          const DsGap(DsSpace.lg),
          Text("Payment method".tr, style: t.label),
          const DsGap(DsSpace.sm),
          if (_loading)
            const Padding(padding: EdgeInsets.all(DsSpace.lg), child: Center(child: CircularProgressIndicator()))
          else if (_options.isEmpty)
            DsInlineAlert(tone: DsTone.warning, message: "No payment method is available for your region. Please contact the admin.".tr)
          else
            for (final AdvertPayOption o in _options)
              _MethodRow(
                key: ValueKey('advert-pay-method-${o.method}'),
                label: o.label.tr,
                detail: o.method == AdvertPayMethods.wallet && _balance != null ? '${"Balance".tr}: ${_money(_balance!)}' : null,
                reason: o.reason?.tr,
                selected: _method == o.method,
                enabled: o.usable,
                onTap: () => setState(() => _method = o.method),
              ),
          const DsGap(DsSpace.sm),
          Text("Your advertisement shows as paid once the payment is confirmed.".tr, style: t.caption.withColor(c.textMuted)),
        ],
      ),
    );
  }
}

class _MethodRow extends StatelessWidget {
  final String label;
  final String? detail;
  final String? reason;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  const _MethodRow({super.key, required this.label, this.detail, this.reason, required this.selected, required this.enabled, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final String sub = [detail, reason].whereType<String>().where((e) => e.isNotEmpty).join(' · ');
    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: Semantics(
        selected: selected,
        enabled: enabled,
        inMutuallyExclusiveGroup: true,
        child: Material(
          color: selected ? c.brandSoft : Colors.transparent,
          borderRadius: DsRadius.brMd,
          child: InkWell(
            borderRadius: DsRadius.brMd,
            onTap: enabled ? onTap : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: DsSpace.sm, vertical: DsSpace.sm),
              child: Row(children: [
                Icon(selected ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded, color: selected ? c.brand : c.textMuted),
                const DsGap(DsSpace.md),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(label, style: t.label),
                    if (sub.isNotEmpty) Text(sub, style: t.caption.withColor(c.textSecondary)),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
