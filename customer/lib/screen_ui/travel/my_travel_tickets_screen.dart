import 'package:customer/models/section_model.dart';
import 'package:customer/models/travel_model.dart';
import 'package:customer/screen_ui/travel/travel_widgets.dart';
import 'package:customer/service/travel_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/push_tap.dart' show PushTap;
import 'package:customer/utils/travel_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Spideli Travel (APP-SPEC-TR-TRAVEL 3.3; design .qa/specs/TRAVEL-DESIGN.md
/// T-D7): My bus tickets. The customer's own tickets (`tr_bookings` where
/// `customerId == me`), live, the latest departure first: from → to, the day
/// and time, the company, the code, the state, the passengers and what was
/// paid. A tap opens the ticket (its QR code).
///
/// A guest sees the Log in state (T-D3). When the list cannot be read (the
/// phone offline before Firestore has a copy), the copies of the tickets the
/// customer opened before (T-D8, their own only) show under "Saved copy —
/// you are offline", else the error with Retry.
///
/// [section] is only named under the title; from a push there is none
/// (T-D11) and none is needed: the list is the customer's whatever the
/// section.
///
/// Archetype **A - list**.
class MyTravelTicketsScreen extends StatefulWidget {
  final SectionModel? section;

  const MyTravelTicketsScreen({super.key, this.section});

  /// The customer's tickets, live (tests give their own, e.g. one that
  /// fails).
  @visibleForTesting
  static Stream<List<TrBooking>> Function() ticketsSource = TrService.watchMyTickets;

  @override
  State<MyTravelTicketsScreen> createState() => _MyTravelTicketsScreenState();
}

class _MyTravelTicketsScreenState extends State<MyTravelTicketsScreen> {
  /// One listener (made again by Retry).
  late Stream<List<TrBooking>> _tickets = MyTravelTicketsScreen.ticketsSource();

  void _reload() {
    setState(() {
      _tickets = MyTravelTicketsScreen.ticketsSource();
    });
  }

  String? get _subtitle {
    final String name = widget.section?.displayName.trim() ?? '';
    return name.isEmpty ? null : name;
  }

  /// The app bar: the title whole, made smaller when it does not fit (in
  /// Arabic at 320 dp with large text a one-line title was cut), and the
  /// section's name under it when given.
  PreferredSizeWidget _bar(BuildContext context) {
    final c = context.dsColors;
    final String? subtitle = _subtitle;
    return DsAppBar(
      subtitle: subtitle,
      titleWidget: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text("My bus tickets".tr, maxLines: 1, style: DsTypography.title.copyWith(color: c.textPrimary)),
        ),
        if (subtitle != null) Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: DsTypography.caption.copyWith(color: c.textMuted)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (TrService.uid.isEmpty) {
      return DsScaffold(appBar: _bar(context), body: const Center(child: SingleChildScrollView(child: TrGuestState())));
    }
    return DsScaffold(
      appBar: _bar(context),
      maxContentWidth: DsLayout.contentMax,
      body: StreamBuilder<List<TrBooking>>(
        stream: _tickets,
        builder: (context, snap) {
          if (snap.hasError && !snap.hasData) return _failed(context);
          if (!snap.hasData) {
            return const Padding(
              key: Key('tr_tickets_loading'),
              padding: EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, 0),
              child: DsSkeletonList(itemCount: 3, leading: false),
            );
          }
          final List<TrBooking> tickets = snap.data!;
          if (tickets.isEmpty) {
            return ListView(padding: const EdgeInsets.all(DsSpace.lg), children: [
              DsEmptyState(
                key: const Key('tr_tickets_empty'),
                icon: Icons.confirmation_number_outlined,
                title: "No bus tickets yet".tr,
                message: "The tickets you book show here.".tr,
                compact: true,
              ),
            ]);
          }
          return _list(tickets);
        },
      ),
    );
  }

  Widget _list(List<TrBooking> tickets, {Widget? head}) {
    final DateTime now = TrService.clock();
    return ListView(
      key: const Key('tr_tickets_list'),
      padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
      children: [
        if (head != null) ...[head, const DsGap(DsSpace.md)],
        for (final TrBooking b in tickets) TrTicketCard(ticket: b, now: now, onTap: () => trOpenTicket(b.code)),
      ],
    );
  }

  /// The list could not be read: the copies kept on the phone (the
  /// customer's own, T-D8) under the offline line, else the error.
  Widget _failed(BuildContext context) {
    final List<TrBooking> saved = TrRules.sortTickets([
      for (final String code in TrService.savedCodes())
        if (PushTap.isDocId(code))
          if (TrService.cachedTicket(code) case final TrBooking b) b,
    ]);
    if (saved.isEmpty) {
      return ListView(padding: const EdgeInsets.all(DsSpace.lg), children: [
        DsErrorState(
          key: const Key('tr_tickets_error'),
          compact: true,
          message: "Could not load your tickets. Check your connection and try again.".tr,
          onRetry: _reload,
        ),
      ]);
    }
    return _list(
      saved,
      head: DsInlineAlert(
        key: const Key('tr_tickets_offline'),
        tone: DsTone.warning,
        icon: Icons.cloud_off_rounded,
        message: "Saved copy — you are offline".tr,
        actionLabel: "Retry".tr,
        onAction: _reload,
      ),
    );
  }
}
