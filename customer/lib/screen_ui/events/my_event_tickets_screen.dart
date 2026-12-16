import 'dart:async';

import 'package:customer/constant/constant.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/event_ticket_model.dart';
import 'package:customer/service/event_ticket_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/event_ticket_time.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:customer/utils/receipt_signature.dart';

/// Spideli F5 (event tickets), APP-SPEC-F5 section 3.4: Profile > My
/// tickets. The customer's tickets grouped by event, the newest event first;
/// each ticket with its QR code (large, black on white, to scan at the door)
/// and its code under it (typed by the admin when the QR cannot be scanned).
///
/// Archetype **F — history**: grouped, status-chipped cards.
class MyEventTicketsScreen extends StatefulWidget {
  const MyEventTicketsScreen({super.key});

  @override
  State<MyEventTicketsScreen> createState() => _MyEventTicketsScreenState();
}

class _MyEventTicketsScreenState extends State<MyEventTicketsScreen> {
  late Stream<List<EventTicketGroup>> _groups;

  /// Completes when the stream of the last [_subscribe] first gives its
  /// tickets (or fails), for the pull-to-refresh spinner.
  Completer<void> _firstData = Completer<void>();

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  /// Each opening (and each pull to refresh) reads the events again, so a
  /// postponed or canceled event shows as it is now.
  void _subscribe() {
    EventTicketService.clearCache();
    final Completer<void> first = _firstData = Completer<void>();
    void done() {
      if (!first.isCompleted) first.complete();
    }

    _groups = EventTicketService.myTicketGroups().map((groups) {
      done();
      return groups;
    }).handleError((Object e, StackTrace s) {
      done();
      Error.throwWithStackTrace(e, s);
    });
  }

  Future<void> _refresh() async {
    setState(_subscribe);
    await _firstData.future.timeout(const Duration(seconds: 15), onTimeout: () {});
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    return DsScaffold(
      title: "My tickets".tr,
      maxContentWidth: DsLayout.contentMax,
      body: StreamBuilder<List<EventTicketGroup>>(
        stream: _groups,
        builder: (context, snap) {
          if (snap.hasError) {
            return DsErrorState(message: "Something went wrong".tr, onRetry: () => setState(_subscribe));
          }
          if (!snap.hasData) {
            return const DsSkeletonList(itemCount: 3, leading: false, trailing: false);
          }
          final List<EventTicketGroup> groups = snap.data!;
          return RefreshIndicator(
            onRefresh: _refresh,
            color: c.brand,
            child: groups.isEmpty
                ? ListView(
                    padding: const EdgeInsets.all(DsSpace.lg),
                    children: [
                      DsEmptyState(icon: Icons.confirmation_number_outlined, title: "No tickets yet".tr, message: "The tickets you buy for events show here, with the QR code to show at the entrance.".tr),
                    ],
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.lg, DsSpace.lg, DsSpace.xxxl),
                    children: [
                      for (var i = 0; i < groups.length; i++) DsFadeSlideIn(index: i, child: _group(context, groups[i])),
                    ],
                  ),
          );
        },
      ),
    );
  }

  Widget _group(BuildContext context, EventTicketGroup group) {
    final TicketEventInfo? event = group.event;
    final String title = group.title.isNotEmpty ? group.title : "Event".tr;
    final String when = EventTicketTime.range(event?.startAt, event?.endAt, event?.timezone);
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DsSectionHeader(title: title, subtitle: when.isEmpty ? null : when, icon: Icons.event_outlined),
          for (final EventTicket t in group.tickets) EventTicketCard(ticket: t, event: event),
        ],
      ),
    );
  }
}

/// One ticket (section 3.4, as the website shows it): "{eventTitle} -
/// {ticketTypeName}", the date and time in the event's time zone, the venue,
/// the holder, the type and price, the ticket number, then the QR code with
/// the code under it, or the ticket's status instead.
class EventTicketCard extends StatelessWidget {
  final EventTicket ticket;
  final TicketEventInfo? event;

  const EventTicketCard({super.key, required this.ticket, required this.event});

  /// The QR code's side: the card's width (about 260 dp on a 360 dp phone)
  /// up to [maxQrSize], large enough to scan at the door; never below
  /// [minQrSize] even on the narrowest screen.
  static const double minQrSize = 200;
  static const double maxQrSize = 320;

  /// "Jazz Night - VIP".
  static String titleOf(EventTicket ticket, TicketEventInfo? event) {
    final String eventTitle = (event?.title ?? '').isNotEmpty ? event!.title : "Event".tr;
    return ticket.ticketTypeName.isEmpty ? eventTitle : '$eventTitle - ${ticket.ticketTypeName}';
  }

  /// The ticket's price in the event's currency.
  static String priceOf(EventTicket ticket, TicketEventInfo? event) {
    final CurrencyModel? currency = EventTicketService.currencyOf(event);
    if (currency == null && Constant.currencyModel == null) {
      final String code = event?.currency ?? '';
      final String n = ticket.price == ticket.price.roundToDouble() ? ticket.price.toStringAsFixed(0) : ticket.price.toStringAsFixed(2);
      return code.isEmpty ? n : '$n $code';
    }
    return Constant.amountShow(amount: ticket.price.toString(), currency: currency);
  }

  static DsTone toneOf(EventTicketState state) => switch (state) {
    EventTicketState.valid => DsTone.success,
    EventTicketState.used => DsTone.neutral,
    EventTicketState.refunded => DsTone.info,
    EventTicketState.canceled || EventTicketState.eventCanceled => DsTone.danger,
    EventTicketState.other => DsTone.neutral,
  };

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    final EventTicketView view = EventTicketView.of(ticket, event);
    final String zone = event?.timezone ?? '';
    final String when = EventTicketTime.range(event?.startAt, event?.endAt, zone);
    final String venue = event?.venue ?? '';
    final String statusLabel = view.state == EventTicketState.eventCanceled ? "Canceled".tr : view.statusKey.tr;
    return DsCard.outlined(
      margin: const EdgeInsets.only(top: DsSpace.sm),
      padding: const EdgeInsets.all(DsSpace.lg),
      semanticLabel: titleOf(ticket, event),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Text(titleOf(ticket, event), style: t.titleSm)),
              const DsGap(DsSpace.sm),
              DsStatusChip(label: statusLabel, tone: toneOf(view.state)),
            ],
          ),
          const DsGap(DsSpace.md),
          if (when.isNotEmpty) _row(context, Icons.schedule_rounded, "Date".tr, when),
          if (venue.isNotEmpty) _row(context, Icons.place_outlined, "Venue".tr, venue),
          if (ticket.holderName.isNotEmpty) _row(context, Icons.person_outline_rounded, "Holder".tr, ticket.holderName),
          _row(context, Icons.local_activity_outlined, "Type".tr, ticket.ticketTypeName.isEmpty ? '-' : ticket.ticketTypeName),
          _row(context, Icons.payments_outlined, "Price".tr, priceOf(ticket, event)),
          _row(context, Icons.tag_rounded, "Ticket number".tr, ticket.id),
          if (view.postponed) ...[
            const DsGap(DsSpace.sm),
            DsInlineAlert(
              tone: DsTone.warning,
              icon: Icons.update_rounded,
              title: "Postponed".tr,
              message: view.note.isEmpty ? "Your ticket stays valid for the new date.".tr : "${view.note}\n${"Your ticket stays valid for the new date.".tr}",
            ),
          ],
          const DsGap(DsSpace.lg),
          if (view.showQr) _qr(context) else _status(context, view, zone),
          // The admin's signature (F65) on the ticket.
          const ReceiptSignatureBlock(),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, IconData icon, String label, String value) {
    final c = context.dsColors;
    final t = context.dsText;
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpace.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: c.iconDefault),
          const DsGap(DsSpace.sm),
          SizedBox(width: 104, child: Text(label, style: t.bodySm)),
          Expanded(child: Text(value, style: t.body)),
        ],
      ),
    );
  }

  /// Black on white with a quiet zone, whatever the theme, so a door
  /// scanner reads it; the code in large letters under it.
  Widget _qr(BuildContext context) {
    final t = context.dsText;
    final String value = ticket.scanValue;
    return LayoutBuilder(
      builder: (context, constraints) {
        final double room = constraints.maxWidth.isFinite ? constraints.maxWidth : maxQrSize;
        // Less the white frame around it (padding and border).
        final double side = (room - 2 * DsSpace.sm - 2).clamp(minQrSize, maxQrSize).toDouble();
        return Column(
          children: [
            if (value.isNotEmpty)
              Center(
                child: Container(
                  decoration: BoxDecoration(color: Colors.white, borderRadius: DsRadius.brLg, border: Border.all(color: const Color(0xFFE3E5E8))),
                  padding: const EdgeInsets.all(DsSpace.sm),
                  child: QrImageView(
                    key: ValueKey('ticket-qr:$value'),
                    data: value,
                    size: side,
                    // The quiet zone: white all round the modules.
                    padding: const EdgeInsets.all(DsSpace.lg),
                    backgroundColor: Colors.white,
                    errorCorrectionLevel: QrErrorCorrectLevel.M,
                    eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Colors.black),
                    dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: Colors.black),
                    semanticsLabel: "Ticket QR code".tr,
                  ),
                ),
              ),
            if (ticket.code.isNotEmpty) ...[
              const DsGap(DsSpace.md),
              Text("Ticket code".tr, style: t.labelSm, textAlign: TextAlign.center),
              const DsGap(DsSpace.xxs),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  ticket.code,
                  key: const ValueKey('event-ticket-code'),
                  textAlign: TextAlign.center,
                  style: t.display.copyWith(fontSize: 34, fontWeight: FontWeight.w800, letterSpacing: 4, fontFamily: 'monospace', fontFamilyFallback: const ['Courier', 'RobotoMono']),
                ),
              ),
            ],
            const DsGap(DsSpace.sm),
            Text("Show the QR code at the entrance. If it cannot be scanned, give this code.".tr, style: t.caption, textAlign: TextAlign.center),
          ],
        );
      },
    );
  }

  /// A used, refunded or canceled ticket: its status instead of the QR.
  Widget _status(BuildContext context, EventTicketView view, String zone) {
    final c = context.dsColors;
    final t = context.dsText;
    final DsToneColors tone = c.tone(toneOf(view.state));
    final String? detail = switch (view.state) {
      EventTicketState.used when ticket.usedAt != null => "Used on @date".trParams({'date': EventTicketTime.format(ticket.usedAt, zone)}),
      EventTicketState.eventCanceled when view.note.isNotEmpty => view.note,
      _ => null,
    };
    final IconData icon = switch (view.state) {
      EventTicketState.used => Icons.task_alt_rounded,
      EventTicketState.refunded || EventTicketState.eventCanceled => Icons.account_balance_wallet_outlined,
      _ => Icons.block_rounded,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg, vertical: DsSpace.xl),
      decoration: BoxDecoration(color: tone.soft, borderRadius: DsRadius.brLg),
      child: Column(
        children: [
          Icon(icon, size: 36, color: tone.strong),
          const DsGap(DsSpace.sm),
          Text(view.statusKey.tr, key: const ValueKey('event-ticket-status'), textAlign: TextAlign.center, style: t.title.withColor(tone.strong)),
          if (detail != null) ...[const DsGap(DsSpace.xs), Text(detail, textAlign: TextAlign.center, style: t.bodySecondary)],
        ],
      ),
    );
  }
}
