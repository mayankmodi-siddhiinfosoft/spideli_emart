import 'dart:async';

import 'package:customer/models/travel_model.dart';
import 'package:customer/screen_ui/real_estate/re_records_widgets.dart' show ReTermRow;
import 'package:customer/screen_ui/real_estate/real_estate_widgets.dart' show reIso;
import 'package:customer/screen_ui/travel/travel_widgets.dart';
import 'package:customer/service/travel_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/receipt_signature.dart';
import 'package:customer/utils/travel_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Spideli Travel (APP-SPEC-TR-TRAVEL 3.4; design .qa/specs/TRAVEL-DESIGN.md
/// T-D8): one of the customer's tickets, live: the company, from → to, the
/// state, the day and time, the class, the passengers with their seat
/// numbers, what was paid, until when it is valid, the QR code of its code
/// (the code under it, to type when the QR cannot be scanned), the state's
/// note, the buttons its state allows (Change the departure, Rebook, Cancel
/// the ticket: the website's pages, travel_widgets.dart) and its changes.
///
/// [toast] (already translated) is shown once, after the first frame (Book
/// and pay replaces the departure's page with this one, openTrBook).
///
/// Offline (T-D8): each ticket the server confirms is kept on the phone
/// (TrService.saveTicketCopy: the customer's own only); when the ticket
/// cannot be read (the stream fails, gives nothing, or is still silent after
/// [copyAfter]) the copy kept shows under "Saved copy — you are offline",
/// without the buttons (they need the server); once the server says the
/// ticket is gone or not the customer's, the copy is removed. A used,
/// refunded or expired ticket shows its state instead of the QR code
/// (TrRules.showsQr). A ticket that is missing,
/// not readable or another customer's, with no copy of the customer's own:
/// "This ticket is not available." (a push may carry any code; no error
/// toast).
class TravelTicketScreen extends StatefulWidget {
  final String code;
  final String? toast;

  const TravelTicketScreen({super.key, required this.code, this.toast});

  /// The ticket, live ([confirmed]: only what the server confirmed). Tests
  /// give their own (e.g. one that fails).
  @visibleForTesting
  static Stream<TrBooking?> Function(String code, {bool confirmed}) ticketSource = TrService.watchTicket;

  /// How long the page waits for the ticket before it shows the copy kept
  /// on the phone (Firestore may take a while to answer offline).
  @visibleForTesting
  static Duration copyAfter = const Duration(seconds: 3);

  @override
  State<TravelTicketScreen> createState() => _TravelTicketScreenState();
}

class _TravelTicketScreenState extends State<TravelTicketScreen> {
  /// One listener for the page, one that keeps the copy (made again by
  /// Retry).
  late Stream<TrBooking?> _ticket;
  StreamSubscription<TrBooking?>? _keeper;

  /// The copy kept on the phone: read when the page opens, then the last
  /// ticket the server confirmed.
  TrBooking? _copy;

  /// The ticket did not come within [TravelTicketScreen.copyAfter].
  bool _slow = false;
  Timer? _slowTimer;

  /// A website page is opening (a second tap waits).
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final String toast = widget.toast?.trim() ?? '';
    if (toast.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ShowToastDialog.showToast(toast);
      });
    }
    _listen();
  }

  void _listen() {
    _copy = TrService.cachedTicket(widget.code);
    _ticket = TravelTicketScreen.ticketSource(widget.code);
    _keeper?.cancel();
    _keeper = TravelTicketScreen.ticketSource(widget.code, confirmed: true).listen(
      (b) {
        if (b == null) {
          // The server says it is gone or not the customer's: the copy kept
          // (stale) must not show its QR code any more.
          unawaited(TrService.dropTicketCopy(widget.code));
          if (_copy != null && mounted) {
            setState(() {
              _copy = null;
            });
          }
          return;
        }
        _copy = b;
        unawaited(TrService.saveTicketCopy(b));
      },
      onError: (Object e) => debugPrint('travel: ticket not kept (${e.runtimeType})'),
    );
    _slow = false;
    _slowTimer?.cancel();
    _slowTimer = Timer(TravelTicketScreen.copyAfter, () {
      if (mounted) {
        setState(() {
          _slow = true;
        });
      }
    });
  }

  void _retry() {
    setState(_listen);
  }

  @override
  void dispose() {
    _keeper?.cancel();
    _slowTimer?.cancel();
    super.dispose();
  }

  /// Runs one of the website's pages ([open]); the ticket is live, so the
  /// page shows the result by itself.
  Future<void> _run(Future<Object?> Function() open) async {
    if (_busy) return;
    setState(() {
      _busy = true;
    });
    try {
      await open();
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final String title = "Bus ticket".tr;
    if (TrService.uid.isEmpty) {
      return DsScaffold(title: title, body: const Center(child: SingleChildScrollView(child: TrGuestState())));
    }
    return StreamBuilder<TrBooking?>(
      stream: _ticket,
      builder: (context, snap) {
        final TrBooking? live = snap.data;
        if (live != null) return _page(context, live);
        final TrBooking? copy = _copy;
        final bool waiting = !snap.hasError && snap.connectionState == ConnectionState.waiting;
        if (waiting) {
          if (_slow && copy != null) return _page(context, copy, offline: true);
          return DsScaffold(title: title, body: const DsSkeletonDetail(key: Key('tr_ticket_loading'), mediaHeight: 160));
        }
        // It errored, or it gave no ticket (missing, not readable, another
        // customer's, or offline with nothing in Firestore's cache).
        if (copy != null) return _page(context, copy, offline: true);
        if (snap.hasError) {
          return DsScaffold(
            title: title,
            body: DsErrorState(key: const Key('tr_ticket_error'), message: "Could not load this ticket. Check your connection and try again.".tr, onRetry: _retry),
          );
        }
        return DsScaffold(
          title: title,
          body: ListView(padding: const EdgeInsets.all(DsSpace.lg), children: [
            DsEmptyState(key: const Key('tr_ticket_not_available'), icon: Icons.confirmation_number_outlined, title: TrRules.ticketMissingKey.tr, compact: true),
          ]),
        );
      },
    );
  }

  Widget _page(BuildContext context, TrBooking b, {bool offline = false}) {
    final DateTime now = TrService.clock();
    final TrState state = TrRules.displayState(b, now);
    final String? note = TrRules.stateNoteKey(state);
    return DsScaffold(
      title: "Bus ticket".tr,
      maxContentWidth: DsLayout.contentMax,
      body: SingleChildScrollView(
        key: const Key('tr_ticket_page'),
        padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (offline) ...[
            DsInlineAlert(
              key: const Key('tr_ticket_offline'),
              tone: DsTone.warning,
              icon: Icons.cloud_off_rounded,
              message: "Saved copy — you are offline".tr,
              actionLabel: "Retry".tr,
              onAction: _retry,
            ),
            const DsGap(DsSpace.md),
          ],
          _TicketHead(ticket: b, state: state),
          if (note != null) ...[
            const DsGap(DsSpace.md),
            DsInlineAlert(key: const Key('tr_ticket_note'), tone: _noteTone(state), message: note.tr),
          ],
          const DsGap(DsSpace.md),
          // Used, refunded or expired: no QR code to board with, its state
          // instead (as the event tickets; TrRules.showsQr).
          DsCard.outlined(
            key: Key(TrRules.showsQr(state) ? 'tr_ticket_qr' : 'tr_ticket_qr_hidden'),
            padding: const EdgeInsets.all(DsSpace.md),
            // "Show this code at boarding" only on a ticket that boards: a
            // missed or cancelled one is rebooked first.
            child: TrRules.showsQr(state) ? TrQrBlock(code: b.code, boarding: state == TrState.booked) : _NoQr(ticket: b, state: state),
          ),
          const DsGap(DsSpace.md),
          _TicketDetails(ticket: b),
          if (!offline) ..._actions(b, now),
          if (b.history.isNotEmpty) ...[
            const DsGap(DsSpace.lg),
            _TicketHistory(ticket: b),
          ],
          // F65: a paid ticket is a receipt: Spideli's signature at its end.
          const ReceiptSignatureBlock(),
        ]),
      ),
    );
  }

  static DsTone _noteTone(TrState s) => switch (s) {
        TrState.refunded => DsTone.info,
        TrState.expired => DsTone.neutral,
        _ => DsTone.warning,
      };

  /// Change the departure or Rebook, and Cancel the ticket, only while its
  /// state allows them (spec 3.4; TrRules.canChange / canRebook /
  /// canCancel). Each re-checks on the server before its page opens.
  List<Widget> _actions(TrBooking b, DateTime now) {
    final bool change = TrRules.canChange(b, now);
    final bool rebook = TrRules.canRebook(b, now);
    final bool cancel = TrRules.canCancel(b, now);
    if (!change && !rebook && !cancel) return const [];
    return [
      const DsGap(DsSpace.lg),
      if (change)
        DsButton.primary(
          key: const Key('tr_change'),
          label: "Change the departure".tr,
          icon: Icons.swap_horiz_rounded,
          expand: true,
          onPressed: _busy ? null : () => _run(() => openTrChange(b)),
        ),
      if (rebook)
        DsButton.primary(
          key: const Key('tr_rebook'),
          label: "Rebook".tr,
          icon: Icons.event_repeat_outlined,
          expand: true,
          onPressed: _busy ? null : () => _run(() => openTrChange(b)),
        ),
      if (cancel) ...[
        if (change || rebook) const DsGap(DsSpace.sm),
        DsButton.dangerTonal(
          key: const Key('tr_cancel'),
          label: "Cancel the ticket".tr,
          icon: Icons.event_busy_outlined,
          expand: true,
          onPressed: _busy ? null : () => _run(() => openTrCancel(b)),
        ),
      ],
    ];
  }
}

/// The head of the ticket: the company, from → to with the places, the
/// state, the day and time of the departure, until when it is valid.
class _TicketHead extends StatelessWidget {
  final TrBooking ticket;
  final TrState state;

  const _TicketHead({required this.ticket, required this.state});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final TrBooking b = ticket;
    final String when = trDayTime(b.departureDate, b.departureTime);
    final String until = trValidUntil(b);
    return DsCard.outlined(
      key: const Key('tr_ticket_card'),
      padding: const EdgeInsets.all(DsSpace.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // The state goes under the company when they do not fit side by side.
        Wrap(spacing: DsSpace.sm, runSpacing: DsSpace.xs, alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (b.companyName.isNotEmpty) Text(reIso(b.companyName), key: const Key('tr_ticket_company'), style: t.labelSm.copyWith(color: c.textSecondary)),
          TrStateChip(key: const Key('tr_ticket_state'), state: state),
        ]),
        const DsGap(DsSpace.sm),
        TrRouteLine(key: const Key('tr_ticket_route'), from: b.from, to: b.to, places: true, style: t.titleSm),
        if (when.isNotEmpty) ...[
          const DsGap(DsSpace.xs),
          _IconLine(key: const Key('tr_ticket_when'), icon: Icons.event_outlined, text: when, style: t.bodyStrong),
        ],
        if (until.isNotEmpty) ...[
          const DsGap(DsSpace.xxs),
          _IconLine(key: const Key('tr_ticket_until'), icon: Icons.hourglass_bottom_rounded, text: until, style: t.bodySm.copyWith(color: c.textSecondary)),
        ],
      ]),
    );
  }
}

/// In place of the QR code of a used, refunded or expired ticket: its state
/// ("Used on @date" when boarded), and its code for reference.
class _NoQr extends StatelessWidget {
  final TrBooking ticket;
  final TrState state;

  const _NoQr({required this.ticket, required this.state});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final DsToneColors tone = c.tone(TrRules.stateTone(state));
    final DateTime? boarded = ticket.boardedAt;
    return Column(children: [
      Icon(state == TrState.used ? Icons.task_alt_rounded : Icons.block_rounded, size: 36, color: tone.strong),
      const DsGap(DsSpace.sm),
      Text(trStateLabel(state), key: const Key('tr_ticket_qr_state'), textAlign: TextAlign.center, style: t.title.copyWith(color: tone.strong)),
      if (state == TrState.used && boarded != null) ...[
        const DsGap(DsSpace.xs),
        Text('Used on @date'.trParams({'date': trTicketDay(boarded, ticket)}), textAlign: TextAlign.center, style: t.bodySm.copyWith(color: c.textSecondary)),
      ],
      if (ticket.code.isNotEmpty) ...[
        const DsGap(DsSpace.sm),
        Text("Ticket code".tr, style: t.caption.copyWith(color: c.textMuted), textAlign: TextAlign.center),
        Text(trCode(ticket.code), key: const Key('tr_ticket_qr_code'), textAlign: TextAlign.center, style: t.labelSm.copyWith(fontFamily: 'monospace', fontFamilyFallback: const ['Courier', 'RobotoMono'])),
      ],
    ]);
  }
}

/// An icon and a text that wraps.
class _IconLine extends StatelessWidget {
  final IconData icon;
  final String text;
  final TextStyle style;

  const _IconLine({super.key, required this.icon, required this.text, required this.style});

  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 16, color: context.dsColors.textMuted)),
        const DsGap(DsSpace.xs),
        Expanded(child: Text(text, style: style)),
      ]);
}

/// The class, the passengers with their seat numbers ("Seat 12") and what
/// was paid (`paidTotal`).
class _TicketDetails extends StatelessWidget {
  final TrBooking ticket;

  const _TicketDetails({required this.ticket});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final TrBooking b = ticket;
    return DsCard.outlined(
      key: const Key('tr_ticket_details'),
      padding: const EdgeInsets.all(DsSpace.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // The spec's order (3.4): the class, the passengers with their seats,
        // then what was paid.
        if (b.classLabel.isNotEmpty) ReTermRow(key: const Key('tr_ticket_class'), "Class".tr, reIso(b.classLabel)),
        if (b.passengers.isNotEmpty) ...[
          const DsGap(DsSpace.sm),
          Text('tr_passengers'.tr, style: t.labelSm.copyWith(color: c.textSecondary)),
          const DsGap(DsSpace.xs),
          for (int i = 0; i < b.passengers.length; i++) _PassengerLine(key: Key('tr_passenger:$i'), passenger: b.passengers[i]),
          const DsGap(DsSpace.xs),
        ],
        if (b.paidTotal != null) ReTermRow(key: const Key('tr_ticket_paid'), "Paid".tr, trTicketMoney(b.paidTotal!, b), strong: true),
      ]),
    );
  }
}

/// A passenger: their seat number and name.
class _PassengerLine extends StatelessWidget {
  final TrPassenger passenger;

  const _PassengerLine({super.key, required this.passenger});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final TrPassenger p = passenger;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpace.xxs),
      child: Wrap(spacing: DsSpace.sm, runSpacing: DsSpace.xxs, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (p.number > 0)
          Container(
            key: Key('tr_seat:${p.number}'),
            padding: const EdgeInsets.symmetric(horizontal: DsSpace.sm, vertical: DsSpace.xxs),
            decoration: BoxDecoration(color: c.brandSoft, borderRadius: DsRadius.brSm),
            child: Text(trSeat(p.number), style: t.labelSm.copyWith(color: c.brandStrong)),
          ),
        if (p.name.isNotEmpty) Text(reIso(p.name), style: t.body),
      ]),
    );
  }
}

/// The ticket's changes, latest first (spec 3.4): the date, Cancelled /
/// Rebooked / Departure changed, the new departure, what was paid.
class _TicketHistory extends StatelessWidget {
  final TrBooking ticket;

  const _TicketHistory({required this.ticket});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final List<TrHistory> changes = TrRules.historyLatestFirst(ticket);
    return DsCard.outlined(
      key: const Key('tr_ticket_history'),
      padding: const EdgeInsets.all(DsSpace.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text("Changes to this ticket".tr, style: t.titleSm),
        for (int i = 0; i < changes.length; i++) ...[
          if (i > 0) const DsDivider(spacing: 1),
          Padding(
            key: Key('tr_history:$i'),
            padding: const EdgeInsets.symmetric(vertical: DsSpace.sm),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Wrap(spacing: DsSpace.sm, runSpacing: DsSpace.xxs, alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(trHistoryLabel(changes[i]), style: t.bodyStrong),
                if (changes[i].at != null) Text(trTicketDay(changes[i].at!, ticket), style: t.caption.copyWith(color: c.textMuted)),
              ]),
              if (changes[i].kind != TrHistoryKind.cancel && (changes[i].to.isNotEmpty || changes[i].toLabel.isNotEmpty))
                _ChangeTarget(key: Key('tr_history_to:$i'), ticket: ticket, change: changes[i]),
              if (changes[i].paid != null)
                Text('Paid @amount'.trParams({'amount': trTicketMoney(changes[i].paid!, ticket)}), style: t.bodySm.copyWith(color: c.textSecondary)),
            ]),
          ),
        ],
      ]),
    );
  }
}

/// "New departure: Yaounde → Douala · Wed 23 Dec 2026 · 07:00" in the app's
/// language: the ticket's own departure when the change moved it there,
/// else the departure [change] names as the server has it; the stored
/// `toLabel` (the website's text) only when that cannot be read.
class _ChangeTarget extends StatefulWidget {
  final TrBooking ticket;
  final TrHistory change;

  const _ChangeTarget({super.key, required this.ticket, required this.change});

  @override
  State<_ChangeTarget> createState() => _ChangeTargetState();
}

class _ChangeTargetState extends State<_ChangeTarget> {
  Future<TrDeparture?>? _read;

  bool get _current => widget.change.to.isNotEmpty && widget.change.to == widget.ticket.departureId;

  @override
  void initState() {
    super.initState();
    if (!_current && widget.change.to.isNotEmpty) {
      _read = TrService.readDeparture(widget.change.to).then<TrDeparture?>((d) => d, onError: (_) => null);
    }
  }

  String _fallback() => widget.change.toLabel.isEmpty ? '' : reIso(widget.change.toLabel);

  Widget _line(BuildContext context, String label) =>
      label.isEmpty ? const SizedBox.shrink() : Text('New departure: @label'.trParams({'label': label}), style: context.dsText.bodySm);

  @override
  Widget build(BuildContext context) {
    final TrBooking b = widget.ticket;
    if (_current) return _line(context, trChangeTarget(b, date: b.departureDate, time: b.departureTime));
    final Future<TrDeparture?>? read = _read;
    if (read == null) return _line(context, _fallback());
    return FutureBuilder<TrDeparture?>(
      future: read,
      builder: (context, snap) {
        final TrDeparture? d = snap.data;
        if (d != null && (d.date.isNotEmpty || d.time.isNotEmpty)) return _line(context, trChangeTarget(b, date: d.date, time: d.time));
        if (snap.connectionState != ConnectionState.done) return const SizedBox.shrink();
        return _line(context, _fallback());
      },
    );
  }
}
