import 'package:customer/screen_ui/finance/bill_screens.dart';
import 'package:customer/screen_ui/finance/card_screens.dart';
import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/screen_ui/finance/finance_service_switch.dart';
import 'package:customer/screen_ui/finance/finance_ui.dart';
import 'package:customer/screen_ui/finance/financing_screens.dart';
import 'package:customer/screen_ui/finance/insurance_screens.dart';
import 'package:customer/screen_ui/finance/intelligence_screens.dart';
import 'package:customer/screen_ui/finance/investment_screens.dart';
import 'package:customer/screen_ui/finance/kyc_screen.dart';
import 'package:customer/screen_ui/finance/lending_screens.dart';
import 'package:customer/screen_ui/finance/savings_screens.dart';
import 'package:customer/screen_ui/finance/tontine_screens.dart';
import 'package:customer/screen_ui/finance/transfer_screens.dart';
import 'package:customer/service/finance_group_service.dart';
import 'package:customer/service/finance_intel_service.dart';
import 'package:customer/service/finance_investment_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/finance_intel_rules.dart';
import 'package:customer/utils/finance_investment_rules.dart';
import 'package:customer/utils/finance_region_rules.dart' show FinanceModules;
import 'package:customer/utils/finance_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

/// Opens the screen a coach suggestion points to. The coach never acts:
/// the user does, through that screen's own confirmation.
void _openTarget(String target) {
  final Widget? screen = switch (target) {
    'savings' => const SavingsListScreen(),
    'tontines' => const TontineListScreen(),
    'loans' => const LoansScreen(),
    'investments' => const InvestmentsScreen(),
    'simulator' => const AiAssistantScreen(),
    'insurance' => const InsuranceScreen(),
    'cards' => const CardsScreen(),
    'transfers' => const TransfersScreen(),
    'bills' => const BillsScreen(),
    'financing' => const FinancingScreen(),
    'kyc' => const KycScreen(),
    'indicators' => const IntelligenceScreen(view: IntelligenceView.markets),
    _ => null,
  };
  if (screen != null) Get.to(() => screen);
}

/// The limits shown with the consent and on every conversation.
const List<String> _limits = [
  "The coach explains and gives general guidance. It is not personalised financial, legal or tax advice.",
  "It can be wrong. Check important information and ask a professional before a big decision.",
  "It never promises returns and never moves money: you decide and confirm every operation yourself.",
  "Do not share passwords, card numbers, PIN codes or identity documents in the chat.",
];

/// One icon per limit, in the same order.
const List<IconData> _limitIcons = [
  Icons.school_outlined,
  Icons.fact_check_outlined,
  Icons.money_off_rounded,
  Icons.lock_outline_rounded,
];

/// List sections: rows carry their own vertical padding.
const EdgeInsets _listPadding = EdgeInsets.symmetric(horizontal: DsSpace.lg);

/// Chat bubbles: restrained corners, the one nearest the sender squarer.
const Radius _bubbleRadius = Radius.circular(FinSpace.radius);
const Radius _bubbleTail = Radius.circular(DsSpace.xs);

/// Sheets open above the screen (outside its accent scope): keep them navy.
Widget _navy(Widget child) => Builder(
      builder: (context) => DsAccentScope(color: Theme.of(context).brightness == Brightness.dark ? FinColors.navyDark : FinColors.navy, child: child),
    );

/// Spideli Finance > AI assistant (the assistant of the finance workflow):
/// the financial coach and the simulators - an investment's return, and an
/// insurance premium from an offer's quote form. Each opens its own screen,
/// which says itself when its service is not available.
class AiAssistantScreen extends StatelessWidget {
  const AiAssistantScreen({super.key});

  /// The return simulator works from the investment settings (rates, terms).
  static Future<void> _openReturnSimulator() async {
    ShowToastDialog.showLoader("Please wait".tr);
    InvestmentConfig? config;
    try {
      config = await FinanceInvestmentService.config();
    } catch (_) {
      // A failed read is not "not available": the user can try again.
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast("Could not load this service. Check your connection and try again.".tr);
      return;
    }
    ShowToastDialog.closeLoader();
    if (config == null) {
      ShowToastDialog.showToast("Investments are not available yet.".tr);
      return;
    }
    final InvestmentConfig cfg = config;
    Get.to(() => ReturnSimulatorScreen(config: cfg));
  }

  @override
  Widget build(BuildContext context) {
    return FinScaffold(
      title: "AI assistant".tr,
      body: FinBody(children: [
        // F36: greyed while intelligence (the coach's service) is off. It
        // still opens: the coach's screen says why, and keeps the way to
        // stop the coach and delete its conversations.
        FinanceServiceStates(
          builder: (context, states) {
            final bool off = FinanceServiceSwitch.isOff(states, FinanceModules.intelligence);
            return FinSection(
              title: "Coach".tr,
              padding: _listPadding,
              children: [
                FinListTile(
                  icon: Icons.support_agent_rounded,
                  iconTone: off ? DsTone.neutral : DsTone.brand,
                  title: "Financial coach".tr,
                  subtitle: off ? "Not available".tr : "Ask about budgeting, saving, borrowing, insurance or investing".tr,
                  chevron: true,
                  onTap: () => Get.to(() => const CoachScreen()),
                ),
              ],
            );
          },
        ),
        FinSection(
          title: "Simulators".tr,
          divided: true,
          padding: _listPadding,
          footnote: "Simulations are estimates, not offers or guarantees.".tr,
          children: [
            FinListTile(
              icon: Icons.calculate_outlined,
              iconTone: DsTone.brand,
              title: "Investment return".tr,
              subtitle: "See how an amount could grow over time.".tr,
              chevron: true,
              onTap: _openReturnSimulator,
            ),
            FinListTile(
              icon: Icons.health_and_safety_outlined,
              iconTone: DsTone.brand,
              title: "Insurance premium".tr,
              subtitle: "Pick an insurance offer to estimate its premium".tr,
              chevron: true,
              onTap: () => Get.to(() => const InsuranceScreen(initialTab: 3)),
            ),
          ],
        ),
      ]),
    );
  }
}

/// Spideli Finance > Financial coach. `finance_settings/{regionId}_intelligence.coach` must be enabled (admin).
class CoachScreen extends StatelessWidget {
  const CoachScreen({super.key});

  @override
  Widget build(BuildContext context) {
    // F36: the coach is part of intelligence, off as a whole: the admin's
    // words in place of the screen while it is switched off. What the
    // customer gave stays theirs to take back meanwhile: the consent and
    // the conversations.
    return FinanceServiceScreen(
      module: FinanceModules.intelligence,
      title: "Financial coach".tr,
      icon: Icons.support_agent_rounded,
      whileOff: (context) => const [_CoachWhileOff()],
      // Loaded once (not at every rebuild); a failed read offers Retry.
      child: FinConfig<IntelligenceConfig>(
      load: FinanceIntelService.config,
      builder: (context, st) {
        final coach = st.config?.coach;
        if (coach == null) {
          const String unavailable = "The financial coach is not available yet.";
          return FinScaffold(
            title: "Financial coach".tr,
            body: FinBody(children: [st.placeholder(Icons.support_agent_rounded, unavailable.tr) ?? FinState.empty(Icons.support_agent_rounded, unavailable.tr)]),
          );
        }
        // Retry subscribes again: a failed stream does not recover by itself.
        return StatefulBuilder(
          builder: (context, refresh) => StreamBuilder<CoachConsent?>(
            stream: FinanceIntelService.consent(),
            builder: (context, cs) {
              // An unreadable consent is an error, not a missing one: the
              // consent is not asked again for it.
              if (cs.hasError) {
                return FinScaffold(
                  title: "Financial coach".tr,
                  body: FinBody(children: [FinState.error("Could not load this. Check your connection and try again.".tr, onRetry: () => refresh(() {}))]),
                );
              }
              if (cs.connectionState == ConnectionState.waiting && !cs.hasData) {
                return FinScaffold(title: "Financial coach".tr, body: FinBody(children: [FinState.loading()]));
              }
              final consent = cs.data;
              if (consent == null || !consent.validFor(coach)) return _ConsentView(config: coach, renewing: consent != null && !consent.withdrawn);
              return _Sessions(config: coach, consent: consent);
            },
          ),
        );
      },
      ),
    );
  }
}

class _ConsentView extends StatefulWidget {
  final CoachConfig config;
  final bool renewing;

  const _ConsentView({required this.config, required this.renewing});

  @override
  State<_ConsentView> createState() => _ConsentViewState();
}

class _ConsentViewState extends State<_ConsentView> {
  bool _accepted = false;
  bool _share = false;

  @override
  Widget build(BuildContext context) {
    final c = DsColors.of(context);
    return FinScaffold(
      title: "Financial coach".tr,
      bottomBar: DsStickyBar(
        child: DsButton.primary(
          label: "Start".tr,
          size: DsButtonSize.lg,
          expand: true,
          onPressed: !_accepted ? null : () => FinanceUi.run(() => FinanceIntelService.acceptConsent(widget.config.consentVersion, _share)),
        ),
      ),
      body: FinBody(children: [
        FinHeader(
          icon: Icons.support_agent_rounded,
          title: "Your financial coach".tr,
          subtitle: "Ask about budgeting, saving, borrowing, insurance, investing or financing a project. The coach answers with an AI service run by Spideli.".tr,
        ),
        if (widget.renewing) FinNotice("The terms of the coach changed. Please read and accept them again.".tr),
        FinSection(
          title: "Good to know".tr,
          divided: true,
          children: [
            for (final (i, l) in _limits.indexed)
              MergeSemantics(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: DsSpace.md),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(_limitIcons[i], size: 20, color: FinColors.brand(context)),
                    const DsGap(DsSpace.md),
                    Expanded(child: Text(l.tr, style: DsTypography.body.copyWith(color: c.textPrimary))),
                  ]),
                ),
              ),
          ],
        ),
        FinSection(
          title: "Your consent".tr,
          padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.lg, DsSpace.lg, DsSpace.sm),
          children: [
            Container(
              constraints: const BoxConstraints(maxHeight: 220),
              decoration: BoxDecoration(color: c.isDark ? c.surfaceAlt : FinColors.page(context), borderRadius: DsRadius.brSm, border: Border.all(color: c.border)),
              child: Scrollbar(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(DsSpace.md),
                  child: Text(widget.config.consentText, style: DsTypography.bodySm.copyWith(color: c.textPrimary, height: 1.5)),
                ),
              ),
            ),
            const DsGap(DsSpace.sm),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _share,
              onChanged: (v) => setState(() => _share = v ?? false),
              title: Text("Let the coach use my Spideli Finance totals (balances, savings, loans) to tailor its answers".tr, style: DsTypography.body.copyWith(color: c.textPrimary)),
              subtitle: Text(
                "Only totals are shared, never your identity documents or the details of your transactions. You can change this later.".tr,
                style: DsTypography.caption.copyWith(color: c.textSecondary),
              ),
            ),
            Divider(height: 1, thickness: 1, color: c.divider),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _accepted,
              onChanged: (v) => setState(() => _accepted = v ?? false),
              title: Text("I have read how the coach works and its limits, and I agree.".tr, style: DsTypography.bodyStrong.copyWith(color: c.textPrimary)),
            ),
          ],
        ),
      ]),
    );
  }
}

/// Under the admin's words while the coach is switched off (F36), for
/// someone who agreed to the coach and has not stopped it: its settings,
/// where the coach is stopped and its conversations deleted. Nothing for
/// anyone else.
class _CoachWhileOff extends StatefulWidget {
  const _CoachWhileOff();

  @override
  State<_CoachWhileOff> createState() => _CoachWhileOffState();
}

class _CoachWhileOffState extends State<_CoachWhileOff> {
  late final Stream<CoachConsent?> _consent = FinanceIntelService.consent();

  @override
  Widget build(BuildContext context) => StreamBuilder<CoachConsent?>(
        stream: _consent,
        builder: (context, cs) {
          final CoachConsent? consent = cs.data;
          if (consent == null || consent.withdrawn) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(top: DsSpace.lg),
            child: DsButton.secondary(label: "Coach settings".tr, icon: Icons.settings_outlined, expand: true, onPressed: () => _coachSettings(consent)),
          );
        },
      );
}

/// The coach's settings: what it may use, and stopping it (with or without
/// deleting the conversations). Never refused, also while the coach is off.
Future<void> _coachSettings(CoachConsent consent) async {
  await finSheet(
    title: "Coach settings".tr,
    child: _navy(StatefulBuilder(
      builder: (context, setState) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: consent.shareSummary,
            title: Text("Use my Spideli Finance totals".tr, style: DsTypography.bodyStrong.copyWith(color: DsColors.of(context).textPrimary)),
            subtitle: Text("Only totals, never documents or transaction details.".tr, style: DsTypography.bodySm.copyWith(color: DsColors.of(context).textSecondary)),
            onChanged: (v) async {
              Get.back();
              await FinanceUi.run(() => FinanceIntelService.setShareSummary(v));
            },
          ),
          Divider(color: DsColors.of(context).divider),
          DsButton.ghost(
            label: "Stop using the coach".tr,
            icon: Icons.block_rounded,
            expand: true,
            // dangerStrong: readable as text on the sheet (danger is too light).
            color: DsColors.of(context).dangerStrong,
            onPressed: () async {
              Get.back();
              // Two ways to stop: keep the conversations, or delete them too.
              final choice = await finSheet<String>(
                title: "Stop using the coach?".tr,
                child: _navy(Builder(
                  builder: (context) {
                    final c = DsColors.of(context);
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text("You can also delete all your conversations.".tr, style: DsTypography.body.copyWith(color: c.textSecondary)),
                        const DsGap(DsSpace.lg),
                        // The weight follows what is lost: stopping keeps the
                        // conversations, deleting them cannot be undone.
                        DsButton.secondary(label: "Stop".tr, icon: Icons.block_rounded, expand: true, onPressed: () => Get.back(result: 'keep')),
                        const DsGap(DsSpace.sm),
                        DsButton.danger(label: "Stop and delete".tr, icon: Icons.delete_outline_rounded, expand: true, onPressed: () => Get.back(result: 'delete')),
                        DsButton.ghost(label: "Cancel".tr, expand: true, onPressed: () => Get.back()),
                      ],
                    );
                  },
                )),
              );
              if (choice != null) await FinanceUi.run(() => FinanceIntelService.withdrawConsent(deleteHistory: choice == 'delete'));
            },
          ),
        ],
      ),
    )),
  );
}

class _Sessions extends StatelessWidget {
  final CoachConfig config;
  final CoachConsent consent;

  const _Sessions({required this.config, required this.consent});

  @override
  Widget build(BuildContext context) {
    return FinScaffold(
      title: "Financial coach".tr,
      actions: [DsIconButton(icon: Icons.settings_outlined, semanticLabel: "Coach settings".tr, onPressed: () => _coachSettings(consent))],
      bottomBar: DsStickyBar(
        child: DsButton.primary(
          label: "New conversation".tr,
          icon: Icons.add_comment_outlined,
          size: DsButtonSize.lg,
          expand: true,
          onPressed: () => Get.to(() => CoachChatScreen(config: config)),
        ),
      ),
      // Retry subscribes again: a failed stream does not recover by itself.
      body: StatefulBuilder(
        builder: (context, refresh) => StreamBuilder<List<Map<String, dynamic>>>(
          stream: FinanceIntelService.sessions(),
          builder: (context, snap) {
            if (snap.hasError) return FinBody(children: [FinState.error("Could not load your conversations.".tr, onRetry: () => refresh(() {}))]);
            if (!snap.hasData) return FinBody(children: [FinState.loading()]);
            if (snap.data!.isEmpty) {
              return FinBody(children: [
                FinState.empty(
                  Icons.support_agent_rounded,
                  "Ask your first question".tr,
                  message: "For example: how to build a monthly budget, how much to save for a goal, or how a tontine works.".tr,
                ),
              ]);
            }
            return FinBody(children: [
              FinSection(
                top: 0,
                divided: true,
                padding: _listPadding,
                footnote: "General guidance, not financial advice. The coach can be wrong and never moves money.".tr,
                children: [
                  for (final s in snap.data!)
                    FinListTile(
                      icon: Icons.chat_bubble_outline_rounded,
                      iconTone: DsTone.brand,
                      title: (s['title'] ?? '').toString().isEmpty ? CoachRules.topic(s['topic']?.toString() ?? 'general').tr : s['title'].toString(),
                      subtitle: [
                        if ((s['title'] ?? '').toString().isNotEmpty) CoachRules.topic(s['topic']?.toString() ?? 'general').tr,
                        FinanceUi.date(s['updatedAt']),
                      ].join(' · '),
                      chevron: true,
                      onTap: () => Get.to(() => CoachChatScreen(config: config, sessionId: s['id'].toString(), topic: s['topic']?.toString())),
                    ),
                ],
              ),
            ]);
          },
        ),
      ),
    );
  }
}

// --------------------------------------------------------------------- chat

class CoachChatScreen extends StatefulWidget {
  final CoachConfig config;
  final String? sessionId;
  final String? topic;

  const CoachChatScreen({super.key, required this.config, this.sessionId, this.topic});

  @override
  State<CoachChatScreen> createState() => _CoachChatScreenState();
}

class _CoachChatScreenState extends State<CoachChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  late String? _sessionId = widget.sessionId;
  late String _topic = widget.config.topics.contains(widget.topic) ? widget.topic! : widget.config.topics.first;
  String? _pending;

  /// The messages of the session: subscribed once per session (again on Retry).
  late Stream<List<Map<String, dynamic>>>? _messages = _sessionId == null ? null : FinanceIntelService.messages(_sessionId!);

  /// The rows the list showed: it scrolls down only when one is added.
  int _shown = -1;

  static const Map<String, List<String>> _starters = {
    'general': ["What can you help me with?", "How do I start managing my money better?"],
    'budget': ["How do I build a monthly budget?", "How can I reduce my expenses?"],
    'savings': ["How much should I save each month for a goal?", "What is the difference between a savings goal and a tontine?"],
    'investing': ["How do I choose a fund for my risk level?", "What does diversification mean?"],
    'loans': ["How do I know if I can afford a loan?", "What is the difference between flat and declining interest?"],
    'insurance': ["Which insurance do I need first?", "What is a deductible?"],
    'project_financing': ["What should my business plan contain?", "How do I prepare a financing application?"],
  };

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send([String? text]) async {
    final String t = (text ?? _input.text).trim();
    final problem = CoachRules.messageProblem(t, widget.config.maxMessageLength);
    if (problem != null) return ShowToastDialog.showToast(problem.tr);
    if (_pending != null) return;
    setState(() {
      _pending = t;
      _input.clear();
    });
    try {
      final id = await FinanceIntelService.send(sessionId: _sessionId, topic: _topic, text: t);
      if (mounted && id != _sessionId) {
        setState(() {
          _sessionId = id;
          _messages = FinanceIntelService.messages(id);
        });
      }
    } on FinanceException catch (e) {
      if (!FinanceUi.sayServiceOff(e)) ShowToastDialog.showToast(FinanceErrors.messageKey(e.reason).tr);
      if (mounted && _input.text.isEmpty) _input.text = t;
    } catch (_) {
      ShowToastDialog.showToast(FinanceErrors.messageKey(null).tr);
      if (mounted && _input.text.isEmpty) _input.text = t;
    } finally {
      if (mounted) setState(() => _pending = null);
    }
  }

  void _toBottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      });

  /// The question before the last answer, to send again when that answer failed.
  static String? _lastQuestion(List<Map<String, dynamic>> list) {
    for (final m in list.reversed) {
      if (m['role'] == 'user' && (m['text'] ?? '').toString().trim().isNotEmpty) return m['text'].toString();
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return FinScaffold(
      title: "Financial coach".tr,
      actions: [
        if (_sessionId != null)
          DsIconButton(
            icon: Icons.delete_outline_rounded,
            semanticLabel: "Delete this conversation".tr,
            onPressed: () async {
              final ok = await finConfirm(title: "Delete this conversation?".tr, confirmLabel: "Delete".tr, destructive: true);
              if (ok && await FinanceUi.run(() => FinanceIntelService.deleteSession(_sessionId!))) Get.back();
            },
          ),
      ],
      body: Column(
        children: [
          _disclaimer(context),
          Expanded(
            child: _sessionId == null
                ? _starterView(context)
                : StreamBuilder<List<Map<String, dynamic>>>(
                    stream: _messages,
                    builder: (context, snap) {
                      const padding = EdgeInsets.fromLTRB(FinSpace.page, DsSpace.lg, FinSpace.page, DsSpace.lg);
                      if (snap.hasError) {
                        return ListView(padding: padding, children: [
                          FinState.error(
                            "Could not load this. Check your connection and try again.".tr,
                            onRetry: () => setState(() => _messages = FinanceIntelService.messages(_sessionId!)),
                          ),
                        ]);
                      }
                      if (!snap.hasData && _pending == null) return ListView(padding: padding, children: [FinState.loading()]);
                      final list = snap.data ?? const [];
                      final int rows = list.length + (_pending == null ? 0 : 2);
                      if (rows != _shown) {
                        _shown = rows;
                        _toBottom();
                      }
                      // The last answer failed: it offers to ask the same question again.
                      final bool lastFailed = _pending == null && list.isNotEmpty && list.last['role'] != 'user' && list.last['status'] == 'failed';
                      final String? again = lastFailed ? _lastQuestion(list) : null;
                      return ListView(
                        controller: _scroll,
                        padding: padding,
                        children: [
                          for (final (i, m) in list.indexed)
                            _Bubble(message: m, sessionId: _sessionId!, onRetry: again != null && i == list.length - 1 ? () => _send(again) : null),
                          if (_pending != null) ...[
                            _Bubble(message: {'role': 'user', 'text': _pending}, sessionId: ''),
                            const _Typing(),
                          ],
                        ],
                      );
                    },
                  ),
          ),
          _inputBar(context),
        ],
      ),
    );
  }

  /// The standing reminder of what the coach is (and is not).
  Widget _disclaimer(BuildContext context) {
    final c = DsColors.of(context);
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(color: c.isDark ? c.surfaceRaised : c.surface, border: Border(bottom: BorderSide(color: c.border))),
      padding: const EdgeInsets.symmetric(horizontal: FinSpace.page, vertical: DsSpace.sm),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 1), child: Icon(Icons.info_outline_rounded, size: 16, color: c.textSecondary)),
        const DsGap(DsSpace.sm),
        Expanded(
          child: Text("General guidance, not financial advice. The coach can be wrong and never moves money.".tr, style: DsTypography.caption.copyWith(color: c.textSecondary)),
        ),
      ]),
    );
  }

  Widget _starterView(BuildContext context) {
    final c = DsColors.of(context);
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(FinSpace.page, DsSpace.lg, FinSpace.page, DsSpace.lg),
      children: [
        if (_pending != null) ...[
          _Bubble(message: {'role': 'user', 'text': _pending}, sessionId: ''),
          const _Typing(),
        ] else ...[
          Semantics(header: true, child: Text("What would you like to talk about?".tr, style: DsTypography.titleSm.copyWith(color: c.textPrimary))),
          const DsGap(DsSpace.md),
          Wrap(spacing: DsSpace.sm, runSpacing: DsSpace.xs, children: [
            for (final t in widget.config.topics) ChoiceChip(label: Text(CoachRules.topic(t).tr), selected: _topic == t, onSelected: (_) => setState(() => _topic = t)),
          ]),
          FinSection(
            top: DsSpace.lg,
            divided: true,
            padding: _listPadding,
            children: [
              for (final s in _starters[_topic] ?? const <String>[])
                FinListTile(icon: Icons.chat_bubble_outline_rounded, iconTone: DsTone.brand, title: s.tr, chevron: true, onTap: () => _send(s.tr)),
            ],
          ),
        ],
      ],
    );
  }

  Widget _inputBar(BuildContext context) {
    final c = DsColors.of(context);
    final int max = widget.config.maxMessageLength;
    return SafeArea(
      top: false,
      child: Container(
        decoration: BoxDecoration(color: c.isDark ? c.surfaceRaised : c.surface, border: Border(top: BorderSide(color: c.border))),
        padding: const EdgeInsets.fromLTRB(DsSpace.md, DsSpace.sm, DsSpace.sm, DsSpace.sm),
        child: ValueListenableBuilder<TextEditingValue>(
          valueListenable: _input,
          builder: (context, value, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The count appears near the limit: typing is never cut off silently.
              if (value.text.length >= max * 0.8)
                Padding(
                  padding: const EdgeInsets.only(bottom: DsSpace.xs, right: DsSpace.xs, left: DsSpace.xs),
                  child: Text(
                    ltr('${value.text.length} / $max'),
                    textAlign: TextAlign.end,
                    style: DsTypography.caption.copyWith(color: value.text.length >= max ? c.dangerStrong : c.textSecondary).tabular,
                  ),
                ),
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    minLines: 1,
                    maxLines: 4,
                    maxLength: max,
                    textInputAction: TextInputAction.newline,
                    style: DsTypography.body.copyWith(color: c.textPrimary),
                    cursorColor: FinColors.brand(context),
                    decoration: InputDecoration(
                      hintText: "Ask a question".tr,
                      hintStyle: DsTypography.body.copyWith(color: c.textMuted),
                      counterText: '',
                      isDense: true,
                      filled: true,
                      fillColor: c.isDark ? c.surfaceAlt : FinColors.page(context),
                      contentPadding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.md),
                      border: OutlineInputBorder(borderRadius: FinSpace.br, borderSide: BorderSide(color: c.border)),
                      enabledBorder: OutlineInputBorder(borderRadius: FinSpace.br, borderSide: BorderSide(color: c.border)),
                      focusedBorder: OutlineInputBorder(borderRadius: FinSpace.br, borderSide: BorderSide(color: FinColors.brand(context), width: 1.4)),
                    ),
                  ),
                ),
                const DsGap(DsSpace.sm),
                DsIconButton(
                  icon: Icons.send_rounded,
                  semanticLabel: "Send".tr,
                  variant: DsIconButtonVariant.filled,
                  // While an answer is pending the button reads as disabled, not as a navy action.
                  color: _pending == null ? null : c.surfaceAlt,
                  onPressed: _pending == null ? () => _send() : null,
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}

class _Bubble extends StatefulWidget {
  final Map<String, dynamic> message;
  final String sessionId;

  /// On a failed answer: asks the same question again.
  final VoidCallback? onRetry;

  const _Bubble({required this.message, required this.sessionId, this.onRetry});

  @override
  State<_Bubble> createState() => _BubbleState();
}

class _BubbleState extends State<_Bubble> {
  bool? _rated;

  @override
  Widget build(BuildContext context) {
    final c = DsColors.of(context);
    final m = widget.message;
    final bool mine = m['role'] == 'user';
    final bool failed = m['status'] == 'failed';
    final actions = mine ? const <CoachAction>[] : CoachRules.actions(m['suggestedActions']);
    final DateTime? at = FinanceGroupService.toDate(m['createdAt']);
    final Color brand = FinColors.brand(context);
    final Color background = mine ? brand : (failed ? c.dangerSoft : (c.isDark ? c.surfaceRaised : c.surface));
    final Color foreground = mine ? DsColors.onColor(brand) : c.textPrimary;
    return Align(
      alignment: mine ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.82),
        child: Container(
          margin: const EdgeInsets.only(bottom: DsSpace.sm),
          padding: const EdgeInsets.fromLTRB(DsSpace.md, DsSpace.md, DsSpace.md, DsSpace.sm),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadiusDirectional.only(
              topStart: _bubbleRadius,
              topEnd: _bubbleRadius,
              bottomStart: mine ? _bubbleRadius : _bubbleTail,
              bottomEnd: mine ? _bubbleTail : _bubbleRadius,
            ),
            border: mine ? null : Border.all(color: failed ? c.danger.withValues(alpha: 0.35) : c.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (failed) ...[
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Padding(padding: const EdgeInsets.only(top: DsSpace.xxs), child: Icon(Icons.error_outline_rounded, size: 18, color: c.dangerStrong)),
                  const DsGap(DsSpace.sm),
                  Expanded(child: SelectableText("The coach could not answer. Please try again.".tr, style: DsTypography.body.copyWith(color: c.textPrimary))),
                ]),
                if (widget.onRetry != null)
                  Padding(
                    padding: const EdgeInsets.only(top: DsSpace.sm),
                    child: DsButton.secondary(label: "Try again".tr, icon: Icons.refresh_rounded, size: DsButtonSize.sm, onPressed: widget.onRetry),
                  ),
              ] else
                SelectableText(m['text']?.toString() ?? '', style: DsTypography.body.copyWith(color: foreground, height: 1.45)),
              // Opens a screen of the app (an arrow, not "open in a new window").
              for (final a in actions)
                Padding(
                  padding: const EdgeInsets.only(top: DsSpace.sm),
                  child: DsButton.secondary(label: a.label, trailingIcon: Icons.arrow_forward_rounded, size: DsButtonSize.sm, onPressed: () => _openTarget(a.target)),
                ),
              if (!mine && !failed && widget.sessionId.isNotEmpty && m['id'] != null)
                Padding(
                  padding: const EdgeInsets.only(top: DsSpace.xs),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (at != null) Text(ltr(DateFormat('HH:mm').format(at)), style: DsTypography.caption.copyWith(color: c.textMuted).tabular),
                    const DsGap(DsSpace.sm),
                    for (final helpful in [true, false])
                      // 48dp targets; the chosen rating is announced as selected.
                      MergeSemantics(
                        child: Semantics(
                          selected: _rated == helpful,
                          child: IconButton(
                            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                            tooltip: (helpful ? "Helpful" : "Not helpful").tr,
                            icon: Icon(
                              helpful ? (_rated == true ? Icons.thumb_up_alt_rounded : Icons.thumb_up_alt_outlined) : (_rated == false ? Icons.thumb_down_alt_rounded : Icons.thumb_down_alt_outlined),
                              size: 18,
                              color: _rated == helpful ? brand : c.textSecondary,
                            ),
                            onPressed: _rated != null
                                ? null
                                : () async {
                                    setState(() => _rated = helpful);
                                    try {
                                      await FinanceIntelService.feedback(widget.sessionId, m['id'].toString(), helpful);
                                    } catch (_) {
                                      // Feedback is best effort.
                                    }
                                  },
                          ),
                        ),
                      ),
                  ]),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Typing extends StatelessWidget {
  const _Typing();

  @override
  Widget build(BuildContext context) {
    final c = DsColors.of(context);
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.sm),
        decoration: BoxDecoration(
          color: c.isDark ? c.surfaceRaised : c.surface,
          borderRadius: const BorderRadiusDirectional.only(topStart: _bubbleRadius, topEnd: _bubbleRadius, bottomStart: _bubbleTail, bottomEnd: _bubbleRadius),
          border: Border.all(color: c.border),
        ),
        child: Semantics(
          liveRegion: true,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: FinColors.brand(context))),
            const DsGap(DsSpace.sm),
            Text("The coach is thinking...".tr, style: DsTypography.caption.copyWith(color: c.textSecondary)),
          ]),
        ),
      ),
    );
  }
}
