import 'dart:async';
import 'dart:math' as math;

import 'package:customer/screen_ui/finance/finance_banners.dart';
import 'package:customer/utils/finance_banner_rules.dart';
import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/screen_ui/finance/fin_people.dart';
import 'package:customer/screen_ui/finance/finance_chat_screens.dart';
import 'package:customer/screen_ui/finance/finance_restriction.dart';
import 'package:customer/screen_ui/finance/finance_service_switch.dart';
import 'package:customer/screen_ui/finance/finance_ui.dart';
import 'package:customer/screen_ui/finance/finance_widgets.dart';
import 'package:customer/screen_ui/finance/savings_screens.dart';
import 'package:customer/screen_ui/finance/tontine_autopay.dart';
import 'package:customer/screen_ui/subscriptions/business_account_screen.dart';
import 'package:customer/service/finance_account_marks.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_chat_service.dart';
import 'package:customer/service/finance_group_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/account_status.dart';
import 'package:customer/utils/business_account.dart';
import 'package:customer/utils/finance_group_rules.dart';
import 'package:customer/utils/finance_region_rules.dart' show FinanceModules;
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:firebase_core/firebase_core.dart' show FirebaseException;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:get/get.dart';
import 'package:intl/intl.dart' show DateFormat;

String _date(DateTime? d) => d == null ? '-' : ltr(DateFormat('dd MMM yyyy').format(d));

/// The few tontine statuses the finance status catalogue (FinStatus) knows
/// under another name, so their chips keep their meaning.
String _st(String? s) => const {'resolved': 'completed', 'open': 'pending', 'suspended': 'restricted'}[s] ?? (s ?? '');

/// Form sections: room above the first label; every field brings its own
/// bottom spacing.
const EdgeInsets _formPadding = EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.lg, DsSpace.lg, DsSpace.xs);

/// An empty line inside a section ("No cycle yet.").
Widget _quiet(BuildContext context, String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpace.md),
      child: Text(text, style: DsTypography.body.copyWith(color: DsColors.of(context).textSecondary)),
    );

/// "@count of at least @min characters" while a text is shorter than [min].
String? _minHelper(String text, int min) {
  final int n = text.trim().length;
  return n >= min ? null : "@count of at least @min characters".trParams({'count': '$n', 'min': '$min'});
}

/// Spideli Finance > Tontines: invitations and the user's tontines.
/// `finance_settings/{regionId}_tontines` must exist (admin), else "not available";
/// a failed read offers Retry.
class TontineListScreen extends StatefulWidget {
  const TontineListScreen({super.key});

  @override
  State<TontineListScreen> createState() => _TontineListScreenState();
}

class _TontineListScreenState extends State<TontineListScreen> {
  /// The user's profile, for `users/{uid}.financeRestriction` (set by
  /// Spideli): a restriction for tontines blocks creating and joining one.
  /// One subscription for the screen's life (a rebuild must not reopen it).
  late final Stream<Map<String, dynamic>> _profile = FinanceService.myProfile();

  @override
  void initState() {
    super.initState();
    // F29: an automatic payment left on in a tontine that ended, or left.
    unawaited(FinanceTontineAutopay.tidy());
  }

  @override
  Widget build(BuildContext context) {
    return FinConfig<TontineConfig>(
      load: FinanceGroupService.tontineConfig,
      builder: (context, st) {
        final cfg = st.config;
        final Widget? placeholder = st.placeholder(Icons.groups_2_outlined, "Tontines are not available yet.".tr);
        return StreamBuilder<Map<String, dynamic>>(
          stream: _profile,
          builder: (context, pSnap) {
            final bool restricted = FinanceRestriction.blocks(pSnap.data, FinanceRestriction.tontines);
            return FinScaffold(
              title: "Tontine".tr,
              actions: const [FinanceChatsButton(), DsGap(DsSpace.xs)],
              bottomBar: !st.ready
                  ? null
                  : DsStickyBar(
                      child: DsButton.primary(
                        label: "Create a tontine".tr,
                        icon: Icons.add_rounded,
                        size: DsButtonSize.lg,
                        expand: true,
                        // F36: a new tontine, refused while tontines are switched off.
                        onPressed: restricted ? null : () => FinanceServiceSwitch.openNew(FinanceModules.tontines, () => TontineFormScreen(config: cfg!)),
                      ),
                    ),
              body: FinBody(
                children: [
                  // F36: switched off: contributions and penalties stay payable, nothing new.
                  const FinanceServiceNotice(FinanceModules.tontines),
                  if (placeholder != null) ...[
                    // A penalty still owed stays payable (F23), whatever the
                    // region now offers.
                    const _MyPenalties(),
                    placeholder,
                  ] else ...[
                    // What is restricted, why, since when, and how to reach support.
                    if (restricted) FinanceRestrictionNotice.of(pSnap.data),
                    // The admin's banners (F7): top, middle and bottom.
                    const FinanceBannerArea(screen: FinanceBannerScreen.tontine, place: FinanceBannerPlace.top),
                    const _TontinesHero(),
                    const FinanceBannerArea(screen: FinanceBannerScreen.tontine, place: FinanceBannerPlace.middle),
                    _TontineInvitations(restricted: restricted),
                    const _MyPenalties(),
                    const _TontineList(),
                    const FinanceBannerArea(screen: FinanceBannerScreen.tontine, place: FinanceBannerPlace.bottom),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }
}

/// The focal point: the user's next contribution (the dashboard totals,
/// FinanceService.summary); hidden when nothing is due.
class _TontinesHero extends StatelessWidget {
  const _TontinesHero();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<FinanceSummary?>(
      stream: FinanceService.summary(),
      builder: (context, snap) {
        final s = snap.data;
        final tontines = s?.tontines;
        if (s == null || tontines == null || tontines['nextContributionAmount'] == null) return const SizedBox.shrink();
        final DateTime? next = FinanceUi.toDate(tontines['nextContributionDate']);
        final int active = FinanceSummary.intOf(tontines['active']);
        return FinHero(
          label: "Next contribution".tr,
          amount: FinanceMoney.format(FinanceSummary.intOf(tontines['nextContributionAmount']), s.currency),
          caption: [
            if (next != null) '${"Due date".tr}: ${_date(next)}',
            '$active ${"active".tr}',
          ].join(' · '),
        );
      },
    );
  }
}

/// An invitation row: what it is, then decline / join ([onJoin] null: the
/// user cannot join now).
class _Invitation extends StatelessWidget {
  final String title;
  final String subtitle;
  final VoidCallback onDecline;
  final VoidCallback? onJoin;

  /// The "Invited by" words and name in [subtitle], and the inviter's badge after them.
  final (String, AccountMark)? inviter;

  const _Invitation({required this.title, required this.subtitle, required this.onDecline, required this.onJoin, this.inviter});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FinListTile(icon: Icons.groups_2_outlined, iconTone: DsTone.brand, title: title, subtitle: subtitle, subtitleBadge: inviter),
        Padding(
          padding: const EdgeInsets.only(bottom: DsSpace.sm),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              DsButton.ghost(label: "Decline".tr, size: DsButtonSize.sm, onPressed: onDecline),
              const DsGap(DsSpace.sm),
              DsButton.tonal(label: "Join".tr, icon: Icons.check_rounded, size: DsButtonSize.sm, onPressed: onJoin),
            ],
          ),
        ),
      ],
    );
  }
}

/// The terms an invitation carries (copied from `tontines/{id}` by the
/// admin who invited, same names): an invitee cannot read the tontine
/// itself until they join. Empty when the invitation has none.
/// Spideli's commission on each payout (F21): "2 % of each payout", or None.
String _commissionText(double percent) =>
    percent > 0 ? "@percent % of each payout".trParams({'percent': ltr(TontineCommission.label(percent))}) : "No commission".tr;

/// The late contribution penalty in words (F23), shown before joining.
String _penaltyNotice(TontinePenaltyTerms p) => TontinePenaltyTerms.notice.trParams({
      'days': FinanceUi.count(p.lateAfterDays, "day", "days"),
      'amount': FinanceMoney.format(p.amount, p.currency),
    });

List<(String, String)> _inviteTerms(Map<String, dynamic> i) {
  final String cur = i['currency']?.toString() ?? '';
  final int amount = FinanceSummary.intOf(i['contributionAmount']);
  final String? frequency = i['frequency']?.toString();
  final int limit = FinanceSummary.intOf(i['membersLimit']);
  final List? members = i['memberIds'] is List ? i['memberIds'] as List : null;
  final DateTime? start = FinanceGroupService.toDate(i['startDate']);
  final int pot = FinanceSummary.intOf(i['potAmount']);
  final int duration = FinanceSummary.intOf(i['durationCycles']);
  return [
    // F31: what each member receives, and for how many cycles.
    if (pot > 0 && duration > 0 && cur.isNotEmpty) ...[
      ("Pot".tr, FinanceMoney.format(pot, cur)),
      ("Duration".tr, FinanceUi.count(duration, "cycle", "cycles")),
    ],
    if (amount > 0 && cur.isNotEmpty) ("Amount per member, per cycle".tr, FinanceMoney.format(amount, cur)),
    if (Frequency.all.contains(frequency)) ("Frequency".tr, Frequency.label(frequency).tr),
    if (limit > 0) members == null ? ("Number of members".tr, '$limit') : ("Members".tr, '${members.length}/$limit'),
    if (start != null) ("First contribution date".tr, _date(start)),
    // Copied by the inviter (F21); an older invitation has none to show.
    if (i.containsKey('commissionPercent')) ("Spideli commission".tr, _commissionText(TontineCommission.percentOf(i['commissionPercent']))),
    if (TontinePenaltyTerms.of(i) case final p?) ("Penalty for a late contribution".tr, FinanceMoney.format(p.amount, p.currency)),
  ];
}

/// F31: a term of a tontine or invitation ([key] of [TontineRestart.compared]) in words.
String _termValue(String key, Map<String, dynamic> m, String currency) {
  final int n = FinanceSummary.intOf(m[key]);
  return switch (key) {
    'potAmount' || 'penaltyAmount' => n > 0 ? FinanceMoney.format(n, currency) : "None".tr,
    'contributionAmount' => FinanceMoney.format(n, currency),
    'durationCycles' => n > 0 ? FinanceUi.count(n, "cycle", "cycles") : "None".tr,
    'membersLimit' => '$n',
    'frequency' => Frequency.label(m[key]?.toString()).tr,
    'payoutOrderMethod' => _orderLabel((m[key] ?? 'fixed').toString()).tr,
    'commissionPercent' => _commissionText(TontineCommission.percentOf(m[key])),
    _ => "Changed".tr,
  };
}

String _termLabel(String key) => switch (key) {
      'potAmount' => "Pot",
      'durationCycles' => "Duration",
      'contributionAmount' => "Contribution",
      'frequency' => "Frequency",
      'membersLimit' => "Number of members",
      'payoutOrderMethod' => "Who receives the pot first",
      'penaltyAmount' => "Penalty for a late contribution",
      'commissionPercent' => "Spideli commission",
      _ => "Rules",
    }
        .tr;

/// F31: "Contribution  100,000 -> 120,000" for each term a restart changed
/// ([before]: the finished tontine, [after]: the invitation).
List<(String, String)> _restartChanges(Map<String, dynamic> before, Map<String, dynamic> after) {
  final String cur = (after['currency'] ?? before['currency'] ?? '').toString();
  return [
    for (final k in TontineRestart.changed(before, after))
      (_termLabel(k), k == 'rules' ? "Changed".tr : '${_termValue(k, before, cur)} → ${_termValue(k, after, cur)}'),
  ];
}

class _TontineInvitations extends StatelessWidget {
  /// The user is restricted for tontines: they may decline, not join.
  final bool restricted;

  const _TontineInvitations({required this.restricted});

  /// Joining commits the user to a contribution every cycle: what is known
  /// of the commitment first. [inviterMark]: the badge after the inviter's
  /// after the inviter's name (client point 111).
  Future<void> _join(Map<String, dynamic> i, {AccountMark inviterMark = AccountMark.none}) async {
    // F23: the penalty they agree to, as the tontine has it now; F31: the
    // finished tontine a restart continues, to show what changed.
    TontinePenaltyTerms? read;
    Map<String, dynamic>? before;
    // F32: invited again after a change of the terms: what changed.
    List<Map<String, dynamic>> changed = const [];
    if (!await FinanceUi.run(() async {
      // F36: joining, refused while tontines are switched off (said first).
      await FinanceGroupService.requireJoinOn(i['tontineId'].toString(), i);
      read = await FinanceGroupService.penaltyTerms(i);
      before = await FinanceGroupService.previousTerms(i);
      changed = await FinanceGroupService.changesSince(i);
    }, read: true)) {
      return;
    }
    final TontinePenaltyTerms? penalty = read;
    final String inviter = financeNameOf(i['invitedByName']?.toString(), inviterMark, '-');
    final changes = before == null ? const <(String, String)>[] : _restartChanges(before!, i);
    final terms = [
      ..._inviteTerms(i),
      if (before != null) ("Restart of".tr, (before!['name'] ?? '-').toString()),
      ...changes,
      ...FinanceGroupService.changeLines(changed, i['currency']?.toString() ?? ''),
    ];
    final String rules = (i['rules'] ?? '').toString().trim();
    final String commitment = "By joining, you commit to paying the contribution every cycle until every member has received the pot.".tr;
    // Client point 69: fewer places than cycles: each member receives the pot several times.
    final int duration = FinanceSummary.intOf(i['durationCycles']);
    final int turns = FinanceSummary.intOf(i['potAmount']) > 0 ? TontinePlan.turns(FinanceSummary.intOf(i['membersLimit']), duration) : 1;
    final ok = await finConfirm(
      title: "Join this tontine?".tr,
      message: [
        commitment,
        if (turns > 1) TontinePlan.turnsText.trParams({'k': '$turns'}),
        if (i['reinvitedAt'] != null) "The creator changed the terms: accept them again to take part.".tr,
        if (before != null) (changes.isEmpty ? "The settings are the same as in the finished tontine." : "What changed since the finished tontine is shown with an arrow.").tr,
        if (penalty != null) _penaltyNotice(penalty),
        if (terms.isEmpty) "Ask @name for the amount, the frequency and the rules before you join.".trParams({'name': inviter}),
        if (rules.isNotEmpty) '${"Rules".tr}: $rules',
      ].join('\n\n'),
      lines: [...terms, ("Invited by".tr, inviter)],
      marks: {if (inviter != '-') "Invited by".tr: inviterMark},
      confirmLabel: "Join".tr,
      cancelLabel: "Not now".tr,
    );
    if (!ok) return;
    final String tontineId = i['tontineId'].toString();
    // F32: the terms shown; refused if they changed meanwhile.
    final int version = FinanceSummary.intOf(i['termsVersion']);
    if (!await FinanceUi.run(() => FinanceGroupService.respondToInvite(tontineId, true, termsVersion: version < 1 ? 1 : version),
        success: "You joined the tontine", refusal: _refusal)) {
      return;
    }
    // F29: proposed once, where the region offers it.
    await TontineAutopayOffer.show(tontineId, route: Get.currentRoute);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: FinanceGroupService.tontineInvitations(),
      builder: (context, snap) {
        final invites = snap.data ?? const [];
        if (invites.isEmpty) return const SizedBox.shrink();
        // F33: the inviters' badges, read together once.
        unawaited(FinanceMarks.batch([for (final i in invites) i['invitedBy']?.toString() ?? '']));
        return FinSection(
          title: "Invitations".tr,
          divided: true,
          children: [
            for (final i in invites)
              // The inviter's account, read once (cached): their badge after
              // the name kept on the invitation, and in the join sheet.
              FinanceMarkOf(
                uid: i['invitedBy']?.toString() ?? '',
                builder: (context, mark) {
                  final String inviter = financeNameOf(i['invitedByName']?.toString(), mark, '-');
                  return _Invitation(
                    title: i['tontineName']?.toString() ?? "Tontine".tr,
                    subtitle: [
                      '${"Invited by".tr} $inviter',
                      for (final (_, value) in _inviteTerms(i).take(2)) value,
                    ].join(' · '),
                    inviter: inviter == '-' ? null : ('${"Invited by".tr} $inviter', mark),
                    onDecline: () => FinanceUi.run(() => FinanceGroupService.respondToInvite(i['tontineId'].toString(), false)),
                    onJoin: restricted ? null : () => _join(i, inviterMark: mark),
                  );
                },
              ),
          ],
        );
      },
    );
  }
}

class _TontineList extends StatelessWidget {
  const _TontineList();

  @override
  Widget build(BuildContext context) {
    return FinReload(
      builder: (context, retry) => StreamBuilder<List<Tontine>>(
        stream: FinanceGroupService.myTontines(),
        builder: (context, snap) {
          if (snap.hasError) return FinState.error("Could not load your tontines.".tr, onRetry: retry);
          if (!snap.hasData) return FinState.loading();
          // F32: a deleted tontine leaves the lists; its creator finds it under Deleted.
          final split = TontineLists.of(snap.data!, FinanceService.uid);
          if (split.shown.isEmpty && split.deleted.isEmpty) {
            return FinState.empty(
              Icons.groups_2_outlined,
              "No tontine yet".tr,
              message: "Save as a group: every member contributes each cycle, and one member receives the pot in turn.".tr,
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
          if (split.shown.isNotEmpty)
          FinSection(
            title: "Your tontines".tr,
            divided: true,
            children: [
              for (final t in split.shown)
                FinListTile(
                  icon: Icons.groups_2_outlined,
                  iconTone: DsTone.brand,
                  title: t.name,
                  subtitle: [
                    Frequency.label(t.frequency).tr,
                    FinanceUi.count(t.memberIds.length, "member", "members"),
                    if (t.nextDueAt != null) '${"Next contribution".tr}: ${_date(t.nextDueAt)}',
                  ].join(' · '),
                  amount: "@amount per cycle".trParams({'amount': FinanceMoney.format(t.contributionAmount, t.currency)}),
                  status: _st(t.status),
                  statusLabel: Tontine.statusLabel(t.status).tr,
                  chevron: true,
                  onTap: () => Get.to(() => TontineScreen(tontineId: t.id)),
                ),
            ],
          ),
          if (split.deleted.isNotEmpty)
            FinSection(
              title: "Deleted".tr,
              divided: true,
              children: [
                for (final t in split.deleted)
                  FinListTile(
                    icon: Icons.delete_outline_rounded,
                    title: t.name,
                    subtitle: t.cancelledAt == null ? null : "Deleted on @date".trParams({'date': _date(t.cancelledAt)}),
                    status: 'cancelled',
                    statusLabel: Tontine.statusLabel(t.status).tr,
                    chevron: true,
                    onTap: () => Get.to(() => TontineScreen(tontineId: t.id)),
                  ),
              ],
            ),
            ],
          );
        },
      ),
    );
  }
}

/// New tontine. Choices and limits come from the admin configuration.
/// F31: where the region offers it, the creator sets the pot and the
/// duration and the contribution follows; with [restartOf] (a finished
/// tontine its creator restarts), the form is filled in with its settings
/// and its members ([previousMembers], each ticked), who are invited again.
///
/// F32: with [modify] (a forming tontine, by its creator), the same screen
/// filled in with its settings; [previousMembers] are then its members.
class TontineFormScreen extends StatefulWidget {
  final TontineConfig config;
  final Tontine? restartOf;
  final Tontine? modify;
  final List<Map<String, dynamic>> previousMembers;

  const TontineFormScreen({super.key, required this.config, this.restartOf, this.modify, this.previousMembers = const []});

  @override
  State<TontineFormScreen> createState() => _TontineFormScreenState();
}

class _TontineFormScreenState extends State<TontineFormScreen> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  final _rules = TextEditingController();
  final _amount = TextEditingController();
  final _pot = TextEditingController();
  final _duration = TextEditingController();
  final _penalty = TextEditingController();
  final _startText = TextEditingController();
  late final _limit = TextEditingController(text: '${widget.config.minMembers}');
  late String _currency = FinanceRegion.defaultCurrency(widget.config.currencies);
  late String _frequency = widget.config.frequencies.first;
  late String _order = widget.config.payoutOrderMethods.first;
  String _type = 'group';
  DateTime? _start;

  /// F31, a restart: the people who may be invited (uid -> name and email), and those ticked.
  final Map<String, ({String name, String email})> _people = {};
  final Set<String> _chosen = {};

  Tontine? get _old => widget.restartOf;

  /// F32: the tontine being modified.
  Tontine? get _edit => widget.modify;

  /// F31: the pot and the duration are asked instead of the contribution
  /// (F32: a tontine being modified keeps what it has).
  bool get _potMode => _edit?.hasPot ?? widget.config.potEnabled;

  @override
  void initState() {
    super.initState();
    final o = _old ?? _edit;
    if (o != null) _prefill(o);
    final e = _edit;
    if (e != null) {
      _limit.text = '${e.membersLimit}';
      _start = e.startDate;
      if (_start != null) _startText.text = _date(_start);
    }
    // The admin may have approved (or withdrawn) the business account since
    // the session began (F12).
    _refreshBusiness();
  }

  /// The finished tontine's settings and members; the start date is chosen again.
  void _prefill(Tontine o) {
    final cfg = widget.config;
    _name.text = o.name;
    _description.text = o.description;
    _rules.text = o.rules;
    _currency = o.currency;
    // F32: a tontine being modified keeps its own, even one the region no longer offers.
    if (_edit != null || cfg.frequencies.contains(o.frequency)) _frequency = o.frequency;
    if (_edit != null || cfg.payoutOrderMethods.contains(o.payoutOrderMethod)) _order = o.payoutOrderMethod;
    _type = o.type;
    _limit.text = '${o.membersLimit.clamp(cfg.minMembers, cfg.maxMembers)}';
    if (o.penaltyAmount > 0 && cfg.penalty.enabled) _penalty.text = FinanceAmount.input(o.penaltyAmount, o.currency);
    if (_potMode) {
      // An older tontine: its pot was what the members paid, over one cycle each.
      final int duration = o.hasPot ? o.durationCycles : o.memberIds.length;
      _duration.text = duration > 0 ? '$duration' : '';
      _pot.text = FinanceAmount.input(o.hasPot ? o.potAmount : o.contributionAmount * duration, o.currency);
    } else {
      _amount.text = FinanceAmount.input(o.contributionAmount, o.currency);
    }
    for (final m in _edit != null ? const <Map<String, dynamic>>[] : widget.previousMembers) {
      final String uid = (m['userId'] ?? '').toString();
      if (uid.isEmpty || uid == FinanceService.uid || m['status'] != 'active' || !o.memberIds.contains(uid)) continue;
      final String email = (m['email'] ?? '').toString();
      _people[uid] = (name: (m['displayName'] ?? '').toString().trim().isNotEmpty ? m['displayName'].toString().trim() : email, email: email);
      _chosen.add(uid);
    }
    // F33: their badges, read together; a deleted account is not invited again.
    if (_people.isNotEmpty) unawaited(FinanceMarks.batch(_people.keys).then((_) => mounted ? setState(() {}) : null));
  }

  /// The people ticked who can still be invited (F33: not a deleted account).
  Iterable<String> get _invitable => _chosen.where((uid) => FinanceMarks.known(uid) != AccountMark.deleted);

  /// Reads the account's business status again; a type no longer allowed
  /// falls back to Group (a restart keeps its type: the server says no).
  Future<void> _refreshBusiness() async {
    try {
      await BusinessAccount.refresh();
    } catch (_) {}
    if (!mounted || _old != null || _edit != null) return;
    setState(() {
      if (_type == 'professional' && !BusinessAccount.canCreateProfessionalTontine) _type = 'group';
      if (_type == 'association' && !BusinessAccount.canCreateAssociationTontine) _type = 'group';
    });
  }

  @override
  void dispose() {
    for (final c in [_name, _description, _rules, _amount, _pot, _duration, _penalty, _limit, _startText]) {
      c.dispose();
    }
    super.dispose();
  }

  int? get _potValue => FinanceAmount.parse(_pot.text, _currency);

  int? get _durationValue {
    final int? v = int.tryParse(_duration.text.trim());
    return v == null || v < 1 ? null : v;
  }

  /// F31: what is wrong with the pot and the duration ([TontinePlan.problem]
  /// codes; the number of members is checked on its own field), or null.
  /// Client point 69: the pot is shared by the members when they are fewer
  /// than the cycles, so it is checked once the number of members is valid
  /// ('pot_members_needed' until then: no contribution shown yet).
  String? get _potProblem {
    final int? pot = _potValue, duration = _durationValue;
    if (pot == null || duration == null) return 'pot_missing';
    final cfg = widget.config;
    final e = _edit;
    final bool kept = e != null && pot == e.potAmount && duration == e.durationCycles;
    final int? max = cfg.potMaxCycles;
    if (!kept && max != null && duration > max) return 'pot_too_long';
    final int? places = _validLimit;
    if (places == null) return 'pot_members_needed';
    // F32: settings kept as they were are not checked again (nor the places, while they share the pot as before).
    if (kept) {
      if (TontinePlan.divisor(places, duration) == TontinePlan.divisor(e.membersLimit, e.durationCycles)) return null;
      return TontinePlan.shareProblem(pot: pot, duration: duration, membersLimit: places, cfg: cfg, currency: _currency);
    }
    return TontinePlan.problem(pot: pot, duration: duration, membersLimit: places, cfg: cfg, currency: _currency);
  }

  /// The contribution: typed, or (F31) the pot / the duration (client point
  /// 69: / the members when they are fewer than the cycles); when a valid
  /// amount of at least the minimum.
  int? get _validAmount {
    if (_potMode) return _potProblem == null ? TontinePlan.contribution(_potValue!, _durationValue!, members: _validLimit) : null;
    final int? v = FinanceAmount.parse(_amount.text, _currency);
    if (v != null && v == _edit?.contributionAmount) return v;
    return v == null || v < widget.config.minFor(_currency) ? null : v;
  }

  /// F32: the choices of a setting: the region's, and the tontine's own when modified.
  List<String> _choices(List<String> offered, String? own) => [...offered, if (own != null && !offered.contains(own)) own];

  /// The seats the creator and (a restart) the people ticked take.
  int get _seats => _invitable.length + (_type == 'professional' ? 0 : 1);

  /// Why the number of members cannot be accepted, or null.
  String? get _limitProblem {
    final cfg = widget.config;
    final int? v = int.tryParse(_limit.text.trim());
    final e = _edit;
    final int? duration = _durationValue;
    // F32: settings kept as they were are not checked again.
    final bool same = e != null && v == e.membersLimit;
    if (v == null || (!same && (v < cfg.minMembers || v > cfg.maxMembers))) {
      return "Between @min and @max members.".trParams({'min': '${cfg.minMembers}', 'max': '${cfg.maxMembers}'});
    }
    final bool planSame = e != null && v == e.membersLimit && duration == e.durationCycles;
    // F31: every cycle pays somebody; client point 69: fewer members than
    // cycles receive in turn, the same number of times each.
    if (_potMode && !planSame && duration != null && TontinePlan.repeats(v, duration) && duration % v != 0) {
      return TontinePlan.cyclesNotMultiple.trParams(FinanceGroupService.multipleParams(v, maxCycles: cfg.potMaxCycles));
    }
    // At most 6 beneficiaries in one cycle (the security rules).
    if (_potMode && !planSame && duration != null && TontinePlan.tooMany(v, duration)) {
      return TontinePlan.tooManyPerCycle.trParams({'most': '${TontinePlan.maxPerCycle}'});
    }
    if (_old != null && v < _seats) return "At least @n members: you and the people you invite.".trParams({'n': '$_seats'});
    // F32: the members and the open invitations keep their places.
    if (e != null && v < TontineWrites.seatsNow(e, widget.previousMembers)) {
      return TontineChangeText.seats.trParams({'n': '${TontineWrites.seatsNow(e, widget.previousMembers)}'});
    }
    return null;
  }

  /// The number of members, when within the configured range.
  int? get _validLimit => _limitProblem == null ? int.tryParse(_limit.text.trim()) : null;

  /// The penalty for a late contribution (F23): 0 when left empty (or not
  /// offered), null when it is not a valid amount within the region's limit.
  int? get _validPenalty {
    final String text = _penalty.text.replaceAll(RegExp(r'\s'), '');
    // F32: a penalty the region no longer offers stays as it was.
    if (!widget.config.penalty.enabled) return _edit?.penaltyAmount ?? 0;
    if (RegExp(r'^0*(?:[.,]0*)?$').hasMatch(text)) return 0;
    final int? v = FinanceAmount.parse(text, _currency);
    if (v != null && v == _edit?.penaltyAmount) return v;
    return v == null || widget.config.penalty.problem(v, _currency) != null ? null : v;
  }

  List<String> _missing() {
    final String? pot = _potProblem;
    return [
      if (_name.text.trim().isEmpty) "Name".tr,
      if (_potMode) ...[
        if (_potValue == null || pot == 'pot_not_whole' || pot == 'pot_below_minimum' || pot == 'pot_not_divisible_by_members') "Pot".tr,
        if (_durationValue == null || pot == 'pot_too_long') "Duration".tr,
      ] else if (_validAmount == null)
        "Amount per member, per cycle".tr,
      if (_validPenalty == null) "Penalty for a late contribution".tr,
      if (_validLimit == null) "Number of members".tr,
      if (_start == null) "First contribution date".tr,
      if (_old == null && _edit == null && _type == 'professional' && !BusinessAccount.canCreateProfessionalTontine) "Approved company account".tr,
      if (_old == null && _edit == null && _type == 'association' && !BusinessAccount.canCreateAssociationTontine) "Approved association account".tr,
    ];
  }

  Future<void> _save() async {
    final int? amount = _validAmount;
    final int? limit = _validLimit;
    final int? penalty = _validPenalty;
    if (_missing().isNotEmpty || amount == null || limit == null || penalty == null) return;
    final int pot = _potMode ? _potValue! : 0;
    final int duration = _potMode ? _durationValue! : 0;
    final e = _edit;
    if (e != null) return _saveChanges(e, amount: amount, limit: limit, penalty: penalty, pot: pot, duration: duration);
    final o = _old;
    String? id;
    List<String> notInvited = const [];
    bool already = false;
    final ok = await FinanceUi.run(() async {
      if (o != null) {
        final r = await FinanceGroupService.restartTontine(
          previousId: o.id,
          name: _name.text.trim(),
          description: _description.text.trim(),
          rules: _rules.text.trim(),
          contributionAmount: amount,
          frequency: _frequency,
          membersLimit: limit,
          payoutOrderMethod: _order,
          startDate: _start!,
          penaltyAmount: penalty,
          potAmount: pot,
          durationCycles: duration,
          invitees: {for (final uid in _invitable) uid: _people[uid]!},
        );
        id = r.id;
        notInvited = r.notInvited;
        already = r.already;
        return;
      }
      id = await FinanceGroupService.createTontine(
        name: _name.text.trim(),
        description: _description.text.trim(),
        rules: _rules.text.trim(),
        contributionAmount: amount,
        currency: _currency,
        frequency: _frequency,
        membersLimit: limit,
        payoutOrderMethod: _order,
        startDate: _start!,
        type: _type,
        penaltyAmount: penalty,
        potAmount: pot,
        durationCycles: duration,
      );
    }, refusal: _refusal);
    if (!ok || id == null) return;
    Get.off(() => TontineScreen(tontineId: id!));
    // F31: restarted before (here or on another device): that one is opened.
    ShowToastDialog.showToast((already ? TontineRestart.already : (o != null ? "Tontine restarted. The members are invited." : "Tontine created. Invite the members.")).tr);
    if (notInvited.isNotEmpty) {
      ShowToastDialog.showToast("Not invited: @names. Invite them from the Members tab.".trParams({'names': notInvited.join(', ')}));
    }
  }

  /// F32: the changes saved, after saying who must accept again. Nothing changed: nothing is sent.
  Future<void> _saveChanges(Tontine e, {required int amount, required int limit, required int penalty, required int pot, required int duration}) async {
    final next = <String, dynamic>{
      'name': _name.text.trim(),
      'description': _description.text.trim(),
      if (e.hasPot) ...{'potAmount': pot, 'durationCycles': duration},
      'contributionAmount': amount,
      'frequency': _frequency,
      'startDate': _start,
      'payoutOrderMethod': _order,
      'penaltyAmount': penalty,
      'rules': _rules.text.trim(),
      'membersLimit': limit,
    };
    final changes = TontineWrites.changesOf(e.storedSettings, next);
    if (changes.isEmpty) {
      ShowToastDialog.showToast("Nothing changed.".tr);
      return;
    }
    final int accepted = TontineActions.contributing(e, widget.previousMembers).where((m) => m['userId'] != e.createdBy).length;
    if (changes.any((c) => TontineWrites.isTerm(c['field'] as String)) && accepted > 0) {
      final ok = await finConfirm(
        title: "Save the changes?".tr,
        message: (accepted == 1 ? "The member who accepted must accept again." : "The @n members who accepted must accept again.").trParams({'n': '$accepted'}),
        lines: FinanceGroupService.changeLines(changes, e.currency),
        confirmLabel: "Save".tr,
      );
      if (!ok) return;
    }
    final ok = await FinanceUi.run(
      () => FinanceGroupService.modifyTontine(
        e.id,
        name: _name.text.trim(),
        description: _description.text.trim(),
        rules: _rules.text.trim(),
        contributionAmount: amount,
        frequency: _frequency,
        membersLimit: limit,
        payoutOrderMethod: _order,
        startDate: _start!,
        penaltyAmount: penalty,
        potAmount: pot,
        durationCycles: duration,
      ),
      success: "Changes saved",
      refusal: _refusal,
    );
    if (ok && mounted) Get.back();
  }

  /// F31, a restart: someone else to invite, by the email of their Spideli account.
  Future<void> _addPerson() async {
    final email = await askInviteEmail(context);
    if (email == null) return;
    FinancePerson? found;
    if (!await FinanceUi.run(() async => found = await FinancePeople.byEmail(email), read: true)) return;
    final p = found;
    if (p == null || p.uid == FinanceService.uid) {
      FinanceUi.showError(p == null ? FinanceException('recipient_not_found', {'email': email}) : const FinanceException('invite_self'));
      return;
    }
    if (!mounted) return;
    setState(() {
      _people[p.uid] = (name: p.name, email: p.email);
      _chosen.add(p.uid);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cfg = widget.config;
    final o = _old;
    final e = _edit;
    // F32: a tontine being modified keeps its own commission and days of grace.
    final double commission = e?.commissionPercent ?? cfg.commissionPercent;
    final int? amount = _validAmount;
    final int? limit = _validLimit;
    final int? penalty = _validPenalty;
    final int? penaltyMax = cfg.penalty.maxFor(_currency);
    final bool decimals = FinanceMoney.exponent(_currency) > 0;
    final missing = _missing();
    final String range = "Between @min and @max members.".trParams({'min': '${cfg.minMembers}', 'max': '${cfg.maxMembers}'});
    final String? limitProblem = _limit.text.trim().isEmpty ? null : _limitProblem;
    final String typeLabel = _type == 'professional' ? "Professional (Company)".tr : (_type == 'association' ? "Association".tr : "Group".tr);
    // A restart keeps the finished tontine's currency.
    final List<String> currencies = (o ?? e) != null ? [(o ?? e)!.currency] : cfg.currencies;
    return FinScaffold(
      title: (o != null ? "Restart the tontine" : (e != null ? "Modify the tontine" : "Create a tontine")).tr,
      bottomBar: DsStickyBar(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FinMissing(missing),
            DsButton.primary(
                label: (o != null ? "Restart and invite" : (e != null ? "Save changes" : "Create tontine")).tr,
                size: DsButtonSize.lg,
                expand: true,
                onPressed: missing.isEmpty ? _save : null),
          ],
        ),
      ),
      body: FinBody(
        children: [
          FinSection(
            title: "Tontine".tr,
            top: 0,
            padding: _formPadding,
            children: [
              if (o != null) ...[
                FinNotice("Restart of @name. Every member accepts the invitation again; nothing of the finished tontine is copied.".trParams({'name': o.name})),
                const DsGap(DsSpace.md),
                FinRow("Tontine type".tr, typeLabel),
                const DsGap(DsSpace.md),
              ] else if (e != null) ...[
                // F32: the type, currency and region never change.
                FinRow("Tontine type".tr, typeLabel),
                const DsGap(DsSpace.md),
              ] else ...[
              DsFieldLabel("Tontine Type".tr, required: true),
              Wrap(
                spacing: DsSpace.sm,
                runSpacing: DsSpace.xs,
                children: [
                  ChoiceChip(
                    label: Text("Group".tr),
                    selected: _type == 'group',
                    onSelected: (_) => setState(() => _type = 'group'),
                  ),
                  // F12: Professional only for a verified company; Association
                  // only for a verified association (F13).
                  if (BusinessAccount.canCreateProfessionalTontine)
                    ChoiceChip(
                      label: Text("Professional (Company)".tr),
                      selected: _type == 'professional',
                      onSelected: (_) => setState(() => _type = 'professional'),
                    ),
                  if (BusinessAccount.canCreateAssociationTontine)
                    ChoiceChip(
                      label: Text("Association".tr),
                      selected: _type == 'association',
                      onSelected: (_) => setState(() => _type = 'association'),
                    ),
                ],
              ),
              const DsGap(DsSpace.md),
              // A customer who wants a professional tontine is told why, and
              // where to ask for a business account.
              if (!BusinessAccount.canCreateProfessionalTontine && !BusinessAccount.canCreateAssociationTontine)
                Padding(
                  padding: const EdgeInsets.only(bottom: DsSpace.md),
                  child: DsInlineAlert(
                    tone: DsTone.info,
                    title: "For a company?".tr,
                    message: "Only a verified company can create a professional tontine.".tr,
                    actionLabel: "Request a business account".tr,
                    onAction: () => Get.to(() => const BusinessAccountScreen())?.then((_) => _refreshBusiness()),
                  ),
                ),
              ],
              DsTextField(label: "Name".tr, controller: _name, requiredMark: true, onChanged: (_) => setState(() {})),
              DsTextField(label: "Description".tr, controller: _description, maxLines: 2),
              DsTextField(label: "Rules agreed by the members".tr, hint: "Penalties for late payment, how disputes are settled...".tr, controller: _rules, maxLines: 4),
            ],
          ),
          FinSection(
            title: "Contributions".tr,
            padding: _formPadding,
            children: [
              if (_potMode)
                ..._potFields(context, currencies)
              else
                FinAmountField(
                  label: "Amount per member, per cycle".tr,
                  controller: _amount,
                  currency: _currency,
                  currencies: currencies,
                  onCurrencyChanged: (v) => setState(() => _currency = v),
                  min: cfg.minFor(_currency),
                  onChanged: (_) => setState(() {}),
                ),
              // F23: only where the region offers it; left empty = none.
              if (cfg.penalty.enabled)
                DsTextField(
                  label: "Penalty for a late contribution (optional)".tr,
                  controller: _penalty,
                  keyboardType: TextInputType.numberWithOptions(decimal: decimals),
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(decimals ? r'[0-9.,\s]' : r'[0-9\s]'))],
                  suffix: Padding(
                    padding: const EdgeInsetsDirectional.only(end: DsSpace.xs),
                    child: Text(_currency, style: DsTypography.bodyStrong.copyWith(color: DsColors.of(context).textSecondary)),
                  ),
                  helper: penalty != null
                      ? [
                          "Leave it empty for no penalty.".tr,
                          if (penaltyMax != null) '${"At most".tr} ${FinanceMoney.format(penaltyMax, _currency)}.',
                        ].join(' ')
                      : null,
                  errorText: penalty == null ? FinanceAmount.problem(_penalty.text, _currency, max: penaltyMax) : null,
                  onChanged: (_) => setState(() {}),
                ),
              DsDropdown<String>(
                label: "Frequency".tr,
                value: _frequency,
                requiredMark: true,
                items: [for (final f in _choices(cfg.frequencies, e?.frequency)) DropdownMenuItem(value: f, child: Text(Frequency.label(f).tr))],
                onChanged: (v) => setState(() => _frequency = v ?? _frequency),
              ),
              DsTextField(
                label: "Number of members".tr,
                controller: _limit,
                requiredMark: true,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                helper: limitProblem == null ? range : null,
                errorText: limitProblem,
                onChanged: (_) => setState(() {}),
              ),
              DsTextField(
                label: "First contribution date".tr,
                controller: _startText,
                readOnly: true,
                requiredMark: true,
                suffix: const Icon(Icons.event_outlined, size: 18),
                onTap: () async {
                  final now = DateTime.now();
                  final today = DateTime(now.year, now.month, now.day);
                  final DateTime? chosen = _start;
                  final d = await showDatePicker(
                      context: context,
                      initialDate: chosen != null && !chosen.isBefore(today) ? chosen : today.add(const Duration(days: 7)),
                      firstDate: today,
                      lastDate: DateTime(now.year + 2));
                  if (d != null) {
                    setState(() {
                      _start = d;
                      _startText.text = _date(d);
                    });
                  }
                },
              ),
              if (_choices(cfg.payoutOrderMethods, e?.payoutOrderMethod).length > 1)
                DsDropdown<String>(
                  label: "Who receives the pot first".tr,
                  value: _order,
                  items: [for (final m in _choices(cfg.payoutOrderMethods, e?.payoutOrderMethod)) DropdownMenuItem(value: m, child: Text(_orderLabel(m).tr))],
                  onChanged: (v) => setState(() => _order = v ?? _order),
                ),
            ],
          ),
          if (o != null) _restartMembers(context),
          // F31: who is paid in each cycle, and what the pot holds after it.
          // Client point 69: the creator receives (not a company's HR administrator) and is the
          // only administrator (F32: a tontine being modified may already have others).
          if (_potMode && amount != null && limit != null)
            _TontinePlanPreview(
                members: limit,
                duration: _durationValue!,
                contribution: amount,
                pot: _potValue!,
                currency: _currency,
                creatorReceives: _type != 'professional' && (e?.adminIds.length ?? 1) <= 1),
          // What the members commit to, once the figures are valid.
          if (amount != null && limit != null)
            FinSection(
              title: "Summary".tr,
              divided: true,
              children: [
                if (_potMode) ...[
                  FinRow("Pot".tr, FinanceMoney.format(_potValue!, _currency), strong: true),
                  FinRow("Duration".tr, FinanceUi.count(_durationValue!, "cycle", "cycles")),
                ],
                FinRow("Amount per member, per cycle".tr, FinanceMoney.format(amount, _currency)),
                FinRow("Frequency".tr, Frequency.label(_frequency).tr),
                FinRow("Number of members".tr, '$limit'),
                if (_start != null) FinRow("First contribution date".tr, _date(_start)),
                FinRow("Who receives the pot first".tr, _orderLabel(_order).tr),
                FinRow("Tontine type".tr, typeLabel),
                if (!_potMode) FinRow("Pot per cycle".tr, FinanceMoney.format(amount * limit, _currency), strong: true),
                FinRow("Spideli commission".tr, _commissionText(commission)),
                if (commission > 0)
                  FinRow("Each beneficiary receives".tr,
                      FinanceMoney.format(TontineCommission.split(_potMode ? _potValue! : amount * limit, commission).paid, _currency)),
                if (penalty != null && penalty > 0) ...[
                  FinRow("Penalty for a late contribution".tr, FinanceMoney.format(penalty, _currency)),
                  _quiet(context, _penaltyNotice(TontinePenaltyTerms(amount: penalty, graceDays: e?.penaltyGraceDays ?? cfg.penalty.graceDays, currency: _currency))),
                ],
              ],
            ),
        ],
      ),
    );
  }

  /// F31: Pot and Duration, the contribution they make, and why they are refused.
  List<Widget> _potFields(BuildContext context, List<String> currencies) {
    final cfg = widget.config;
    final String? problem = _potProblem;
    final int? pot = _potValue, duration = _durationValue;
    // Client point 69: the pot is shared by the members when they are fewer than the cycles.
    final int? places = _validLimit;
    final List<int> nearest =
        pot == null || duration == null || places == null ? const [] : TontinePlan.nearestPots(pot, TontinePlan.divisor(places, duration), min: cfg.minFor(_currency));
    final params = {
      'max': '${cfg.potMaxCycles ?? ''}',
      'min': FinanceMoney.format(cfg.minFor(_currency), _currency),
      'n': '${duration ?? ''}',
      'most': '${TontinePlan.maxPerCycle}',
      if (places != null) ...FinanceGroupService.multipleParams(places, maxCycles: cfg.potMaxCycles),
    };
    // '-' until the number of members is valid: the contribution depends on it.
    final int? each = problem == null ? TontinePlan.contribution(pot!, duration!, members: places) : null;
    final int turns = each == null ? 1 : TontinePlan.turns(places!, duration!);
    return [
      FinAmountField(
        label: "Pot".tr,
        controller: _pot,
        currency: _currency,
        currencies: currencies,
        onCurrencyChanged: (v) => setState(() => _currency = v),
        helper: "What each member receives".tr,
        errorText: pot != null && (problem == 'pot_not_whole' || problem == 'pot_below_minimum' || problem == 'pot_not_divisible_by_members')
            ? TontinePlan.message(problem!).trParams(params)
            : null,
        onChanged: (_) => setState(() {}),
      ),
      if ((problem == 'pot_not_whole' || problem == 'pot_not_divisible_by_members') && nearest.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: DsSpace.md),
          child: Wrap(
            spacing: DsSpace.sm,
            runSpacing: DsSpace.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text("Nearest pots:".tr, style: DsTypography.caption.copyWith(color: DsColors.of(context).textSecondary)),
              for (final n in nearest)
                ActionChip(
                  label: Text(FinanceMoney.format(n, _currency)),
                  onPressed: () => setState(() => _pot.text = FinanceAmount.input(n, _currency)),
                ),
            ],
          ),
        ),
      DsTextField(
        label: "Duration (number of cycles)".tr,
        controller: _duration,
        requiredMark: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        helper: problem == 'pot_too_long' || duration == null ? (cfg.potMaxCycles == null ? null : TontinePlan.message('pot_too_long').trParams(params)) : '${FinanceUi.count(duration, "cycle", "cycles")} · ${Frequency.label(_frequency).tr}',
        errorText: problem == 'pot_too_long' ? TontinePlan.message(problem!).trParams(params) : null,
        onChanged: (_) => setState(() {}),
      ),
      FinRow("Amount per member, per cycle".tr, each == null ? '-' : FinanceMoney.format(each, _currency), strong: each != null),
      // Client point 69: fewer members than cycles receive in turn; the plan
      // in the spec's words (F69 §4.4): "3 members · 12 cycles · 4 rounds:
      // each member receives 3,000 XAF 4 times".
      if (turns > 1)
        _quiet(context, TontinePlan.roundsPlan.trParams({'m': '$places', 'd': '$duration', 'r': '$turns', 'amount': FinanceMoney.format(pot!, _currency)})),
      const DsGap(DsSpace.md),
    ];
  }

  /// F31, a restart: the members of the finished tontine, ticked, and others to add.
  Widget _restartMembers(BuildContext context) {
    final c = DsColors.of(context);
    return FinSection(
      title: "Members to invite".tr,
      divided: true,
      children: [
        for (final e in _people.entries)
          // F33: the badge after the name; a deleted account cannot be invited.
          FinanceMarkOf(
            uid: e.key,
            builder: (context, mark) => CheckboxListTile(
              value: !mark.isDeleted && _chosen.contains(e.key),
              onChanged: mark.isDeleted ? null : (v) => setState(() => v == true ? _chosen.add(e.key) : _chosen.remove(e.key)),
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
              title: AccountName(
                mark: mark,
                size: 14,
                child: Text(financeNameOf(e.value.name, mark, "Member".tr), style: DsTypography.body.copyWith(color: c.textPrimary)),
              ),
              subtitle: e.value.email.isEmpty ? null : Text(e.value.email, style: DsTypography.caption.copyWith(color: c.textSecondary)),
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: DsSpace.md),
          child: DsButton.secondary(label: "Add a member".tr, icon: Icons.person_add_alt_outlined, expand: true, onPressed: _addPerson),
        ),
        _quiet(context, "Each person accepts the invitation before joining. Automatic payments are authorized again.".tr),
      ],
    );
  }
}

/// F32: the confirmation of a deletion, with an optional reason; pops the
/// reason ('' for none), or nothing when the user keeps the tontine.
class _DeleteSheet extends StatefulWidget {
  const _DeleteSheet();

  @override
  State<_DeleteSheet> createState() => _DeleteSheetState();
}

class _DeleteSheetState extends State<_DeleteSheet> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = DsColors.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text("Nobody has paid anything; this cannot be undone. The members and the people invited are told.".tr, style: DsTypography.body.copyWith(color: c.textSecondary)),
        const DsGap(DsSpace.md),
        DsTextField(label: "Reason (optional)".tr, controller: _reason, maxLines: 3, maxLength: 500),
        DsButton.primary(
          label: "Delete".tr,
          expand: true,
          color: c.dangerStrong,
          onPressed: () => Navigator.of(context).pop(_reason.text.trim()),
        ),
        DsButton.ghost(label: "Keep it".tr, expand: true, onPressed: () => Navigator.of(context).pop()),
      ],
    );
  }
}

/// F31: the plan of a tontine with a pot, before it starts: the contribution,
/// how many members are paid in each cycle and the fund after it, for
/// [members] members (the plan is made again at the start with those present).
/// Client point 69: fewer members than cycles receive one a cycle, in turn,
/// every place taken; [creatorReceives]: the creator, the only administrator
/// for now, is told that Spideli approves each of their payouts.
class _TontinePlanPreview extends StatelessWidget {
  final int members;
  final int duration;
  final int contribution;
  final int pot;
  final String currency;
  final bool creatorReceives;

  const _TontinePlanPreview(
      {required this.members, required this.duration, required this.contribution, required this.pot, required this.currency, this.creatorReceives = false});

  @override
  Widget build(BuildContext context) {
    final c = DsColors.of(context);
    final counts = TontinePlan.counts(members, duration);
    final fund = TontinePlan.fundAfter(members, duration, contribution, pot);
    Widget row(String a, String b, String d, {bool head = false}) {
      final style = (head ? DsTypography.caption : DsTypography.body).copyWith(color: head ? c.textSecondary : c.textPrimary);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
        child: Row(
          children: [
            Expanded(flex: 2, child: Text(a, style: style)),
            Expanded(flex: 3, child: Text(b, style: style, textAlign: TextAlign.center)),
            Expanded(flex: 4, child: Text(d, style: style.tabular, textAlign: TextAlign.end)),
          ],
        ),
      );
    }

    return FinSection(
      title: "Plan".tr,
      children: [
        FinRow("Amount per member, per cycle".tr, FinanceMoney.format(contribution, currency), strong: true),
        FinRow("Number of cycles".tr, '$duration'),
        if (TontinePlan.repeats(members, duration)) ...[
          _quiet(context, TontinePlan.allMembersNeeded.trParams({'n': '$members'})),
          if (creatorReceives) ...[
            FinNotice(TontinePlan.soleAdminTurns.trParams({'k': '${TontinePlan.turns(members, duration)}'})),
            const DsGap(DsSpace.md),
          ],
        ] else
          _quiet(context, "With @n members. The plan is made again with the members present at the start.".trParams({'n': '$members'})),
        row("Cycle".tr, "Members paid".tr, "Fund after".tr, head: true),
        for (int k = 0; k < counts.length; k++) row('${k + 1}', '${counts[k]}', FinanceMoney.format(fund[k], currency)),
        const DsGap(DsSpace.md),
      ],
    );
  }
}

/// A refusal in words: the reason the service gave, else the reason's text.
String _refusal(Object e) {
  final String own = e is FinanceException ? (e.details['message'] ?? '').toString().trim() : '';
  return own.isNotEmpty ? own : FinanceErrors.messageKey(e is FinanceException ? e.reason : null);
}

String _orderLabel(String m) => const {'fixed': 'An order set by the administrator', 'random': 'A random draw when the tontine starts'}[m] ?? m;

/// One tontine: overview with the current cycle (group transparency),
/// members and payout order, history, disputes. A tontine that no longer
/// exists says so; a failed read offers Retry.
class TontineScreen extends StatefulWidget {
  final String tontineId;

  const TontineScreen({super.key, required this.tontineId});

  @override
  State<TontineScreen> createState() => _TontineScreenState();
}

class _TontineScreenState extends State<TontineScreen> {
  int _tab = 0;
  late Stream<Tontine?> _tontine = FinanceGroupService.tontine(widget.tontineId);
  late final Stream<List<Map<String, dynamic>>> _members = FinanceGroupService.members(widget.tontineId);

  /// F31: the fund (the pot account's balance), read only for a tontine with a pot.
  late final Stream<int?> _fund = FinanceGroupService.potBalance(widget.tontineId);

  /// The payout order being edited, kept here so switching tabs does not
  /// lose it; null when there is no unsaved change.
  List<String>? _order;

  /// F33: the badges of everyone the tontine names (members, invited and
  /// former members, administrators), read together once ([FinanceMarks]
  /// keeps each answer for the rows); read again when someone is added.
  Future<Map<String, AccountMark>>? _marks;
  String _marksOf = '';

  Future<Map<String, AccountMark>> _marksFor(Tontine t, List<Map<String, dynamic>> members) {
    final String me = FinanceService.uid;
    final ids = {...t.memberIds, ...t.adminIds, for (final m in members) (m['userId'] ?? '').toString()}.where((id) => id.isNotEmpty && id != me).toList()..sort();
    final String key = ids.join(',');
    if (_marks == null || key != _marksOf) {
      _marksOf = key;
      _marks = FinanceMarks.batch(ids);
    }
    return _marks!;
  }

  @override
  void initState() {
    super.initState();
    unawaited(FinanceTontineAutopay.tidy());
  }

  @override
  Widget build(BuildContext context) {
    return FinConfig<TontineConfig>(
      load: FinanceGroupService.tontineConfig,
      builder: (context, cfg) => StreamBuilder<Tontine?>(
        stream: _tontine,
        builder: (context, snap) {
          final t = snap.data;
          // F32: the rules no longer let the user read it (deleted, or no longer in it): gone, not an error to retry.
          final Object? error = snap.error;
          final bool refused = error is FirebaseException && error.code == 'permission-denied';
          final Widget? state = refused
              ? FinState.empty(Icons.search_off_rounded, "This tontine is no longer available.".tr)
              : FinState.of(
                  snap,
                  gone: "This tontine is no longer available.",
                  onRetry: () => setState(() => _tontine = FinanceGroupService.tontine(widget.tontineId)),
                );
          final bool member = t != null && t.memberIds.contains(FinanceService.uid);
          return FinScaffold(
            title: t?.name ?? "Tontine".tr,
            // The tontine's group conversation, for its active members.
            actions: !member || t.isCancelled
                ? null
                : [
                    DsIconButton(
                      icon: Icons.forum_outlined,
                      semanticLabel: "Group chat".tr,
                      onPressed: () => Get.to(() => FinanceChatScreen(target: FinanceChatTarget.tontine(t))),
                    ),
                    const DsGap(DsSpace.xs),
                  ],
            body: state != null || t == null
                ? FinBody(children: [state ?? FinState.loading(rows: 4)])
                // F32: deleted by its creator; the creator sees it read only.
                : t.isCancelled
                ? FinBody(children: [
                    FinState.empty(Icons.delete_outline_rounded, TontineChangeText.deleted.tr),
                    if (t.isCreator(FinanceService.uid))
                      FinSection(
                        title: "Details".tr,
                        divided: true,
                        children: [
                          FinRow("Name".tr, t.name),
                          if (t.cancelledAt != null) FinRow("Deleted on".tr, _date(t.cancelledAt)),
                          if (t.cancelReason.isNotEmpty) FinRow("Reason".tr, t.cancelReason),
                          FinRow("Amount per member, per cycle".tr, FinanceMoney.format(t.contributionAmount, t.currency)),
                          if (t.hasPot) FinRow("Pot".tr, FinanceMoney.format(t.potAmount, t.currency)),
                        ],
                      ),
                  ])
                : StreamBuilder<List<Map<String, dynamic>>>(
                    stream: _members,
                    builder: (context, mSnap) {
                      final members = mSnap.data ?? const [];
                      return FutureBuilder<Map<String, AccountMark>>(
                        future: _marksFor(t, members),
                        builder: (context, marks) => FinBody(
                          children: [
                            // F33: "1 member's account was deleted": the administrators decide.
                            FinanceDeletedMembersNotice(count: FinanceMarks.deletedAmong(marks.data ?? const {}, t.memberIds)),
                            _TontineHero(tontine: t, fund: t.hasPot ? _fund : null),
                            const DsGap(FinSpace.section),
                            DsSegmentedTabs(
                              scrollable: true,
                              segments: [DsSegment("Overview".tr), DsSegment("Members".tr), DsSegment("History".tr), DsSegment("Disputes".tr)],
                              index: _tab,
                              onChanged: (i) => setState(() => _tab = i),
                            ),
                            switch (_tab) {
                              0 => _Overview(tontine: t, members: members, config: cfg.config, configFailed: cfg.failed, onRetryConfig: cfg.retry, fund: t.hasPot ? _fund : null),
                              1 => _Members(tontine: t, members: members, order: _order, onOrderChanged: (o) => setState(() => _order = o)),
                              2 => _History(tontine: t, members: members),
                              _ => _Disputes(tontine: t, members: members),
                            },
                          ],
                        ),
                      );
                    },
                  ),
          );
        },
      ),
    );
  }
}

/// The focal point of a tontine: the pot one member receives each cycle,
/// how it is made up, and the status.
class _TontineHero extends StatelessWidget {
  final Tontine tontine;

  /// F31: the fund of a tontine with a pot.
  final Stream<int?>? fund;

  const _TontineHero({required this.tontine, this.fund});

  @override
  Widget build(BuildContext context) {
    final t = tontine;
    final Widget chips = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FinStatusChip(status: 'neutral', label: Tontine.typeLabel(t.type).tr),
        const DsGap(DsSpace.xs),
        FinStatusChip(status: _st(t.status), label: Tontine.statusLabel(t.status).tr, icon: true),
      ],
    );
    final f = fund;
    // F31: what each member receives, cycle k of n and the fund.
    if (t.hasPot && f != null) {
      return StreamBuilder<int?>(
        stream: f,
        builder: (context, snap) => FinHero(
          label: "Pot".tr,
          amount: FinanceMoney.format(t.potAmount, t.currency),
          caption: '${"Amount per member, per cycle".tr}: ${FinanceMoney.format(t.contributionAmount, t.currency)}',
          trailing: chips,
          stats: [
            FinHeroStat("Cycle".tr, t.isForming ? FinanceUi.count(t.durationCycles, "cycle", "cycles") : ltr('${t.currentCycle} / ${t.durationCycles}')),
            if (!t.isForming && snap.data != null) FinHeroStat("Fund".tr, FinanceMoney.format(snap.data!, t.currency)),
            FinHeroStat("Members".tr, '${t.memberIds.length}/${t.membersLimit}'),
            if (t.nextDueAt != null) FinHeroStat("Next payment".tr, _date(t.nextDueAt)),
          ],
        ),
      );
    }
    // While forming, the pot the members agreed to (every place filled), as
    // in the creation summary; once started, the pot of the actual members.
    final bool forming = t.isForming;
    return FinHero(
      label: (forming ? "Pot per cycle when full" : "Pot per cycle").tr,
      amount: FinanceMoney.format(forming ? t.contributionAmount * t.membersLimit : t.potPerCycle, t.currency),
      caption: '${"Amount per member, per cycle".tr}: ${FinanceMoney.format(t.contributionAmount, t.currency)}',
      trailing: chips,
      stats: [
        FinHeroStat("Frequency".tr, Frequency.label(t.frequency).tr),
        FinHeroStat("Members".tr, '${t.memberIds.length}/${t.membersLimit}'),
        if (t.nextDueAt != null) FinHeroStat("Next payment".tr, _date(t.nextDueAt)),
      ],
    );
  }
}

/// A member's name: "You", their display name or email, else "Member 3"
/// (their place in [ids]) while the member list loads or when it failed -
/// never a raw account id.
String _nameOf(List<Map<String, dynamic>> members, String? uid, [List<String> ids = const []]) {
  if (uid != null && uid == FinanceService.uid) return "You".tr;
  final m = members.where((x) => x['userId'] == uid).firstOrNull;
  final String name = (m?['displayName'] ?? m?['email'] ?? '').toString().trim();
  if (name.isNotEmpty) return name;
  if (uid == null || uid.isEmpty) return '-';
  // F33: no name kept and the account is gone.
  if (FinanceMarks.known(uid) == AccountMark.deleted) return 'Deleted account'.tr;
  final int i = ids.indexOf(uid);
  return i < 0 ? "Member".tr : '${"Member".tr} ${i + 1}';
}

/// [build] given the badge of member [uid] (client point 111, F33: green
/// verified, grey not verified, black deleted): their account's Finance
/// KYC, read once per session ([FinanceMarks]; the tontine screen asks for
/// all its members at once). None for the user themself (shown as "You"),
/// without an id, and while unknown.
Widget _withMemberBadge(String? uid, Widget Function(AccountMark mark) build) => FinanceMarkOf(uid: uid, builder: (context, mark) => build(mark));

/// A name with a status chip (who has paid, member statuses).
class _StatusLine extends StatelessWidget {
  final String label;
  final String status;
  final String statusLabel;

  /// [label] names a person: their badge follows it (client point 111, F33).
  final AccountMark labelMark;

  /// A badge under [label].
  final String? note;

  const _StatusLine({required this.label, required this.status, required this.statusLabel, this.labelMark = AccountMark.none, this.note});

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.md),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AccountName(
                    mark: labelMark,
                    size: 14,
                    child: Text(label, style: DsTypography.body.copyWith(color: DsColors.of(context).textPrimary)),
                  ),
                  if (note != null) ...[
                    const DsGap(DsSpace.xxs),
                    DsBadge(label: note!, tone: DsTone.info, small: true, icon: Icons.autorenew_rounded),
                  ],
                ],
              ),
            ),
            const DsGap(DsSpace.sm),
            FinStatusChip(status: status, label: statusLabel),
          ],
        ),
      ),
    );
  }
}

/// A payout position, in the finance tint.
class _Position extends StatelessWidget {
  final Object? value;

  const _Position(this.value);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 28,
      height: 28,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: FinColors.soft(context), shape: BoxShape.circle),
      child: Text('${value ?? '-'}', style: DsTypography.labelSm.copyWith(color: FinColors.brand(context)).tabular),
    );
  }
}

class _Overview extends StatelessWidget {
  final Tontine tontine;
  final List<Map<String, dynamic>> members;
  final TontineConfig? config;

  /// The configuration could not be read (offline...): Retry, not "not available".
  final bool configFailed;
  final VoidCallback onRetryConfig;

  /// F31: the fund of a tontine with a pot.
  final Stream<int?>? fund;

  const _Overview({required this.tontine, required this.members, required this.config, required this.configFailed, required this.onRetryConfig, this.fund});

  @override
  Widget build(BuildContext context) {
    final t = tontine;
    final uid = FinanceService.uid;
    final schedule = t.schedule();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _MyPenalties(tontineId: t.id, owedOnly: true),
        // F31: "Restart of ...", "Restarted as ...", and Restart for the creator of a finished tontine.
        _RestartLinks(tontine: t, members: members),
        if (t.isForming) ...[
          _formingActions(context),
          if (t.hasPot) _PotSummary(tontine: t, cycles: const [], fund: fund),
          TontineAutopaySection(tontine: t, members: members, cycles: const []),
          if (schedule.isNotEmpty) _schedule(context, schedule, const []),
        ] else
          FinReload(
            builder: (context, retry) => StreamBuilder<List<Map<String, dynamic>>>(
              stream: FinanceGroupService.cycles(t.id),
              builder: (context, cSnap) {
                if (cSnap.hasError) return FinState.error("Could not load the cycles.".tr, onRetry: retry);
                if (!cSnap.hasData) return FinState.loading(rows: 2);
                final cycles = cSnap.data!;
                final current = cycles.where((c) => c['number'] == t.currentCycle).firstOrNull;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (current == null)
                      FinNotice("The first cycle starts on the first contribution date.".tr)
                    else
                      _CurrentCycle(tontine: t, cycle: current, members: members, config: config),
                    if (t.hasPot) _PotSummary(tontine: t, cycles: cycles, fund: fund),
                    // F29: the member's automatic payment.
                    TontineAutopaySection(tontine: t, members: members, cycles: cycles),
                    // Members see their payout; admins approve them, a professional
                    // tontine's HR administrator too, who is not a member (F12).
                    if (t.isActive && (t.memberIds.contains(uid) || t.isAdmin(uid))) _PendingPayouts(tontine: t, members: members),
                    if (schedule.isNotEmpty) _schedule(context, schedule, cycles),
                  ],
                );
              },
            ),
          ),
        if (t.isProfessional) _ProfessionalSalaryCard(tontine: t),
        _TontineBlacklistCard(tontine: t),
        FinSection(
          title: "Details".tr,
          divided: true,
          children: [
            FinRow("Type".tr, Tontine.typeLabel(t.type).tr),
            if (t.description.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: DsSpace.md),
                child: Text(t.description, style: DsTypography.body.copyWith(color: DsColors.of(context).textPrimary)),
              ),
            FinRow("Who receives the pot first".tr, _orderLabel(t.payoutOrderMethod).tr),
            if (t.startDate != null) FinRow("First contribution date".tr, _date(t.startDate)),
            FinRow("Spideli commission".tr, _commissionText(t.commissionPercent)),
            if (t.penaltyTerms case final p?) ...[
              FinRow("Penalty for a late contribution".tr, FinanceMoney.format(p.amount, p.currency)),
              _quiet(context, _penaltyNotice(p)),
            ],
          ],
        ),
        if (t.rules.isNotEmpty)
          FinSection(
            title: "Rules".tr,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: DsSpace.sm),
                child: Text(t.rules, style: DsTypography.body.copyWith(color: DsColors.of(context).textPrimary)),
              ),
            ],
          ),
      ],
    );
  }

  String? _beneficiaryAt(int position) {
    final m = members.where((x) => x['status'] == 'active' && x['payoutPosition'] == position).toList();
    return m.isEmpty ? null : m.first['userId']?.toString();
  }

  /// F31: who receives in cycle [i] (0-based) of a tontine with a pot: the
  /// cycle's own list once started; before, how many the plan pays.
  String _potBeneficiaries(int i, List<Map<String, dynamic>> cycles) {
    final t = tontine;
    final c = cycles.where((c) => c['number'] == i + 1).firstOrNull;
    if (c != null) return [for (final uid in TontineWrites.beneficiariesOf(c)) _nameOf(members, uid, t.memberIds)].join(', ');
    final counts = TontinePlan.counts(math.max(t.memberIds.length, t.durationCycles), t.durationCycles);
    return i < counts.length ? FinanceUi.count(counts[i], "member", "members") : '-';
  }

  /// One cycle per member (F31: per cycle of the duration): where the
  /// rotation is, then who receives the pot when, and what became of each
  /// cycle opened at the start ([cycles]).
  Widget _schedule(BuildContext context, List<DateTime> schedule, List<Map<String, dynamic>> cycles) {
    final t = tontine;
    final int n = schedule.length;
    final bool started = !t.isForming;
    final int current = t.status == 'completed' ? n - 1 : (t.currentCycle - 1).clamp(0, n - 1).toInt();
    String beneficiary(int i) => t.hasPot ? _potBeneficiaries(i, cycles) : _nameOf(members, _beneficiaryAt(i + 1), t.memberIds);
    String? cycleStatus(int i) {
      final c = cycles.where((c) => c['number'] == i + 1).firstOrNull;
      return c == null ? null : GroupLabels.cycle(c['status']?.toString()).tr;
    }

    return FinSection(
      // The noun ("Échéancier"), not the verb "Schedule" (Planifier).
      title: "fin_schedule".tr,
      divided: true,
      children: [
        if (started)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: DsSpace.md),
            child: FinTrack(
              steps: [for (int i = 0; i < n; i++) '${"Cycle".tr} ${i + 1} · ${beneficiary(i)}'],
              current: current,
              ended: t.status == 'suspended',
              endedLabel: Tontine.statusLabel(t.status).tr,
            ),
          ),
        for (final (i, d) in schedule.indexed)
          _withMemberBadge(
            t.hasPot ? null : _beneficiaryAt(i + 1),
            (mark) => FinRow('${"Cycle".tr} ${i + 1} · ${_date(d)}', beneficiary(i),
                sub: cycleStatus(i), strong: t.isActive && i == current, trailing: financeBadge(mark)),
          ),
      ],
    );
  }

  Widget _formingActions(BuildContext context) {
    final t = tontine;
    final uid = FinanceService.uid;
    final cfg = config;
    final order = (members.where((m) => m['status'] == 'active' && m['payoutPosition'] != null).toList()
          ..sort((a, b) => (a['payoutPosition'] as num).compareTo(b['payoutPosition'] as num)))
        .map((m) => m['userId'].toString())
        .toList();
    final String? blocker = cfg == null ? null : TontineActions.startBlocker(t, uid, cfg, order);
    return FinSection(
      title: "Getting ready".tr,
      top: DsSpace.lg,
      padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.lg),
      children: [
        Text(
          "Invite the members. The tontine starts when an administrator starts it; contributions are collected from then on.".tr,
          style: DsTypography.body.copyWith(color: DsColors.of(context).textSecondary),
        ),
        const DsGap(DsSpace.md),
        FinProgress(
          value: t.membersLimit <= 0 ? 0 : t.memberIds.length / t.membersLimit,
          label: "Members".tr,
          trailing: '${t.memberIds.length}/${t.membersLimit}',
        ),
        if (t.isAdmin(uid)) ...[
          if (cfg == null && configFailed)
            FinNotice("Could not load the tontine settings.".tr, tone: DsTone.danger, actionLabel: "Try again".tr, onAction: onRetryConfig)
          else if (blocker != null)
            FinNotice(
                blocker.trParams({
                  'n': '${blocker == TontinePlan.allMembersNeeded ? t.membersLimit : t.durationCycles}',
                  'most': '${TontinePlan.maxPerCycle}',
                  ...FinanceGroupService.multipleParams(t.membersLimit, maxCycles: cfg?.potMaxCycles),
                }),
                tone: DsTone.warning),
          // Client point 69: the only administrator receives several times; Spideli approves each.
          if (t.repeatsTurns && t.adminIds.length <= 1 && t.memberIds.contains(uid)) FinNotice(TontinePlan.soleAdminTurns.trParams({'k': '${t.turnsEach}'})),
          const DsGap(DsSpace.md),
          DsButton.primary(
            label: "Start the tontine".tr,
            icon: Icons.play_arrow_rounded,
            expand: true,
            onPressed: cfg == null || blocker != null
                ? null
                : () async {
                    final ok = await finConfirm(
                      title: "Start the tontine?".tr,
                      message: [
                        "Members, amount and payout order are then fixed for every cycle.".tr,
                        // F31 (spec 8.2): the amounts were agreed for these members.
                        if (t.hasPot) "Nobody can leave or be removed once it has started.".tr,
                        // Client point 69: the same payout order every round.
                        if (t.repeatsTurns) TontinePlan.turnsText.trParams({'k': '${t.turnsEach}'}),
                      ].join('\n\n'),
                      lines: [
                        if (t.hasPot) ("Duration".tr, FinanceUi.count(t.durationCycles, "cycle", "cycles")),
                        ("Amount per member, per cycle".tr, FinanceMoney.format(t.contributionAmount, t.currency)),
                        ("Frequency".tr, Frequency.label(t.frequency).tr),
                        ("Members".tr, '${t.memberIds.length}'),
                      ],
                      total: ((t.hasPot ? "Pot" : "Pot per cycle").tr, FinanceMoney.format(t.potPerCycle, t.currency)),
                      confirmLabel: "Start".tr,
                    );
                    if (ok) await FinanceUi.run(() => FinanceGroupService.start(t.id), success: "The tontine has started", refusal: _refusal);
                  },
          ),
        ],
        // F32: its creator may still change it or delete it, until it starts.
        if (t.editableBy(uid)) ...[
          const DsGap(DsSpace.sm),
          Row(
            children: [
              Expanded(
                child: DsButton.secondary(
                  label: "Modify".tr,
                  icon: Icons.edit_outlined,
                  expand: true,
                  onPressed: () => _modify(t),
                ),
              ),
              const DsGap(DsSpace.sm),
              Expanded(
                child: DsButton.ghost(
                  label: "Delete".tr,
                  icon: Icons.delete_outline_rounded,
                  expand: true,
                  color: DsColors.of(context).dangerStrong,
                  onPressed: () => _delete(t),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  /// F32: the creation screen filled in, with the settings of the tontine's own region.
  Future<void> _modify(Tontine t) async {
    TontineConfig? cfg;
    if (!await FinanceUi.run(() async => cfg = await FinanceGroupService.tontineConfig(regionId: t.regionId.isEmpty ? null : t.regionId), read: true)) return;
    final c = cfg;
    if (c == null) {
      FinanceUi.showError(const FinanceException('service_unavailable'));
      return;
    }
    await Get.to(() => TontineFormScreen(config: c, modify: t, previousMembers: members));
  }

  /// F32: deleted after a confirmation, with an optional reason.
  Future<void> _delete(Tontine t) async {
    final String? reason = await finSheet<String>(title: "Delete this tontine?".tr, child: const _DeleteSheet());
    if (reason == null) return;
    await FinanceUi.run(() => FinanceGroupService.cancelTontine(t.id, reason: reason), success: "Tontine deleted", refusal: _refusal);
  }
}

/// The current cycle, transparent to every member: beneficiary, collected
/// vs expected, and who has paid.
class _CurrentCycle extends StatelessWidget {
  final Tontine tontine;
  final Map<String, dynamic> cycle;
  final List<Map<String, dynamic>> members;
  final TontineConfig? config;

  const _CurrentCycle({required this.tontine, required this.cycle, required this.members, required this.config});

  Future<void> _pay(BuildContext context, String cycleId) async {
    final t = tontine;
    final int amount = t.contributionAmount;
    final String route = Get.currentRoute;
    final int mark = TransactionGuard.mark();
    bool paid = false;
    await FinancePaySheet.show(
      context,
      title: '${t.name} · ${"Cycle".tr} ${cycle['number']}',
      amount: amount,
      currency: t.currency,
      intent: 'tontine.contribute:${FinanceService.uid}/$cycleId',
      methods: config?.paymentMethods ?? const ['wallet'],
      // F17: a pocket of the wallet can pay too.
      pockets: true,
      // One contribution per cycle and member (`{cycleId}_{uid}`): a retry finds it instead of paying twice.
      submit: (FinanceFunding funding) async {
        final reply = await FinanceGroupService.contributeToTontine(t.id, cycleId, funding);
        paid = true;
        return reply;
      },
    );
    // F29: the next ones can be paid automatically (proposed once).
    if (paid && !TransactionGuard.leftSince(mark)) await TontineAutopayOffer.show(t.id, route: route);
  }

  @override
  Widget build(BuildContext context) {
    final t = tontine;
    final c = DsColors.of(context);
    final String cycleId = cycle['id'].toString();
    final DateTime? due = FinanceGroupService.toDate(cycle['dueDate']);
    final String me = FinanceService.uid;
    return FinReload(
      builder: (context, retry) => StreamBuilder<List<Map<String, dynamic>>>(
        stream: FinanceGroupService.cycleContributions(t.id, cycleId),
        builder: (context, snap) {
          if (snap.hasError) return FinState.error("Could not load the contributions of this cycle.".tr, onRetry: retry);
          // Nobody's status (the user's included) is known until the contributions are read.
          if (!snap.hasData) return FinState.loading(rows: 3);
          final contributions = snap.data!;
          final summary = CycleSummary.of(contributions, t.memberIds, t.contributionAmount, due, DateTime.now());
          final String mine = summary.statusByMember[me] ?? 'pending';
          final bool inProgress = mine != 'paid' && contributions.any((x) => x['userId'] == me && TontineWrites.contributionStarted(x));
          final bool canPay = cycle['status'] == 'collecting' && t.memberIds.contains(me) && mine != 'paid';
          // F29: paid by the daily job.
          final automatic = {for (final x in contributions) if (x['autopay'] == true && x['status'] == 'paid') x['userId']};
          final int processing = summary.statusByMember.values.where((s) => s == 'processing').length;
          final double collected = summary.expected == 0 ? 0 : (summary.collected / summary.expected).clamp(0, 1).toDouble();
          final counts = [
            "@paid of @total members have paid".trParams({'paid': '${summary.paid}', 'total': '${t.memberIds.length}'}),
            if (processing > 0) "Being confirmed: @n".trParams({'n': '$processing'}),
            if (summary.pending > 0) "Not paid yet: @n".trParams({'n': '${summary.pending}'}),
            if (summary.overdue > 0) "Overdue: @n".trParams({'n': '${summary.overdue}'}),
          ];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FinSection(
                title: '${"Cycle".tr} ${cycle['number']}',
                top: DsSpace.lg,
                divided: true,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: DsSpace.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: t.hasPot
                                    ? [
                                        // F31: the beneficiaries of the cycle, with their payouts below.
                                        Text(
                                          TontineWrites.beneficiariesOf(cycle).length == 1
                                              ? "1 member receives this cycle".tr
                                              : "@n members receive this cycle".trParams({'n': '${TontineWrites.beneficiariesOf(cycle).length}'}),
                                          style: DsTypography.titleSm.copyWith(color: c.textPrimary),
                                        ),
                                      ]
                                    : [
                                  Text("Receives the pot".tr, style: DsTypography.caption.copyWith(color: c.textSecondary)),
                                  const DsGap(DsSpace.xxs),
                                  _withMemberBadge(
                                    cycle['beneficiaryUserId']?.toString(),
                                    (mark) => AccountName(
                                      mark: mark,
                                      child: Text(_nameOf(members, cycle['beneficiaryUserId']?.toString(), t.memberIds), style: DsTypography.titleSm.copyWith(color: c.textPrimary)),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const DsGap(DsSpace.sm),
                            FinStatusChip(status: _st(cycle['status']?.toString()), label: GroupLabels.cycle(cycle['status']?.toString()).tr, icon: true),
                          ],
                        ),
                        if (t.hasPot) _CycleBeneficiaries(tontine: t, cycle: cycle, members: members),
                        const DsGap(DsSpace.lg),
                        FinProgress(
                          value: collected,
                          label: '${"Collected".tr} ${ltr('${FinanceMoney.format(summary.collected, t.currency)} / ${FinanceMoney.format(summary.expected, t.currency)}')}',
                        ),
                        const DsGap(DsSpace.xs),
                        Text(counts.join(' · '), style: DsTypography.caption.copyWith(color: c.textSecondary)),
                      ],
                    ),
                  ),
                  FinRow("Due date".tr, _date(due)),
                  if (canPay && inProgress)
                    Padding(
                      padding: const EdgeInsets.only(bottom: DsSpace.md),
                      child: FinNotice("Your payment is being confirmed. This page updates as soon as it is.".tr, title: "Payment in progress".tr),
                    )
                  else if (canPay)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: DsSpace.md),
                      child: FinanceKycGate(
                        builder: (context, verified) => DsButton.primary(
                          label: "${"Pay my contribution".tr} ${FinanceMoney.format(t.contributionAmount, t.currency)}",
                          icon: Icons.payments_outlined,
                          expand: true,
                          onPressed: !verified ? null : () => _pay(context, cycleId),
                        ),
                      ),
                    ),
                ],
              ),
              FinSection(
                title: "Contributions".tr,
                divided: true,
                children: [
                  for (final uid in t.memberIds)
                    _withMemberBadge(
                      uid,
                      (mark) => _StatusLine(
                        label: _nameOf(members, uid, t.memberIds),
                        labelMark: mark,
                        status: _st(summary.statusByMember[uid]),
                        statusLabel: GroupLabels.contribution(summary.statusByMember[uid]).tr,
                        note: automatic.contains(uid) ? "Automatic".tr : null,
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// F31: a tontine with a pot: pot, duration, the cycle it is at, the fund
/// (the pot account, which every member may read: spec 8.3) and the cycle
/// in which the user receives.
class _PotSummary extends StatelessWidget {
  final Tontine tontine;
  final List<Map<String, dynamic>> cycles;
  final Stream<int?>? fund;

  const _PotSummary({required this.tontine, required this.cycles, required this.fund});

  @override
  Widget build(BuildContext context) {
    final t = tontine;
    final String me = FinanceService.uid;
    // Client point 69: every cycle that pays the member (several when fewer members than cycles).
    final List<int> mine = [
      for (final c in cycles)
        if (TontineWrites.beneficiariesOf(c).contains(me)) FinanceSummary.intOf(c['number']),
    ]..sort();
    return StreamBuilder<int?>(
      stream: fund,
      builder: (context, snap) => FinSection(
        title: "Pot and duration".tr,
        divided: true,
        children: [
          FinRow("Pot".tr, FinanceMoney.format(t.potAmount, t.currency), strong: true),
          FinRow("Duration".tr, FinanceUi.count(t.durationCycles, "cycle", "cycles"),
              sub: t.repeatsTurns ? TontinePlan.turnsText.trParams({'k': '${t.turnsEach}'}) : null),
          FinRow("Amount per member, per cycle".tr, FinanceMoney.format(t.contributionAmount, t.currency)),
          if (!t.isForming) ...[
            FinRow("Cycle".tr, "@k of @n".trParams({'k': '${t.currentCycle}', 'n': '${t.durationCycles}'})),
            FinRow("Fund".tr, snap.data == null ? '-' : FinanceMoney.format(snap.data!, t.currency), sub: "What the pot holds now".tr),
          ],
          if (mine.length == 1) FinRow("You receive in cycle @k".trParams({'k': '${mine.single}'}), FinanceMoney.format(t.potAmount, t.currency), strong: true),
          if (mine.length > 1) FinRow("You receive in cycles @list".trParams({'list': mine.join(', ')}), FinanceMoney.format(t.potAmount, t.currency), strong: true),
        ],
      ),
    );
  }
}

/// F31: the members who receive [cycle] and whether each has been paid.
class _CycleBeneficiaries extends StatelessWidget {
  final Tontine tontine;
  final Map<String, dynamic> cycle;
  final List<Map<String, dynamic>> members;

  const _CycleBeneficiaries({required this.tontine, required this.cycle, required this.members});

  @override
  Widget build(BuildContext context) {
    final t = tontine;
    final String cycleId = cycle['id'].toString();
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: FinanceGroupService.payouts(t.id),
      builder: (context, snap) {
        final byId = {for (final p in snap.data ?? const <Map<String, dynamic>>[]) p['id']: p};
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final uid in TontineWrites.beneficiariesOf(cycle))
              if (byId[TontineWrites.potPayoutId(cycleId, uid)]?['status']?.toString() case final String? status)
                _withMemberBadge(
                  uid,
                  (mark) => _StatusLine(
                    label: _nameOf(members, uid, t.memberIds),
                    labelMark: mark,
                    // No payout yet: the cycle still collects.
                    status: _st(status ?? 'upcoming'),
                    statusLabel: status == null ? GroupLabels.cycle(cycle['status']?.toString()).tr : GroupLabels.payout(status).tr,
                  ),
                ),
          ],
        );
      },
    );
  }
}

/// F31 (spec 5.6): "Restart of ..." and "Restarted as ...", and "Restart
/// this tontine" for the creator of a finished one, where its region offers
/// it and nothing restarted it yet.
class _RestartLinks extends StatefulWidget {
  final Tontine tontine;
  final List<Map<String, dynamic>> members;

  const _RestartLinks({required this.tontine, required this.members});

  @override
  State<_RestartLinks> createState() => _RestartLinksState();
}

class _RestartLinksState extends State<_RestartLinks> {
  Future<Tontine?>? _previous;
  Stream<Tontine?>? _next;
  Future<TontineConfig?>? _config;
  String _loaded = '';

  /// Opened once per tontine and status (a tontine that completes gains its restart link).
  void _load() {
    final t = widget.tontine;
    final String key = '${t.id}/${t.status}';
    if (key == _loaded) return;
    _loaded = key;
    final String? previous = t.previousTontineId;
    _previous = previous == null ? null : FinanceGroupService.previousOf(previous).catchError((Object _) => null);
    _next = t.isCompleted ? FinanceGroupService.restartOf(t.id) : null;
    // The settings of the tontine's own region, as a restart uses them.
    _config = t.isCompleted && t.isCreator(FinanceService.uid)
        ? FinanceGroupService.tontineConfig(regionId: t.regionId.isEmpty ? null : t.regionId).catchError((Object _) => null)
        : null;
  }

  @override
  Widget build(BuildContext context) {
    _load();
    final t = widget.tontine;
    final previous = _previous, next = _next;
    if (previous == null && next == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (previous != null)
          FutureBuilder<Tontine?>(
            future: previous,
            builder: (context, snap) {
              final p = snap.data;
              return FinListTile(
                icon: Icons.history_rounded,
                title: "Restart of @name".trParams({'name': p?.name ?? "a finished tontine".tr}),
                chevron: p != null,
                onTap: p == null ? null : () => Get.to(() => TontineScreen(tontineId: p.id), preventDuplicates: false),
              );
            },
          ),
        if (next != null)
          StreamBuilder<Tontine?>(
            stream: next,
            builder: (context, snap) {
              final n = snap.data;
              if (n != null) {
                return FinListTile(
                  icon: Icons.restart_alt_rounded,
                  iconTone: DsTone.brand,
                  title: "Restarted as @name".trParams({'name': n.name}),
                  status: _st(n.status),
                  statusLabel: Tontine.statusLabel(n.status).tr,
                  chevron: true,
                  onTap: () => Get.to(() => TontineScreen(tontineId: n.id), preventDuplicates: false),
                );
              }
              // Not known yet, or not readable: nothing is offered.
              if (snap.connectionState != ConnectionState.active || snap.hasError) return const SizedBox.shrink();
              return FutureBuilder<TontineConfig?>(
                future: _config,
                builder: (context, c) {
                  final cfg = c.data;
                  if (cfg == null || !TontineRestart.offered(t, FinanceService.uid, cfg, restarted: false)) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: DsSpace.lg),
                    child: DsButton.primary(
                      label: "Restart this tontine".tr,
                      icon: Icons.restart_alt_rounded,
                      expand: true,
                      // F36: a restart, refused while tontines are switched off in its region.
                      onPressed: () => FinanceServiceSwitch.openNew(FinanceModules.tontines, () => TontineFormScreen(config: cfg, restartOf: t, previousMembers: widget.members),
                          regionId: t.regionId),
                    ),
                  );
                },
              );
            },
          ),
      ],
    );
  }
}

/// The user's late contribution penalties (F23): all of them, or those of one
/// tontine ([tontineId]), or only those still owed ([owedOnly]). An owed one
/// is paid here from the Finance wallet, also after its cycle or tontine has
/// ended. Nothing when there is none.
class _MyPenalties extends StatefulWidget {
  final String? tontineId;
  final bool owedOnly;

  const _MyPenalties({this.tontineId, this.owedOnly = false});

  @override
  State<_MyPenalties> createState() => _MyPenaltiesState();
}

class _MyPenaltiesState extends State<_MyPenalties> {
  late Stream<List<TontinePenalty>> _penalties = FinanceGroupService.myPenalties(widget.tontineId);

  /// F31: penalties being paid one after the other (one tap).
  bool _paying = false;

  /// F31: the penalties of one late contribution shared between the cycle's
  /// beneficiaries, paid one after the other (each its own payment); stops
  /// at the first that fails and says what was paid.
  Future<void> _payAll(List<TontinePenalty> g) async {
    if (_paying) return;
    _paying = true;
    try {
      final String cur = g.first.currency;
      String to(TontinePenalty p) =>
          "To @name".trParams({'name': financeNameOf(FinancePeople.cachedName(p.beneficiaryUserId), FinanceMarks.known(p.beneficiaryUserId) ?? AccountMark.none, "Member".tr)});
      // F33: still owed to a deleted account: said first, then paid if the user goes on.
      if (!await financeGoOnIfDeleted([for (final p in g) p.beneficiaryUserId], message: _penaltyToDeleted.tr, confirmLabel: "Pay".tr)) return;
      final ok = await finConfirm(
        title: "Pay these penalties?".tr,
        message: "They are paid one after the other from your Finance wallet, each to the member it is owed to.".tr,
        lines: [for (final p in g) (to(p), FinanceMoney.format(p.amount, cur))],
        total: ("Total".tr, FinanceMoney.format(g.fold<int>(0, (a, p) => a + p.amount), cur)),
        confirmLabel: "Pay".tr,
      );
      if (!ok) return;
      final int mark = TransactionGuard.mark();
      ShowToastDialog.showLoader("Please wait...".tr);
      final r = await FinanceGroupService.payPenaltiesInTurn([for (final p in g) p.id]);
      if (TransactionGuard.leftSince(mark)) return;
      ShowToastDialog.closeLoader();
      final Object? error = r.error;
      if (error == null) {
        ShowToastDialog.showToast("Penalties paid".tr);
        return;
      }
      if (TransactionGuard.failureOf(error) == TransactionFailure.busy) return;
      final String why = (TransactionGuard.messageOf(error) ?? _refusal(error)).tr;
      final List<String> paid = [for (final p in g) if (r.paid.contains(p.id)) '${to(p)}: ${FinanceMoney.format(p.amount, cur)}'];
      await Get.dialog<void>(AlertDialog(
        content: Text([
          if (paid.isNotEmpty) "Paid: @list".trParams({'list': paid.join(', ')}),
          "Not paid: @n".trParams({'n': '${g.length - r.paid.length}'}),
          why,
        ].join('\n\n')),
        actions: [TextButton(onPressed: () => Get.back(), child: Text("OK".tr))],
      ));
    } finally {
      _paying = false;
    }
  }

  /// F31: one late contribution's penalties, owed to several beneficiaries.
  Widget _group(List<TontinePenalty> g, bool canPay) {
    final first = g.first;
    final bool inTontine = widget.tontineId != null;
    final String cycle = '${"Cycle".tr} ${first.cycleNumber}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FinListTile(
          icon: Icons.event_busy_outlined,
          iconTone: DsTone.warning,
          title: inTontine || first.tontineName.isEmpty ? cycle : first.tontineName,
          subtitle: [
            if (!inTontine && first.tontineName.isNotEmpty) cycle,
            "Shared between @n members".trParams({'n': '${g.length}'}),
            if (first.dueDate != null) '${"Due date".tr}: ${_date(first.dueDate)}',
          ].join(' · '),
          amount: FinanceMoney.format(g.fold<int>(0, (a, p) => a + p.amount), first.currency),
          status: first.chip,
          statusLabel: GroupLabels.penalty(first.status).tr,
          onTap: inTontine || first.tontineId.isEmpty ? null : () => Get.to(() => TontineScreen(tontineId: first.tontineId)),
        ),
        for (final p in g)
          FinancePersonName(
            uid: p.beneficiaryUserId,
            builder: (context, name, mark) => FinRow(
              "To @name".trParams({'name': financeNameOf(name, mark, "Member".tr)}),
              FinanceMoney.format(p.amount, p.currency),
              trailing: financeBadge(mark),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(bottom: DsSpace.md),
          child: DsButton.primary(
            label: "Pay penalty".tr,
            icon: Icons.payments_outlined,
            expand: true,
            onPressed: canPay ? () => _payAll(g) : null,
          ),
        ),
      ],
    );
  }

  /// F33: what is said before paying a penalty owed to a deleted account.
  static const String _penaltyToDeleted = "This penalty goes to a deleted account's Finance wallet. Pay anyway?";

  Future<void> _pay(TontinePenalty p) async {
    // F33: still owed to a deleted account: said first, then paid if the user goes on.
    if (!await financeGoOnIfDeleted([p.beneficiaryUserId], message: _penaltyToDeleted.tr, confirmLabel: "Pay".tr) || !mounted) return;
    await FinancePaySheet.show(
      context,
      title: '${p.tontineName} · ${"Tontine penalty".tr}',
      amount: p.amount,
      currency: p.currency,
      // The Finance wallet only: no gateway, no pocket.
      methods: const ['wallet'],
      doneTitle: "Penalty paid".tr,
      doneMessage: "The whole penalty was sent to the member who receives this cycle.".tr,
      // One payment per penalty: a retry finds it instead of paying twice.
      submit: (_) => FinanceGroupService.payPenalty(p.id),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<TontinePenalty>>(
      stream: _penalties,
      builder: (context, snap) {
        if (snap.hasError) {
          return FinNotice(
            "Could not load your penalties.".tr,
            tone: DsTone.danger,
            actionLabel: "Try again".tr,
            onAction: () => setState(() => _penalties = FinanceGroupService.myPenalties(widget.tontineId)),
          );
        }
        final list = [
          for (final p in snap.data ?? const <TontinePenalty>[])
            if (!widget.owedOnly || p.isOwed) p,
        ];
        if (list.isEmpty) return const SizedBox.shrink();
        Widget section(bool canPay) => FinSection(
              title: "Late contribution penalties".tr,
              top: widget.tontineId == null ? FinSpace.section : DsSpace.lg,
              divided: true,
              children: [for (final g in TontinePenalty.grouped(list)) g.length == 1 ? _row(g.single, canPay) : _group(g, canPay)],
            );
        // Paying needs a verified identity, as a contribution does.
        return list.any((p) => p.isOwed) ? FinanceKycGate(builder: (context, verified) => section(verified)) : section(false);
      },
    );
  }

  Widget _row(TontinePenalty p, bool canPay) {
    final c = DsColors.of(context);
    final bool inTontine = widget.tontineId != null;
    final String cycle = '${"Cycle".tr} ${p.cycleNumber}';
    return FinancePersonName(
      uid: p.beneficiaryUserId,
      builder: (context, name, mark) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FinListTile(
            icon: Icons.event_busy_outlined,
            iconTone: p.isOwed ? DsTone.warning : DsTone.neutral,
            title: inTontine || p.tontineName.isEmpty ? cycle : p.tontineName,
            subtitleBadge: ("To @name".trParams({'name': financeNameOf(name, mark, '')}), mark),
            subtitle: [
              if (!inTontine && p.tontineName.isNotEmpty) cycle,
              if (financeNameOf(name, mark, '').isNotEmpty) "To @name".trParams({'name': financeNameOf(name, mark, '')}),
              if (p.dueDate != null) '${"Due date".tr}: ${_date(p.dueDate)}',
              if (p.reference.isNotEmpty) ltrRef(p.reference),
            ].join(' · '),
            amount: FinanceMoney.format(p.amount, p.currency),
            status: p.chip,
            statusLabel: GroupLabels.penalty(p.status).tr,
            onTap: inTontine || p.tontineId.isEmpty ? null : () => Get.to(() => TontineScreen(tontineId: p.tontineId)),
          ),
          if (p.isWaived && p.waivedReason.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: DsSpace.md),
              child: Text('${"Reason".tr}: ${p.waivedReason}', style: DsTypography.caption.copyWith(color: c.textSecondary)),
            ),
          // F33: still payable when the account it is owed to was deleted (a warning first).
          if (p.isOwed)
            Padding(
              padding: const EdgeInsets.only(bottom: DsSpace.md),
              child: DsButton.primary(
                label: "Pay penalty".tr,
                icon: Icons.payments_outlined,
                expand: true,
                onPressed: canPay ? () => _pay(p) : null,
              ),
            ),
        ],
      ),
    );
  }
}

/// Admins approve each payout; the approval pays the beneficiary's wallet
/// from the pot. Nobody approves their own payout: another admin does, or
/// Spideli when the beneficiary is the only admin.
class _PendingPayouts extends StatelessWidget {
  final Tontine tontine;
  final List<Map<String, dynamic>> members;

  const _PendingPayouts({required this.tontine, required this.members});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: FinanceGroupService.payouts(tontine.id),
      builder: (context, snap) {
        final String me = FinanceService.uid;
        final bool admin = tontine.isAdmin(me);
        // An admin sees every payout awaiting approval; a member only their own.
        final pending = (snap.data ?? const []).where((p) => p['status'] == 'pending_approval' && (admin || p['beneficiaryUserId'] == me)).toList();
        if (pending.isEmpty) return const SizedBox.shrink();
        return FinSection(
          title: (admin ? "Payouts to approve" : "Your payout").tr,
          divided: true,
          children: [for (final p in pending) _approval(context, p)],
        );
      },
    );
  }

  Widget _approval(BuildContext context, Map<String, dynamic> p) {
    final String name = _nameOf(members, p['beneficiaryUserId']?.toString(), tontine.memberIds);
    // Awaiting approval, the amount is what the cycle collected; Spideli's
    // commission comes off it at the payout (F21).
    final split = TontineCommission.ofPayout(p, tontine.commissionPercent);
    final String amount = FinanceMoney.format(split.gross, tontine.currency);
    final String commission = FinanceMoney.format(split.commission, tontine.currency);
    final String received = FinanceMoney.format(split.paid, tontine.currency);
    final String cycle = '${p['cycleNumber'] ?? '-'}';
    final bool own = p['beneficiaryUserId'] == FinanceService.uid;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _withMemberBadge(
          p['beneficiaryUserId']?.toString(),
          (mark) => FinListTile(
            icon: Icons.north_east_rounded,
            iconTone: DsTone.warning,
            title: name,
            titleMark: mark,
            subtitle: [
              '${"Cycle".tr} $cycle',
              if (split.commission > 0) "@amount commission".trParams({'amount': commission}),
            ].join(' · '),
            amount: split.commission > 0 ? received : amount,
          ),
        ),
        if (own)
          Padding(
            padding: const EdgeInsets.only(bottom: DsSpace.md),
            child: FinNotice(
              (!tontine.isAdmin(FinanceService.uid)
                      ? "An administrator of the tontine approves your payout. The pot is paid to your wallet once they have."
                      : TontineWrites.waitsForSpideli(tontine, p)
                      ? "You are the only administrator: Spideli approves your own payout. The pot is paid to your wallet once it has."
                      : "Another administrator approves your own payout. The pot is paid to your wallet once they have.")
                  .tr,
              title: "Waiting for approval".tr,
            ),
          )
        else
          Padding(
          padding: const EdgeInsets.only(bottom: DsSpace.sm),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              DsButton.tonal(
                label: "Approve".tr,
                icon: Icons.check_rounded,
                size: DsButtonSize.sm,
                onPressed: () async {
                  // Releasing a payout cannot be taken back: confirm the figures first.
                  final ok = await finConfirm(
                    title: "Approve this payout?".tr,
                    lines: [
                      ("Receives the pot".tr, name),
                      ("Cycle".tr, cycle),
                      if (split.commission > 0) ...[
                        ((tontine.hasPot ? "Pot" : "Total collected").tr, amount),
                        ('${"Spideli commission".tr} (${ltr(TontineCommission.label(tontine.commissionPercent))} %)', commission),
                      ],
                    ],
                    total: ((split.commission > 0 ? "Amount received" : "Amount").tr, split.commission > 0 ? received : amount),
                    confirmLabel: "Approve".tr,
                  );
                  if (!ok) return;
                  // F33: the tontine keeps running (only an approval opens the next
                  // cycle): a deleted beneficiary is said first, then approved anyway.
                  if (!await financeGoOnIfDeleted(
                    [p['beneficiaryUserId']?.toString()],
                    message: "This member's account was deleted. The payout still goes to their Finance wallet, which is kept in the records. Approve anyway?".tr,
                    confirmLabel: "Approve".tr,
                  )) {
                    return;
                  }
                  await FinanceUi.run(() => FinanceGroupService.approvePayout(p['id'].toString()), success: "Payout approved");
                },
              ),
            ],
          ),
          ),
      ],
    );
  }
}

/// Members and payout order. While the tontine is forming its admin drags
/// members (by the handle, or a long press on the row) into the payout
/// order; the unsaved order lives in [TontineScreen] so it survives a tab
/// switch.
class _Members extends StatelessWidget {
  final Tontine tontine;
  final List<Map<String, dynamic>> members;
  final List<String>? order;
  final ValueChanged<List<String>?> onOrderChanged;

  const _Members({required this.tontine, required this.members, required this.order, required this.onOrderChanged});

  /// The name of the member [id], and whether they are an administrator
  /// (`adminIds`, the list every permission is checked against).
  Widget _nameAndRole(BuildContext context, String id) {
    final c = DsColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _withMemberBadge(
          id,
          (mark) => AccountName(
            mark: mark,
            size: 14,
            child: Text(_nameOf(members, id, tontine.memberIds), style: DsTypography.bodyStrong.copyWith(color: c.textPrimary)),
          ),
        ),
        if (tontine.isAdmin(id)) Text("Administrator".tr, style: DsTypography.caption.copyWith(color: c.textSecondary)),
      ],
    );
  }

  /// F23: the tontine's creator makes an active member an administrator, or
  /// removes that role; nobody else sees it.
  Widget? _adminButton(BuildContext context, String id) {
    final t = tontine;
    final bool admin = t.isAdmin(id);
    if (TontineWrites.adminBlocker(t, FinanceService.uid, id, !admin, members) != null) return null;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: DsButton.ghost(
        label: (admin ? "Remove administrator" : "Make administrator").tr,
        icon: admin ? Icons.remove_moderator_outlined : Icons.add_moderator_outlined,
        size: DsButtonSize.sm,
        onPressed: () async {
          final String name = _nameOf(members, id, t.memberIds);
          final ok = await finConfirm(
            title: (admin ? "Remove @name as an administrator?" : "Make @name an administrator?").trParams({'name': name}),
            message: (admin
                    ? "They stay a member of the tontine."
                    : "An administrator can invite members, start the tontine, set the payout order and approve payouts. Only you can change the administrators.")
                .tr,
            confirmLabel: (admin ? "Remove administrator" : "Make administrator").tr,
            cancelLabel: "Not now".tr,
            destructive: admin,
          );
          if (ok) {
            await FinanceUi.run(() => FinanceGroupService.setAdministrator(t.id, id, !admin), success: admin ? "Administrator removed" : "Administrator added");
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = DsColors.of(context);
    final t = tontine;
    final uid = FinanceService.uid;
    // A professional tontine's HR administrator is not in the payout order (F12).
    final active = TontineActions.contributing(t, members);
    final staff = TontineActions.staff(t, members);
    final others = members.where((m) => m['status'] != 'active').toList();
    final bool editOrder = t.isAdmin(uid) && t.isForming && t.payoutOrderMethod == 'fixed';
    final saved = active.map((m) => m['userId'].toString()).toList();
    // A member who joined has no position yet: the order must be saved once.
    final bool incomplete = active.any((m) => m['payoutPosition'] is! num);
    // A draft made before someone joined or left no longer matches: start again from the saved order.
    final draft = order;
    final bool draftValid = draft != null && draft.length == saved.length && saved.every(draft.contains);
    final current = draftValid ? draft : saved;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (TontineActions.canInvite(t, uid, TontineActions.seatsTaken(t, members)))
          Padding(
            padding: const EdgeInsets.only(top: DsSpace.lg),
            child: DsButton.secondary(
              label: "Invite a member".tr,
              icon: Icons.person_add_alt_outlined,
              expand: true,
              onPressed: () async {
                // F36: inviting, refused while tontines are switched off in its region.
                if (!await FinanceUi.serviceOn(FinanceModules.tontines, regionId: t.regionId) || !context.mounted) return;
                final email = await askInviteEmail(context);
                if (email != null) await runInvite(() => FinanceGroupService.invite(t.id, email), success: "Invitation sent");
              },
            ),
          ),
        // Nobody has joined yet (a professional tontine's HR administrator is not in it).
        if (active.isNotEmpty)
          FinSection(
            title: (editOrder ? "Payout order (drag to change)" : "Members and payout order").tr,
            top: DsSpace.lg,
            divided: !editOrder,
            children: [
              if (editOrder)
                // Scrolls by itself (and while dragging) when the members do not fit.
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
                  child: ReorderableListView(
                    primary: false,
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    buildDefaultDragHandles: false,
                    onReorderItem: (from, to) {
                      final list = [...current];
                      list.insert(to, list.removeAt(from));
                      onOrderChanged(list);
                    },
                    children: [
                      for (final (i, id) in current.indexed)
                        ReorderableDelayedDragStartListener(
                          key: ValueKey(id),
                          index: i,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    _Position(i + 1),
                                    const DsGap(DsSpace.md),
                                    Expanded(child: _nameAndRole(context, id)),
                                    ReorderableDragStartListener(
                                      index: i,
                                      child: SizedBox(
                                        width: 48,
                                        height: 48,
                                        child: Icon(Icons.drag_handle_rounded, color: c.textMuted, semanticLabel: "Drag to change the order".tr),
                                      ),
                                    ),
                                  ],
                                ),
                                ?_adminButton(context, id),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                )
              else
                for (final m in active)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: DsSpace.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: MergeSemantics(
                                child: Row(
                                  children: [
                                    _Position(m['payoutPosition']),
                                    const DsGap(DsSpace.md),
                                    Expanded(child: _nameAndRole(context, (m['userId'] ?? '').toString())),
                                  ],
                                ),
                              ),
                            ),
                            if (t.isAssociation && TontineWrites.removeBlocker(t, uid, (m['userId'] ?? '').toString()) == null)
                              DsButton.ghost(
                                label: "Remove".tr,
                                icon: Icons.person_remove_outlined,
                                size: DsButtonSize.sm,
                                color: c.dangerStrong,
                                onPressed: () => _confirmRemoveMember(context, t.id, m['userId'].toString(), _nameOf(members, m['userId']?.toString(), t.memberIds)),
                              ),
                            // A direct conversation with another member; none
                            // with a deleted account (F33).
                            if (m['userId'] != uid && (m['userId'] ?? '').toString().isNotEmpty)
                              _withMemberBadge(
                                m['userId'].toString(),
                                (mark) => mark.isDeleted
                                    ? const SizedBox.shrink()
                                    : DsButton.ghost(
                                        label: "Message".tr,
                                        icon: Icons.chat_bubble_outline_rounded,
                                        size: DsButtonSize.sm,
                                        onPressed: () => Get.to(
                                          () => FinanceChatScreen(target: FinanceChatTarget.direct(uid, m['userId'].toString(), _nameOf(members, m['userId']?.toString(), t.memberIds))),
                                        ),
                                      ),
                              ),
                          ],
                        ),
                        ?_adminButton(context, (m['userId'] ?? '').toString()),
                      ],
                    ),
                  ),
              if (editOrder && (draftValid || incomplete))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: DsSpace.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      DsButton.primary(
                        label: "Save payout order".tr,
                        expand: true,
                        onPressed: () async {
                          if (await FinanceUi.run(() => FinanceGroupService.setPayoutOrder(t.id, current), success: "Payout order saved")) onOrderChanged(null);
                        },
                      ),
                      if (draftValid) DsButton.ghost(label: "Discard changes".tr, expand: true, onPressed: () => onOrderChanged(null)),
                    ],
                  ),
                ),
            ],
          ),
        if (staff.isNotEmpty)
          FinSection(
            title: "Administration".tr,
            divided: true,
            children: [
              for (final m in staff)
                _withMemberBadge(
                  m['userId']?.toString(),
                  (mark) => FinListTile(
                    icon: Icons.admin_panel_settings_outlined,
                    title: _nameOf(members, m['userId']?.toString(), t.memberIds),
                    titleMark: mark,
                    subtitle: "Manages the tontine; does not contribute or receive the pot.".tr,
                  ),
                ),
            ],
          ),
        if (others.isNotEmpty)
          FinSection(
            title: "Invited and former members".tr,
            divided: true,
            children: [
              for (final m in others)
                _withMemberBadge(
                  m['userId']?.toString(),
                  (mark) => FinListTile(
                    icon: Icons.person_outline_rounded,
                    title: m['displayName']?.toString() ?? m['email']?.toString() ?? "Member".tr,
                    titleMark: mark,
                    status: _st(m['status']?.toString()),
                    statusLabel: GroupLabels.member(m['status']?.toString()).tr,
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

class _History extends StatelessWidget {
  final Tontine tontine;
  final List<Map<String, dynamic>> members;

  const _History({required this.tontine, required this.members});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _MyPenalties(tontineId: tontine.id),
        FinReload(
          builder: (context, retry) => StreamBuilder<List<Map<String, dynamic>>>(
            stream: FinanceGroupService.cycles(tontine.id),
            builder: (context, snap) {
              if (snap.hasError) return FinState.error("Could not load the cycles.".tr, onRetry: retry);
              if (!snap.hasData) return FinState.loading(rows: 2);
              final cycles = snap.data!;
              return FinSection(
                title: "Cycles".tr,
                top: DsSpace.lg,
                divided: true,
                children: [
                  if (cycles.isEmpty) _quiet(context, "No cycle yet.".tr),
                  for (final cy in cycles)
                    FinListTile(
                      icon: Icons.autorenew_rounded,
                      iconTone: tontine.isActive && cy['number'] == tontine.currentCycle ? DsTone.brand : DsTone.neutral,
                      title: '${"Cycle".tr} ${cy['number']}',
                      subtitle:
                          '${_date(FinanceGroupService.toDate(cy['dueDate']))} · ${"Receives the pot".tr}: ${[for (final uid in TontineWrites.beneficiariesOf(cy)) _nameOf(members, uid, tontine.memberIds)].join(', ')}',
                      status: _st(cy['status']?.toString()),
                      statusLabel: GroupLabels.cycle(cy['status']?.toString()).tr,
                    ),
                ],
              );
            },
          ),
        ),
        FinReload(
          builder: (context, retry) => StreamBuilder<List<Map<String, dynamic>>>(
            stream: FinanceGroupService.payouts(tontine.id),
            builder: (context, snap) {
              if (snap.hasError) return FinState.error("Could not load the payouts.".tr, onRetry: retry);
              if (!snap.hasData) return FinState.loading(rows: 2);
              final payouts = snap.data!;
              return FinSection(
                title: "Payouts".tr,
                divided: true,
                children: [
                  if (payouts.isEmpty) _quiet(context, "No payout yet.".tr),
                  for (final p in payouts)
                    // What the member receives and Spideli's commission, the
                    // same for a payout awaiting approval as once paid (F21).
                    if (TontineCommission.ofPayout(p, tontine.commissionPercent) case final split)
                      _withMemberBadge(
                        p['beneficiaryUserId']?.toString(),
                        (mark) => FinListTile(
                          icon: Icons.north_east_rounded,
                          title: _nameOf(members, p['beneficiaryUserId']?.toString(), tontine.memberIds),
                          titleMark: mark,
                          subtitle: [
                            '${"Cycle".tr} ${p['cycleNumber'] ?? '-'}',
                            if (split.commission > 0) "@amount commission".trParams({'amount': FinanceMoney.format(split.commission, tontine.currency)}),
                            if ((p['reference'] ?? '').toString().isNotEmpty) ltrRef(p['reference']),
                          ].join(' · '),
                          amount: FinanceMoney.format(split.paid, tontine.currency),
                          status: _st(p['status']?.toString()),
                          statusLabel: GroupLabels.payout(p['status']?.toString()).tr,
                        ),
                      ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Disputes extends StatelessWidget {
  final Tontine tontine;
  final List<Map<String, dynamic>> members;

  const _Disputes({required this.tontine, required this.members});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Only a member raises one (a professional tontine's HR administrator
        // is not one, F12); every reader sees the list.
        if (tontine.memberIds.contains(FinanceService.uid))
          Padding(
            padding: const EdgeInsets.only(top: DsSpace.lg),
            child: DsButton.secondary(
              label: "Raise a dispute".tr,
              icon: Icons.report_outlined,
              expand: true,
              onPressed: () => finSheet<void>(title: "Raise a dispute".tr, child: _DisputeSheet(tontine: tontine, members: members)),
            ),
          ),
        FinReload(
          builder: (context, retry) => StreamBuilder<List<Map<String, dynamic>>>(
            stream: FinanceGroupService.disputes(tontine.id),
            builder: (context, snap) {
              if (snap.hasError) return FinState.error("Could not load the disputes.".tr, onRetry: retry);
              if (!snap.hasData) return FinState.loading(rows: 2);
              final list = snap.data!;
              if (list.isEmpty) return FinState.empty(Icons.verified_outlined, "No dispute.".tr);
              return FinSection(
                title: "Disputes".tr,
                divided: true,
                children: [for (final d in list) _dispute(context, d)],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _dispute(BuildContext context, Map<String, dynamic> d) {
    final c = DsColors.of(context);
    final String status = d['status']?.toString() ?? '';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Text(d['subject']?.toString() ?? '-', style: DsTypography.bodyStrong.copyWith(color: c.textPrimary))),
              const DsGap(DsSpace.sm),
              FinStatusChip(status: _st(status), label: GroupLabels.dispute(d['status']?.toString()).tr),
            ],
          ),
          const DsGap(DsSpace.xxs),
          Text('${"Raised by".tr} ${_nameOf(members, d['raisedBy']?.toString(), tontine.memberIds)} · ${FinanceUi.date(d['createdAt'])}',
              style: DsTypography.caption.copyWith(color: c.textSecondary)),
          const DsGap(DsSpace.sm),
          Text(d['description']?.toString() ?? '', style: DsTypography.body.copyWith(color: c.textPrimary)),
          if ((d['resolution'] ?? '').toString().isNotEmpty) FinNotice(d['resolution'].toString(), title: "Resolution".tr, tone: DsTone.info),
        ],
      ),
    );
  }
}

/// A dispute: subject, what happened, and optionally the member concerned
/// (searchable in a large tontine). It is sent from the sheet, which stays
/// open with what was typed if the request fails.
class _DisputeSheet extends StatefulWidget {
  final Tontine tontine;
  final List<Map<String, dynamic>> members;

  const _DisputeSheet({required this.tontine, required this.members});

  @override
  State<_DisputeSheet> createState() => _DisputeSheetState();
}

class _DisputeSheetState extends State<_DisputeSheet> {
  static const int _subjectMin = 3;
  static const int _descriptionMin = 10;

  final _subject = TextEditingController();
  final _description = TextEditingController();

  /// The member concerned; empty for the tontine in general.
  String _against = '';

  @override
  void dispose() {
    _subject.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final t = widget.tontine;
    final ok = await FinanceUi.run(
      () => FinanceGroupService.raiseDispute(t.id, subject: _subject.text.trim(), description: _description.text.trim(), againstUserId: _against.isEmpty ? null : _against),
      success: "Dispute sent",
    );
    if (ok && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.tontine;
    final bool ready = _subject.text.trim().length >= _subjectMin && _description.text.trim().length >= _descriptionMin;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DsTextField(
          label: "Subject".tr,
          controller: _subject,
          requiredMark: true,
          helper: _minHelper(_subject.text, _subjectMin),
          onChanged: (_) => setState(() {}),
        ),
        DsTextField(
          label: "What happened".tr,
          controller: _description,
          requiredMark: true,
          maxLines: 4,
          helper: _minHelper(_description.text, _descriptionMin),
          onChanged: (_) => setState(() {}),
        ),
        FinPickerField<String>(
          label: "Concerning a member (optional)".tr,
          value: _against,
          options: [
            ('', "The tontine in general".tr),
            for (final id in t.memberIds.where((id) => id != FinanceService.uid)) (id, _nameOf(widget.members, id, t.memberIds)),
          ],
          onChanged: (v) => setState(() => _against = v),
        ),
        Text(
          "Disputes are reviewed by the administrators; nobody is restricted without a review.".tr,
          style: DsTypography.caption.copyWith(color: DsColors.of(context).textSecondary),
        ),
        const DsGap(DsSpace.md),
        DsButton.primary(label: "Send".tr, expand: true, onPressed: ready ? _send : null),
      ],
    );
  }
}

void _confirmRemoveMember(BuildContext context, String tontineId, String memberUid, String name) {
  Get.dialog(
    AlertDialog(
      title: Text("Remove Member".tr),
      content: Text("Are you sure you want to remove @name from this association tontine?".trParams({'name': name})),
      actions: [
        TextButton(onPressed: () => Get.back(), child: Text("Cancel".tr)),
        TextButton(
          onPressed: () async {
            Get.back();
            await FinanceUi.run(
              () => FinanceGroupService.removeMember(tontineId, memberUid),
              success: "Member removed from tontine.".tr,
            );
          },
          child: Text("Remove".tr, style: const TextStyle(color: Colors.red)),
        ),
      ],
    ),
  );
}

class _ProfessionalSalaryCard extends StatelessWidget {
  final Tontine tontine;

  const _ProfessionalSalaryCard({required this.tontine});

  @override
  Widget build(BuildContext context) {
    final uid = FinanceService.uid;
    final isHr = tontine.isAdmin(uid);
    final isEmployee = tontine.memberIds.contains(uid);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isEmployee)
          StreamBuilder<MemberSalary?>(
            stream: FinanceGroupService.mySalary(tontine.id),
            builder: (context, snap) {
              final s = snap.data;
              return FinSection(
                title: "My Salary & Loan Cap".tr,
                divided: true,
                children: [
                  if (s == null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: DsSpace.sm),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text("Declare your monthly salary to enable salary-capped loans (up to ⅓ of salary).".tr,
                              style: DsTypography.caption.copyWith(color: DsColors.of(context).textSecondary)),
                          const DsGap(DsSpace.sm),
                          DsButton.secondary(
                            label: "Declare monthly salary".tr,
                            icon: Icons.payments_outlined,
                            size: DsButtonSize.sm,
                            onPressed: () => _showDeclareSalaryDialog(context, tontine),
                          ),
                        ],
                      ),
                    )
                  else ...[
                    FinRow("Declared salary".tr, FinanceMoney.format(s.monthlySalary, s.currency)),
                    FinRow("Status".tr, s.isConfirmed ? "Confirmed by HR".tr : "Pending HR confirmation".tr,
                        sub: s.confirmedAt != null ? _date(s.confirmedAt) : null),
                    FinRow("Maximum loan cap (⅓)".tr, FinanceMoney.format(s.loanCap, s.currency), strong: true),
                    if (!s.isConfirmed)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
                        child: DsButton.ghost(
                          label: "Update declared salary".tr,
                          size: DsButtonSize.sm,
                          onPressed: () => _showDeclareSalaryDialog(context, tontine, initialAmount: s.monthlySalary),
                        ),
                      ),
                  ],
                ],
              );
            },
          ),
        if (isHr)
          StreamBuilder<List<MemberSalary>>(
            stream: FinanceGroupService.tontineSalaries(tontine.id),
            builder: (context, snap) {
              final salaries = snap.data ?? const [];
              if (salaries.isEmpty) return const SizedBox.shrink();
              return FinSection(
                title: "Employee Salaries (HR)".tr,
                divided: true,
                children: [
                  for (final s in salaries)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: DsSpace.sm),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(s.userId == uid ? "You".tr : 'Employee (${s.userId.substring(0, math.min(6, s.userId.length))})',
                                    style: DsTypography.bodyStrong.copyWith(color: DsColors.of(context).textPrimary)),
                                Text('${FinanceMoney.format(s.monthlySalary, s.currency)} · Cap: ${FinanceMoney.format(s.loanCap, s.currency)}',
                                    style: DsTypography.caption.copyWith(color: DsColors.of(context).textSecondary)),
                              ],
                            ),
                          ),
                          if (s.isConfirmed)
                            FinStatusChip(status: 'completed', label: "Confirmed".tr)
                          // Nobody confirms their own (an employee can be an administrator, F23).
                          else if (s.userId != uid)
                            DsButton.primary(
                              label: "Confirm".tr,
                              size: DsButtonSize.sm,
                              onPressed: () async {
                                await FinanceUi.run(
                                  () => FinanceGroupService.confirmSalary(tontineId: tontine.id, employeeUid: s.userId),
                                  success: "Salary confirmed".tr,
                                );
                              },
                            ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }

  static void _showDeclareSalaryDialog(BuildContext context, Tontine tontine, {int? initialAmount}) {
    final controller = TextEditingController(text: initialAmount != null ? '$initialAmount' : '');
    Get.dialog(
      AlertDialog(
        title: Text("Declare Monthly Salary".tr),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text("Enter your net monthly salary. In professional tontines, loans are capped at ⅓ of this confirmed salary.".tr,
                style: DsTypography.bodySm),
            const DsGap(DsSpace.md),
            DsTextField(
              label: "Monthly Salary (@curr)".trParams({'curr': tontine.currency}),
              controller: controller,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Get.back(), child: Text("Cancel".tr)),
          TextButton(
            onPressed: () async {
              final int? val = int.tryParse(controller.text.trim());
              if (val != null && val > 0) {
                Get.back();
                await FinanceUi.run(
                  () => FinanceGroupService.declareSalary(tontineId: tontine.id, monthlySalary: val, currency: tontine.currency),
                  success: "Salary declared. Awaiting HR confirmation.".tr,
                );
              }
            },
            child: Text("Save".tr),
          ),
        ],
      ),
    );
  }
}

class _TontineBlacklistCard extends StatelessWidget {
  final Tontine tontine;

  const _TontineBlacklistCard({required this.tontine});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<TontineBlacklistEntry>>(
      stream: FinanceGroupService.blacklist(tontine.id),
      builder: (context, snap) {
        final list = snap.data ?? const [];
        if (list.isEmpty) return const SizedBox.shrink();
        return FinSection(
          title: "Tontine Blacklist (Unpaid Debt)".tr,
          divided: true,
          children: [
            for (final b in list)
              _withMemberBadge(
                b.userId,
                (mark) => FinListTile(
                  icon: Icons.block_rounded,
                  iconTone: DsTone.danger,
                  title: b.displayName.isNotEmpty ? b.displayName : "Member".tr,
                  titleMark: mark,
                  subtitle: "Defaulted loan · restricted since @date".trParams({'date': _date(b.since)}),
                  status: 'restricted',
                  statusLabel: "Blacklisted".tr,
                ),
              ),
          ],
        );
      },
    );
  }
}

