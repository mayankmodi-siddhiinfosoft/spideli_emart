import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:customer/screen_ui/finance/bill_screens.dart';
import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/screen_ui/finance/fin_people.dart' show financeNameOf;
import 'package:customer/screen_ui/finance/finance_chat_screens.dart' show FinancePersonName;
import 'package:customer/screen_ui/finance/finance_topup_screen.dart';
import 'package:customer/screen_ui/finance/main_wallet_screens.dart';
import 'package:customer/screen_ui/finance/pocket_screens.dart';
import 'package:customer/screen_ui/finance/finance_service_switch.dart';
import 'package:customer/screen_ui/finance/finance_ui.dart';
import 'package:customer/screen_ui/finance/statement_range_picker.dart';
import 'package:customer/screen_ui/finance/transfer_screens.dart';
import 'package:customer/screen_ui/finance/wallet_screens.dart';
import 'package:customer/service/finance_group_service.dart';
import 'package:customer/service/finance_lending_service.dart' show FinanceLendingService;
import 'package:customer/service/finance_pocket_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/finance_statement_service.dart';
import 'package:customer/service/finance_wallet_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/finance_group_rules.dart' show TontineAutopayRules;
import 'package:customer/utils/finance_lending_rules.dart' show Loan;
import 'package:customer/utils/finance_region_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/finance_statement_rules.dart';
import 'package:customer/utils/finance_wallet_rules.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:customer/utils/receipt_signature.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:customer/utils/search_text.dart';

/// The user's active wallets (`financial_accounts`, kind wallet), one per currency.
List<Map<String, dynamic>> activeWallets(List<Map<String, dynamic>> accounts) =>
    accounts.where((a) => a['status'] == 'active' && (a['kind'] ?? 'wallet') == 'wallet').toList();


/// Spideli Finance > Wallet: the available balance, wallet actions (add
/// money, withdraw, convert when the admin offers them in
/// `finance_settings/{regionId}_wallet`, send, pay bills, statement), the operations
/// in progress and the searchable, filterable history of ledger
/// transactions (server-side filters, indexed; the search looks through the
/// latest pages and can go further back on request).
class TransactionsScreen extends StatefulWidget {
  /// Shown as the Finance dashboard's Wallet tab (no back arrow).
  final bool asTab;

  const TransactionsScreen({super.key, this.asTab = false});

  @override
  State<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends State<TransactionsScreen> {
  static const List<String?> _types = [
    null,
    'deposit',
    'withdrawal',
    'transfer',
    'transfer_out',
    'bill_payment',
    'conversion',
    'main_wallet_in',
    'main_wallet_out',
    'pocket_in',
    'pocket_out',
    'manual_adjustment',
    'reversal',
  ];
  final _search = TextEditingController();

  /// What the admin offers for the wallet (null: none of its own actions yet).
  late final Stream<WalletConfig?> _walletConfig = FinanceRegion.live(() => FinanceWalletService.config().catchError((_) => null));
  Timer? _debounce;

  /// The search applied to the list, a moment after the typing stops.
  String _query = '';
  String? _type;
  DateTimeRange? _range;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onSearch(String text) {
    setState(() {}); // the clear button
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _query = text);
    });
  }

  void _clearSearch() {
    _debounce?.cancel();
    setState(() {
      _search.clear();
      _query = '';
    });
  }

  Future<void> _pickRange() async {
    // F74: older history paid: its locked days cannot be chosen.
    final picked = await pickFinanceRange(context, initial: _range);
    if (picked != null && mounted) setState(() => _range = picked.range);
  }

  @override
  Widget build(BuildContext context) {
    final c = DsColors.of(context);
    return FinScaffold(
      title: "Wallet".tr,
      showBack: !widget.asTab,
      body: FinBody(
        children: [
          // F36: the wallet switched off: adding money, converting, moving to
          // a pocket or from the main wallet are refused; the rest stays.
          const FinanceServiceNotice(FinanceModules.wallet),
          StreamBuilder<FinanceSummary?>(
            stream: FinanceService.summary(),
            builder: (context, summary) => StreamBuilder<WalletConfig?>(
              stream: _walletConfig,
              builder: (context, cfgSnap) => StreamBuilder<List<Map<String, dynamic>>>(
                stream: FinanceService.myAccounts(),
                builder: (context, snap) {
                  final cfg = cfgSnap.data;
                  final bool failed = snap.hasError;
                  final wallets = activeWallets(snap.data ?? const []);
                  // The wallet in the region's currency; with none, 0 in that currency.
                  final String? regionCur = FinanceRegion.currency;
                  final first = FinanceRegionRules.walletShown(wallets, regionCurrency: regionCur, fallbackCurrency: summary.data?.currency);
                  final others = wallets.where((w) => w != first).toList();
                  final String? shown = first?['currency']?.toString();
                  // F17: what the active pockets hold, apart from the wallet's balance.
                  final Map<String, int> inPockets = {};
                  for (final a in snap.data ?? const <Map<String, dynamic>>[]) {
                    if (a['kind'] == 'pocket' && a['status'] == 'active') {
                      final String cur = a['currency']?.toString() ?? '';
                      inPockets[cur] = (inPockets[cur] ?? 0) + ((a['balance'] as num?)?.toInt() ?? 0);
                    }
                  }
                  final hero = FinHero(
                    privacy: true,
                    label: "Available balance".tr,
                    stats: [
                      if (!failed && inPockets.isNotEmpty)
                        FinHeroStat("In pockets".tr, inPockets.entries.map((e) => FinanceMoney.format(e.value, e.key).replaceAll(' ', ' ')).join(' · ')),
                    ],
                    amount: failed
                        ? '—'
                        : first == null
                            ? (snap.hasData ? FinanceMoney.format(0, FinanceRegionRules.emptyCurrency(regionCurrency: regionCur, fallback: summary.data?.currency)) : '…')
                            : FinanceMoney.format((first['balance'] as num?) ?? 0, first['currency']?.toString() ?? ''),
                    caption: failed
                        ? "Could not load your balances.".tr
                        : FinanceRegionRules.walletCaption(
                            opensWithDeposit: first == null && snap.hasData,
                            opens: "Your wallet opens with your first deposit.".tr,
                            wallet: "Spideli Finance wallet".tr,
                            also: others.isEmpty ? null : '${"Also".tr}: ${others.map((w) => FinanceMoney.format((w['balance'] as num?) ?? 0, w['currency']?.toString() ?? '').replaceAll(' ', '\u00A0')).join(' · ')}',
                          ),
                  );
                  // The actions under the card, as round buttons on the page.
                  // F36: one whose service the admin switched off is greyed
                  // with "Not available" and says why instead of opening;
                  // Withdraw and the statement never are.
                  final actions = FinanceServiceStates(
                    builder: (context, states) => FinActions(actions: [
                      if (failed) FinAction(Icons.refresh_rounded, "Retry".tr, FinanceService.retry),
                      if (cfg?.deposit.enabled == true)
                        FinAction(Icons.add_rounded, "Add money".tr,
                            FinanceServiceSwitch.newAction(states, FinanceModules.wallet, () => Get.to(() => WalletAddMoneyScreen(currency: shown))),
                            off: FinanceServiceSwitch.isOff(states, FinanceModules.wallet)),
                      if (cfg?.withdraw.enabled == true) FinAction(Icons.south_rounded, "Withdraw".tr, () => Get.to(() => WalletWithdrawScreen(currency: shown))),
                      FinAction(Icons.north_east_rounded, "Send".tr, FinanceServiceSwitch.newAction(states, FinanceModules.transfers, () => Get.to(() => const TransfersScreen())),
                          off: FinanceServiceSwitch.isOff(states, FinanceModules.transfers)),
                      if (cfg?.convert.enabled == true)
                        FinAction(Icons.currency_exchange_rounded, "Convert".tr,
                            FinanceServiceSwitch.newAction(states, FinanceModules.wallet, () => Get.to(() => WalletConvertScreen(from: shown))),
                            off: FinanceServiceSwitch.isOff(states, FinanceModules.wallet)),
                      FinAction(Icons.receipt_outlined, "Pay bills".tr, FinanceServiceSwitch.newAction(states, FinanceModules.bills, () => Get.to(() => const BillsScreen())),
                          off: FinanceServiceSwitch.isOff(states, FinanceModules.bills)),
                      FinAction(Icons.picture_as_pdf_outlined, "Statement".tr, () => shareFinanceStatement(context)),
                    ]),
                  );
                  return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [hero, const DsGap(DsSpace.lg), actions]);
                },
              ),
            ),
          ),
          // F6: to and from the main wallet, when offered.
          const MainWalletMoveButtons(financeSide: true, padding: EdgeInsets.only(top: DsSpace.lg)),
          // F17: the wallet's pockets (and making one, when offered).
          const WalletPocketsSection(padding: EdgeInsets.only(top: DsSpace.lg)),
          const WalletInProgress(),
          // F14: top-ups run on the website, still at the gateway or waiting for the team.
          const FinanceTopupsInProgress(),
          const DsGap(FinSpace.section),
          TextField(
            controller: _search,
            onChanged: _onSearch,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: "Search by reference or description".tr,
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(icon: const Icon(Icons.close_rounded), tooltip: "Clear".tr, onPressed: _clearSearch),
              filled: true,
              fillColor: c.isDark ? c.surfaceRaised : c.surface,
              border: OutlineInputBorder(borderRadius: FinSpace.br, borderSide: BorderSide(color: c.border)),
              enabledBorder: OutlineInputBorder(borderRadius: FinSpace.br, borderSide: BorderSide(color: c.border)),
              contentPadding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.md),
            ),
          ),
          const DsGap(DsSpace.md),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              ActionChip(
                avatar: const Icon(Icons.date_range_rounded, size: 18),
                label: Text(_range == null ? "Any date".tr : '${FinanceUi.day(Timestamp.fromDate(_range!.start))} – ${FinanceUi.day(Timestamp.fromDate(_range!.end))}'),
                onPressed: _pickRange,
              ),
              if (_range != null) IconButton(icon: const Icon(Icons.close_rounded, size: 18), tooltip: "Clear".tr, onPressed: () => setState(() => _range = null)),
              const DsGap(DsSpace.sm),
              for (final t in _types)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: DsSpace.sm),
                  child: ChoiceChip(
                    label: Text((t == null ? 'All' : LedgerView.typeLabel(t)).tr),
                    selected: _type == t,
                    onSelected: (_) => setState(() => _type = t),
                  ),
                ),
            ]),
          ),
          TransactionList(
            key: ValueKey('${_type ?? 'all'}|${_range?.start}|${_range?.end}'),
            type: _type,
            from: _range?.start,
            // The end day counts in full.
            to: _range == null ? null : DateTime(_range!.end.year, _range!.end.month, _range!.end.day + 1),
            query: _query,
            grouped: true,
          ),
        ],
      ),
    );
  }
}

/// Asks for a period and shares the PDF statement of the user's transactions.
/// F22 (client point 74): with the admin's paid statements on, the period
/// opens on the free days, and the older months that hold postings are
/// bought first (or left out: "Free period only"). F74: the picker locks the
/// days of the months not bought ([pickFinanceRange]), so the statement holds
/// only free and bought days. [now]: tests.
Future<void> shareFinanceStatement(BuildContext context, {DateTime? now}) async {
  final DateTime at = now ?? DateTime.now();
  final StatementAccess access;
  ShowToastDialog.showLoader("Please wait...".tr);
  try {
    access = await FinanceStatementService.access(now: at);
  } catch (_) {
    // Without the settings no statement is made, and nothing is charged.
    ShowToastDialog.closeLoader();
    ShowToastDialog.showToast("Could not create the statement. Please try again.".tr);
    return;
  }
  ShowToastDialog.closeLoader();
  if (!context.mounted) return;
  final DateTime first = DateTime(at.year - 5);
  final picked = await pickFinanceRange(
    context,
    access: access,
    // A free window longer than the picker reaches opens on its first day.
    initial: access.config.paywall
        ? DateTimeRange(start: access.freeFrom.isBefore(first) ? first : access.freeFrom, end: at)
        : DateTimeRange(start: DateTime(at.year, at.month - 1, at.day), end: at),
  );
  if (picked == null || !context.mounted) return;
  // The access as the picker left it: with the months bought there.
  await shareFinanceStatementFor(context, picked.range, picked.access);
}

/// F74 (client point 74, 23 Dec 2026): "Select range" of the history and of
/// the statement. With older history paid (F22) in one of the customer's
/// currencies, the locked picker (showStatementRangePicker): only the free
/// days and the months bought can be chosen, and "Older history is locked"
/// under it buys more ([unlockOlderMonths]). Otherwise Flutter's picker, as
/// before. [access]: read already (the statement); else it is read now, and
/// when that fails the picker is Flutter's (the history still hides what it
/// hides by itself). [now]: tests.
Future<StatementRange?> pickFinanceRange(BuildContext context, {DateTimeRange? initial, StatementAccess? access, DateTime? now}) async {
  StatementAccess? a = access;
  StatementDays? days;
  if (a == null || a.config.paywall) {
    ShowToastDialog.showLoader("Please wait...".tr);
    try {
      a ??= await FinanceStatementService.access(now: now);
      days = await FinanceStatementService.days(a);
    } catch (_) {}
    ShowToastDialog.closeLoader();
    if (!context.mounted) return null;
  }
  final DateTime last = a?.now ?? now ?? DateTime.now();
  final DateTime first = DateTime(last.year - 5);
  if (days == null || !days.locks) {
    final DateTimeRange? range = await finPickDateRange(context, first: first, last: last, initial: initial);
    return range == null ? null : (range: range, access: a ?? StatementAccess(config: StatementsConfig.off, now: last));
  }
  return showStatementRangePicker(context, days: days, first: first, last: last, initial: initial, onUnlock: unlockOlderMonths);
}

/// F74: "Older history is locked — unlock a month for 500 XAF": the older
/// calendar months that hold the customer's postings (each with how many and
/// its price; never an empty month, never one bought), to tick, with the
/// total, then paid from the Finance wallet as F22 buys a month (one after
/// the other; refused when the wallet holds too little). The months bought:
/// none when the customer leaves or nothing could be paid.
Future<List<StatementMonth>> unlockOlderMonths(StatementAccess access) async {
  ShowToastDialog.showLoader("Please wait...".tr);
  final List<LockedMonth> months;
  try {
    months = await FinanceStatementService.lockedMonths(access);
  } catch (_) {
    ShowToastDialog.closeLoader();
    ShowToastDialog.showToast("Could not load your transactions.".tr);
    return const [];
  }
  final payState = await _statementPayState({for (final m in months) m.month.currency});
  ShowToastDialog.closeLoader();
  final List<StatementMonth>? chosen = await _olderMonthsSheet(months, off: payState.off, balances: payState.balances);
  if (chosen == null || chosen.isEmpty) return const [];
  final List<StatementMonth> paid = await _payStatementMonths(chosen) ?? const [];
  // A month that failed is said by _payStatementMonths.
  if (paid.isNotEmpty && paid.length == chosen.length) {
    ShowToastDialog.showToast("Unlocked: @list".trParams({'list': paid.map((m) => ltr(LedgerView.statementMonthLabel(m.month))).join(', ')}));
  }
  return paid;
}

/// The wallet switched off (the admin's words, F36) and the balance of each
/// of [currencies]: a read that fails says nothing (the payment checks again).
Future<({String? off, Map<String, int> balances})> _statementPayState(Set<String> currencies) async {
  String? off;
  try {
    final FinanceServiceState state = await FinanceRegion.serviceState(FinanceModules.wallet);
    if (state.off) off = state.message ?? FinanceErrors.messageKey('service_off').tr;
  } catch (_) {}
  final Map<String, int> balances = {};
  for (final cur in currencies) {
    try {
      balances[cur] = await FinanceStatementService.balance(cur);
    } catch (_) {}
  }
  return (off: off, balances: balances);
}

/// F74: the older months to tick (none at first), each with how many
/// postings it holds and its price, "500 XAF per month", the total, Pay
/// and Cancel. The months ticked when Pay is tapped.
Future<List<StatementMonth>?> _olderMonthsSheet(List<LockedMonth> months, {String? off, required Map<String, int> balances}) {
  final ValueNotifier<Set<String>> ticked = ValueNotifier(<String>{});
  final String currency = months.isEmpty ? '' : months.first.month.currency;
  List<StatementMonth> chosen(Set<String> keys) => [for (final m in months) if (keys.contains(m.month.key)) m.month];
  String total(List<StatementMonth> c) => c.isEmpty ? FinanceMoney.format(0, currency) : _statementTotal(c);
  // Why the months ticked cannot be paid now (null: they can).
  String? blocked(List<StatementMonth> c) {
    if (off != null) return off;
    for (final e in StatementAccess.totals(c).entries) {
      final int? balance = balances[e.key];
      if (balance != null && balance < e.value) return FinanceErrors.messageKey('insufficient_funds').tr;
    }
    return null;
  }

  return finSheet<List<StatementMonth>>(
    title: "Unlock older months".tr,
    subtitle: months.isEmpty ? null : "@price per month".trParams({'price': FinanceMoney.format(months.first.month.price, currency)}),
    child: ValueListenableBuilder<Set<String>>(
      valueListenable: ticked,
      builder: (context, keys, _) {
        final c = DsColors.of(context);
        final List<StatementMonth> picked = chosen(keys);
        final String? why = blocked(picked);
        if (months.isEmpty) {
          return Text("None of your older months holds a transaction: there is nothing to unlock.".tr, style: DsTypography.body.copyWith(color: c.textSecondary));
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text("Tick the months to unlock. A month you pay for stays open for good.".tr, style: DsTypography.body.copyWith(color: c.textSecondary)),
            const DsGap(DsSpace.sm),
            for (final m in months)
              CheckboxListTile(
                key: ValueKey('unlock-${m.month.key}'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: keys.contains(m.month.key),
                onChanged: (v) => ticked.value = v == true ? {...keys, m.month.key} : ({...keys}..remove(m.month.key)),
                title: Text(ltr(LedgerView.statementMonthLabel(m.month.month)), style: DsTypography.bodyStrong.copyWith(color: c.textPrimary)),
                subtitle: Text(m.entries == 1 ? "1 transaction".tr : "@count transactions".trParams({'count': '${m.entries}'}),
                    style: DsTypography.caption.copyWith(color: c.textSecondary)),
                secondary: Text(FinanceMoney.format(m.month.price, m.month.currency), style: DsTypography.body.copyWith(color: c.textPrimary)),
              ),
            Divider(height: DsSpace.lg, color: c.divider),
            FinRow("Total".tr, total(picked), strong: true),
            if (why != null) ...[
              const DsGap(DsSpace.md),
              DsInlineAlert(tone: DsTone.warning, message: why),
            ],
          ],
        );
      },
    ),
    actions: ValueListenableBuilder<Set<String>>(
      valueListenable: ticked,
      builder: (context, keys, _) {
        final List<StatementMonth> picked = chosen(keys);
        final bool can = picked.isNotEmpty && blocked(picked) == null;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (months.isNotEmpty)
              DsButton.primary(label: "pay_amount".trParams({'amount': total(picked)}), expand: true, onPressed: can ? () => Get.back(result: picked) : null),
            DsButton.ghost(label: "Cancel".tr, expand: true, onPressed: () => Get.back()),
          ],
        );
      },
    ),
  );
}

/// The statement of [range] as [access] lets the customer see it (F22): the
/// months still to buy are offered first; none, it is shared at once.
Future<void> shareFinanceStatementFor(BuildContext context, DateTimeRange range, StatementAccess access) async {
  ShowToastDialog.showLoader("Please wait...".tr);
  final ({List<Map<String, dynamic>> transactions, Map<String, String> sides, bool truncated}) found;
  try {
    found = await FinanceService.statementTransactions(range.start, range.end);
  } catch (_) {
    ShowToastDialog.closeLoader();
    ShowToastDialog.showToast("Could not create the statement. Please try again.".tr);
    return;
  }
  final List<StatementMonth> locked = access.lockedMonths(found.transactions);
  Future<void> share(DateTime from, List<Map<String, dynamic>> transactions) =>
      _shareStatementOf(from, range.end, FinanceService.statementRowsOf(transactions, found.sides), truncated: found.truncated);
  if (locked.isEmpty) {
    ShowToastDialog.closeLoader();
    return share(range.start, found.transactions);
  }
  final String? blocked = await _statementPayBlocker(locked);
  ShowToastDialog.closeLoader();
  if (!context.mounted) return;
  final choice = await _statementSheet(locked, access, blocked: blocked, offerFree: true);
  if (choice == _StatementChoice.free) {
    // The free days only: the statement starts where they start.
    final DateTime from = access.freeFrom.isAfter(range.start) ? access.freeFrom : range.start;
    return share(from, [
      for (final t in found.transactions)
        if (FinanceGroupService.toDate(t['createdAt']) == null || !FinanceGroupService.toDate(t['createdAt'])!.isBefore(from)) t,
    ]);
  }
  if (choice != _StatementChoice.pay) return;
  final List<StatementMonth>? paid = await _payStatementMonths(locked);
  if (paid == null) return;
  // What is open now: the free days, the months bought before and now.
  final StatementAccess open = access.withUnlocked(paid);
  return share(range.start, found.transactions.where(open.visible).toList());
}

/// F22: buys [months] from a history list's "Unlock" row: the same sheet,
/// without a statement.
Future<void> unlockStatementMonths(List<StatementMonth> months, StatementAccess access) async {
  if (months.isEmpty) return;
  ShowToastDialog.showLoader("Please wait...".tr);
  final String? blocked = await _statementPayBlocker(months);
  ShowToastDialog.closeLoader();
  final choice = await _statementSheet(months, access, blocked: blocked, offerFree: false);
  if (choice == _StatementChoice.pay) await _payStatementMonths(months);
}

/// The PDF statement of [rows] from [from] to [to], as before F22.
Future<void> _shareStatementOf(DateTime from, DateTime to, List<StatementRow> rows, {required bool truncated}) async {
  if (rows.isEmpty) return ShowToastDialog.showToast("No transactions in this period.".tr);
  if (truncated) {
    ShowToastDialog.showToast("This period has too many transactions for one statement. Only the first ones are included; choose a shorter period.".tr);
  }
  try {
    await FinanceService.shareStatement(from, to, rows);
  } catch (_) {
    ShowToastDialog.showToast("Could not create the statement. Please try again.".tr);
  }
}

enum _StatementChoice { pay, free }

/// Why [months] cannot be paid now, said in the sheet (null: they can): the
/// wallet switched off (F36, the admin's words) or holding too little. A
/// read that fails says nothing: the payment is checked again.
Future<String?> _statementPayBlocker(List<StatementMonth> months) async {
  try {
    final FinanceServiceState state = await FinanceRegion.serviceState(FinanceModules.wallet);
    if (state.off) return state.message ?? FinanceErrors.messageKey('service_off').tr;
  } catch (_) {}
  for (final e in StatementAccess.totals(months).entries) {
    try {
      if (await FinanceStatementService.balance(e.key) < e.value) return FinanceErrors.messageKey('insufficient_funds').tr;
    } catch (_) {}
  }
  return null;
}

/// What the months to buy cost: "2 500 XAF" (+ another currency's).
String _statementTotal(List<StatementMonth> months) =>
    StatementAccess.totals(months).entries.map((e) => FinanceMoney.format(e.value, e.key)).join(' + ');

/// The months to buy, their price and the total; Pay, "Free period only"
/// ([offerFree]: a statement can leave them out) or Cancel.
Future<_StatementChoice?> _statementSheet(List<StatementMonth> months, StatementAccess access, {required String? blocked, required bool offerFree}) {
  final String total = _statementTotal(months);
  return finSheet<_StatementChoice>(
    title: "Older history is paid".tr,
    child: Builder(builder: (context) {
      final c = DsColors.of(context);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text("Free: from @date to today.".trParams({'date': FinanceUi.day(access.freeFrom)}), style: DsTypography.body.copyWith(color: c.textSecondary)),
          const DsGap(DsSpace.md),
          for (final m in months) FinRow(ltr(LedgerView.statementMonthLabel(m.month)), FinanceMoney.format(m.price, m.currency)),
          Divider(height: DsSpace.lg, color: c.divider),
          FinRow("Total".tr, total, strong: true),
          if (blocked != null) ...[
            const DsGap(DsSpace.md),
            DsInlineAlert(tone: DsTone.warning, message: blocked),
          ],
        ],
      );
    }),
    actions: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DsButton.primary(label: "pay_amount".trParams({'amount': total}), expand: true, onPressed: blocked == null ? () => Get.back(result: _StatementChoice.pay) : null),
        if (offerFree) DsButton.secondary(label: "Free period only".tr, expand: true, onPressed: () => Get.back(result: _StatementChoice.free)),
        DsButton.ghost(label: "Cancel".tr, expand: true, onPressed: () => Get.back()),
      ],
    ),
  );
}

/// Pays [months] one after the other from the Finance wallet, each its own
/// purchase (as the tontine penalties, F31); stops at the first that fails
/// and says which were paid. The months bought; null when the customer left
/// or another payment is under way.
Future<List<StatementMonth>?> _payStatementMonths(List<StatementMonth> months) async {
  // F36: refused while the wallet is switched off (the admin may have done it meanwhile).
  if (!await FinanceUi.serviceOn(FinanceModules.wallet)) return null;
  FinanceException.tellGuard();
  final int mark = TransactionGuard.mark();
  ShowToastDialog.showLoader("Please wait...".tr);
  final r = await FinanceStatementService.unlockInTurn(months);
  if (TransactionGuard.leftSince(mark)) return null;
  ShowToastDialog.closeLoader();
  final Object? error = r.error;
  if (error == null) return r.paid;
  if (TransactionGuard.failureOf(error) == TransactionFailure.busy) return null;
  final String why = FinanceException.serviceOffOf(error) ??
      (TransactionGuard.messageOf(error) ?? FinanceErrors.messageKey(error is FinanceException ? error.reason : null)).tr;
  String line(StatementMonth m) => '${ltr(LedgerView.statementMonthLabel(m.month))}: ${FinanceMoney.format(m.price, m.currency)}';
  await Get.dialog<void>(AlertDialog(
    content: Text([
      if (r.paid.isNotEmpty) "Paid: @list".trParams({'list': r.paid.map(line).join(', ')}),
      "Not paid: @n".trParams({'n': '${months.length - r.paid.length}'}),
      why,
    ].join('\n\n')),
    actions: [TextButton(onPressed: () => Get.back(), child: Text("Done".tr))],
  ));
  return r.paid;
}

/// The user's transactions as rows: [paged] adds "Load more"; [grouped]
/// adds day headers; [query] narrows them (type, reference, description),
/// loading a few more pages by itself when the loaded ones hold few matches.
class TransactionList extends StatefulWidget {
  final String? type;
  final DateTime? from;
  final DateTime? to;
  final int limit;
  final bool paged;
  final bool grouped;
  final String query;

  /// F17: only this account's postings (a pocket's own history), each signed
  /// for that account alone. Null: every account of the user.
  final String? accountId;

  const TransactionList(
      {super.key, this.type, this.from, this.to, this.limit = 20, this.paged = true, this.grouped = false, this.query = '', this.accountId});

  @override
  State<TransactionList> createState() => _TransactionListState();
}

class _TransactionListState extends State<TransactionList> {
  final List<DocumentSnapshot<Map<String, dynamic>>> _docs = [];
  Map<String, String> _sides = {};

  /// The user's pockets' names by account id (F17), for "From {pocket}".
  Map<String, String> _pockets = {};

  /// The contributions shown that the daily job paid (F29), by id.
  Set<String> _automatic = {};
  bool _loading = true;
  bool _error = false;
  bool _more = true;

  /// Pages a search loads by itself before it asks (fewer reads).
  static const int _searchPages = 4;
  int _searched = 0;

  /// The pages are read once; this watch of the newest posting reloads them
  /// when the user's ledger changes, so a list that stays on screen (the
  /// home's recent activity, the wallet tab) shows a new payment at once.
  StreamSubscription<String?>? _watch;
  String? _latest;

  /// Bumped by [_reload]: a page that arrives for an older generation is dropped.
  int _generation = 0;

  /// F22 (client point 74): what the customer may see (the admin's paid
  /// statements: older months hidden until bought). Null: everything, as
  /// before (off, or the settings could not be read).
  StatementAccess? _access;

  /// Until the first answer the rows wait, so older ones never flash by.
  bool _accessKnown = false;
  StreamSubscription<StatementAccess>? _accessWatch;

  @override
  void initState() {
    super.initState();
    _load();
    _watch = FinanceService.latestTransaction().listen((latest) {
      if (_latest != null && latest != _latest) _reload();
      _latest = latest;
    }, onError: (_) {});
    // Again when the admin changes the settings (FinanceRegion.live).
    _accessWatch = FinanceStatementService.watch().listen(_setAccess, onError: (_) => _setAccess(_access));
  }

  void _setAccess(StatementAccess? access) {
    if (!mounted) return;
    setState(() {
      _access = access;
      _accessKnown = true;
    });
    _searchFurther();
  }

  @override
  void dispose() {
    _watch?.cancel();
    _accessWatch?.cancel();
    super.dispose();
  }

  void _reload() {
    if (!mounted) return;
    _generation++;
    _docs.clear();
    // The user's accounts too: the new posting may have opened one (the
    // other currency's wallet of a conversion), whose lines would read 0.
    _sides = {};
    _more = true;
    _searched = 0;
    _load();
    // A month bought is a new posting: the months bought are read again.
    unawaited(FinanceStatementService.access().then(_setAccess, onError: (_) {}));
  }

  @override
  void didUpdateWidget(TransactionList old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query) {
      _searched = 0;
      _searchFurther();
    }
  }

  Future<void> _load() async {
    final int generation = _generation;
    setState(() {
      _loading = true;
      _error = false;
    });
    try {
      // The accounts come with the first page: without their sides every
      // amount would read 0.
      final bool first = _sides.isEmpty;
      final res = await Future.wait<Object?>([
        first ? FinanceService.myAccounts().first : Future<Object?>.value(),
        FinanceService.transactionsPage(after: _docs.isEmpty ? null : _docs.last, type: widget.type, from: widget.from, to: widget.to, limit: widget.limit),
        first ? FinancePocketService.names() : Future<Object?>.value(),
      ]);
      if (generation != _generation) return;
      if (res[0] is List) {
        _sides = widget.accountId != null
            ? {widget.accountId!: 'credit'}
            : {for (final a in res[0] as List<Map<String, dynamic>>) a['id'].toString(): a['normalSide'].toString()};
      }
      if (res[2] is Map) _pockets = Map<String, String>.from(res[2] as Map);
      final page = res[1] as QuerySnapshot<Map<String, dynamic>>;
      _docs.addAll(page.docs);
      unawaited(_findAutomatic());
      _more = page.docs.length == widget.limit;
    } catch (_) {
      if (generation != _generation) return;
      _error = true;
    }
    if (!mounted) return;
    setState(() => _loading = false);
    _searchFurther();
  }

  /// Which of the tontine contributions loaded are automatic (F29): the
  /// posting itself may not say so, the contribution does.
  Future<void> _findAutomatic() async {
    final ids = {for (final d in _docs) TontineAutopayRules.contributionIdOf(d.data() ?? const {})}..remove('');
    if (ids.isEmpty) return;
    final found = await FinanceTontineAutopay.automatic(ids);
    if (mounted && found.any((id) => !_automatic.contains(id))) setState(() => _automatic = {..._automatic, ...found});
  }

  /// What [t] says to the customer; "Automatic contribution: Family" for a
  /// contribution the daily job paid (F29).
  String _descriptionOf(Map<String, dynamic> t) {
    final String? tontine = TontineAutopayRules.automaticName(t, known: _automatic.contains(TontineAutopayRules.contributionIdOf(t)));
    if (tontine == null) return LedgerView.descriptionFor(t);
    return TontineAutopayRules.historyTitle.trParams({'tontine': tontine.isEmpty ? "Tontine".tr : tontine});
  }

  /// A search with few matches in what is loaded looks a little further back.
  void _searchFurther() {
    // One account's history (F17) is a filter too: it looks further back by itself.
    if ((widget.query.trim().isEmpty && widget.accountId == null) || !_more || _loading || _error || _searched >= _searchPages) return;
    final int found = _docs.where((d) => _matches(d.data() ?? const {})).length;
    if (found >= widget.limit) return;
    _searched++;
    _load();
  }

  bool _matches(Map<String, dynamic> t) => _wanted(t) && (_access?.visible(t) ?? true);

  /// [t] is of this list (its account, its search), shown or not (F22).
  bool _wanted(Map<String, dynamic> t) {
    if (widget.accountId != null && !((t['accountIds'] as List?)?.contains(widget.accountId) ?? false)) return false;
    // F87: case and accents ignored.
    return SearchText.any([t['reference']?.toString(), _descriptionOf(t), LedgerView.typeLabel(t['type']?.toString()).tr], widget.query);
  }

  static String _dayLabel(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    if (day == today) return "Today".tr;
    if (day == today.subtract(const Duration(days: 1))) return "Yesterday".tr;
    return ltr(DateFormat('dd MMM yyyy').format(d));
  }

  /// "Load more", with what went wrong when the last page failed.
  Widget _moreButton() => Padding(
        padding: const EdgeInsets.only(top: DsSpace.lg),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_error) ...[
            DsInlineAlert(tone: DsTone.danger, message: "Could not load more transactions. Check your connection and try again.".tr),
            const DsGap(DsSpace.sm),
          ],
          DsButton.secondary(
            label: (_error ? "Try again" : (widget.query.trim().isEmpty ? "Load more" : "Search older transactions")).tr,
            loading: _loading,
            onPressed: _loading ? null : _load,
          ),
        ]),
      );

  /// F22: one "Unlock" row per month of older history loaded and hidden,
  /// which buys it (the statement's sheet). None while the paywall is off.
  /// F74: above them, "Older history is locked — unlock a month for 500 XAF",
  /// which lists every older month to tick (not only those loaded).
  Widget? _lockedSection(BuildContext context) {
    final StatementAccess? access = _access;
    if (access == null) return null;
    final List<StatementMonth> locked = access.lockedMonths(_docs.map((d) => d.data() ?? const <String, dynamic>{}).where(_wanted));
    if (locked.isEmpty) return null;
    return FinSection(
      title: "Older history is paid".tr,
      top: DsSpace.xl,
      surface: false,
      children: [
        StatementLockBanner(price: locked.first.price, currency: locked.first.currency, onTap: () => unlockOlderMonths(access)),
        const DsGap(DsSpace.md),
        FinSection(
          top: 0,
          divided: true,
          children: [
            for (final m in locked)
              FinListTile(
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: FinColors.soft(context)),
                  child: Icon(Icons.lock_outline_rounded, size: 20, color: FinColors.brand(context)),
                ),
                icon: Icons.lock_outline_rounded,
                title: "Unlock @month".trParams({'month': ltr(LedgerView.statementMonthLabel(m.month))}),
                amount: FinanceMoney.format(m.price, m.currency),
                onTap: () => unlockStatementMonths([m], access),
              ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_error && _docs.isEmpty) return FinState.error("Could not load your transactions.".tr, onRetry: _load);
    if ((_loading && _docs.isEmpty) || !_accessKnown) return FinState.loading();
    final items = _docs.map((d) => d.data() ?? const <String, dynamic>{}).where(_matches).toList();
    // F22: before the empty states, so a list whose rows are all older
    // (nothing today) offers them to unlock instead of "no match".
    final Widget? locked = _lockedSection(context);
    if (items.isEmpty && locked != null) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_loading) FinState.loading(rows: 2),
        locked,
        if (widget.paged && (_more || _error)) _moreButton(),
      ]);
    }
    if (items.isEmpty) {
      if (_docs.isEmpty) return FinState.empty(Icons.receipt_long_outlined, "No transactions yet".tr);
      // One account's history (F17) without a search: nothing of it in what
      // is loaded is "none yet", with older pages on request.
      if (widget.accountId != null && widget.query.trim().isEmpty) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _loading ? FinState.loading(rows: 2) : FinState.empty(Icons.receipt_long_outlined, "No transactions yet".tr),
          if (widget.paged && (_more || _error)) _moreButton(),
        ]);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_loading)
          FinState.loading(rows: 2)
        else
          FinState.empty(
            Icons.search_off_rounded,
            "No transaction matches your search.".tr,
            message: _more ? '${"Searched your latest transactions".tr}: ${_docs.length}' : null,
          ),
        if (widget.paged && (_more || _error)) _moreButton(),
      ]);
    }
    final List<Widget> children = [];
    if (widget.grouped) {
      String? current;
      final List<Widget> group = [];
      void flush() {
        if (current == null || group.isEmpty) return;
        children.add(FinSection(title: current, divided: true, top: DsSpace.xl, children: List.of(group)));
        group.clear();
      }

      for (final t in items) {
        final d = FinanceGroupService.toDate(t['createdAt']);
        final label = d == null ? '-' : _dayLabel(d);
        if (label != current) {
          flush();
          current = label;
        }
        group.add(_row(context, t));
      }
      flush();
    } else {
      children.add(FinSurface(
        padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg),
        child: Column(children: [
          for (final (i, t) in items.indexed) ...[
            if (i > 0) Divider(height: 1, color: DsColors.of(context).divider),
            _row(context, t),
          ],
        ]),
      ));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...children,
        ?locked,
        if (widget.paged && (_more || _error)) _moreButton(),
      ],
    );
  }

  Widget _row(BuildContext context, Map<String, dynamic> t) {
    final lines = ((t['lines'] as List?) ?? const []).map((l) => Map<String, dynamic>.from(l as Map)).toList();
    // One account's history (F17, a pocket) signs for that account alone:
    // the user's standard wallet must not count next to it.
    final int signed = LedgerView.signedAmount(lines, _sides, uid: widget.accountId == null ? FinanceService.uid : null);
    // F35: a guarantor's payment or a payment back, worded from the user's
    // side with the other person's name; its type follows.
    final guarantor = _guarantorLine(t, signed);
    if (guarantor != null) {
      return GuarantorLedgerTitle(line: guarantor, loanId: _loanIdOf(t), builder: (context, title) => _tile(context, t, signed, title: title, typed: true));
    }
    final String description = _descriptionOf(t);
    return _tile(context, t, signed, title: description.isNotEmpty ? description : LedgerView.typeLabel(t['type']?.toString()).tr, typed: description.isNotEmpty);
  }

  /// F35: a guarantor's payment or a payment back, from the user's side;
  /// null for any other posting (and in one account's own history, F17).
  ({String named, String unnamed, String otherUid, bool info})? _guarantorLine(Map<String, dynamic> t, int signed) =>
      widget.accountId == null ? LedgerView.guarantorLine(t, signed, FinanceService.uid) : null;

  /// The loan a guarantor's payment or a payment back is for (its debt's id).
  static String _loanIdOf(Map<String, dynamic> t) {
    final Object? source = t['source'];
    return source is Map ? '${source['id'] ?? ''}' : '';
  }

  /// A history row titled [title]; [typed]: its type follows in the subtitle.
  Widget _tile(BuildContext context, Map<String, dynamic> t, int signed, {required String title, required bool typed}) {
    final String currency = t['currency']?.toString() ?? '';
    final bool reversed = t['status'] == 'reversed';
    // The insurer's share of a premium (F8) or a loan fee (F18): for
    // information, not the user's money (already out of the pay-out or share).
    // F35: so is a guarantor's payment, for the borrower.
    final int? info = LedgerView.infoAmountFor(t, signed);
    // F17: a move between the wallet and a pocket keeps the money the
    // user's (no sign), except in one account's own history.
    final int? move = widget.accountId == null ? LedgerView.internalAmount(t) : null;
    final String? paidFrom = _paidFrom(t);
    final String? paidInto = _paidInto(t);
    final d = FinanceGroupService.toDate(t['createdAt']);
    final c = DsColors.of(context);
    final bool income = signed > 0 && move == null;
    return FinListTile(
      private: true,
      // A round avatar: an arrow in for money received, out for money spent.
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(shape: BoxShape.circle, color: income ? c.tone(DsTone.success).soft : FinColors.soft(context)),
        child: Icon(
            info != null
                ? Icons.info_outline_rounded
                : move != null
                    ? Icons.swap_horiz_rounded
                    : (income ? Icons.south_west_rounded : Icons.north_east_rounded),
            size: 20,
            color: info != null ? c.textMuted : (move != null ? c.textSecondary : (income ? c.successStrong : FinColors.brand(context)))),
      ),
      icon: signed >= 0 ? Icons.south_west_rounded : Icons.north_east_rounded,
      iconTone: signed >= 0 ? DsTone.success : DsTone.neutral,
      title: title,
      subtitle: [
        if (typed) LedgerView.typeLabel(t['type']?.toString()).tr,
        if (LedgerView.commissionSplit(t) case final split? when split.commission > 0)
          "@amount commission".trParams({'amount': FinanceMoney.format(split.commission, currency)}),
        if (paidFrom != null) "From @pocket".trParams({'pocket': paidFrom}),
        if (paidInto != null) "To @pocket".trParams({'pocket': paidInto}),
        if (d != null) ltr(DateFormat(widget.grouped ? 'HH:mm' : 'dd MMM, HH:mm').format(d)),
        ltrRef(t['reference']),
      ].join(' · '),
      amount: info != null
          ? FinanceMoney.format(info, currency)
          : move != null
              ? FinanceMoney.format(move, currency)
              : FinanceMoney.signed(signed, currency),
      amountColor: reversed || info != null
          ? DsColors.of(context).textMuted
          : move != null
              ? DsColors.of(context).textSecondary
              : finAmountColor(context, signed),
      status: reversed ? 'reversed' : null,
      statusLabel: reversed ? "Reversed".tr : null,
      onTap: () => _details(context, t, signed),
    );
  }

  /// The pocket a payment came out of (F17): its name, for a posting that
  /// debits one of the user's pockets (not a move); null otherwise.
  String? _paidFrom(Map<String, dynamic> t) {
    if (widget.accountId != null || LedgerView.internalTypes.contains(t['type'])) return null;
    final lines = (t['lines'] as List?) ?? const [];
    final first = lines.isEmpty ? null : lines.first;
    final String id = first is Map ? '${first['accountId'] ?? ''}' : '';
    // Only the viewer's own pockets (the recipient of a transfer paid from
    // the sender's pocket is not told about it).
    if (!id.startsWith('pocket_') || !_sides.containsKey(id)) return null;
    final String name = _pockets[id] ?? '';
    return name.isEmpty ? "Pocket".tr : name;
  }

  /// The user's pocket a posting credits (F17: a refund the admin sends back
  /// to the pocket that paid): its name; null otherwise.
  String? _paidInto(Map<String, dynamic> t) {
    if (widget.accountId != null || LedgerView.internalTypes.contains(t['type'])) return null;
    for (final l in (t['lines'] as List?) ?? const []) {
      final String id = l is Map && l['direction'] == 'credit' ? '${l['accountId'] ?? ''}' : '';
      if (id.startsWith('pocket_') && _sides.containsKey(id)) {
        final String name = _pockets[id] ?? '';
        return name.isEmpty ? "Pocket".tr : name;
      }
    }
    return null;
  }

  void _details(BuildContext context, Map<String, dynamic> t, int signed) {
    final String currency = t['currency']?.toString() ?? '';
    final bool reversed = t['status'] == 'reversed';
    final int? move = widget.accountId == null ? LedgerView.internalAmount(t) : null;
    final String? paidFrom = _paidFrom(t);
    final String? paidInto = _paidInto(t);
    final int? info = LedgerView.infoAmountFor(t, signed);
    final guarantor = _guarantorLine(t, signed);
    finSheet(
      title: LedgerView.typeLabel(t['type']?.toString()).tr,
      child: Builder(
        builder: (context) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(
                  child: info != null
                      ? Text(FinanceMoney.format(info, currency), style: FinText.amount.copyWith(color: DsColors.of(context).textMuted))
                      : move != null
                          ? Text(FinanceMoney.format(move, currency), style: FinText.amount.copyWith(color: DsColors.of(context).textPrimary))
                          : Text(FinanceMoney.signed(signed, currency), style: FinText.amount.copyWith(color: finAmountColor(context, signed)))),
              FinStatusChip(status: reversed ? 'reversed' : 'posted', label: (reversed ? "Reversed" : "Completed").tr, icon: true),
            ]),
            if (LedgerView.infoNoteFor(t, signed) case final note?) ...[
              const DsGap(DsSpace.xs),
              Text(note.tr, style: DsTypography.caption.copyWith(color: DsColors.of(context).textSecondary)),
            ],
            const DsGap(DsSpace.md),
            // F35: "Guarantee paid for Awa", "Paid back to Binta"...
            if (guarantor != null) GuarantorLedgerTitle(line: guarantor, loanId: _loanIdOf(t), builder: (context, title) => FinRow("Description".tr, title)),
            if (_descriptionOf(t).isNotEmpty)
              FinRow((LedgerView.internalTypes.contains(t['type']) ? "Pocket" : "Description").tr, _descriptionOf(t)),
            FinRow("Type".tr, LedgerView.typeLabel(t['type']?.toString()).tr),
            if (paidFrom != null) FinRow("Paid from".tr, paidFrom),
            if (paidInto != null) FinRow("To".tr, paidInto),
            // A tontine payout or a savings withdrawal: what left the pool,
            // Spideli's commission and what the member received (F21, F8).
            if (LedgerView.commissionSplit(t) case final split? when split.commission > 0) ...[
              FinRow((t['type'] == 'tontine_payout' ? "Total collected" : "Amount withdrawn").tr, FinanceMoney.format(split.gross, currency)),
              FinRow("Spideli commission".tr, FinanceMoney.format(split.commission, currency)),
              FinRow("Amount received".tr, FinanceMoney.format(split.received, currency), strong: true),
            ],
            FinRow("Date".tr, FinanceUi.date(t['createdAt'])),
            FinRow(
              "Reference".tr,
              ltrRef(t['reference'] ?? '-'),
              trailing: (t['reference'] ?? '').toString().isEmpty
                  ? null
                  : DsIconButton(
                      icon: Icons.copy_rounded,
                      semanticLabel: "Copy reference".tr,
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: t['reference'].toString()));
                        ShowToastDialog.showToast("Reference copied".tr);
                      },
                    ),
            ),
            if ((t['reversalOf'] ?? '').toString().isNotEmpty) FinRow("Reverses".tr, ltrRef(t['reversalOf'])),
            // The admin's signature (F65): the entry's receipt (loan
            // repayments, tontine, insurance have no other).
            const ReceiptSignatureBlock(),
            const DsGap(DsSpace.md),
          ],
        ),
      ),
    );
  }
}

/// The words of a guarantor's payment or of a payment back in the history
/// (F35, [LedgerView.guarantorLine]) with the other person's name: the one
/// the loan [loanId] keeps (its borrower's, or the one its guarantor signed
/// with), else the one they have now (F33: "Deleted account" only when
/// deleted); the words without a name while none can be shown.
class GuarantorLedgerTitle extends StatelessWidget {
  final ({String named, String unnamed, String otherUid, bool info}) line;

  /// The loan the posting is for ('' when unknown: the person's name only).
  final String loanId;
  final Widget Function(BuildContext context, String title) builder;

  const GuarantorLedgerTitle({super.key, required this.line, this.loanId = '', required this.builder});

  /// The name [loan] keeps for the other person, else ''.
  String _keptName(Loan? loan) {
    if (loan == null) return '';
    if (line.otherUid == loan.borrowerId) return loan.borrowerName;
    if (line.otherUid == loan.guarantorUserId) return '${loan.guarantor?['signatureName'] ?? ''}'.trim();
    return '';
  }

  @override
  Widget build(BuildContext context) {
    if (line.otherUid.isEmpty || !line.named.contains('@name')) return builder(context, line.unnamed.tr);
    Widget person() => FinancePersonName(
          uid: line.otherUid,
          builder: (context, name, mark) {
            final String shown = financeNameOf(name, mark, '');
            return builder(context, shown.isEmpty ? line.unnamed.tr : line.named.trParams({'name': shown}));
          },
        );
    if (loanId.isEmpty) return person();
    return FutureBuilder<Loan?>(
      future: FinanceLendingService.keptLoan(loanId),
      builder: (context, snap) {
        final String kept = _keptName(snap.data);
        return kept.isEmpty ? person() : builder(context, line.named.trParams({'name': kept}));
      },
    );
  }
}
