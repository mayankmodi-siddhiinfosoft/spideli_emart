import 'dart:async';

import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/screen_ui/finance/finance_security.dart';
import 'package:customer/screen_ui/finance/finance_ui.dart';
import 'package:customer/screen_ui/finance/finance_widgets.dart';
import 'package:customer/screen_ui/finance/transactions_screen.dart' show activeWallets;
import 'package:customer/screen_ui/finance/transfer_screens.dart' show financeDirectRun, paymentFormPadding;
import 'package:customer/service/finance_main_wallet_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_main_wallet_rules.dart';
import 'package:customer/utils/finance_region_rules.dart' show FinanceModules;
import 'package:customer/utils/finance_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

// Spideli Finance F6: moving money between the main wallet (orders, rides,
// gift cards) and the Finance wallet, both the customer's own, in the
// region's currency, with no fee (APP-SPEC-F6-MAIN-WALLET-TRANSFER).

/// The buttons of the moves the customer may make, or nothing: on the
/// main wallet screen and on Finance's Wallet tab. [onMoved] runs after a
/// move (e.g. to reload the main wallet's history).
class MainWalletMoveButtons extends StatefulWidget {
  final VoidCallback? onMoved;

  /// The Finance side's wording ("From main wallet"); else the main
  /// wallet's ("To Spideli Finance").
  final bool financeSide;

  /// Space around the card, only when it is shown.
  final EdgeInsetsGeometry padding;

  /// What may be moved now: FinanceMainWalletService.offer (a fake in tests).
  final Future<MainWalletOffer?> Function()? load;

  /// When to load it again: FinanceRegion.changes (a fake in tests).
  final Stream<void>? changes;

  const MainWalletMoveButtons({super.key, this.onMoved, this.financeSide = false, this.padding = EdgeInsets.zero, this.load, this.changes});

  @override
  State<MainWalletMoveButtons> createState() => _MainWalletMoveButtonsState();
}

class _MainWalletMoveButtonsState extends State<MainWalletMoveButtons> {
  late Future<MainWalletOffer?> _offer = _load();
  MainWalletOffer? _shown;
  StreamSubscription<void>? _changes;

  Future<MainWalletOffer?> _load() => (widget.load ?? FinanceMainWalletService.offer)().catchError((Object _) => null);

  /// Loads the offer again; the buttons shown stay until it answers. A block
  /// body: a setState callback that returns the new Future throws in debug
  /// builds before it rebuilds (phone test, 17 Nov 2026).
  void _reload() {
    if (!mounted) return;
    setState(() {
      _offer = _load();
    });
  }

  @override
  void initState() {
    super.initState();
    // Another Finance region, or the admin saved its wallet settings: the
    // buttons follow (spec section 2, test step 5).
    _changes = (widget.changes ?? FinanceRegion.changes).listen((_) => _reload());
  }

  @override
  void dispose() {
    _changes?.cancel();
    super.dispose();
  }

  Future<void> _open(MainWalletDirection d) async {
    // F36: a move either way is a new use of the Finance wallet: while the
    // admin has switched it off, the tap says why.
    if (!await FinanceUi.serviceOn(FinanceModules.wallet) || !mounted) return;
    // Spec F50: from the main wallet, a move opens Finance's wallet: the
    // 12-hour check first (inside Finance it was done at the entrance).
    if (!widget.financeSide && (!await FinanceEntrance.check() || !mounted)) return;
    final moved = await Get.to<bool>(() => MainWalletMoveScreen(direction: d, load: widget.load));
    if (moved == true) widget.onMoved?.call();
    _reload();
  }

  static String label(MainWalletDirection d, {required bool financeSide}) => switch (d) {
        MainWalletDirection.toFinance => financeSide ? "From main wallet".tr : "To Spideli Finance".tr,
        MainWalletDirection.toMain => financeSide ? "To main wallet".tr : "From Spideli Finance".tr,
      };

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<MainWalletOffer?>(
      future: _offer,
      builder: (context, snap) {
        // While a reload runs, the buttons already shown stay (no jump).
        if (snap.connectionState == ConnectionState.done) _shown = snap.data;
        final offer = _shown;
        if (offer == null) return const SizedBox.shrink();
        final c = context.dsColors;
        final t = context.dsText;
        return Padding(padding: widget.padding, child: DsCard.outlined(
          padding: const EdgeInsets.all(DsSpace.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              DsIconWell(icon: Icons.swap_horiz_rounded, tone: DsTone.brand, size: 40),
              const DsGap(DsSpace.md),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(widget.financeSide ? "Main wallet".tr : "Spideli Finance wallet".tr, style: t.titleSm),
                  Text("Move money between your two wallets, free of charge.".tr, style: t.caption.withColor(c.textSecondary)),
                ]),
              ),
            ]),
            const DsGap(DsSpace.md),
            Wrap(spacing: DsSpace.sm, runSpacing: DsSpace.sm, children: [
              for (final d in offer.directions)
                DsButton.secondary(
                  label: label(d, financeSide: widget.financeSide),
                  icon: d == MainWalletDirection.toFinance ? Icons.south_east_rounded : Icons.north_west_rounded,
                  size: DsButtonSize.sm,
                  onPressed: () => _open(d),
                ),
            ]),
          ]),
        ));
      },
    );
  }
}

/// One move: the amount, both balances, then a confirmation. Pops `true`
/// once the money moved.
class MainWalletMoveScreen extends StatefulWidget {
  final MainWalletDirection direction;

  /// What may be moved now: FinanceMainWalletService.offer (a fake in tests).
  final Future<MainWalletOffer?> Function()? load;

  const MainWalletMoveScreen({super.key, required this.direction, this.load});

  @override
  State<MainWalletMoveScreen> createState() => _MainWalletMoveScreenState();
}

class _MainWalletMoveScreenState extends State<MainWalletMoveScreen> {
  late Future<MainWalletOffer?> _offer = _load();

  Future<MainWalletOffer?> _load() => (widget.load ?? FinanceMainWalletService.offer)();

  String get _title => widget.direction == MainWalletDirection.toFinance ? "Move to Spideli Finance".tr : "Move to main wallet".tr;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<MainWalletOffer?>(
      future: _offer,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) return FinScaffold(title: _title, body: FinBody(children: [FinState.loading()]));
        if (snap.hasError) {
          return FinScaffold(
            title: _title,
            body: FinBody(children: [
              FinState.error("Could not load this page.".tr, onRetry: () => setState(() {
                    _offer = _load();
                  })),
            ]),
          );
        }
        final offer = snap.data;
        if (offer == null || !offer.offers(widget.direction)) {
          return FinScaffold(title: _title, body: FinBody(children: [FinState.empty(Icons.swap_horiz_rounded, "This service is not available right now.".tr)]));
        }
        return _MoveForm(offer: offer, direction: widget.direction, title: _title);
      },
    );
  }
}

class _MoveForm extends StatefulWidget {
  final MainWalletOffer offer;
  final MainWalletDirection direction;
  final String title;

  const _MoveForm({required this.offer, required this.direction, required this.title});

  @override
  State<_MoveForm> createState() => _MoveFormState();
}

class _MoveFormState extends State<_MoveForm> {
  final _amount = TextEditingController();
  late final Stream<double> _main = FinanceMainWalletService.mainBalance();
  late final Stream<List<Map<String, dynamic>>> _accounts = FinanceService.myAccounts();

  String get _cur => widget.offer.currency;
  bool get _toFinance => widget.direction == MainWalletDirection.toFinance;
  MainWalletMoveConfig get _cfg => widget.offer.config.of(widget.direction);

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  String _problemText(({String key, int? limit}) p) => p.limit == null ? p.key.tr : '${p.key.tr} ${FinanceMoney.format(p.limit!, _cur)}.';

  Future<void> _confirm(int amount) async {
    final from = _toFinance ? "Main wallet".tr : "Spideli Finance wallet".tr;
    final to = _toFinance ? "Spideli Finance wallet".tr : "Main wallet".tr;
    final ok = await finConfirm(
      title: "Move money?".tr,
      lines: [("From".tr, from), ("To".tr, to), ("Fee".tr, "Free".tr)],
      total: ("Amount".tr, FinanceMoney.format(amount, _cur)),
      confirmLabel: "Move money".tr,
      cancelLabel: "Not now".tr,
    );
    if (!ok || !mounted) return;
    final done = await financeDirectRun(
      () => FinanceMainWalletService.move(offer: widget.offer, direction: widget.direction, amount: amount),
      success: _toFinance ? "The money is now in your Spideli Finance wallet." : "The money is now in your main wallet.",
    );
    if (!done || !mounted) return;
    Get.back(result: true);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<double>(
      stream: _main,
      builder: (context, mainSnap) => StreamBuilder<List<Map<String, dynamic>>>(
        stream: _accounts,
        builder: (context, accSnap) {
          final double? main = mainSnap.data;
          final int? finance = accSnap.hasData
              ? ((activeWallets(accSnap.data!).where((w) => w['currency'] == _cur).firstOrNull?['balance'] as num?) ?? 0).toInt()
              : null;
          final int? amount = FinanceAmount.parse(_amount.text, _cur);
          final problem = _amount.text.trim().isEmpty
              ? null
              : MainWalletRules.problem(d: widget.direction, config: widget.offer.config, currency: _cur, amount: amount, mainBalance: main, financeBalance: finance);
          final String? typed = FinanceAmount.problem(_amount.text, _cur);
          final bool known = _toFinance ? main != null : finance != null;
          final bool ok = amount != null && problem == null && typed == null && known;
          // Never rounded up: the amount shown can be moved.
          String mainText(double v) => FinanceMoney.format(MainWalletRules.movableMinor(v, _cur), _cur);
          return FinScaffold(
            title: widget.title,
            bottomBar: DsStickyBar(
              child: FinanceKycGate(
                builder: (context, verified) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  FinMissing([if (!ok) "Amount".tr]),
                  DsButton.primary(label: "Continue".tr, size: DsButtonSize.lg, expand: true, onPressed: verified && ok ? () => _confirm(amount) : null),
                ]),
              ),
            ),
            body: FinBody(children: [
              FinSection(
                title: "Your wallets".tr,
                top: 0,
                children: [
                  FinRow("Main wallet".tr, main == null ? '…' : mainText(main), strong: _toFinance),
                  FinRow("Spideli Finance wallet".tr, finance == null ? '…' : FinanceMoney.format(finance, _cur), strong: !_toFinance),
                ],
              ),
              FinSection(
                title: "Amount".tr,
                padding: paymentFormPadding,
                children: [
                  FinAmountField(
                    label: "Amount".tr,
                    controller: _amount,
                    currency: _cur,
                    currencies: [_cur],
                    onChanged: (_) => setState(() {}),
                    min: _cfg.limits.min[_cur],
                    max: _cfg.limits.max[_cur],
                    errorText: typed ?? (problem == null ? null : _problemText(problem)),
                    helper: FinanceAmount.range(_cfg.limits.min[_cur], _cfg.limits.max[_cur], _cur),
                  ),
                ],
              ),
              if (ok)
                FinSection(
                  title: "Summary".tr,
                  children: [
                    FinRow("From".tr, _toFinance ? "Main wallet".tr : "Spideli Finance wallet".tr),
                    FinRow("To".tr, _toFinance ? "Spideli Finance wallet".tr : "Main wallet".tr),
                    FinRow("Fee".tr, "Free".tr),
                    FinRow("Amount".tr, FinanceMoney.format(amount, _cur), strong: true),
                  ],
                ),
              FinNotice("Both wallets are yours and in the same currency. The money moves at once.".tr),
            ]),
          );
        },
      ),
    );
  }
}
