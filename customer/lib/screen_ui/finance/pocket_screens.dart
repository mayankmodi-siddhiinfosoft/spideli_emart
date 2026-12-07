import 'dart:async';

import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/screen_ui/finance/finance_ui.dart';
import 'package:customer/screen_ui/finance/finance_widgets.dart';
import 'package:customer/screen_ui/finance/transactions_screen.dart' show TransactionList, activeWallets;
import 'package:customer/screen_ui/finance/transfer_screens.dart' show financeDirectRun, paymentFormPadding;
import 'package:customer/service/finance_group_service.dart' show FinanceTontineAutopay;
import 'package:customer/service/finance_pocket_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_group_rules.dart' show TontineAutopay;
import 'package:customer/utils/finance_pocket_rules.dart';
import 'package:customer/utils/finance_region_rules.dart' show FinanceModules;
import 'package:customer/utils/finance_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

// Spideli Finance F17: wallet pockets, named parts of the Finance wallet
// ("Rent", "School fees") the customer moves money into and out of, closes,
// and pays from (APP-SPEC-F17-WALLET-POCKETS).

/// The customer's pockets on the Wallet tab, and "New pocket" when the
/// region offers pockets. Nothing when pockets are off and there are none;
/// when they are off, the pockets still show so their money can come back.
class WalletPocketsSection extends StatefulWidget {
  /// Space around the card, only when it is shown.
  final EdgeInsetsGeometry padding;

  /// The region's pockets settings: FinancePocketService.config (a fake in tests).
  final Future<PocketsConfig> Function()? load;

  /// The customer's pockets: FinancePocketService.pockets (a fake in tests).
  final Stream<List<WalletPocket>>? pockets;

  /// When to load the settings again: FinanceRegion.changes (a fake in tests).
  final Stream<void>? changes;

  const WalletPocketsSection({super.key, this.padding = EdgeInsets.zero, this.load, this.pockets, this.changes});

  @override
  State<WalletPocketsSection> createState() => _WalletPocketsSectionState();
}

class _WalletPocketsSectionState extends State<WalletPocketsSection> {
  late Future<PocketsConfig?> _config = _load();
  late final Stream<List<WalletPocket>> _pockets = widget.pockets ?? FinancePocketService.pockets();
  PocketsConfig? _shown;
  StreamSubscription<void>? _changes;

  /// Null when the settings could not be read: unknown, never "off".
  Future<PocketsConfig?> _load() => (widget.load ?? () => FinancePocketService.config())().then<PocketsConfig?>((c) => c).catchError((Object _) => null);

  /// A block body: a setState callback that returns a Future throws in debug builds.
  void _reload() {
    if (!mounted) return;
    setState(() {
      _config = _load();
    });
  }

  @override
  void initState() {
    super.initState();
    // Another Finance region, or the admin saved its wallet settings.
    _changes = (widget.changes ?? FinanceRegion.changes).listen((_) => _reload());
  }

  @override
  void dispose() {
    _changes?.cancel();
    super.dispose();
  }

  Future<void> _create() async {
    // F36: a new pocket, refused while the wallet is switched off.
    if (!await FinanceUi.serviceOn(FinanceModules.wallet) || !mounted) return;
    await Get.to<bool>(() => const PocketCreateScreen());
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PocketsConfig?>(
      future: _config,
      builder: (context, cfgSnap) {
        final bool loaded = cfgSnap.connectionState == ConnectionState.done;
        // While a reload runs, what is shown stays (no jump).
        if (loaded && cfgSnap.data != null) _shown = cfgSnap.data;
        final PocketsConfig? cfg = _shown;
        final bool unknown = loaded && cfgSnap.data == null && cfg == null;
        return StreamBuilder<List<WalletPocket>>(
          stream: _pockets,
          builder: (context, snap) {
            final List<WalletPocket> active = [for (final p in snap.data ?? const <WalletPocket>[]) if (p.isActive) p];
            if (cfg?.enabled != true && active.isEmpty) return const SizedBox.shrink();
            final c = context.dsColors;
            final t = context.dsText;
            return Padding(
              padding: widget.padding,
              child: DsCard.outlined(
                padding: const EdgeInsets.all(DsSpace.md),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    DsIconWell(icon: Icons.inventory_2_outlined, tone: DsTone.brand, size: 40),
                    const DsGap(DsSpace.md),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text("Pockets".tr, style: t.titleSm),
                        Text("Set money aside inside your wallet, for what matters to you.".tr, style: t.caption.withColor(c.textSecondary)),
                      ]),
                    ),
                  ]),
                  if (cfg != null && !cfg.enabled) ...[
                    const DsGap(DsSpace.sm),
                    Text("Pockets are off in your region. You can still move their money back to your wallet or close them.".tr,
                        style: t.caption.withColor(c.textSecondary)),
                  ],
                  if (snap.hasError || unknown) ...[
                    const DsGap(DsSpace.sm),
                    Text("Could not load your pockets.".tr, style: t.caption.withColor(c.textSecondary)),
                  ],
                  for (final p in active) _PocketTile(pocket: p, onTap: () => Get.to(() => PocketScreen(pocket: p))),
                  if (cfg != null && cfg.enabled) ...[
                    const DsGap(DsSpace.md),
                    if (cfg.allowsAnother(active.length))
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: DsButton.secondary(label: "New pocket".tr, icon: Icons.add_rounded, size: DsButtonSize.sm, onPressed: _create),
                      )
                    else
                      Text("You have reached the most pockets you can have.".tr, style: t.caption.withColor(c.textSecondary)),
                  ],
                ]),
              ),
            );
          },
        );
      },
    );
  }
}

class _PocketTile extends StatelessWidget {
  final WalletPocket pocket;
  final VoidCallback onTap;

  const _PocketTile({required this.pocket, required this.onTap});

  @override
  Widget build(BuildContext context) => FinListTile(
        private: true,
        icon: Icons.inventory_2_outlined,
        iconTone: DsTone.neutral,
        title: pocket.name.isEmpty ? "Pocket".tr : pocket.name,
        subtitle: pocket.purpose ?? pocket.currency,
        amount: FinanceMoney.format(pocket.balance, pocket.currency),
        onTap: onTap,
      );
}

/// A new pocket: its name, an optional purpose, and its currency when the
/// region's wallet has more than one. Pops `true` once it is made.
class PocketCreateScreen extends StatefulWidget {
  const PocketCreateScreen({super.key});

  @override
  State<PocketCreateScreen> createState() => _PocketCreateScreenState();
}

class _PocketCreateScreenState extends State<PocketCreateScreen> {
  final _name = TextEditingController();
  final _purpose = TextEditingController();
  late Future<List<String>> _currencies = FinancePocketService.currencies();
  String? _currency;

  @override
  void dispose() {
    _name.dispose();
    _purpose.dispose();
    super.dispose();
  }

  Future<void> _create(String currency) async {
    final done = await financeDirectRun(
      () => FinancePocketService.create(name: _name.text, purpose: _purpose.text, currency: currency),
      success: "Pocket created",
    );
    if (!done || !mounted) return;
    Get.back(result: true);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<String>>(
      future: _currencies,
      builder: (context, snap) {
        final title = "New pocket".tr;
        if (snap.connectionState != ConnectionState.done) return FinScaffold(title: title, body: FinBody(children: [FinState.loading()]));
        if (snap.hasError) {
          return FinScaffold(
            title: title,
            body: FinBody(children: [
              FinState.error("Could not load this page.".tr, onRetry: () => setState(() {
                    _currencies = FinancePocketService.currencies();
                  })),
            ]),
          );
        }
        final List<String> currencies = snap.data ?? const [];
        if (currencies.isEmpty) {
          return FinScaffold(title: title, body: FinBody(children: [FinState.empty(Icons.inventory_2_outlined, "This service is not available right now.".tr)]));
        }
        final String currency = currencies.contains(_currency) ? _currency! : currencies.first;
        final bool ok = PocketRules.cleanName(_name.text) != null;
        return FinScaffold(
          title: title,
          bottomBar: DsStickyBar(
            child: DsButton.primary(label: "Create the pocket".tr, size: DsButtonSize.lg, expand: true, onPressed: ok ? () => _create(currency) : null),
          ),
          body: FinBody(children: [
            FinSection(
              title: "Pocket".tr,
              top: 0,
              padding: paymentFormPadding,
              children: [
                DsTextField(
                  label: "Name".tr,
                  hint: "e.g. Rent or School fees".tr,
                  controller: _name,
                  requiredMark: true,
                  maxLength: PocketRules.nameMax,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (_) => setState(() {}),
                ),
                DsTextField(
                  label: "Purpose (optional)".tr,
                  controller: _purpose,
                  maxLength: PocketRules.purposeMax,
                  textCapitalization: TextCapitalization.sentences,
                ),
                if (currencies.length > 1)
                  FinPickerField<String>(
                    label: "Currency".tr,
                    value: currency,
                    options: [for (final c in currencies) (c, c)],
                    onChanged: (v) => setState(() {
                      _currency = v;
                    }),
                  ),
              ],
            ),
            FinNotice("Money in a pocket stays yours: move it back to your wallet at any time, free of charge.".tr),
          ]),
        );
      },
    );
  }
}

/// One pocket: what it holds, moving money in and out, closing it, and its
/// own history (each line signed for the pocket).
class PocketScreen extends StatefulWidget {
  final WalletPocket pocket;

  const PocketScreen({super.key, required this.pocket});

  @override
  State<PocketScreen> createState() => _PocketScreenState();
}

class _PocketScreenState extends State<PocketScreen> {
  late final Stream<List<WalletPocket>> _pockets = FinancePocketService.pockets();
  late final Future<PocketsConfig> _config = FinancePocketService.config(regionId: widget.pocket.regionId.isEmpty ? null : widget.pocket.regionId)
      .catchError((Object _) => PocketsConfig.off);

  Future<void> _move(WalletPocket p, PocketDirection d, PocketsConfig cfg) async {
    // F36: money INTO a pocket, refused while the wallet is switched off in
    // the pocket's region; out of it never is.
    if (d == PocketDirection.toPocket && (!await FinanceUi.serviceOn(FinanceModules.wallet, regionId: p.regionId) || !mounted)) return;
    await Get.to<bool>(() => PocketMoveScreen(pocket: p, direction: d, config: cfg));
  }

  Future<void> _close(WalletPocket p) async {
    final String name = p.name.isEmpty ? "Pocket".tr : p.name;
    // F29: the automatic tontine payments it makes, which closing stops.
    List<TontineAutopay> autopays = const [];
    if (!await financeDirectRun(() async => autopays = await FinanceTontineAutopay.paidFromPocket(p.id), read: true) || !mounted) return;
    final warnings = [
      if (p.balance > 0) "What it holds goes back to your wallet.".tr,
      if (autopays.isNotEmpty)
        "This pocket pays your contribution automatically to: @tontines. Closing it stops this automatic payment."
            .trParams({'tontines': autopays.map((a) => a.tontineName.isEmpty ? "Tontine".tr : a.tontineName).join(', ')}),
    ];
    final ok = await finConfirm(
      title: "Close this pocket?".tr,
      message: warnings.isEmpty ? null : warnings.join('\n\n'),
      lines: [("Pocket".tr, name), if (p.balance > 0) ("Back to your wallet".tr, FinanceMoney.format(p.balance, p.currency))],
      confirmLabel: "Close the pocket".tr,
      cancelLabel: "Not now".tr,
      destructive: true,
    );
    if (!ok || !mounted) return;
    final done = await financeDirectRun(() => FinancePocketService.close(p),
        success: p.balance > 0 ? "The pocket is closed. Its money is back in your wallet." : "This pocket is closed.");
    if (!done || !mounted) return;
    Get.back(result: true);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PocketsConfig>(
      future: _config,
      builder: (context, cfgSnap) => StreamBuilder<List<WalletPocket>>(
        stream: _pockets,
        builder: (context, snap) {
          final WalletPocket p = (snap.data ?? const <WalletPocket>[]).where((x) => x.id == widget.pocket.id).firstOrNull ?? widget.pocket;
          final PocketsConfig cfg = cfgSnap.data ?? PocketsConfig.off;
          final String name = p.name.isEmpty ? "Pocket".tr : p.name;
          // Less than the smallest move: only closing brings it back (closing ignores the limits).
          final int? min = cfg.limits.min[p.currency];
          final bool belowMin = min != null && p.balance > 0 && p.balance < min;
          return FinScaffold(
            title: name,
            body: FinBody(children: [
              FinHero(
                privacy: true,
                label: "In this pocket".tr,
                amount: FinanceMoney.format(p.balance, p.currency),
                caption: p.purpose ?? "Part of your Spideli Finance wallet".tr,
              ),
              const DsGap(DsSpace.lg),
              if (p.isActive)
                FinActions(actions: [
                  if (cfg.enabled) FinAction(Icons.south_east_rounded, "Add to pocket".tr, () => _move(p, PocketDirection.toPocket, cfg)),
                  if (p.balance > 0 && !belowMin) FinAction(Icons.north_west_rounded, "Move to wallet".tr, () => _move(p, PocketDirection.toWallet, cfg)),
                  FinAction(Icons.close_rounded, "Close the pocket".tr, () => _close(p)),
                ])
              else
                FinNotice("This pocket is closed.".tr),
              if (p.isActive && belowMin)
                FinNotice("This pocket holds less than the smallest amount you can move. Close the pocket to get it all back in your wallet.".tr),
              FinSection(
                title: "Transactions".tr,
                surface: false,
                // No posting is older than its pocket: fewer pages to read.
                children: [TransactionList(accountId: p.accountId, from: p.createdAt, limit: 30)],
              ),
            ]),
          );
        },
      ),
    );
  }
}

/// One move between the wallet and [pocket]: the amount, both balances,
/// then a confirmation. Pops `true` once the money moved.
class PocketMoveScreen extends StatefulWidget {
  final WalletPocket pocket;
  final PocketDirection direction;
  final PocketsConfig config;

  /// The user's accounts: FinanceService.myAccounts (a fake in tests).
  final Stream<List<Map<String, dynamic>>>? accounts;

  const PocketMoveScreen({super.key, required this.pocket, required this.direction, required this.config, this.accounts});

  @override
  State<PocketMoveScreen> createState() => _PocketMoveScreenState();
}

class _PocketMoveScreenState extends State<PocketMoveScreen> {
  final _amount = TextEditingController();
  late final Stream<List<Map<String, dynamic>>> _accounts = widget.accounts ?? FinanceService.myAccounts();

  String get _cur => widget.pocket.currency;
  bool get _toPocket => widget.direction == PocketDirection.toPocket;
  String get _name => widget.pocket.name.isEmpty ? "Pocket".tr : widget.pocket.name;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  String _problemText(({String key, int? limit}) p) => p.limit == null ? p.key.tr : '${p.key.tr} ${FinanceMoney.format(p.limit!, _cur)}.';

  Future<void> _confirm(int amount) async {
    final String wallet = "Spideli Finance wallet".tr;
    final ok = await finConfirm(
      title: "Move money?".tr,
      lines: [("From".tr, _toPocket ? wallet : _name), ("To".tr, _toPocket ? _name : wallet), ("Fee".tr, "Free".tr)],
      total: ("Amount".tr, FinanceMoney.format(amount, _cur)),
      confirmLabel: "Move money".tr,
      cancelLabel: "Not now".tr,
    );
    if (!ok || !mounted) return;
    final done = await financeDirectRun(
      () => FinancePocketService.move(pocket: widget.pocket, direction: widget.direction, amount: amount),
      success: _toPocket ? "The money is in your pocket." : "The money is back in your wallet.",
    );
    if (!done || !mounted) return;
    Get.back(result: true);
  }

  @override
  Widget build(BuildContext context) {
    final String title = (_toPocket ? "Add to pocket" : "Move to wallet").tr;
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _accounts,
      builder: (context, snap) {
        final List<Map<String, dynamic>>? accounts = snap.data;
        final int? walletBalance =
            accounts == null ? null : ((activeWallets(accounts).where((w) => w['currency'] == _cur).firstOrNull?['balance'] as num?) ?? 0).toInt();
        final int? pocketBalance = accounts == null
            ? null
            : ((accounts.where((a) => a['id'] == widget.pocket.accountId).firstOrNull?['balance'] as num?) ?? widget.pocket.balance).toInt();
        final int? amount = FinanceAmount.parse(_amount.text, _cur);
        final problem = _amount.text.trim().isEmpty
            ? null
            : PocketRules.moveProblem(
                d: widget.direction, config: widget.config, currency: _cur, amount: amount, walletBalance: walletBalance, pocketBalance: pocketBalance);
        final String? typed = FinanceAmount.problem(_amount.text, _cur);
        final bool known = _toPocket ? walletBalance != null : pocketBalance != null;
        final bool ok = amount != null && problem == null && typed == null && known;
        final int? min = widget.config.limits.min[_cur], max = widget.config.limits.max[_cur];
        return FinScaffold(
          title: title,
          bottomBar: DsStickyBar(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              FinMissing([if (!ok) "Amount".tr]),
              DsButton.primary(label: "Continue".tr, size: DsButtonSize.lg, expand: true, onPressed: ok ? () => _confirm(amount) : null),
            ]),
          ),
          body: FinBody(children: [
            FinSection(
              title: "Balances".tr,
              top: 0,
              children: [
                FinRow("Spideli Finance wallet".tr, walletBalance == null ? '…' : FinanceMoney.format(walletBalance, _cur), strong: _toPocket),
                FinRow(_name, pocketBalance == null ? '…' : FinanceMoney.format(pocketBalance, _cur), strong: !_toPocket),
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
                  min: min,
                  max: max,
                  errorText: typed ?? (problem == null ? null : _problemText(problem)),
                  helper: FinanceAmount.range(min, max, _cur),
                ),
              ],
            ),
            if (ok)
              FinSection(
                title: "Summary".tr,
                children: [
                  FinRow("From".tr, _toPocket ? "Spideli Finance wallet".tr : _name),
                  FinRow("To".tr, _toPocket ? _name : "Spideli Finance wallet".tr),
                  FinRow("Fee".tr, "Free".tr),
                  FinRow("Amount".tr, FinanceMoney.format(amount, _cur), strong: true),
                ],
              ),
            FinNotice("Money in a pocket stays yours: move it back to your wallet at any time, free of charge.".tr),
          ]),
        );
      },
    );
  }
}
