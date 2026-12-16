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
import 'package:customer/screen_ui/finance/transfer_screens.dart';
import 'package:customer/screen_ui/finance/wallet_screens.dart';
import 'package:customer/service/finance_group_service.dart';
import 'package:customer/service/finance_lending_service.dart' show FinanceLendingService;
import 'package:customer/service/finance_pocket_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/finance_wallet_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/finance_group_rules.dart' show TontineAutopayRules;
import 'package:customer/utils/finance_lending_rules.dart' show Loan;
import 'package:customer/utils/finance_region_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/finance_wallet_rules.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:customer/utils/receipt_signature.dart';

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
    final now = DateTime.now();
    final picked = await finPickDateRange(context, first: DateTime(now.year - 5), last: now, initial: _range);
    if (picked != null) setState(() => _range = picked);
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
Future<void> shareFinanceStatement(BuildContext context) async {
  final now = DateTime.now();
  final range = await finPickDateRange(
    context,
    first: DateTime(now.year - 5),
    last: now,
    initial: DateTimeRange(start: DateTime(now.year, now.month - 1, now.day), end: now),
  );
  if (range == null) return;
  ShowToastDialog.showLoader("Please wait...".tr);
  try {
    final result = await FinanceService.statementRows(range.start, range.end);
    ShowToastDialog.closeLoader();
    if (result.rows.isEmpty) return ShowToastDialog.showToast("No transactions in this period.".tr);
    if (result.truncated) {
      ShowToastDialog.showToast("This period has too many transactions for one statement. Only the first ones are included; choose a shorter period.".tr);
    }
    await FinanceService.shareStatement(range.start, range.end, result.rows);
  } catch (_) {
    ShowToastDialog.closeLoader();
    ShowToastDialog.showToast("Could not create the statement. Please try again.".tr);
  }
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

  @override
  void initState() {
    super.initState();
    _load();
    _watch = FinanceService.latestTransaction().listen((latest) {
      if (_latest != null && latest != _latest) _reload();
      _latest = latest;
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _watch?.cancel();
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

  bool _matches(Map<String, dynamic> t) {
    if (widget.accountId != null && !((t['accountIds'] as List?)?.contains(widget.accountId) ?? false)) return false;
    final q = widget.query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return [t['reference'], _descriptionOf(t), LedgerView.typeLabel(t['type']?.toString()).tr].any((v) => '${v ?? ''}'.toLowerCase().contains(q));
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

  @override
  Widget build(BuildContext context) {
    if (_error && _docs.isEmpty) return FinState.error("Could not load your transactions.".tr, onRetry: _load);
    if (_loading && _docs.isEmpty) return FinState.loading();
    final items = _docs.map((d) => d.data() ?? const <String, dynamic>{}).where(_matches).toList();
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
