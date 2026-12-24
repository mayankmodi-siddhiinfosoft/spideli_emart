import 'package:customer/utils/ago_words.dart';
import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/screen_ui/finance/finance_security.dart';
import 'package:customer/screen_ui/finance/finance_service_switch.dart';
import 'package:customer/screen_ui/finance/finance_ui.dart';
import 'package:customer/screen_ui/finance/finance_topup_screen.dart';
import 'package:customer/screen_ui/finance/finance_widgets.dart';
import 'package:customer/screen_ui/finance/transactions_screen.dart' show activeWallets;
import 'package:customer/screen_ui/finance/transfer_screens.dart' show financeDirectRun, PaymentReceiptButton, paymentFormPadding, paymentListPadding;
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_payment_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/finance_wallet_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_payment_rules.dart';
import 'package:customer/utils/finance_region_rules.dart' show FinanceModules;
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/finance_topup_rules.dart';
import 'package:customer/utils/finance_wallet_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:customer/utils/receipt_signature.dart';

// Spideli Finance > Wallet: add money (a payment gateway -> the wallet),
// withdraw (the wallet -> Mobile Money, Wave or a bank account, paid out by
// Spideli), convert between the user's currencies, and one operation's
// status (.claude/FINANCE-DIRECT-FIRESTORE.md section 3.2).

extension on String {
  String? get ifEmptyNull => isEmpty ? null : this;
}

int _balanceOf(List<Map<String, dynamic>> accounts, String currency) =>
    ((activeWallets(accounts).where((w) => w['currency'] == currency).firstOrNull?['balance'] as num?) ?? 0).toInt();

/// The configuration, or what to show instead (loading, error, not offered).
Widget _withConfig(String title, IconData icon, bool Function(WalletConfig c) offered, String unavailable, Widget Function(BuildContext context, WalletConfig c) builder) {
  return FinConfig<WalletConfig>(
    load: FinanceWalletService.config,
    builder: (context, st) {
      final cfg = st.config;
      final placeholder = st.placeholder(icon, unavailable);
      if (placeholder != null || cfg == null) return FinScaffold(title: title, body: FinBody(children: [placeholder ?? FinState.loading()]));
      if (!offered(cfg)) return FinScaffold(title: title, body: FinBody(children: [FinState.empty(icon, unavailable)]));
      return builder(context, cfg);
    },
  );
}

// ---------------------------------------------------------------- add money

/// Add money: an amount, then a payment gateway (Mobile Money, card,
/// PayPal...) charges it and the wallet is credited at once.
class WalletAddMoneyScreen extends StatelessWidget {
  /// The currency to start with (the wallet shown), when offered.
  final String? currency;

  const WalletAddMoneyScreen({super.key, this.currency});

  @override
  Widget build(BuildContext context) => _withConfig(
        "Add money".tr,
        Icons.add_card_rounded,
        (c) => c.deposit.enabled,
        "Adding money is not available yet.".tr,
        (context, cfg) => _AddMoneyForm(config: cfg, currency: currency),
      );
}

class _AddMoneyForm extends StatefulWidget {
  final WalletConfig config;
  final String? currency;

  const _AddMoneyForm({required this.config, this.currency});

  @override
  State<_AddMoneyForm> createState() => _AddMoneyFormState();
}

class _AddMoneyFormState extends State<_AddMoneyForm> {
  final _amount = TextEditingController();
  late String _currency = widget.config.currencies.contains(widget.currency) ? widget.currency! : FinanceRegion.defaultCurrency(widget.config.currencies);

  WalletLimits get _limits => widget.config.deposit.limits;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _continue() async {
    final int? amount = FinanceAmount.parse(_amount.text, _currency);
    if (amount == null || _limits.problem(amount, _currency) != null) return;
    if (!await financeDirectRun(() async {
          await FinancePaymentService.requireAllowed('wallet');
          // F36: adding money, refused while the wallet is switched off.
          await FinanceRegion.requireOn(FinanceModules.wallet);
        }, read: true) ||
        !mounted) {
      return;
    }
    bool added = false;
    await FinancePaySheet.show(
      context,
      title: "Add money".tr,
      amount: amount,
      currency: _currency,
      methods: widget.config.deposit.methods,
      // F36: checked again before a gateway or the website opens.
      gate: (_) => FinanceRegion.requireOn(FinanceModules.wallet),
      submit: (payment) async {
        final reply = await FinanceWalletService.deposit(currency: _currency, amount: amount, funding: payment.funding);
        added = true;
        return reply;
      },
      // F14: these gateways' top-ups run on the website, which credits the wallet.
      website: (gateway) async {
        final status = await financeWebsiteTopup(gateway: gateway, amount: amount, currency: _currency);
        // Paid (credited, or to be credited by the team): back to the wallet.
        added = status == TopupStatus.completed || status == TopupStatus.paidNotCredited;
      },
    );
    if (added && mounted) Get.back();
  }

  @override
  Widget build(BuildContext context) {
    final int? amount = FinanceAmount.parse(_amount.text, _currency);
    final bool ok = amount != null && _limits.problem(amount, _currency) == null;
    return FinScaffold(
      title: "Add money".tr,
      bottomBar: DsStickyBar(
        child: FinanceKycGate(
          builder: (context, verified) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            FinMissing([if (!ok) "Amount".tr]),
            DsButton.primary(label: "Continue".tr, size: DsButtonSize.lg, expand: true, onPressed: verified && ok ? _continue : null),
          ]),
        ),
      ),
      body: FinBody(children: [
        const FinanceServiceNotice(FinanceModules.wallet),
        FinSection(
          title: "Amount".tr,
          top: 0,
          padding: paymentFormPadding,
          children: [
            FinAmountField(
              label: "Amount".tr,
              controller: _amount,
              currency: _currency,
              currencies: widget.config.currencies,
              onCurrencyChanged: (v) => setState(() => _currency = v),
              onChanged: (_) => setState(() {}),
              min: _limits.minFor(_currency),
              max: _limits.maxFor(_currency),
            ),
          ],
        ),
        FinNotice("You pay with Mobile Money, a bank card or another method offered next. The money is in your wallet as soon as the payment is confirmed.".tr),
      ]),
    );
  }
}

// ----------------------------------------------------------------- withdraw

/// Withdraw: an amount and its fee from the wallet, then where to receive
/// it (a saved Mobile Money number, Wave account or bank account); Spideli
/// Finance pays it out.
class WalletWithdrawScreen extends StatelessWidget {
  final String? currency;

  const WalletWithdrawScreen({super.key, this.currency});

  @override
  Widget build(BuildContext context) => _withConfig(
        "Withdraw".tr,
        Icons.account_balance_outlined,
        (c) => c.withdraw.enabled,
        "Withdrawals are not available yet.".tr,
        (context, cfg) => _WithdrawForm(config: cfg, currency: currency),
      );
}

class _WithdrawForm extends StatefulWidget {
  final WalletConfig config;
  final String? currency;

  const _WithdrawForm({required this.config, this.currency});

  @override
  State<_WithdrawForm> createState() => _WithdrawFormState();
}

class _WithdrawFormState extends State<_WithdrawForm> {
  final _amount = TextEditingController();
  late final Stream<List<Map<String, dynamic>>> _accounts = FinanceService.myAccounts();
  late String _currency = widget.config.currencies.contains(widget.currency) ? widget.currency! : FinanceRegion.defaultCurrency(widget.config.currencies);

  WalletConfig get cfg => widget.config;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _continue(int amount) async {
    if (!await financeDirectRun(() => FinancePaymentService.requireAllowed('wallet'), read: true)) return;
    if (cfg.needsReauth(amount, _currency) && !await FinanceReauth.confirm()) return;
    if (!mounted) return;
    String? id;
    await FinancePaySheet.show(
      context,
      title: "Withdraw to".tr,
      amount: amount,
      currency: _currency,
      methods: cfg.withdraw.methods,
      payout: true,
      submit: (payment) async {
        final reply = await FinanceWalletService.withdraw(config: cfg, currency: _currency, amount: amount, destination: payment.destination!);
        id = reply['operationId']?.toString();
        return reply;
      },
    );
    if (id != null && mounted) Get.off(() => WalletOperationScreen(operationId: id!));
  }

  @override
  Widget build(BuildContext context) {
    final c = DsColors.of(context);
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _accounts,
      builder: (context, snap) {
        final int balance = _balanceOf(snap.data ?? const [], _currency);
        final int? amount = FinanceAmount.parse(_amount.text, _currency);
        final limits = cfg.withdraw.limits;
        final int fee = amount == null ? 0 : WalletRules.withdrawFee(cfg, amount, _currency);
        final bool tooMuch = amount != null && snap.hasData && amount + fee > balance;
        final bool ok = amount != null && limits.problem(amount, _currency) == null && snap.hasData && !tooMuch;
        return FinScaffold(
          title: "Withdraw".tr,
          bottomBar: DsStickyBar(
            child: FinanceKycGate(
              builder: (context, verified) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                FinMissing([if (!ok) "Amount".tr]),
                DsButton.primary(label: "Continue".tr, size: DsButtonSize.lg, expand: true, onPressed: verified && ok ? () => _continue(amount) : null),
              ]),
            ),
          ),
          body: FinBody(children: [
            FinSection(
              title: "Amount".tr,
              top: 0,
              padding: paymentFormPadding,
              children: [
                FinAmountField(
                  label: "Amount".tr,
                  controller: _amount,
                  currency: _currency,
                  currencies: cfg.currencies,
                  onCurrencyChanged: (v) => setState(() => _currency = v),
                  onChanged: (_) => setState(() {}),
                  min: limits.minFor(_currency),
                  max: limits.maxFor(_currency),
                  errorText: tooMuch ? "The amount and its fee are more than your balance.".tr : null,
                  helper: [
                    ?FinanceAmount.range(limits.minFor(_currency), limits.maxFor(_currency), _currency),
                    if (snap.hasData) '${"Available balance".tr}: ${FinanceMoney.format(balance, _currency)}',
                  ].join(' · ').ifEmptyNull,
                ),
              ],
            ),
            if (amount != null && limits.problem(amount, _currency) == null)
              FinSection(
                title: "Summary".tr,
                children: [
                  FinRow("You receive".tr, FinanceMoney.format(amount, _currency)),
                  FinRow("Fee".tr, fee == 0 ? "Free".tr : FinanceMoney.format(fee, _currency)),
                  if (cfg.withdraw.delay.isNotEmpty) FinRow("Delivery".tr, cfg.withdraw.delay),
                  Divider(height: DsSpace.lg, color: c.divider),
                  FinRow("Taken from your wallet".tr, FinanceMoney.format(amount + fee, _currency), strong: true),
                ],
              ),
            FinNotice("The money leaves your wallet now. Spideli Finance then pays it out to the account you choose next; if it cannot, your wallet is refunded.".tr),
          ]),
        );
      },
    );
  }
}

// ------------------------------------------------------------------ convert

/// Convert: from one wallet to another currency, at the latest rate
/// published by Spideli, with its fee.
class WalletConvertScreen extends StatelessWidget {
  final String? from;

  const WalletConvertScreen({super.key, this.from});

  @override
  Widget build(BuildContext context) => _withConfig(
        "Convert".tr,
        Icons.currency_exchange_rounded,
        (c) => c.convert.enabled,
        "Currency conversion is not available yet.".tr,
        (context, cfg) => _ConvertForm(config: cfg, from: from),
      );
}

class _ConvertForm extends StatefulWidget {
  final WalletConfig config;
  final String? from;

  const _ConvertForm({required this.config, this.from});

  @override
  State<_ConvertForm> createState() => _ConvertFormState();
}

class _ConvertFormState extends State<_ConvertForm> {
  final _amount = TextEditingController();
  late final Stream<List<Map<String, dynamic>>> _accounts = FinanceService.myAccounts();
  late String _from = widget.config.convert.currencies.contains(widget.from) ? widget.from! : FinanceRegion.defaultCurrency(widget.config.convert.currencies);
  late String _to = widget.config.convert.currencies.firstWhere((c) => c != _from);

  /// Client point 67 and F67 (23 Dec 2026): the newest rates of every pair
  /// of the region's currencies, live: the rate line of From -> To (the one
  /// converted at) and "Today's rates". A swap or another currency reads
  /// nothing new.
  late Stream<List<Map<String, dynamic>>> _rates = _watchRates();

  /// "Today's rates" opened (F67 §3.4: a small expandable list).
  bool _ratesOpen = false;

  WalletConvertConfig get cc => widget.config.convert;

  Stream<List<Map<String, dynamic>>> _watchRates() => FinanceWalletService.allRateSnapshots(cc.currencies);

  void _pair(String from, String to) => setState(() {
        _from = from;
        _to = to == from ? cc.currencies.firstWhere((c) => c != from) : to;
      });

  /// F67 §3.3: From and To change places, so the rate line shows the inverse rate.
  void _swap() => _pair(_to, _from);

  /// A rate of "Today's rates" tapped: its two currencies, From kept when it is one of them.
  void _choose(String a, String b) {
    if (a == _from) return _pair(_from, b);
    if (b == _from) return _pair(_from, a);
    _pair(a, b);
  }

  @override
  void didUpdateWidget(_ConvertForm old) {
    super.didUpdateWidget(old);
    // The admin saved other currencies while the screen is open (FinConfig
    // reloads the settings and keeps this form): read the rates of the new
    // list, or an added currency would say no rate is published.
    if (old.config.convert.currencies.join(',') != cc.currencies.join(',')) _rates = _watchRates();
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  /// Confirms [c] at [r], then converts. The rate is read again just before
  /// writing (FinanceWalletService.convert); when it moved, nothing is
  /// written and the new figures are shown to confirm again (F67 §3.6).
  Future<void> _convert(WalletConversion c, WalletRate r) async {
    WalletConversion conversion = c;
    WalletRate rate = r;
    bool moved = false;
    while (mounted) {
      final ok = await finConfirm(
        title: "Convert?".tr,
        message: moved ? "The exchange rate changed. Please check the new amounts and confirm again.".tr : null,
        lines: [
          ("From".tr, FinanceMoney.format(conversion.amount, conversion.from)),
          ("Fee".tr, conversion.fee == 0 ? "Free".tr : '${FinanceMoney.format(conversion.fee, conversion.from)} (${_percent(widget.config.convert.feePercent)})'),
          // F67: the rate line of the screen, in the conversion's direction.
          ("Exchange rate".tr, ltr(WalletRules.rateLine(conversion.from, conversion.to, rate.rate))),
          // Spec F47: the rate's source and age, before the customer confirms.
          ("Source".tr, [if (rate.source.isNotEmpty) rate.source, FinanceUi.ago(rate.observedAt)].join(' · ')),
        ],
        total: ("You receive".tr, FinanceMoney.format(conversion.receive, conversion.to)),
        confirmLabel: "Convert".tr,
        cancelLabel: "Not now".tr,
      );
      if (!ok) return;
      String? id;
      WalletRateChanged? changed;
      final WalletConversion confirmed = conversion;
      final done = await financeDirectRun(() async {
        // F36: refused while the wallet is switched off (before the rate is read).
        await FinanceRegion.requireOn(FinanceModules.wallet);
        try {
          final reply = await FinanceWalletService.convert(config: widget.config, from: confirmed.from, to: confirmed.to, amount: confirmed.amount, expected: confirmed);
          id = reply['operationId']?.toString();
        } on WalletRateChanged catch (e) {
          changed = e;
        }
      });
      final WalletRateChanged? now = changed;
      if (done && now != null && mounted) {
        conversion = now.conversion;
        rate = WalletRate(from: conversion.from, to: conversion.to, rate: now.rate.rate, observedAt: now.rate.observedAt, source: now.rate.source, id: now.rate.id, usable: true);
        moved = true;
        continue;
      }
      if (done && id != null && mounted) Get.off(() => WalletOperationScreen(operationId: id!));
      // Refused (the rate is too old now, ...): read the rates again (they also follow it live).
      if (!done && mounted) {
        setState(() {
          _rates = _watchRates();
        });
      }
      return;
    }
  }

  static String _percent(num p) => ltr('${NumberFormat('#,##0.##').format(p)} %');

  /// "updated 12 min ago" (F67 §3.1), the date after 48 hours.
  static String _updated(DateTime at) {
    final Duration age = DateTime.now().difference(at);
    if (age.inMinutes < 1) return "updated just now".tr;
    if (age.inMinutes < 60) return agoKey(age.inMinutes, "updated @n min ago", "updated @n mins ago").trParams({'n': '${age.inMinutes}'});
    if (age.inHours < 48) return agoKey(age.inHours, "updated @n h ago", "updated @n hrs ago").trParams({'n': '${age.inHours}'});
    return "updated on @date".trParams({'date': FinanceUi.date(at)});
  }

  /// F67 §3.1, under the two currencies: "1 EUR = 655.957 XAF", then in
  /// small grey "Source: fxapi.app · updated 12 min ago". Only a rate the
  /// conversion can use: an old one or none says so instead (§3.5).
  Widget _rateLine(BuildContext context, WalletRate? r) {
    if (r == null) return FinNotice("Conversion is not available right now. Please try again later.".tr, tone: DsTone.warning);
    final c = DsColors.of(context);
    return Padding(
      key: const Key('convert_rate_line'),
      padding: const EdgeInsets.only(top: DsSpace.sm, bottom: DsSpace.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(ltr(WalletRules.rateLine(r.from, r.to, r.rate)), style: DsTypography.bodyStrong.copyWith(color: c.textPrimary)),
          const SizedBox(height: 2),
          Text([if (r.source.isNotEmpty) '${"Source".tr}: ${r.source}', _updated(r.observedAt)].join(' · '), style: DsTypography.caption.copyWith(color: c.textSecondary)),
        ],
      ),
    );
  }

  /// One rate of "Today's rates" (F67 §3.4): [v], between [a] and [b], with
  /// its source and age, flagged when too old to convert at; or none
  /// published. A tap picks the two currencies; the selected pair has a tick.
  Widget _rateRow(BuildContext context, String a, String b, WalletRate? v) {
    final bool selected = (a == _from && b == _to) || (a == _to && b == _from);
    final Widget? tick = selected ? Icon(Icons.check_rounded, color: DsColors.of(context).brandStrong, semanticLabel: "Selected".tr) : null;
    final VoidCallback? onTap = selected ? null : () => _choose(a, b);
    if (v == null) {
      return FinListTile(
        icon: Icons.currency_exchange_rounded,
        title: ltr('$b / $a'),
        subtitle: "No exchange rate is published yet.".tr,
        trailing: tick,
        chevron: !selected,
        onTap: onTap,
      );
    }
    final q = WalletRules.quoted(v.from, v.to, v.rate);
    return FinListTile(
      icon: Icons.currency_exchange_rounded,
      iconTone: v.usable ? DsTone.brand : DsTone.neutral,
      title: ltr('1 ${q.base}'),
      amount: ltr('${q.value} ${q.quote}'),
      subtitle: [if (v.source.isNotEmpty) '${"Source".tr}: ${v.source}', FinanceUi.ago(v.observedAt)].join(' · '),
      status: v.usable ? null : 'stale',
      statusLabel: v.usable ? null : "Too old to convert".tr,
      trailing: tick,
      chevron: !selected,
      onTap: onTap,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = DsColors.of(context);
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _accounts,
      builder: (context, snap) {
        final int balance = _balanceOf(snap.data ?? const [], _from);
        final int? amount = FinanceAmount.parse(_amount.text, _from);
        return StreamBuilder<List<Map<String, dynamic>>>(
          stream: _rates,
          builder: (context, rateSnap) {
            // The first answer: never judged on rates not read yet.
            final bool waiting = rateSnap.connectionState == ConnectionState.waiting;
            final List<Map<String, dynamic>>? docs = waiting || rateSnap.hasError ? null : rateSnap.data;
            final DateTime now = DateTime.now();
            // The newest rate of From -> To, judged by the conversion's own rule.
            final WalletRate? selected = docs == null ? null : WalletRules.latestRate(docs, _from, _to, now, cc.maxRateAge, FinanceWalletService.toDate);
            // Converted at: the selected pair's rate, when fresh enough.
            final WalletRate? r = selected != null && selected.usable ? selected : null;
            // F67 §3.2: the preview is the conversion itself (the same
            // function, rounding and fee as what is posted).
            final conversion = amount == null || r == null ? null : WalletRules.conversion(amount: amount, from: _from, to: _to, rate: r.rate, feePercent: cc.feePercent);
            final bool tooMuch = amount != null && snap.hasData && amount > balance;
            final bool ok = conversion != null && !tooMuch && snap.hasData;
            return FinScaffold(
              title: "Convert".tr,
              bottomBar: DsStickyBar(
                child: FinanceKycGate(
                  builder: (context, verified) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    FinMissing([if (amount == null || tooMuch) "Amount".tr, if (r == null && !waiting) "Exchange rate".tr]),
                    DsButton.primary(
                      label: "Convert".tr,
                      size: DsButtonSize.lg,
                      expand: true,
                      onPressed: verified && ok ? () => _convert(conversion, r!) : null,
                    ),
                  ]),
                ),
              ),
              body: FinBody(children: [
                const FinanceServiceNotice(FinanceModules.wallet),
                FinSection(
                  title: "Currencies".tr,
                  top: 0,
                  padding: paymentFormPadding,
                  children: [
                    FinPickerField<String>(label: "From".tr, value: _from, requiredMark: true, options: [for (final x in cc.currencies) (x, x)], onChanged: (v) => _pair(v, _to)),
                    // F67 §3.3: swap From and To.
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: IconButton(
                        key: const Key('convert_swap'),
                        tooltip: "Swap currencies".tr,
                        icon: Icon(Icons.swap_vert_rounded, color: c.brandStrong),
                        onPressed: () => _swap(),
                      ),
                    ),
                    FinPickerField<String>(
                      label: "To".tr,
                      value: _to,
                      requiredMark: true,
                      options: [for (final x in cc.currencies) if (x != _from) (x, x)],
                      onChanged: (v) => _pair(_from, v),
                    ),
                    if (docs != null) _rateLine(context, r),
                    FinAmountField(
                      label: "Amount".tr,
                      controller: _amount,
                      currency: _from,
                      onChanged: (_) => setState(() {}),
                      errorText: tooMuch ? "This is more than your balance.".tr : null,
                      helper: snap.hasData ? '${"Available balance".tr}: ${FinanceMoney.format(balance, _from)}' : null,
                    ),
                  ],
                ),
                if (waiting)
                  FinState.loading(rows: 1)
                else if (rateSnap.hasError)
                  FinState.error("Could not load the exchange rate.".tr, onRetry: () => setState(() {
                        _rates = _watchRates();
                      }))
                else if (r != null && amount != null)
                  // F67 §3.2: the live preview, while the amount is typed.
                  FinSection(
                    title: "Summary".tr,
                    children: [
                      if (conversion != null)
                        Padding(
                          key: const Key('convert_preview'),
                          padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
                          child: Text(
                            "You convert @amount → you receive @receive".trParams({
                              'amount': FinanceMoney.format(conversion.amount, _from),
                              'receive': FinanceMoney.format(conversion.receive, _to),
                            }),
                            style: DsTypography.bodyStrong.copyWith(color: c.textPrimary),
                          ),
                        ),
                      FinRow(
                        "Fee (@percent)".trParams({'percent': _percent(cc.feePercent)}),
                        conversion == null ? '-' : (conversion.fee == 0 ? "Free".tr : FinanceMoney.format(conversion.fee, _from)),
                      ),
                    ],
                  ),
                // F67 §3.4: every published rate of the region's currencies,
                // whether the conversion can use it or not, and why.
                if (docs != null)
                  FinSection(
                    title: "Today's rates".tr,
                    actionLabel: _ratesOpen ? "Hide".tr : "Show".tr,
                    onAction: () => setState(() => _ratesOpen = !_ratesOpen),
                    surface: _ratesOpen,
                    divided: true,
                    padding: paymentListPadding,
                    footnote: _ratesOpen ? "Tap a rate to convert between its two currencies.".tr : null,
                    children: [
                      if (_ratesOpen)
                        for (final (a, b) in WalletRules.pairsOf(cc.currencies))
                          _rateRow(context, a, b, WalletRules.latestRate(docs, a, b, now, cc.maxRateAge, FinanceWalletService.toDate)),
                    ],
                  ),
              ]),
            );
          },
        );
      },
    );
  }
}

// ---------------------------------------------------------------- operation

/// The user's wallet operations still in progress (withdrawals waiting for
/// their payout); nothing when there are none.
class WalletInProgress extends StatelessWidget {
  const WalletInProgress({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: FinanceWalletService.pendingOperations(),
      builder: (context, snap) {
        final list = snap.data ?? const [];
        if (list.isEmpty) return const SizedBox.shrink();
        return FinSection(
          title: "In progress".tr,
          divided: true,
          padding: paymentListPadding,
          children: [for (final op in list) walletOperationTile(context, op)],
        );
      },
    );
  }
}

IconData _opIcon(String? type) => switch (type) {
      WalletOps.deposit => Icons.add_card_rounded,
      WalletOps.withdrawal => Icons.account_balance_outlined,
      WalletOps.conversion => Icons.currency_exchange_rounded,
      _ => Icons.swap_horiz_rounded,
    };

/// One operation as a list row.
Widget walletOperationTile(BuildContext context, Map<String, dynamic> op) {
  final String type = op['type']?.toString() ?? '';
  final String status = op['status']?.toString() ?? '';
  final String cur = op['currency']?.toString() ?? '';
  final int total = FinanceSummary.intOf(op['total'] ?? op['amount']);
  final int signed = type == WalletOps.deposit ? total : -total;
  final String detail = FinanceWalletService.describe(op);
  return FinListTile(
    icon: _opIcon(type),
    iconTone: DsTone.brand,
    title: WalletOps.typeLabel(type).tr,
    subtitle: [if (detail.isNotEmpty) ltr(detail), FinanceUi.date(op['createdAt'])].join(' · '),
    amount: FinanceMoney.signed(signed, cur),
    amountColor: WalletOps.ended(status) ? DsColors.of(context).textMuted : finAmountColor(context, signed),
    status: status.isEmpty ? null : status,
    statusLabel: status.isEmpty ? null : WalletOps.statusLabel(status).tr,
    onTap: () => Get.to(() => WalletOperationScreen(operationId: op['id'].toString())),
  );
}

/// One wallet operation, live: what moved, where, and where it is.
class WalletOperationScreen extends StatefulWidget {
  final String operationId;

  const WalletOperationScreen({super.key, required this.operationId});

  @override
  State<WalletOperationScreen> createState() => _WalletOperationScreenState();
}

class _WalletOperationScreenState extends State<WalletOperationScreen> {
  late Stream<Map<String, dynamic>?> _stream = FinanceWalletService.operation(widget.operationId);

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Map<String, dynamic>?>(
      stream: _stream,
      builder: (context, snap) {
        final state = FinState.of(
          snap,
          gone: "This operation is no longer available.",
          onRetry: () => setState(() => _stream = FinanceWalletService.operation(widget.operationId)),
        );
        final String type = snap.data?['type']?.toString() ?? '';
        return FinScaffold(
          title: type.isEmpty ? "Wallet".tr : WalletOps.typeLabel(type).tr,
          body: state != null ? FinBody(children: [state]) : _body(context, snap.data!),
        );
      },
    );
  }

  /// Requested -> in progress -> completed (a withdrawal); refunded or failed ends it.
  static FinTrack? _track(String type, String status) {
    if (type != WalletOps.withdrawal) return null;
    final labels = ["Requested".tr, "In progress".tr, "Completed".tr];
    if (WalletOps.ended(status)) return FinTrack(steps: labels, current: 1, ended: true, endedLabel: WalletOps.statusLabel(status).tr);
    return FinTrack(steps: labels, current: status == 'completed' ? 2 : 1);
  }

  Widget _body(BuildContext context, Map<String, dynamic> op) {
    final String type = op['type']?.toString() ?? '';
    final String status = op['status']?.toString() ?? '';
    final String cur = op['currency']?.toString() ?? '';
    String m(dynamic v, [String? currency]) => FinanceMoney.format(FinanceSummary.intOf(v), currency ?? cur);
    final int total = FinanceSummary.intOf(op['total'] ?? op['amount']);
    final bool deposit = type == WalletOps.deposit;
    final String reason = (op['reason'] ?? '').toString();
    final String reference = (op['reference'] ?? '').toString();
    final String payoutReference = (op['payoutReference'] ?? op['providerReference'] ?? '').toString();
    final Map<String, dynamic>? destination = op['destination'] is Map ? Map<String, dynamic>.from(op['destination'] as Map) : null;
    final Map<String, dynamic>? gateway = op['gateway'] is Map ? Map<String, dynamic>.from(op['gateway'] as Map) : null;
    // Made again for the receipt, in the language its PDF prints.
    List<(String, String)> details() => [
      ("Type".tr, WalletOps.typeLabel(type).tr),
      ((deposit ? "Amount" : (type == WalletOps.conversion ? "From" : "You receive")).tr, m(op['amount'])),
      if (!deposit) ("Fee".tr, FinanceSummary.intOf(op['fee']) == 0 ? "Free".tr : m(op['fee'])),
      if (type == WalletOps.withdrawal) ("Taken from your wallet".tr, m(total)),
      if (destination != null) ("To".tr, ltr(FinanceDestination.describe(destination))),
      if (destination?['holderName'] != null) ("Account holder".tr, destination!['holderName'].toString()),
      if (gateway != null) ("Paid with".tr, FinanceGateways.label('${gateway['method'] ?? ''}')),
      if (gateway?['reference'] != null) ("Payment reference".tr, ltrRef(gateway!['reference'])),
      // Client point 67: quoted as the Convert screen quotes it (1 EUR = 655.957 XAF,
      // the stronger currency first), never 1 XAF = 0.001524 EUR.
      if (type == WalletOps.conversion && op['rate'] is num && (op['rate'] as num).isFinite && (op['rate'] as num) > 0)
        ("Exchange rate".tr, ltr('${op['toCurrency'] ?? ''}'.trim().isEmpty
            ? '1 $cur = ${NumberFormat('#,##0.######').format(op['rate'])}'
            : WalletRules.rateLabel(cur, '${op['toCurrency']}'.trim(), (op['rate'] as num).toDouble()))),
      if (type == WalletOps.conversion) ("You receive".tr, m(op['receiveAmount'], op['toCurrency']?.toString())),
      ("Date".tr, FinanceUi.date(op['createdAt'])),
      if (op['completedAt'] != null) ("Completed on".tr, FinanceUi.date(op['completedAt'])),
      if (reference.isNotEmpty) ("Reference".tr, ltrRef(reference)),
      if (payoutReference.isNotEmpty) ("Payout reference".tr, ltrRef(payoutReference)),
    ];
    final track = _track(type, status);
    return FinBody(children: [
      FinHeader(
        overline: WalletOps.typeLabel(type).tr,
        title: FinanceMoney.signed(deposit ? total : -total, cur),
        subtitle: FinanceWalletService.describe(op).isEmpty ? null : ltr(FinanceWalletService.describe(op)),
        status: status.isEmpty ? null : status,
        statusLabel: WalletOps.statusLabel(status).tr,
        icon: _opIcon(type),
        titleColor: deposit ? finAmountColor(context, 1) : null,
        below: reason.isEmpty ? null : DsInlineAlert(tone: FinStatus.tone(status), title: "Reason".tr, message: financeReasonText(reason).tr),
      ),
      if (track != null) FinSection(title: "Status".tr, padding: const EdgeInsets.all(DsSpace.lg), children: [track]),
      if (type == WalletOps.withdrawal && status == 'pending')
        FinNotice("Spideli Finance is paying out this withdrawal. If it cannot, your wallet is refunded. This page updates by itself.".tr),
      if (status == 'reversed') FinNotice("This withdrawal could not be paid out: the money is back in your wallet.".tr, tone: DsTone.warning),
      FinSection(title: "Details".tr, divided: true, children: [for (final (l, v) in details()) FinRow(l, v)]),
      // The admin's signature (F65) closes the operation's receipt.
      const ReceiptSignatureBlock(),
      if (status == 'completed' && reference.isNotEmpty) ...[
        const DsGap(FinSpace.section),
        PaymentReceiptButton(title: () => "${WalletOps.typeLabel(type).tr} · ${"Receipt".tr}", reference: reference, lines: details),
      ],
    ]);
  }
}
