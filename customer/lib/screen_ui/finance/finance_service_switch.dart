import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/screen_ui/finance/finance_ui.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_region_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// F36 (APP-SPEC-F36-SERVICES-ON-OFF): a Finance service the admin switched
/// off in a region, on the screens. The same everywhere:
///
/// * its tiles and round actions stay visible, greyed, with "Not available",
///   and stay tappable (FinService.off, FinAction.off);
/// * a service with records the customer can still use opens as usual, with
///   [FinanceServiceNotice] at the top;
/// * a tap that can only start something new (Add money, Send, Pay bills,
///   the markets) says why instead of opening ([newAction]);
/// * a service that holds no money (intelligence) is off as a whole: its
///   screens show the message in place of their content
///   ([FinanceServiceScreen]), with only what lets the customer take back
///   what they gave (an interest shared with a project, the coach's consent
///   and history);
/// * inside a service, every "new" button asks [FinanceUi.serviceOn] on tap
///   (the admin may switch it while the screen is open), and the request
///   itself is refused before anything is written (`service_off`).
///
/// What the customer sees is the admin's `disabledMessage` exactly as
/// written (never translated), else the standard text.
abstract final class FinanceServiceSwitch {
  /// Every module's state in the customer's Finance region, live
  /// ([FinanceRegion.services]); a module not read yet is on.
  static final Stream<Map<String, FinanceServiceState>> states = FinanceRegion.services();

  /// What a module switched off says: the admin's words as written, else the
  /// standard text, translated.
  static String textOf(FinanceServiceState state) => state.message ?? FinanceErrors.messageKey('service_off').tr;

  /// Whether [module] is off in [states] (not known yet: on).
  static bool isOff(Map<String, FinanceServiceState>? states, String module) => states?[module]?.off ?? false;

  /// Opens [page], the form of a NEW request of [module] (in [regionId], a
  /// record's own region, else the customer's), unless the admin switched
  /// it off: then says why. Every "new" button of a service.
  static Future<void> openNew(String module, Widget Function() page, {String? regionId, bool viaWallet = false}) async {
    if (await FinanceUi.serviceOn(module, regionId: regionId, viaWallet: viaWallet)) await Get.to<void>(page);
  }

  /// A tap that only starts something new ([open]): while [module] is off
  /// in [states], it says why instead of opening.
  static VoidCallback newAction(Map<String, FinanceServiceState>? states, String module, VoidCallback open) => () {
        final FinanceServiceState? s = states?[module];
        if (s != null && s.off) {
          FinanceUi.say(textOf(s));
          return;
        }
        open();
      };
}

/// [builder] with every module's state in the customer's region, live
/// (empty until read: everything on).
class FinanceServiceStates extends StatelessWidget {
  final Widget Function(BuildContext context, Map<String, FinanceServiceState> states) builder;

  const FinanceServiceStates({super.key, required this.builder});

  @override
  Widget build(BuildContext context) => StreamBuilder<Map<String, FinanceServiceState>>(
        stream: FinanceServiceSwitch.states,
        builder: (context, snap) => builder(context, snap.data ?? const {}),
      );
}

/// A screen of a service that holds no money (intelligence: the markets,
/// the projects open to investors, the coach), which is off as a whole
/// (spec §3.1): while the admin switched [module] off in the customer's
/// region, the admin's words in place of [child], live; [child] otherwise
/// (and while the state is read).
class FinanceServiceScreen extends StatefulWidget {
  final String module;

  /// The screen's title, translated.
  final String title;
  final IconData icon;
  final Widget child;

  /// Under the admin's words while the service is off: only what lets the
  /// customer take back what they gave (a consent, a history), which never
  /// is refused. Nothing by default.
  final List<Widget> Function(BuildContext context)? whileOff;

  const FinanceServiceScreen({super.key, required this.module, required this.title, required this.icon, required this.child, this.whileOff});

  @override
  State<FinanceServiceScreen> createState() => _FinanceServiceScreenState();
}

class _FinanceServiceScreenState extends State<FinanceServiceScreen> {
  late final Stream<FinanceServiceState> _state = FinanceRegion.service(widget.module);

  @override
  Widget build(BuildContext context) => StreamBuilder<FinanceServiceState>(
        stream: _state,
        builder: (context, snap) {
          final FinanceServiceState? s = snap.data;
          if (s == null || !s.off) return widget.child;
          return FinScaffold(
            title: widget.title,
            body: FinBody(children: [FinanceServiceOff(s, icon: widget.icon), ...?widget.whileOff?.call(context)]),
          );
        },
      );
}

/// In place of a screen's content while its service is off ([state]):
/// "Not available" and the admin's words, read out when they appear.
class FinanceServiceOff extends StatelessWidget {
  final FinanceServiceState state;
  final IconData icon;

  const FinanceServiceOff(this.state, {super.key, required this.icon});

  @override
  Widget build(BuildContext context) =>
      Semantics(liveRegion: true, child: FinState.empty(icon, "Not available".tr, message: FinanceServiceSwitch.textOf(state)));
}

/// At the top of a service the admin switched off ([module], in [regionId]
/// — a record's own region — else the customer's): its words, live. What
/// the customer already has stays usable below it; nothing at all while the
/// service is on, or while its state is read.
class FinanceServiceNotice extends StatefulWidget {
  final String module;
  final String? regionId;

  /// Space around the notice when it is shown.
  final EdgeInsetsGeometry padding;

  const FinanceServiceNotice(this.module, {super.key, this.regionId, this.padding = const EdgeInsets.only(bottom: DsSpace.lg)});

  @override
  State<FinanceServiceNotice> createState() => _FinanceServiceNoticeState();
}

class _FinanceServiceNoticeState extends State<FinanceServiceNotice> {
  late Stream<FinanceServiceState> _state = FinanceRegion.service(widget.module, regionId: widget.regionId);

  @override
  void didUpdateWidget(FinanceServiceNotice old) {
    super.didUpdateWidget(old);
    if (old.module != widget.module || old.regionId != widget.regionId) _state = FinanceRegion.service(widget.module, regionId: widget.regionId);
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<FinanceServiceState>(
        stream: _state,
        builder: (context, snap) {
          final FinanceServiceState? s = snap.data;
          if (s == null || !s.off) return const SizedBox.shrink();
          return Padding(
            padding: widget.padding,
            child: Semantics(
              liveRegion: true,
              child: DsInlineAlert(tone: DsTone.warning, icon: Icons.block_rounded, message: FinanceServiceSwitch.textOf(s)),
            ),
          );
        },
      );
}
