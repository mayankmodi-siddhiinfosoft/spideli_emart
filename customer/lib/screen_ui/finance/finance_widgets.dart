import 'dart:async' show TimeoutException;
import 'dart:developer' show log;
import 'dart:math' as math;

import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/screen_ui/finance/finance_ui.dart';
import 'package:customer/screen_ui/finance/kyc_screen.dart';
import 'package:customer/screen_ui/subscriptions/saved_payment_methods_screen.dart';
import 'package:customer/service/finance_group_service.dart' show FinanceRequestKeys;
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/service/finance_payment_service.dart';
import 'package:customer/service/finance_pocket_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/finance_payment_rules.dart';
import 'package:customer/utils/finance_pocket_rules.dart';
import 'package:customer/utils/finance_topup_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/saved_payment_methods.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:customer/utils/search_text.dart';
import 'package:firebase_core/firebase_core.dart' show FirebaseException;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:get/get.dart';
import 'package:customer/screen_ui/finance/finance_pin_screens.dart';

// The pay sheet's types, for the modules that call it.
export 'package:customer/service/finance_ledger.dart' show FinanceFunding;
export 'package:customer/utils/finance_payment_rules.dart' show FinancePayment, FinanceDestination;

/// Typed amounts -> integer minor units with the currency's decimals only.
abstract final class FinanceAmount {
  /// "1 500" XAF -> 1500, "12.50" USD -> 1250; null when not a positive amount.
  static int? parse(String text, String currency) {
    final int e = FinanceMoney.exponent(currency);
    final m = RegExp(r'^(\d+)(?:[.,](\d+))?$').firstMatch(text.replaceAll(RegExp(r'\s'), ''));
    if (m == null) return null;
    final String fraction = m.group(2) ?? '';
    if (fraction.length > e) return null;
    final int? major = int.tryParse(m.group(1)!);
    if (major == null) return null;
    int unit = 1;
    for (int i = 0; i < e; i++) {
      unit *= 10;
    }
    final int minor = major * unit + (fraction.isEmpty ? 0 : int.parse(fraction.padRight(e, '0')));
    return minor > 0 ? minor : null;
  }

  /// [minor] as the text of an amount field, in major units for any
  /// currency: 1500 XAF -> "1500", 1250 USD -> "12.50". Empty for null.
  static String input(num? minor, String currency) {
    if (minor == null) return '';
    final int e = FinanceMoney.exponent(currency);
    if (e == 0) return minor.round().toString();
    num unit = 1;
    for (int i = 0; i < e; i++) {
      unit *= 10;
    }
    return (minor / unit).toStringAsFixed(e);
  }

  /// What is wrong with a typed amount, translated, or null: nothing typed
  /// yet, or a valid amount within [min]..[max] (minor units).
  static String? problem(String text, String currency, {int? min, int? max}) {
    if (text.trim().isEmpty) return null;
    final int? v = parse(text, currency);
    if (v == null) {
      // A well-formed zero: say so, not that the format is wrong.
      if (RegExp(r'^0*(?:[.,]0*)?$').hasMatch(text.replaceAll(RegExp(r'\s'), ''))) return "Enter an amount greater than zero.".tr;
      final int e = FinanceMoney.exponent(currency);
      return e == 0 ? "Enter a whole amount, without decimals.".tr : "${"Enter an amount with at most".tr} $e ${"decimals".tr}.";
    }
    if (min != null && v < min) return '${"The minimum is".tr} ${FinanceMoney.format(min, currency)}.';
    if (max != null && v > max) return '${"The maximum is".tr} ${FinanceMoney.format(max, currency)}.';
    return null;
  }

  /// "500 XAF - 200 000 XAF", "At least 500 XAF", "At most ..." or null.
  static String? range(int? min, int? max, String currency) {
    if (min != null && max != null) return '${FinanceMoney.format(min, currency)} - ${FinanceMoney.format(max, currency)}';
    if (min != null) return '${"At least".tr} ${FinanceMoney.format(min, currency)}';
    if (max != null) return '${"At most".tr} ${FinanceMoney.format(max, currency)}';
    return null;
  }
}

/// An amount input with its currency: always shown as the field's suffix,
/// with a currency picker when there are several - beside the field, or
/// under it on a narrow screen or with large text (never a squeezed amount
/// box). Only digits (and a decimal mark when the currency has decimals)
/// can be typed; a wrong amount or one outside [min]..[max] is explained
/// under the field as it is typed (the parent rebuilds on [onChanged]).
class FinAmountField extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final String currency;
  final List<String> currencies;
  final ValueChanged<String>? onCurrencyChanged;
  final ValueChanged<String>? onChanged;
  final bool requiredMark;
  final String? helper;
  final String? errorText;
  final int? min;
  final int? max;
  final bool enabled;

  const FinAmountField({
    super.key,
    required this.label,
    required this.controller,
    required this.currency,
    this.currencies = const [],
    this.onCurrencyChanged,
    this.onChanged,
    this.requiredMark = true,
    this.helper,
    this.errorText,
    this.min,
    this.max,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final c = DsColors.of(context);
    final bool decimals = FinanceMoney.exponent(currency) > 0;
    final String? problem = errorText ?? FinanceAmount.problem(controller.text, currency, min: min, max: max);
    final Widget field = DsTextField(
      label: label,
      controller: controller,
      requiredMark: requiredMark,
      enabled: enabled,
      helper: problem == null ? (helper ?? FinanceAmount.range(min, max, currency)) : null,
      errorText: problem,
      keyboardType: TextInputType.numberWithOptions(decimal: decimals),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(decimals ? r'[0-9.,\s]' : r'[0-9\s]'))],
      suffix: Padding(
        padding: const EdgeInsetsDirectional.only(end: DsSpace.xs),
        child: Text(currency, style: DsTypography.bodyStrong.copyWith(color: c.textSecondary)),
      ),
      onChanged: onChanged,
    );
    if (currencies.length <= 1 || onCurrencyChanged == null) return field;
    final Widget picker = DsDropdown<String>(
      label: "Currency".tr,
      value: currency,
      items: [for (final cur in currencies) DropdownMenuItem(value: cur, child: Text(cur))],
      onChanged: enabled ? (v) => v == null ? null : onCurrencyChanged!(v) : null,
    );
    return LayoutBuilder(builder: (context, box) {
      final bool narrow = box.maxWidth < 340 * MediaQuery.textScalerOf(context).scale(1);
      if (narrow) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [field, picker]);
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: field),
        const DsGap(DsSpace.sm),
        SizedBox(width: 120, child: picker),
      ]);
    });
  }
}

/// A choice in a form: a dropdown for a short list, a searchable sheet from
/// [searchFrom] options (sectors, countries, banks, billers, members).
class FinPickerField<T> extends StatefulWidget {
  final String label;
  final T? value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;
  final bool requiredMark;
  final String? helper;
  final String? errorText;
  final String? searchHint;

  static const int searchFrom = 9;

  const FinPickerField({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.requiredMark = false,
    this.helper,
    this.errorText,
    this.searchHint,
  });

  @override
  State<FinPickerField<T>> createState() => _FinPickerFieldState<T>();
}

class _FinPickerFieldState<T> extends State<FinPickerField<T>> {
  late final TextEditingController _text = TextEditingController(text: _labelOf(widget.value));

  String _labelOf(T? v) => v == null ? '' : (widget.options.where((o) => o.$1 == v).firstOrNull?.$2 ?? '');

  @override
  void didUpdateWidget(FinPickerField<T> old) {
    super.didUpdateWidget(old);
    final String shown = _labelOf(widget.value);
    if (_text.text != shown) _text.text = shown;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    if (w.options.length < FinPickerField.searchFrom) {
      return DsDropdown<T>(
        label: w.label,
        value: w.options.any((o) => o.$1 == w.value) ? w.value : null,
        requiredMark: w.requiredMark,
        items: [for (final (v, l) in w.options) DropdownMenuItem<T>(value: v, child: Text(l, overflow: TextOverflow.ellipsis))],
        onChanged: (v) => v == null ? null : w.onChanged(v),
      );
    }
    return DsTextField(
      label: w.label,
      controller: _text,
      readOnly: true,
      requiredMark: w.requiredMark,
      helper: w.helper,
      errorText: w.errorText,
      suffix: const Icon(Icons.unfold_more_rounded, size: 20),
      onTap: () async {
        final T? v = await finPickOne<T>(title: w.label, options: w.options, selected: w.value, searchHint: w.searchHint);
        if (v != null) w.onChanged(v);
      },
    );
  }
}

/// Picks one of [options] in a sheet with a search field. Null when closed.
Future<T?> finPickOne<T>({required String title, required List<(T, String)> options, T? selected, String? searchHint}) =>
    finSheet<T>(title: title, child: _PickOneSheet<T>(options: options, selected: selected, searchHint: searchHint));

class _PickOneSheet<T> extends StatefulWidget {
  final List<(T, String)> options;
  final T? selected;
  final String? searchHint;

  const _PickOneSheet({required this.options, required this.selected, required this.searchHint});

  @override
  State<_PickOneSheet<T>> createState() => _PickOneSheetState<T>();
}

class _PickOneSheetState<T> extends State<_PickOneSheet<T>> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final c = DsColors.of(context);
    // F87: case and accents ignored.
    final List<(T, String)> shown = widget.options.where((o) => SearchText.contains(o.$2, _query)).toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DsSearchBar(hint: widget.searchHint ?? "Search".tr, onChanged: (v) => setState(() => _query = v), onClear: () => setState(() => _query = '')),
        const DsGap(DsSpace.sm),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.5),
          child: shown.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: DsSpace.xl),
                  child: Text("No match.".tr, textAlign: TextAlign.center, style: DsTypography.body.copyWith(color: c.textSecondary)),
                )
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: shown.length,
                  separatorBuilder: (_, _) => Divider(height: 1, thickness: 1, color: c.divider),
                  itemBuilder: (context, i) {
                    final (T v, String label) = shown[i];
                    final bool on = v == widget.selected;
                    return InkWell(
                      onTap: () => Navigator.of(context).pop(v),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: DsSpace.sm),
                          child: Row(children: [
                            Expanded(child: Text(label, style: (on ? DsTypography.bodyStrong : DsTypography.body).copyWith(color: c.textPrimary))),
                            if (on) Icon(Icons.check_rounded, color: c.brandStrong, semanticLabel: "Selected".tr),
                          ]),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// Shows [child] with money actions enabled only when the user's identity
/// is verified (users/{uid}.kycLevel, set by the server). Otherwise a banner
/// leads to the verification; the server refuses unverified requests anyway.
class FinanceKycGate extends StatelessWidget {
  final Widget Function(BuildContext context, bool verified) builder;

  const FinanceKycGate({super.key, required this.builder});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Map<String, dynamic>>(
      stream: FinanceService.myProfile(),
      builder: (context, snap) {
        final bool verified = KycLevels.verified(snap.data);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (snap.hasData && !verified)
              Padding(
                padding: const EdgeInsets.only(bottom: DsSpace.md),
                child: DsInlineAlert(
                  tone: DsTone.warning,
                  message: "Verify your identity to save, pay and withdraw.".tr,
                  actionLabel: "Verify my identity".tr,
                  onAction: () => Get.to(() => const KycScreen()),
                ),
              ),
            builder(context, verified),
          ],
        );
      },
    );
  }
}

/// Sheets open in their own route, outside [FinScaffold]: pin the finance
/// accent there too so buttons and selections stay navy.
Widget _finAccent(Widget child) => Builder(
      builder: (context) => DsAccentScope(color: Theme.of(context).brightness == Brightness.dark ? FinColors.navyDark : FinColors.navy, child: child),
    );

/// Asks for an amount in [currency]; returns minor units or null.
Future<int?> askAmount(BuildContext context, {required String title, required String currency, int? max, String? hint}) {
  final ctrl = TextEditingController();
  return finSheet<int>(
    title: title,
    child: _finAccent(
      StatefulBuilder(
        builder: (context, setState) {
          final c = DsColors.of(context);
          final int? value = FinanceAmount.parse(ctrl.text, currency);
          final bool tooMuch = value != null && max != null && value > max;
          final String? error = tooMuch ? "${"At most".tr} ${FinanceMoney.format(max, currency)}" : null;
          final String? helper = error ?? hint ?? (max == null ? null : "${"At most".tr} ${FinanceMoney.format(max, currency)}");
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text("Amount".tr.toUpperCase(), style: FinText.sectionTitle(context)),
              const DsGap(DsSpace.sm),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg, vertical: DsSpace.md),
                decoration: BoxDecoration(
                  color: c.isDark ? c.surfaceAlt : FinColors.page(context),
                  borderRadius: FinSpace.br,
                  border: Border.all(color: error != null ? c.danger : c.border, width: error != null ? 1.5 : 1),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        label: "${"Amount".tr} ($currency)",
                        textField: true,
                        child: TextField(
                          controller: ctrl,
                          autofocus: true,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          textInputAction: TextInputAction.done,
                          // Digits and group spaces stay in order inside Arabic text.
                          textDirection: TextDirection.ltr,
                          cursorColor: FinColors.brand(context),
                          style: FinText.amount.copyWith(color: c.textPrimary),
                          decoration: InputDecoration(
                            isDense: true,
                            border: InputBorder.none,
                            contentPadding: EdgeInsets.zero,
                            hintText: '0',
                            hintStyle: FinText.amount.copyWith(color: c.textMuted),
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                    ),
                    const DsGap(DsSpace.sm),
                    Text(currency, style: DsTypography.titleSm.copyWith(color: c.textSecondary)),
                  ],
                ),
              ),
              if (helper != null)
                Padding(
                  padding: const EdgeInsets.only(top: DsSpace.sm, left: DsSpace.xxs, right: DsSpace.xxs),
                  child: Text(helper, style: DsTypography.caption.copyWith(color: error != null ? c.danger : c.textSecondary)),
                ),
              const DsGap(DsSpace.xl),
              DsButton.primary(
                label: "Continue".tr,
                expand: true,
                onPressed: value == null || tooMuch ? null : () => Get.back(result: value),
              ),
            ],
          );
        },
      ),
    ),
  );
}

/// The payment step of a Spideli Finance operation
/// (.claude/FINANCE-DIRECT-FIRESTORE.md section 2.3).
///
/// Paying: the user picks the Spideli Finance wallet (when [methods] has
/// `wallet`; its balance is shown and too low a balance is refused) or one
/// of the app's payment gateways enabled for their Finance region, the list
/// of the app's other checkouts ([FinanceGateways.offered], client point 98);
/// one that cannot charge [currency] is shown as not available. A gateway's checkout runs
/// for [amount] first; only once it succeeded is [submit] called, with
/// [FinancePayment] = `FinanceFunding.gateway(method, reference)` (the
/// wallet: `FinanceFunding.wallet()`). [submit] writes the operation (one
/// batch) and returns its reply (`status`, `reference`, `instructions`).
///
/// With [payout] the user chooses where to RECEIVE [amount] instead: the
/// wallet, a saved Mobile Money number, Wave account or bank account
/// (`FinancePayment.destination`).
///
/// "Try again" after a failed [submit] sends the SAME payment again: a
/// gateway is never charged twice; the module's deterministic request id
/// keeps a retried batch from posting twice. [intent]: the request's
/// (FinanceRequestKeys), or its first parts: no gateway is opened while one
/// of them waits for its answer (F27).
///
/// [gate] (F36): checked once the customer confirmed, before a gateway or
/// the website opens (`gateway` true) — the service may have been switched
/// off while the sheet was open; a refusal says the admin's words and
/// nothing is charged. A payment from the wallet is checked by [submit].
abstract final class FinancePaySheet {
  static Future<void> show(
    BuildContext context, {
    required String title,
    required int amount,
    required String currency,
    required List<String> methods,
    required Future<Map<String, dynamic>> Function(FinancePayment payment) submit,
    bool payout = false,
    String? doneTitle,
    String? doneMessage,
    Future<void> Function(String gateway)? website,
    bool pockets = false,
    String? intent,
    Future<void> Function(bool gateway)? gate,
  }) async {
    // One payment step at a time: a second tap while it opens does nothing
    // (but Back during its spinner leaves it, and it ends by itself, F27).
    if (_step != null && !TransactionGuard.leftSince(_stepMark)) return;
    final Object step = _step = Object();
    final int mark = _stepMark = TransactionGuard.mark();
    FinanceException.tellGuard();
    FinanceCheckout? checkout;
    try {
      // What the sheet offers, read together.
      ShowToastDialog.showLoader("Please wait...".tr);
      final Future<List<SavedPaymentMethod>> savedF =
          payout ? SavedPaymentMethods.load().timeout(_readLimit).catchError((_) => <SavedPaymentMethod>[]) : Future.value(const <SavedPaymentMethod>[]);
      final Future<int?> balanceF = !payout && methods.contains('wallet') ? _balance(currency) : Future<int?>.value();
      // F17: the customer's pockets in this currency, for a module that can be paid from one.
      final Future<List<WalletPocket>> pocketsF = pockets && !payout && methods.contains('wallet')
          ? FinancePocketService.payable(currency).timeout(_readLimit).catchError((_) => const <WalletPocket>[])
          : Future.value(const <WalletPocket>[]);
      final Future<FinanceCheckout?> checkoutF =
          !payout && FinanceGateways.wantsGateways(methods) ? _openCheckout(website: website != null) : Future<FinanceCheckout?>.value();
      final saved = await savedF;
      final int? balance = await balanceF;
      final List<WalletPocket> payers = await pocketsF;
      checkout = await checkoutF;
      ShowToastDialog.closeLoader();
      if (!context.mounted) return;
      final options = payout
          ? _payoutOptions(methods, saved)
          : _payOptions(methods, amount, currency, balance, checkout?.enabled ?? const {},
              website: website != null, regionCurrency: FinanceRegion.currency, pockets: payers);
      await _show(context, title: title, amount: amount, currency: currency, methods: methods, options: options, checkout: checkout, submit: submit, payout: payout, doneTitle: doneTitle, doneMessage: doneMessage, website: website, intent: intent, gate: gate);
    } finally {
      checkout?.close();
      if (_step == step) {
        _step = null;
        if (!TransactionGuard.leftSince(mark)) ShowToastDialog.closeLoader();
      }
    }
  }

  /// The payment step under way, and when it started.
  static Object? _step;
  static int _stepMark = 0;

  static const Duration _readLimit = Duration(seconds: 15);

  /// The gateways' settings, or none when they take too long to read.
  static Future<FinanceCheckout?> _openCheckout({required bool website}) async {
    try {
      return await FinanceCheckout.open(website: website).timeout(_readLimit);
    } on TimeoutException {
      return null;
    }
  }

  /// The wallet balance in [currency] (0 without a wallet), or null when it cannot be read.
  static Future<int?> _balance(String currency) async {
    try {
      final w = await FinanceLedger.wallet(FinanceService.uid, currency);
      return w.exists ? w.balance : 0;
    } catch (_) {
      return null;
    }
  }

  /// With [website] (F14, "Add money"), MyCoolPay, MyPVIT, Sebpay and PI-SPI
  /// are listed only with a method family the module offers and when they
  /// take the region's currency (spec section 1), and payable only in that
  /// currency (the website takes no other).
  /// What the sheet lists (tests): each option's gateway (null: the wallet
  /// or a pocket), pocket (F17), title and why it cannot be chosen (null: it can).
  @visibleForTesting
  static List<({String? gateway, String? pocketId, String title, String? unavailable})> listedOptions(List<String> methods, int amount, String currency,
          {int? balance, Set<String> enabled = const {}, bool website = false, String? regionCurrency, List<WalletPocket> pockets = const []}) =>
      [
        for (final o in _payOptions(methods, amount, currency, balance, enabled, website: website, regionCurrency: regionCurrency, pockets: pockets))
          (gateway: o.gateway, pocketId: o.payment?.pocketId, title: o.title, unavailable: o.unavailable),
      ];

  /// The choice made for the customer: the first option that can pay, never
  /// a pocket (F17: money set aside is spent only when the customer picks
  /// it); null when only pockets can pay.
  static int? _defaultChoice(List<_PayOption> options) {
    final int i = options.indexWhere((o) => o.unavailable == null && o.payment?.pocketId == null);
    return i < 0 ? null : i;
  }

  /// [_defaultChoice] for [listedOptions]' options (tests).
  @visibleForTesting
  static int? defaultListed(List<String> methods, int amount, String currency, {int? balance, Set<String> enabled = const {}, List<WalletPocket> pockets = const []}) =>
      _defaultChoice(_payOptions(methods, amount, currency, balance, enabled, pockets: pockets));

  static List<_PayOption> _payOptions(List<String> methods, int amount, String currency, int? balance, Set<String> enabled,
          {bool website = false, String? regionCurrency, List<WalletPocket> pockets = const []}) =>
      [
        if (methods.contains('wallet'))
          _PayOption(
            title: "Spideli Finance wallet".tr,
            detail: balance == null ? null : '${"Balance".tr}: ${FinanceMoney.format(balance, currency)}',
            icon: Icons.account_balance_wallet_outlined,
            // The posting re-checks the balance; the sheet says it before.
            unavailable: balance != null && balance < amount ? "Insufficient balance.".tr : null,
            payment: FinancePayment.of(const FinanceFunding.wallet()),
          ),
        // F17: a pocket of the wallet pays like the wallet, from its own balance.
        if (methods.contains('wallet'))
          for (final p in WalletPocket.activeIn(pockets, currency))
            _PayOption(
              title: p.name.isEmpty ? "Pocket".tr : p.name,
              detail: '${"Pocket".tr} · ${"Balance".tr}: ${FinanceMoney.format(p.balance, currency)}',
              icon: Icons.inventory_2_outlined,
              unavailable: p.balance < amount ? "Insufficient balance.".tr : null,
              payment: FinancePayment.of(FinanceFunding.pocket(p.id)),
            ),
        for (final g in FinanceGateways.offered(methods, enabled, currency))
          if (!website || !FinanceTopups.isWebsite(g.key) || FinanceTopups.listed(g, methods, regionCurrency))
          _PayOption(
            title: g.label,
            detail: _familyLabel(g),
            icon: g.families.contains('card') && !g.families.contains('mobile_money')
                ? Icons.credit_card_rounded
                : (g.key == FinanceGateways.paypal ? Icons.account_balance_outlined : Icons.phone_iphone_rounded),
            logo: g.logo,
            unavailable: !g.currencies.contains(currency) || (website && FinanceTopups.isWebsite(g.key) && !FinanceTopups.currencyOk(currency, regionCurrency))
                ? "Not available for payments in @currency".trParams({'currency': currency})
                : FinanceGateways.units(g.key, amount, currency) == null
                    ? "This amount cannot be paid with this method.".tr
                    : null,
            gateway: g.key,
          ),
      ];

  /// What a gateway is: "Mobile Money", "Bank card", "Mobile Money or card"...
  static String _familyLabel(FinanceGateway g) {
    final bool mm = g.families.contains('mobile_money') || g.families.contains('wave');
    final bool card = g.families.contains('card');
    if (g.key == FinanceGateways.paypal) return "PayPal account".tr;
    if (mm && card) return "Mobile Money or card".tr;
    return (mm ? "Mobile Money" : "Bank card").tr;
  }

  static List<_PayOption> _payoutOptions(List<String> methods, List<SavedPaymentMethod> saved) => [
        if (methods.contains('wallet'))
          _PayOption(title: "Spideli Finance wallet".tr, icon: Icons.account_balance_wallet_outlined, payment: FinancePayment.payout(FinanceDestination.wallet())),
        for (final m in saved)
          if (methods.contains(m.type))
            _PayOption(
              title: (m.label ?? '').isNotEmpty ? m.label! : m.title.tr,
              detail: m.isBank ? '${m.bankName ?? ''} · ${ltr(m.masked)}' : ltr(m.number),
              icon: m.isBank ? Icons.account_balance_outlined : (m.type == SavedPaymentMethod.typeWave ? Icons.waves_rounded : Icons.phone_iphone_rounded),
              payment: FinancePayment.payout(m.destination),
            ),
      ];

  static Future<void> _show(
    BuildContext context, {
    required String title,
    required int amount,
    required String currency,
    required List<String> methods,
    required List<_PayOption> options,
    required FinanceCheckout? checkout,
    required Future<Map<String, dynamic>> Function(FinancePayment payment) submit,
    required bool payout,
    String? doneTitle,
    String? doneMessage,
    Future<void> Function(String gateway)? website,
    String? intent,
    Future<void> Function(bool gateway)? gate,
  }) async {
    int? selected = _defaultChoice(options);
    final bool manage = payout && methods.any((m) => m != 'wallet');
    final confirmed = await finSheet<bool>(
      title: title,
      child: _finAccent(
        StatefulBuilder(
          builder: (context, setState) {
            final c = DsColors.of(context);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // What is paid (or received): the focal figure of the sheet.
                Semantics(
                  container: true,
                  label: '${(payout ? "Amount" : "You pay").tr}: ${FinanceMoney.format(amount, currency)}',
                  child: ExcludeSemantics(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text((payout ? "Amount" : "You pay").tr, style: DsTypography.caption.copyWith(color: c.textSecondary)),
                      const DsGap(DsSpace.xxs),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(FinanceMoney.format(amount, currency), style: FinText.amount.copyWith(color: c.textPrimary)),
                      ),
                    ]),
                  ),
                ),
                const DsGap(DsSpace.xl),
                Semantics(
                  header: true,
                  child: Text((payout ? "Receive the money on" : "Pay with").tr.toUpperCase(), style: FinText.sectionTitle(context)),
                ),
                const DsGap(DsSpace.sm),
                if (options.isEmpty)
                  DsInlineAlert(
                    tone: DsTone.warning,
                    message: (payout
                            ? "Add a Mobile Money number, a Wave account or a bank account to receive the money."
                            : "No payment method is available in your region.")
                        .tr,
                  )
                else
                  FinSurface(
                    padding: EdgeInsets.zero,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (int i = 0; i < options.length; i++) ...[
                          if (i > 0) Divider(height: 1, thickness: 1, color: c.divider),
                          _MethodRow(
                            title: options[i].title,
                            number: options[i].detail,
                            icon: options[i].icon,
                            logo: options[i].logo,
                            note: options[i].unavailable,
                            selected: selected == i,
                            first: i == 0,
                            last: i == options.length - 1,
                            onTap: options[i].unavailable != null ? null : () => setState(() => selected = i),
                          ),
                        ],
                      ],
                    ),
                  ),
                if (manage)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: DsButton.ghost(
                      label: "Manage payment methods".tr,
                      icon: Icons.add_rounded,
                      size: DsButtonSize.sm,
                      onPressed: () {
                        Get.back(result: false);
                        Get.to(() => const SavedPaymentMethodsScreen());
                      },
                    ),
                  ),
                const DsGap(DsSpace.md),
                Text(
                  (payout ? "Check the amount and where you receive it." : "Check the amount and the payment method. You confirm the payment next.").tr,
                  style: DsTypography.caption.copyWith(color: c.textSecondary),
                ),
                const DsGap(DsSpace.md),
                DsButton.primary(
                  label: payout ? "Confirm".tr : "${"Confirm and pay".tr} ${FinanceMoney.format(amount, currency)}",
                  icon: payout ? Icons.check_rounded : Icons.lock_outline_rounded,
                  expand: true,
                  onPressed: selected == null ? null : () => Get.back(result: true),
                ),
              ],
            );
          },
        ),
      ),
    );
    if (confirmed != true || selected == null || !context.mounted) return;
    final option = options[selected!];
    // F86: money leaving the Finance wallet (a wallet or pocket payment, a
    // payout) asks the Finance PIN when the customer has one. A gateway
    // payment is confirmed on the gateway's own page.
    if ((payout || option.payment != null) && !await FinancePin.forPayment()) return;
    if (!context.mounted) return;
    // F14: MyCoolPay, MyPVIT, Sebpay and PI-SPI top-ups run on the website,
    // which credits the wallet itself ([website]); nothing is charged or
    // posted here.
    if (website != null && FinanceTopups.isWebsite(option.gateway)) {
      // Only making the request can fail here (nothing is charged then):
      // the reason in a sheet, with "Try again".
      while (true) {
        try {
          if (gate != null) {
            // F36: the wallet still open to top-ups (switched off meanwhile?).
            ShowToastDialog.showLoader("Please wait...".tr);
            try {
              await gate(true);
            } finally {
              ShowToastDialog.closeLoader();
            }
          }
          await website(option.gateway!);
          return;
        } catch (e) {
          if (TransactionGuard.failureOf(e) == TransactionFailure.busy) return;
          final FinanceException why = FinancePaymentService.mapError(e);
          // F36: switched off: said once, nothing to try again.
          if (FinanceUi.sayServiceOff(why)) return;
          if (!await _failed(_message(why), payout: false, unconfirmed: why.reason == 'network') || !context.mounted) return;
        }
      }
    }
    // The gateway takes the money first; a failed or cancelled checkout
    // charged nothing, so trying again runs it again. What recording its
    // payment needs is read before it opens: never offline (F27).
    FinancePayment? payment = option.payment;
    ({String regionId, String walletId, bool walletExists})? before;
    while (payment == null) {
      try {
        if (!context.mounted || checkout == null) throw const FinanceException('gateway_unavailable');
        ShowToastDialog.showLoader("Please wait...".tr);
        try {
          // F36: the service (and the wallet a payment goes through) still on.
          if (gate != null) await gate(true);
          before = await FinancePaymentService.beforeCharge(currency);
          await FinanceRequestKeys.requireSettled(intent);
        } finally {
          ShowToastDialog.closeLoader();
        }
        if (!context.mounted) return;
        payment = FinancePayment.of(await checkout.pay(context, gateway: option.gateway!, amount: amount, currency: currency));
      } catch (e) {
        final FinanceException why = FinancePaymentService.mapError(e);
        // The request that waited went through meanwhile: nothing left to pay.
        if (why.reason == 'already_done') return ShowToastDialog.showToast(_message(why));
        // F36: switched off before anything was charged: said once.
        if (FinanceUi.sayServiceOff(why)) return;
        if (!await _failed(_message(why), payout: false, unconfirmed: why.reason == 'network', settles: false)) return;
      }
    }
    // Only a gateway takes money before the step (never the wallet or a pocket).
    final FinancePayment paid = payment;
    final bool charged = !payout && paid.isGateway;
    final String? receipt = charged ? paid.receiptId : null;
    if (receipt != null) FinancePaymentService.onScreen.add(receipt);
    try {
      await _submit(paid, before,
          charged: charged, amount: amount, currency: currency, submit: submit, payout: payout, doneTitle: doneTitle, doneMessage: doneMessage, plain: website != null);
    } finally {
      FinancePaymentService.onScreen.remove(receipt);
    }
  }

  /// The operation; a retry sends the same payment (never a new charge),
  /// which is kept on the device until it is recorded, with the same request
  /// key while the sheet is open.
  static Future<void> _submit(
    FinancePayment paid,
    ({String regionId, String walletId, bool walletExists})? before, {
    required bool charged,
    required int amount,
    required String currency,
    required Future<Map<String, dynamic>> Function(FinancePayment payment) submit,
    required bool payout,
    required String? doneTitle,
    required String? doneMessage,
    required bool plain,
  }) async {
    final keys = <String, String>{};
    Future<Map<String, dynamic>> send() => FinanceRequestKeys.holding(keys, () => submit(paid));
    while (true) {
      final int mark = TransactionGuard.mark();
      ShowToastDialog.showLoader("Please wait...".tr);
      try {
        final reply = charged && before != null
            ? await FinancePaymentService.recordCharged(
                funding: paid.funding, amount: amount, currency: currency, before: before, submit: send, plain: plain)
            : await send();
        // Left during the spinner (Back ended it): no page opens over another.
        if (TransactionGuard.leftSince(mark)) return _sayDone(reply, payout: payout, doneTitle: doneTitle);
        ShowToastDialog.closeLoader();
        await _result(reply, amount: amount, currency: currency, payout: payout, doneTitle: doneTitle, doneMessage: doneMessage);
        return;
      } catch (raw) {
        final bool left = TransactionGuard.leftSince(mark);
        // A Firestore or connection failure says what it was: a lost
        // connection is "not confirmed" (Try again settles it), never a
        // general "Something went wrong" (client point 98).
        final FinanceException e = FinancePaymentService.mapError(raw);
        // The code only (no amounts or ids): what a support log needs.
        debugPrint('finance: ${paid.method} step failed: ${raw is FirebaseException ? raw.code : (raw is FinanceException ? raw.reason : raw.runtimeType)}');
        if (charged) log('finance: ${paid.method} payment ${paid.reference} not recorded yet: ${e.reason}');
        if (left) {
          if (!FinanceUi.sayServiceOff(e)) TransactionGuard.show(raw, refused: _message(e));
          return;
        }
        ShowToastDialog.closeLoader();
        // A second tap: the first one goes on.
        if (!charged && TransactionGuard.failureOf(raw) == TransactionFailure.busy) return;
        // F36: the service was switched off (nothing was charged here): said once.
        if (!charged && FinanceUi.sayServiceOff(e)) return;
        final String message = raw is UnconfirmedException && raw.paid ? TransactionGuard.paidMessage.tr : _message(e);
        final bool unconfirmed = e.reason == 'network';
        if (!await _failed(message, payout: payout, charged: charged ? paid : null, amount: amount, currency: currency, unconfirmed: unconfirmed)) return;
      }
    }
  }

  /// What a finished operation says, in a toast, to someone who left during
  /// the spinner: the text, and whether it is shown as written (never
  /// through `.tr`). F36: a payment kept in the wallet (its service was
  /// switched off meanwhile) says so in the admin's words, never "Money
  /// sent" for an operation that did not happen.
  @visibleForTesting
  static (String, bool) doneWords(Map<String, dynamic> reply, {required bool payout, String? doneTitle}) {
    final bool kept = reply['kept'] == true;
    final String why = kept ? (reply['instructions'] ?? '').toString().trim() : '';
    if (why.isNotEmpty) return (why, true);
    return ((kept ? null : doneTitle) ?? (payout ? "Request sent" : "Payment received").tr, false);
  }

  static void _sayDone(Map<String, dynamic> reply, {required bool payout, String? doneTitle}) {
    final (String text, bool written) = doneWords(reply, payout: payout, doneTitle: doneTitle);
    written ? FinanceUi.say(text) : ShowToastDialog.showToast(text);
  }

  /// The translated message of a failure, with the gateway's own words when it gave some.
  static String _message(Object e) {
    if (e is! FinanceException) return FinancePayErrors.messageKey(null).tr;
    // F36: the admin's words exactly as written, else the standard text.
    final String? off = e.serviceOffText;
    if (off != null) return off;
    final String own = (e.details['message'] ?? '').toString().trim();
    final String message = FinancePayErrors.messageKey(e.reason).tr;
    return own.isEmpty ? message : '$message ($own)';
  }

  /// The answer: received, sent for processing, started (approve on the phone) or a payout requested.
  /// [doneTitle] / [doneMessage] (already translated): what a completed
  /// operation says instead of "Payment received", e.g. "Money sent" to the
  /// sender of a transfer.
  static Future<void> _result(Map<String, dynamic> reply, {required int amount, required String currency, required bool payout, String? doneTitle, String? doneMessage}) async {
    final String instructions = reply['instructions']?.toString() ?? '';
    final bool received = !payout && FinancePayReply.succeeded(reply);
    final bool processing = !payout && FinancePayReply.processing(reply);
    // F36: the payment went to the wallet instead (its service was switched off).
    final bool kept = reply['kept'] == true;
    await finSheet(
      title: received && doneTitle != null && !kept ? doneTitle : (payout ? "Request sent" : (received || processing ? "Payment received" : "Payment started")).tr,
      child: _finAccent(
        Builder(
          builder: (context) {
            final c = DsColors.of(context);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [
                  DsIconWell(
                    icon: received || processing ? Icons.check_circle_rounded : (payout ? Icons.schedule_send_rounded : Icons.hourglass_top_rounded),
                    tone: received || processing ? DsTone.success : DsTone.info,
                    size: 44,
                  ),
                  const DsGap(DsSpace.md),
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(FinanceMoney.format(amount, currency), style: FinText.amount.copyWith(color: c.textPrimary)),
                    ),
                  ),
                ]),
                const DsGap(DsSpace.lg),
                Text(
                  instructions.isNotEmpty
                      ? instructions
                      : received && doneMessage != null && !kept
                      ? doneMessage
                      : (payout
                              ? "The money is sent once your request is processed. You can follow it here."
                              : received
                                  ? "Your payment was received."
                                  : processing
                                      ? "Your payment was received. Spideli Finance now completes your request; you can follow it here."
                                      : "Approve the payment on your phone if you are asked to. This page updates when the payment is confirmed.")
                          .tr,
                  style: DsTypography.body.copyWith(color: c.textPrimary),
                ),
                if ((reply['reference'] ?? '').toString().isNotEmpty) ...[
                  const DsGap(DsSpace.sm),
                  Divider(height: DsSpace.lg, color: c.divider),
                  FinRow("Reference".tr, ltrRef(reply['reference'])),
                ],
                const DsGap(DsSpace.lg),
                DsButton.primary(label: "OK".tr, expand: true, onPressed: () => Get.back()),
              ],
            );
          },
        ),
      ),
    );
  }

  /// It did not go through: why, and whether to try again. [charged]: a
  /// gateway already took the money, the operation is not recorded yet -
  /// say so, and confirm before leaving without it.
  /// [unconfirmed]: the connection failed, so whether the operation reached
  /// Spideli Finance is unknown - never say it failed; Try again settles it
  /// (not a gateway's own checkout, which would be a new one: [settles]).
  static Future<bool> _failed(String message,
      {required bool payout, FinancePayment? charged, int amount = 0, String currency = '', bool unconfirmed = false, bool settles = true}) async {
    while (true) {
      final bool? again = await finSheet<bool>(
        title: (charged != null
                ? "Payment not recorded yet"
                : unconfirmed
                    ? (payout ? "Request not confirmed" : "Payment not confirmed")
                    : (payout ? "Request not sent" : "Payment not completed"))
            .tr,
        isDismissible: charged == null,
        enableDrag: charged == null,
        child: _finAccent(
          Builder(
            builder: (context) {
              final c = DsColors.of(context);
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    const DsIconWell(icon: Icons.error_outline_rounded, tone: DsTone.danger, size: 44),
                    const DsGap(DsSpace.md),
                    Expanded(child: Text(message, style: DsTypography.body.copyWith(color: c.textPrimary))),
                  ]),
                  if (unconfirmed && settles && charged == null) ...[
                    const DsGap(DsSpace.md),
                    DsInlineAlert(
                      tone: DsTone.info,
                      message: "If it reached Spideli Finance before the connection was lost, Try again shows it as done: nothing is ever paid twice.".tr,
                    ),
                  ],
                  if (charged != null) ...[
                    const DsGap(DsSpace.md),
                    DsInlineAlert(
                      tone: DsTone.warning,
                      message: "Your payment was received but the operation is not recorded yet. Try again to finish it: you will not be charged again.".tr,
                    ),
                    const DsGap(DsSpace.sm),
                    FinRow(FinanceGateways.label(charged.method), FinanceMoney.format(amount, currency)),
                    FinRow("Payment reference".tr, ltrRef(charged.reference)),
                  ],
                  const DsGap(DsSpace.lg),
                  DsButton.primary(label: "Try again".tr, icon: Icons.refresh_rounded, expand: true, onPressed: () => Get.back(result: true)),
                  const DsGap(DsSpace.sm),
                  DsButton.ghost(label: "Close".tr, expand: true, onPressed: () => Get.back(result: false)),
                ],
              );
            },
          ),
        ),
      );
      if (again == true) return true;
      if (charged == null) return false;
      // Leaving a taken payment unrecorded: only on purpose, with its reference.
      final bool leave = await finConfirm(
        title: "Leave without finishing?".tr,
        // It is kept on the device and goes to the wallet by itself (F27).
        message: TransactionGuard.paidMessage.tr,
        lines: [("Payment reference".tr, ltrRef(charged.reference)), (FinanceGateways.label(charged.method), FinanceMoney.format(amount, currency))],
        confirmLabel: "Leave".tr,
        cancelLabel: "Try again".tr,
        destructive: true,
      );
      if (leave) return false;
      return true;
    }
  }
}

/// One choice of the pay sheet.
class _PayOption {
  final String title;
  final String? detail;
  final IconData icon;

  /// Why it cannot be chosen (too low a balance...), or null.
  final String? unavailable;

  /// The wallet or a payout destination; null for a gateway (charged on confirm).
  final FinancePayment? payment;

  /// A gateway's logo, as the app's other checkouts show it.
  final String? logo;
  final String? gateway;

  const _PayOption({required this.title, this.detail, required this.icon, this.unavailable, this.payment, this.gateway, this.logo});
}

/// One payment method of the pay sheet: a clear, full-width selectable row
/// ([onTap] null: shown with [note], not selectable).
class _MethodRow extends StatelessWidget {
  final String title;
  final String? number;
  final IconData icon;

  /// An image shown in place of [icon] (a gateway's logo); [icon] if it cannot load.
  final String? logo;
  final String? note;
  final bool selected;
  final bool first;
  final bool last;
  final VoidCallback? onTap;

  const _MethodRow({required this.title, required this.number, required this.icon, this.logo, this.note, required this.selected, required this.first, required this.last, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = DsColors.of(context);
    final Color brand = FinColors.brand(context);
    final bool enabled = onTap != null;
    final radius = BorderRadius.vertical(
      top: first ? const Radius.circular(FinSpace.radius - 1) : Radius.zero,
      bottom: last ? const Radius.circular(FinSpace.radius - 1) : Radius.zero,
    );
    return Semantics(
      selected: selected,
      enabled: enabled,
      inMutuallyExclusiveGroup: true,
      button: true,
      label: [title, if (number != null && number!.isNotEmpty) number!, ?note].join(', '),
      onTap: onTap,
      child: ExcludeSemantics(
        child: Material(
          color: selected ? c.brandSoft : Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg, vertical: DsSpace.md),
                child: Opacity(
                  opacity: enabled ? 1 : 0.55,
                  child: Row(children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(color: logo != null ? Colors.white : (selected ? c.surface : c.surfaceAlt), borderRadius: DsRadius.brSm),
                      padding: logo != null ? const EdgeInsets.all(DsSpace.xs) : EdgeInsets.zero,
                      child: logo != null
                          ? Image.asset(logo!, fit: BoxFit.contain, errorBuilder: (context, error, stack) => Icon(icon, size: 20, color: c.textSecondary))
                          : Icon(icon, size: 20, color: selected ? brand : c.textSecondary),
                    ),
                    const DsGap(DsSpace.md),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(title, style: DsTypography.bodyStrong.copyWith(color: c.textPrimary), maxLines: 1, overflow: TextOverflow.ellipsis),
                        if (number != null && number!.isNotEmpty) Text(number!, style: DsTypography.caption.copyWith(color: c.textSecondary).tabular),
                        if (note != null) Text(note!, style: DsTypography.caption.copyWith(color: c.danger)),
                      ]),
                    ),
                    const DsGap(DsSpace.sm),
                    Icon(selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: selected ? brand : c.textMuted, size: 22),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A simple line of [values] over time (unit prices, indicators, rates).
class FinanceLineChart extends StatelessWidget {
  final List<double> values;
  final double height;

  const FinanceLineChart({super.key, required this.values, this.height = 120});

  @override
  Widget build(BuildContext context) {
    final c = DsColors.of(context);
    if (values.isEmpty) return SizedBox(height: height);
    // Time runs left to right in every language, as on the dates under it.
    return Directionality(
      textDirection: TextDirection.ltr,
      child: SizedBox(height: height, child: CustomPaint(painter: _LinePainter(values, c.brand, c.border))),
    );
  }
}

class _LinePainter extends CustomPainter {
  final List<double> values;
  final Color line;
  final Color grid;

  _LinePainter(this.values, this.line, this.grid);

  @override
  void paint(Canvas canvas, Size size) {
    final double lo = values.reduce(math.min);
    final double hi = values.reduce(math.max);
    final double span = hi - lo == 0 ? 1 : hi - lo;
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final y in [0.0, size.height / 2, size.height]) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    final path = Path();
    for (int i = 0; i < values.length; i++) {
      final double x = values.length == 1 ? 0 : i * size.width / (values.length - 1);
      final double y = size.height - (values[i] - lo) / span * (size.height - 4) - 2;
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    canvas.drawPath(
        path,
        Paint()
          ..color = line
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeJoin = StrokeJoin.round);
  }

  @override
  bool shouldRepaint(_LinePainter old) => old.values != values || old.line != line;
}

