import 'package:customer/constant/constant.dart';
import 'package:customer/models/event_model.dart';
import 'package:customer/screen_ui/events/event_widgets.dart';
import 'package:customer/screen_ui/events/my_event_tickets_screen.dart';
import 'package:customer/screen_ui/finance/finance_topup_screen.dart';
import 'package:customer/service/event_service.dart';
import 'package:customer/service/finance_website_checkouts.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/event_checkout_rules.dart';
import 'package:customer/utils/event_rules.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

// Spideli F5 (APP-SPEC-F5-EVENT-TICKETS section 3.3; the user's decisions of
// 1 Dec 2026): the tickets chosen on the event page, a holder name for each
// (the buyer's, which they may change), the payment method (the main wallet
// with its balance, or a #92 gateway the website takes for the event's
// region and currency), and Pay. Pay creates the request, opens the
// website's page for it in F14's in-app browser with the customer's ID
// token, and follows its status, as #114 does.
//
// Archetype **C - checkout**.

/// F14's in-app browser on the website's page of the event checkout [id],
/// paid by [method], sending [headers] (`Authorization: Bearer <ID token>`)
/// on its first load; it closes on the checkout's final statuses, including
/// `refunded_sold_out`.
FinanceTopupScreen eventCheckoutBrowser({required String id, required String method, Map<String, String>? headers}) => FinanceTopupScreen(
      topupId: id,
      title: EventCheckouts.label(method).tr,
      page: EventCheckouts.page(id),
      leaveMessage: EventCheckouts.leaveMessage.tr,
      status: EventService.watchCheckout(id),
      readNow: () => EventService.readCheckout(id),
      headers: headers,
      isFinal: EventCheckouts.isFinalData,
    );

/// Buys [chosen] of [event] by [method] on the website: reads the
/// customer's ID token, creates the request, opens the website's page for it
/// and returns the request's last data, once its status is final or when the
/// customer left (null: nothing read). Throws only when the request could
/// not be made (no ID token, offline): nothing was charged.
Future<Map<String, dynamic>?> buyEventTicketsOnWebsite({
  required EventModel event,
  required String method,
  required Map<String, int> chosen,
  required Map<String, List<String>> names,
  required String buyerName,
}) async {
  ShowToastDialog.showLoader("Please wait...".tr);
  final WebsiteCheckout checkout;
  final Map<String, String>? headers;
  try {
    // The website identifies the payer by it (a wallet payment needs it).
    headers = await websiteAuthHeaders();
    if (headers == null) throw StateError('no_id_token');
    checkout = await EventService.openCheckout(event: event, method: method, chosen: chosen, names: names, buyerName: buyerName);
  } finally {
    ShowToastDialog.closeLoader();
  }
  // Paid since the customer left it (F27): its result, not a second payment.
  if (checkout.over) return checkout.data;
  try {
    final Map<String, dynamic>? last = await openWebsitePage(eventCheckoutBrowser(id: checkout.id, method: checkout.data?['method']?.toString() ?? method, headers: headers));
    EventService.settleCheckout(event, last);
    return last;
  } catch (e) {
    // The request exists and the website follows it: never "try again"
    // (that could pay twice). It is told as not known yet.
    debugPrint('event checkout: after the page: ${e.runtimeType}');
    return null;
  }
}

/// The checkout. Pops with true when the tickets left may have changed
/// (bought, sold out meanwhile, being paid): the event page reads them again.
class EventCheckoutScreen extends StatefulWidget {
  final EventModel event;
  final Map<String, int> chosen;

  const EventCheckoutScreen({super.key, required this.event, required this.chosen});

  @override
  State<EventCheckoutScreen> createState() => EventCheckoutScreenState();
}

class EventCheckoutScreenState extends State<EventCheckoutScreen> {
  bool _loading = true;
  bool _paying = false;
  num? _balance;
  Set<String> _gateways = const {};
  String? _method;

  /// One field per ticket, by type id, pre-filled with the buyer's name.
  final Map<String, List<TextEditingController>> _names = {};

  EventModel get _event => widget.event;

  String get _buyerName => Constant.userModel?.fullName().trim() ?? '';

  num get _total => EventRules.total(_event, widget.chosen);

  List<String> get _methods => EventCheckouts.available(signedIn: Constant.userModel != null, gateways: _gateways);

  /// The wallet only when its balance covers the total; any listed gateway.
  bool _usable(String method) => method != EventCheckouts.wallet || EventCheckouts.walletCovers(_balance, _total);

  /// Every ticket has a holder name.
  bool get _namesOk => _names.values.every((list) => list.every((c) => c.text.trim().isNotEmpty));

  @override
  void initState() {
    super.initState();
    for (final EventTicketType t in _event.ticketTypes) {
      final int q = widget.chosen[t.id] ?? 0;
      if (q <= 0) continue;
      _names[t.id] = [
        for (int i = 0; i < q; i++) TextEditingController(text: _buyerName)..addListener(_changed),
      ];
    }
    _load();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    for (final list in _names.values) {
      for (final c in list) {
        c.dispose();
      }
    }
    super.dispose();
  }

  Future<void> _load() async {
    final Future<num?> balance = _balanceNow();
    final Future<Set<String>> gateways = EventService.websiteGateways(_event).timeout(const Duration(seconds: 15)).catchError((Object _) => <String>{});
    final num? b = await balance;
    final Set<String> g = await gateways;
    if (!mounted) return;
    setState(() {
      _balance = b;
      _gateways = g;
      _method = _methods.where(_usable).firstOrNull;
      _loading = false;
    });
  }

  static Future<num?> _balanceNow() async {
    try {
      return await EventService.walletBalance().timeout(const Duration(seconds: 10)) ?? Constant.userModel?.walletAmount;
    } catch (_) {
      return Constant.userModel?.walletAmount;
    }
  }

  Future<void> _pay() async {
    if (_paying || _loading) return;
    if (Constant.userModel == null) {
      await askToSignInToBuyTickets();
      return;
    }
    final String? method = _method;
    if (method == null || !_usable(method)) {
      ShowToastDialog.showToast("Please select payment method".tr);
      return;
    }
    if (!_namesOk) {
      ShowToastDialog.showToast("Enter a name for each ticket.".tr);
      return;
    }
    setState(() => _paying = true);
    Map<String, dynamic>? last;
    try {
      last = await buyEventTicketsOnWebsite(
        event: _event,
        method: method,
        chosen: widget.chosen,
        names: {for (final e in _names.entries) e.key: [for (final c in e.value) c.text]},
        buyerName: _buyerName,
      );
    } catch (e) {
      // The request could not be made: nothing was charged.
      debugPrint('event checkout: request not made: ${e.runtimeType}');
      if (mounted) setState(() => _paying = false);
      TransactionGuard.show(e, refused: "Could not start the payment. Check your connection and try again.");
      return;
    }
    if (!mounted) return;
    await _result(last);
    if (mounted) setState(() => _paying = false);
  }

  /// The answer once the browser closed (spec 3.3): booked, sold out
  /// meanwhile (refunded to the wallet), not paid, paid and being finished
  /// by the team, or not known yet.
  Future<void> _result(Map<String, dynamic>? last) async {
    final EventCheckoutStatus? status = EventCheckoutStatus.of(last?['status']);
    final bool ok = status == EventCheckoutStatus.completed || status == EventCheckoutStatus.paidNotCredited;
    final bool bad = status == EventCheckoutStatus.failed || status == EventCheckoutStatus.created;
    final bool refunded = status == EventCheckoutStatus.refundedSoldOut;
    final String? reason = EventCheckouts.failureReason(last);
    final CheckoutNext next = EventCheckouts.next(status);
    await DsDialog.show<void>(
      DsDialog(
        title: EventCheckouts.title(status).tr,
        message: [EventCheckouts.message(status).tr, if (reason != null) '${"Reason".tr}: $reason'].join('\n'),
        icon: ok ? Icons.check_circle_rounded : (bad ? Icons.error_outline_rounded : (refunded ? Icons.account_balance_wallet_outlined : Icons.hourglass_top_rounded)),
        tone: ok ? DsTone.success : (bad ? DsTone.danger : (refunded ? DsTone.warning : DsTone.info)),
        primaryLabel: next == CheckoutNext.showMine ? "My tickets".tr : "Done".tr,
        onPrimary: () => Get.back(),
      ),
      barrierDismissible: false,
    );
    if (!mounted) return;
    switch (next) {
      case CheckoutNext.showMine:
        // My tickets in place of the checkout: Back returns to the event.
        Get.off(() => const MyEventTicketsScreen());
      case CheckoutNext.close:
        Get.back(result: true);
      case CheckoutNext.stay:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final EventModel e = _event;
    final List<String> methods = _methods;
    final String when = EventTime.dateTime(e.startAt, e.timezone);
    return DsScaffold(
      title: "Checkout".tr,
      maxContentWidth: DsLayout.contentMax,
      bottomBar: DsStickyBar(
        child: Row(children: [
          Expanded(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text("Total".tr, style: t.caption),
              Text(eventMoney(_total, e), key: const Key('event_checkout_total'), style: t.title.tabular),
            ]),
          ),
          DsButton.primary(
            key: const Key('event_pay'),
            label: "Pay Now".tr,
            size: DsButtonSize.lg,
            icon: Icons.lock_outline_rounded,
            loading: _paying,
            onPressed: _loading || _paying || _method == null || !_namesOk ? null : _pay,
          ),
        ]),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
        children: [
          DsCard.outlined(
            padding: const EdgeInsets.all(DsSpace.md),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(e.title.isEmpty ? '-' : e.title, style: t.titleSm),
              if (when.isNotEmpty) Text(when, style: t.bodySecondary),
              if (e.venueName.isNotEmpty) Text(e.venueName, style: t.bodySecondary),
              const DsGap(DsSpace.sm),
              for (final EventTicketType type in e.ticketTypes)
                if ((widget.chosen[type.id] ?? 0) > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: DsSpace.xs),
                    child: Row(children: [
                      Expanded(child: Text('${widget.chosen[type.id]} x ${type.name}', style: t.body)),
                      Text(eventMoney(type.price * widget.chosen[type.id]!, e), style: t.bodyStrong.tabular),
                    ]),
                  ),
            ]),
          ),
          DsSectionHeader(title: "Ticket holders".tr, icon: Icons.badge_outlined, subtitle: "Each ticket shows its holder's name at the door.".tr),
          for (final EventTicketType type in e.ticketTypes)
            if (_names[type.id] != null)
              for (int i = 0; i < _names[type.id]!.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: DsSpace.sm),
                  child: DsTextField(
                    key: Key('event_holder_${type.id}_$i'),
                    label: "@type ticket @n".trParams({'type': type.name, 'n': '${i + 1}'}),
                    hint: "Full name".tr,
                    controller: _names[type.id]![i],
                    maxLength: EventCheckouts.holderNameMax,
                    enabled: !_paying,
                    textCapitalization: TextCapitalization.words,
                  ),
                ),
          if (!_namesOk) DsInlineAlert(tone: DsTone.warning, message: "Enter a name for each ticket.".tr),
          DsSectionHeader(title: "Payment Option".tr, icon: Icons.account_balance_wallet_outlined),
          if (_loading)
            const Padding(padding: EdgeInsets.all(DsSpace.lg), child: Center(child: CircularProgressIndicator()))
          else if (methods.isEmpty)
            DsInlineAlert(tone: DsTone.warning, icon: Icons.credit_card_off_outlined, message: "No payment method is available in your region.".tr)
          else
            for (final String m in methods) _methodRow(context, m),
          const DsGap(DsSpace.md),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.lock_outline_rounded, size: 16, color: c.textMuted),
            const DsGap(DsSpace.sm),
            Expanded(child: Text("You will confirm the payment on Spideli's secure page.".tr, style: t.caption)),
          ]),
        ],
      ),
    );
  }

  /// One method: its logo and name, the wallet's balance, and the choice. A
  /// wallet short of the total stays listed, greyed out, with the reason.
  Widget _methodRow(BuildContext context, String method) {
    final c = context.dsColors;
    final bool wallet = method == EventCheckouts.wallet;
    final bool usable = _usable(method);
    final bool selected = _method == method;
    final String label = EventCheckouts.label(method).tr;
    final Widget row = DsCard.outlined(
      key: Key('event_method_$method'),
      margin: EdgeInsets.only(bottom: usable ? DsSpace.sm : DsSpace.xxs),
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.sm),
      borderColor: selected ? c.brand : null,
      color: selected ? c.brandSoft : null,
      semanticLabel: label,
      onTap: usable && !_paying ? () => setState(() => _method = method) : null,
      child: Row(children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(color: c.surface, borderRadius: DsRadius.brSm, border: Border.all(color: c.border)),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Image.asset(EventCheckouts.logo(method), errorBuilder: (context, error, stack) => Icon(Icons.payments_outlined, color: c.textMuted)),
          ),
        ),
        const DsGap(DsSpace.md),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: selected ? DsTypography.label.copyWith(color: c.brandStrong) : DsTypography.bodyStrong.copyWith(color: c.textPrimary)),
            if (wallet)
              Text(
                // Account-level: shown in the customer's currency, as #114 shows it.
                Constant.amountShow(amount: (_balance ?? 0).toString(), currency: RegionService.customerCurrency),
                style: DsTypography.bodySm.copyWith(color: c.successStrong, fontWeight: FontWeight.w600).tabular,
              ),
          ]),
        ),
        Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked, color: selected ? c.brand : c.textMuted),
      ]),
    );
    if (usable) return row;
    return Semantics(
      enabled: false,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        IgnorePointer(child: Opacity(opacity: 0.55, child: row)),
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 66, end: DsSpace.sm, bottom: DsSpace.sm),
          child: Text("Insufficient wallet balance".tr, style: DsTypography.caption.copyWith(color: c.danger)),
        ),
      ]),
    );
  }
}
