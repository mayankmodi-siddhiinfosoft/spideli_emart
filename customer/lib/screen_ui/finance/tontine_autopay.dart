import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/screen_ui/finance/finance_security.dart';
import 'package:customer/screen_ui/finance/finance_ui.dart';
import 'package:customer/screen_ui/finance/finance_widgets.dart';
import 'package:customer/service/finance_group_service.dart';
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/service/finance_payment_service.dart';
import 'package:customer/service/finance_pocket_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_group_rules.dart';
import 'package:customer/utils/finance_payment_rules.dart';
import 'package:customer/utils/finance_pocket_rules.dart' show WalletPocket;
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/preferences.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

// Spideli Finance F29: the automatic payment of a tontine contribution
// (APP-SPEC-F29-TONTINE-AUTOPAY). The member authorizes it, changes it and
// stops it here; the admin's daily job makes the payments.

/// "On the due date", "2 days before the due date".
String _when(int days) => switch (days) {
      0 => "On the due date".tr,
      1 => "1 day before the due date".tr,
      _ => "@days days before the due date".trParams({'days': '$days'}),
    };

/// The account's name in a sentence: the wallet, or "Pocket Rent".
String _accountName(String? pocketId, String pocketName) =>
    pocketId == null ? "Spideli Finance wallet".tr : (pocketName.isEmpty ? "Pocket".tr : '${"Pocket".tr} $pocketName');

/// Under the next payment's date when its day has been reached already: the
/// job tries from its next run.
String? _nextNote(({DateTime day, bool reached}) next, DateTime now) {
  if (!next.reached) return null;
  final bool today = next.day.year == now.year && next.day.month == now.month && next.day.day == now.day;
  return (today ? "This day is already reached: it will be tried from today, 06:00." : "This day is already reached: it will be tried from tomorrow, 06:00.").tr;
}

/// Why a step was refused, as a key.
String _refusal(Object e) {
  final FinanceException why = FinancePaymentService.mapError(e);
  return TontineAutopayRules.refusal(why.reason) ?? FinancePayErrors.messageKey(why.reason);
}

/// "Automatic payment" on a tontine, for an active member: proposed where
/// the region offers it; what is authorized, with Change and Stop, as long as
/// it is on. Nothing otherwise.
class TontineAutopaySection extends StatefulWidget {
  final Tontine tontine;
  final List<Map<String, dynamic>> members;

  /// The tontine's cycles as read now (none while it forms).
  final List<Map<String, dynamic>> cycles;

  const TontineAutopaySection({super.key, required this.tontine, required this.members, required this.cycles});

  @override
  State<TontineAutopaySection> createState() => _TontineAutopaySectionState();
}

class _TontineAutopaySectionState extends State<TontineAutopaySection> {
  late final Stream<TontineAutopay?> _record = FinanceTontineAutopay.record(widget.tontine.id);

  /// Follows the admin's changes; an error is "not known", never "off".
  late final Stream<TontineAutopayConfig> _config = FinanceRegion.live(() => FinanceTontineAutopay.config(widget.tontine));
  late final Stream<Map<String, dynamic>> _profile = FinanceService.myProfile();

  /// Whether the user has paid the collecting cycle [_cycleId].
  String? _cycleId;
  Stream<bool>? _settled;

  Stream<bool>? _settledIn(String? cycleId) {
    if (cycleId != _cycleId) {
      _cycleId = cycleId;
      _settled = cycleId == null ? null : FinanceTontineAutopay.settledIn(cycleId);
    }
    return _settled;
  }

  Future<void> _stop(TontineAutopay r) async {
    final ok = await finConfirm(
      title: "Stop the automatic payment?".tr,
      message: "Nothing more will be taken automatically. You then pay your contribution yourself.".tr,
      lines: [("Tontine".tr, widget.tontine.name), ("Paid from".tr, _accountName(r.pocketId, r.pocketName))],
      confirmLabel: "Stop the automatic payment".tr,
      cancelLabel: "Not now".tr,
      destructive: true,
    );
    if (!ok) return;
    await FinanceUi.run(() => FinanceTontineAutopay.stop(widget.tontine.id), success: "Automatic payment stopped", refusal: _refusal);
  }

  void _open(TontineAutopay? r) => Get.to(() => TontineAutopayScreen(tontine: widget.tontine, record: r));

  @override
  Widget build(BuildContext context) {
    final t = widget.tontine;
    final String uid = FinanceService.uid;
    final member = widget.members.where((m) => m['userId'] == uid).firstOrNull;
    final collecting = widget.cycles.where((c) => c['status'] == 'collecting').firstOrNull;
    return StreamBuilder<TontineAutopay?>(
      stream: _record,
      builder: (context, rSnap) {
        final TontineAutopay? r = rSnap.data;
        final bool on = r != null && r.enabled;
        if (TontineAutopayRules.ended(tontine: t, readable: true, member: member, uid: uid)) {
          // Spec 5.7: the tontine ended, or they left it.
          if (r != null && on) FinanceTontineAutopay.stopIfEnded(r);
          return const SizedBox.shrink();
        }
        // Whether one is on is not known yet (or could not be read).
        if (!rSnap.hasData && rSnap.connectionState == ConnectionState.waiting) return const SizedBox.shrink();
        return StreamBuilder<TontineAutopayConfig>(
          stream: _config,
          builder: (context, cSnap) {
            final TontineAutopayConfig? cfg = cSnap.data;
            final bool mayAuthorize = cfg?.enabled == true && !rSnap.hasError && t.memberIds.contains(uid) && member?['status'] == 'active' && (t.isForming || t.isActive);
            if (!on && !mayAuthorize) return const SizedBox.shrink();
            return StreamBuilder<bool>(
              stream: _settledIn(collecting?['id']?.toString()),
              builder: (context, sSnap) => StreamBuilder<Map<String, dynamic>>(
                stream: _profile,
                builder: (context, pSnap) {
                  final String? collectingId = collecting?['id']?.toString();
                  final Set<String> settled = {if (sSnap.data == true && collectingId != null) collectingId};
                  return TontineAutopayCard(
                    tontine: t,
                    record: r,
                    config: cfg,
                    due: TontineAutopayRules.nextDue(t, widget.cycles, settled, FinanceGroupService.toDate, DateTime.now()),
                    collectingId: collectingId,
                    settled: settled,
                    verified: pSnap.hasData ? KycLevels.verified(pSnap.data) : null,
                    onSetUp: mayAuthorize ? () => _open(r) : null,
                    onStop: r != null && on ? () => _stop(r) : null,
                  );
                },
              ),
            );
          },
        );
      },
    );
  }
}

/// What [TontineAutopaySection] shows.
class TontineAutopayCard extends StatelessWidget {
  final Tontine tontine;

  /// The user's authorization, or null.
  final TontineAutopay? record;

  /// What the region offers; null: not known.
  final TontineAutopayConfig? config;

  /// The due date of the next contribution the job can pay, or null.
  final DateTime? due;

  /// The cycle that collects now, and the cycles the user has paid.
  final String? collectingId;
  final Set<String> settled;

  /// The user's identity is verified: paying a contribution needs it. Null
  /// while it is not known.
  final bool? verified;

  /// Authorize, or change; null when it cannot be done now.
  final VoidCallback? onSetUp;
  final VoidCallback? onStop;
  final DateTime? now;

  const TontineAutopayCard({
    super.key,
    required this.tontine,
    required this.record,
    required this.config,
    required this.due,
    this.collectingId,
    this.settled = const {},
    this.verified = true,
    this.onSetUp,
    this.onStop,
    this.now,
  });

  @override
  Widget build(BuildContext context) {
    final t = tontine;
    final c = DsColors.of(context);
    final r = record;
    const pad = EdgeInsets.symmetric(vertical: DsSpace.md);
    Widget text(String s) => Text(s, style: DsTypography.body.copyWith(color: c.textSecondary));
    final VoidCallback? setUp = verified == true ? onSetUp : null;
    final verifyFirst = [
      if (verified == false) ...[const DsGap(DsSpace.xs), Text("Verify your identity to save, pay and withdraw.".tr, style: DsTypography.caption.copyWith(color: c.textSecondary))],
    ];
    if (r == null || !r.enabled) {
      return FinSection(
        title: "Automatic payment".tr,
        children: [
          Padding(
            padding: pad,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                text("Let Spideli Finance pay your contribution of @amount from your wallet or a pocket before each due date, in case you are unavailable."
                    .trParams({'amount': FinanceMoney.format(t.contributionAmount, t.currency)})),
                const DsGap(DsSpace.md),
                DsButton.secondary(label: "Set up the automatic payment".tr, icon: Icons.autorenew_rounded, expand: true, onPressed: setUp),
                ...verifyFirst,
              ],
            ),
          ),
        ],
      );
    }
    final bool off = config != null && !config!.enabled;
    final bool changed = r.needsNewConsent(t, collectingId: collectingId, settled: settled);
    final bool failing = r.failing(collectingId: collectingId, settled: settled);
    final DateTime today = now ?? DateTime.now();
    final next = due == null || off || changed ? null : TontineAutopayRules.nextPayment(due!, r.daysBefore, today);
    final bool failed = failing && !changed;
    return FinSection(
      title: "Automatic payment".tr,
      divided: true,
      children: [
        Padding(
          padding: pad,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: FinStatusChip(status: off || changed ? 'pending' : 'active', label: (off || changed ? "Paused" : "Active").tr),
          ),
        ),
        FinRow("Paid from".tr, _accountName(r.pocketId, r.pocketName)),
        FinRow("Amount".tr, FinanceMoney.format(r.amount, r.currency)),
        FinRow("When".tr, _when(r.daysBefore)),
        if (next != null)
          FinRow("Next payment".tr, FinanceUi.day(next.day), sub: _nextNote(next, today))
        else if (t.isForming && !off && !changed)
          FinRow("Next payment".tr, "Once the tontine starts".tr),
        if (r.lastResult == 'paid')
          FinRow("Last result".tr, "Paid".tr, sub: r.lastPaidAt == null ? null : FinanceUi.day(r.lastPaidAt), valueColor: c.successStrong)
        else if (failing)
          FinRow("Last result".tr, "Not paid".tr, sub: r.lastAttemptAt == null ? null : FinanceUi.day(r.lastAttemptAt), valueColor: c.dangerStrong),
        Padding(
          padding: pad,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (off)
                DsInlineAlert(tone: DsTone.warning, message: "Automatic payment is not offered in this region now: nothing is taken. Pay your contribution yourself.".tr)
              else if (changed)
                DsInlineAlert(
                  tone: DsTone.warning,
                  message: "The contribution is now @amount. Nothing is taken until you authorize the new amount.".trParams({'amount': FinanceMoney.format(t.contributionAmount, t.currency)}),
                )
              else if (failed)
                DsInlineAlert(tone: DsTone.warning, message: TontineAutopayRules.reason(r.lastReason).tr),
              if (off || changed || failed) const DsGap(DsSpace.md),
              if (onSetUp != null && !off) ...[
                DsButton.secondary(label: (changed ? "Authorize the new amount" : "Change the automatic payment").tr, icon: Icons.edit_outlined, expand: true, onPressed: setUp),
                ...verifyFirst,
                const DsGap(DsSpace.xs),
              ],
              DsButton.ghost(label: "Stop the automatic payment".tr, icon: Icons.stop_circle_outlined, expand: true, color: c.dangerStrong, onPressed: onStop),
            ],
          ),
        ),
      ],
    );
  }
}

/// An account the contribution can be paid from.
class TontineAutopayAccount {
  /// Null: the Finance wallet.
  final String? pocketId;
  final String name;
  final int balance;

  const TontineAutopayAccount({this.pocketId, this.name = '', required this.balance});
}

/// What the form needs: the accounts, the region's limits and the due date of
/// the next contribution (null when not known).
class TontineAutopayOptions {
  final TontineAutopayConfig config;
  final List<TontineAutopayAccount> accounts;
  final DateTime? due;

  const TontineAutopayOptions({required this.config, required this.accounts, this.due});

  /// For [t]: the Finance wallet and the active pockets in its currency.
  static Future<TontineAutopayOptions> load(Tontine t) async {
    final results = await Future.wait<Object?>([
      FinanceTontineAutopay.config(t),
      FinanceLedger.wallet(FinanceService.uid, t.currency),
      FinancePocketService.payable(t.currency),
      FinanceTontineAutopay.nextDue(t),
    ]);
    final wallet = results[1] as ({String id, bool exists, int balance});
    return TontineAutopayOptions(
      config: results[0] as TontineAutopayConfig,
      accounts: [
        TontineAutopayAccount(balance: wallet.balance),
        for (final p in results[2] as List<WalletPocket>) TontineAutopayAccount(pocketId: p.id, name: p.name, balance: p.balance),
      ],
      due: results[3] as DateTime?,
    );
  }
}

/// What the member authorized.
typedef TontineAutopayChoice = ({int daysBefore, int amount, String currency, String? pocketId, String consentText});

/// The authorization (spec section 5.2, 5.3): the account, the days before
/// each due date, the fixed amount, the consent in full, then the identity
/// check. Pops `true` once saved.
class TontineAutopayScreen extends StatefulWidget {
  final Tontine tontine;

  /// The authorization to change, or null.
  final TontineAutopay? record;

  /// Fakes in tests.
  final Future<TontineAutopayOptions> Function()? load;
  final Future<bool> Function()? confirmIdentity;
  final Future<void> Function(TontineAutopayChoice choice)? submit;
  final DateTime? now;

  const TontineAutopayScreen({super.key, required this.tontine, this.record, this.load, this.confirmIdentity, this.submit, this.now});

  @override
  State<TontineAutopayScreen> createState() => _TontineAutopayScreenState();
}

class _TontineAutopayScreenState extends State<TontineAutopayScreen> {
  late Future<TontineAutopayOptions> _options = _load();
  String? _pocketId;
  late int _days = widget.record?.daysBefore ?? 1;
  bool _accepted = false;
  bool _busy = false;

  Future<TontineAutopayOptions> _load() => (widget.load ?? () => TontineAutopayOptions.load(widget.tontine))();

  @override
  void initState() {
    super.initState();
    final r = widget.record;
    if (r != null && r.enabled) _pocketId = r.pocketId;
  }

  /// The sentence the member accepts, which is the text saved.
  String _consent(TontineAutopayAccount account, int days) => TontineAutopayRules.consent.trParams({
        'amount': FinanceMoney.format(widget.tontine.contributionAmount, widget.tontine.currency),
        'days': '$days',
        'account': _accountName(account.pocketId, account.name),
        'tontine': widget.tontine.name,
      });

  /// Another account or day is another sentence: accepted again.
  void _change(VoidCallback change) => setState(() {
        change();
        _accepted = false;
      });

  Future<void> _authorize(TontineAutopayAccount account, int days) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final t = widget.tontine;
      final TontineAutopayChoice choice =
          (daysBefore: days, amount: t.contributionAmount, currency: t.currency, pocketId: account.pocketId, consentText: _consent(account, days));
      if (!await (widget.confirmIdentity ?? FinanceReauth.confirm)() || !mounted) return;
      final submit = widget.submit ??
          (TontineAutopayChoice c) => FinanceTontineAutopay.authorize(
                tontineId: t.id,
                daysBefore: c.daysBefore,
                amount: c.amount,
                currency: c.currency,
                pocketId: c.pocketId,
                consentText: c.consentText,
              );
      final done = await FinanceUi.run(() => submit(choice), success: "Automatic payment authorized", refusal: _refusal);
      if (done && mounted) Get.back(result: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final String title = "Automatic payment".tr;
    return FutureBuilder<TontineAutopayOptions>(
      future: _options,
      builder: (context, snap) {
        Widget page(Widget child) => FinScaffold(title: title, body: FinBody(children: [child]));
        if (snap.connectionState != ConnectionState.done) return page(FinState.loading());
        if (snap.hasError) {
          return page(FinState.error("Could not load this page.".tr, onRetry: () => setState(() {
                _options = _load();
              })));
        }
        final o = snap.data!;
        if (!o.config.enabled) return page(FinState.empty(Icons.autorenew_rounded, "Automatic payment is not offered in this region now.".tr));
        return _form(context, title, o);
      },
    );
  }

  Widget _form(BuildContext context, String title, TontineAutopayOptions o) {
    final t = widget.tontine;
    final c = DsColors.of(context);
    final DateTime now = widget.now ?? DateTime.now();
    final int days = _days.clamp(0, o.config.maxDaysBefore).toInt();
    final account = o.accounts.where((a) => a.pocketId == _pocketId).firstOrNull ?? o.accounts.first;
    final DateTime? due = o.due;
    final next = due == null ? null : TontineAutopayRules.nextPayment(due, days, now);
    return FinScaffold(
      title: title,
      subtitle: t.name,
      bottomBar: DsStickyBar(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FinMissing([if (!_accepted) "Your consent".tr]),
          DsButton.primary(
            label: "Authorize the automatic payment".tr,
            icon: Icons.lock_outline_rounded,
            size: DsButtonSize.lg,
            expand: true,
            onPressed: _accepted && !_busy ? () => _authorize(account, days) : null,
          ),
        ]),
      ),
      body: FinBody(children: [
        FinSection(
          title: "Pay from".tr,
          top: 0,
          divided: true,
          children: [
            for (final a in o.accounts)
              Semantics(
                selected: a == account,
                inMutuallyExclusiveGroup: true,
                button: true,
                child: FinListTile(
                  icon: a.pocketId == null ? Icons.account_balance_wallet_outlined : Icons.inventory_2_outlined,
                  iconTone: a == account ? DsTone.brand : DsTone.neutral,
                  title: a.pocketId == null ? "Spideli Finance wallet".tr : (a.name.isEmpty ? "Pocket".tr : a.name),
                  subtitle: [if (a.pocketId != null) "Pocket".tr, '${"Balance".tr}: ${FinanceMoney.format(a.balance, t.currency)}'].join(' · '),
                  trailing: Icon(a == account ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                      color: a == account ? FinColors.brand(context) : c.textMuted, size: 22),
                  onTap: () => _change(() => _pocketId = a.pocketId),
                ),
              ),
          ],
        ),
        if (account.balance < t.contributionAmount)
          FinNotice("There is not enough money in this account now. Add money before the payment is made.".tr, tone: DsTone.warning),
        FinSection(
          title: "When".tr,
          padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.lg, DsSpace.lg, DsSpace.sm),
          children: [
            FinPickerField<int>(
              label: "Days before each due date".tr,
              value: days,
              options: [for (int i = 0; i <= o.config.maxDaysBefore; i++) (i, _when(i))],
              onChanged: (v) => _change(() => _days = v),
            ),
            if (due != null) FinRow("Due date".tr, FinanceUi.day(due)),
            FinRow("Next payment".tr, next == null ? "Once the next cycle opens".tr : FinanceUi.day(next.day), sub: next == null ? null : _nextNote(next, now), strong: true),
          ],
        ),
        FinSection(
          title: "Amount".tr,
          children: [
            FinRow("Contribution of each cycle".tr, FinanceMoney.format(t.contributionAmount, t.currency), strong: true),
          ],
        ),
        FinSection(
          title: "Your consent".tr,
          padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.lg, DsSpace.lg, DsSpace.sm),
          children: [
            Container(
              padding: const EdgeInsets.all(DsSpace.md),
              decoration: BoxDecoration(color: c.isDark ? c.surfaceAlt : FinColors.page(context), borderRadius: DsRadius.brSm, border: Border.all(color: c.border)),
              child: Text(_consent(account, days), style: DsTypography.bodySm.copyWith(color: c.textPrimary, height: 1.5)),
            ),
            const DsGap(DsSpace.sm),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _accepted,
              onChanged: _busy ? null : (v) => setState(() => _accepted = v ?? false),
              title: Text("I have read this and I give my authorization.".tr, style: DsTypography.bodyStrong.copyWith(color: c.textPrimary)),
            ),
          ],
        ),
        FinNotice("You confirm your identity next. You can still pay by hand at any time: nothing is then taken for that cycle. You can stop it whenever you want.".tr),
      ]),
    );
  }
}

/// Proposes the automatic payment after joining a tontine and after paying by
/// hand (spec 5.1): where it is offered and not on, once per tontine and
/// session, never again once declined, and only while the customer is still on the page they were on.
abstract final class TontineAutopayOffer {
  static final Set<String> _shown = {};

  /// Tests: forgets what was proposed, and reads from a fake.
  @visibleForTesting
  static void reset() => _shown.clear();

  /// [route]: the page the customer was on. [read]: a fake in tests.
  static Future<void> show(String tontineId, {required String route, Future<Tontine?> Function()? read, Future<bool> Function()? verified}) async {
    bool elsewhere() => Get.currentRoute != route || Get.isBottomSheetOpen == true || Get.isDialogOpen == true;
    if (_shown.contains(tontineId) || _declined(tontineId) || elsewhere()) return;
    const Duration limit = Duration(seconds: 6);
    Tontine? t;
    bool ok = false;
    try {
      t = await (read ?? () => FinanceTontineAutopay.toPropose(tontineId))().timeout(limit);
      ok = t != null && await (verified ?? _verified)().timeout(limit);
    } catch (_) {
      return;
    }
    final Tontine? found = t;
    if (found == null || !ok || elsewhere() || !_shown.add(tontineId)) return;
    final bool yes = await finConfirm(
      title: "Pay automatically from now on?".tr,
      message: "Let Spideli Finance pay your contribution of @amount from your wallet or a pocket before each due date, in case you are unavailable."
          .trParams({'amount': FinanceMoney.format(found.contributionAmount, found.currency)}),
      confirmLabel: "Set up the automatic payment".tr,
      cancelLabel: "Not now".tr,
    );
    if (yes) {
      await Get.to(() => TontineAutopayScreen(tontine: found));
    } else {
      await _decline(tontineId);
    }
  }

  // Declined once, it is not proposed again for that tontine (its section
  // still offers it).
  static String _key(String tontineId) => 'tontineAutopayDeclined_${FinanceService.uid}_$tontineId';

  static bool _declined(String tontineId) {
    try {
      return Preferences.getBoolean(_key(tontineId));
    } catch (_) {
      return false;
    }
  }

  static Future<void> _decline(String tontineId) async {
    try {
      await Preferences.setBoolean(_key(tontineId), true);
    } catch (_) {
      // Not kept: at most once per session then.
    }
  }

  /// Paying a contribution needs a verified identity.
  static Future<bool> _verified() async => KycLevels.verified(await FinanceService.myProfile().first);
}
