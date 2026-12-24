import 'package:customer/models/section_model.dart';
import 'package:customer/models/travel_model.dart';
import 'package:customer/screen_ui/real_estate/real_estate_widgets.dart' show reIso;
import 'package:customer/screen_ui/travel/travel_widgets.dart';
import 'package:customer/service/travel_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_rules.dart' show ltr;
import 'package:customer/utils/travel_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Spideli Travel (APP-SPEC-TR-TRAVEL section 3.2; design
/// .qa/specs/TRAVEL-DESIGN.md T-D1, T-D4, T-D6): a departure's page, read
/// only and live: the route, the day and time, the arrival (+1 the next
/// day), the duration, the company, the classes with their price and seats
/// left (a full one greyed), the spec's text on tickets, and Book and pay in
/// the bottom bar: the website's page (openTrBook), where the class, the
/// passengers and the payment are chosen. Once the ticket exists, this page
/// is replaced by the ticket's.
///
/// Book is off, with the reason above it, when the departure is cancelled,
/// has left, is not on sale any more (its company), is full, or is missing.
/// Checked again at each event and each build (a departure stays
/// `scheduled` until the hourly job); openTrBook checks it on the server
/// again anyway.
class TravelDepartureScreen extends StatefulWidget {
  final String departureId;
  final SectionModel? section;

  const TravelDepartureScreen({super.key, required this.departureId, this.section});

  @override
  State<TravelDepartureScreen> createState() => _TravelDepartureScreenState();
}

class _TravelDepartureScreenState extends State<TravelDepartureScreen> {
  /// One listener: kept here, made again by Retry.
  late Stream<TrDeparture?> _departure;

  /// Book is opening the website's page (a second tap waits).
  bool _busy = false;

  bool get _signedIn => TrService.uid.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _departure = TrService.watchDeparture(widget.departureId);
  }

  void _retry() {
    setState(() {
      _departure = TrService.watchDeparture(widget.departureId);
    });
  }

  Future<void> _book(TrDeparture d) async {
    if (_busy) return;
    setState(() {
      _busy = true;
    });
    try {
      await openTrBook(d);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  /// Why [d] cannot be booked at [now] (a key of lib/lang), null when it
  /// can.
  static String? _reason(TrDeparture d, DateTime now) {
    if (d.status == TrDepartureStatus.cancelled) return "This departure was cancelled by the company.";
    if (d.status == TrDepartureStatus.departed || (d.departAt != null && !d.departAt!.isAfter(now))) return "This departure has left.";
    if (!TrRules.onSale(d, now)) return TrRules.notOnSaleKey;
    if (!d.hasSeats) return TrRules.fullKey;
    return null;
  }

  Widget _pad(Widget child) => SliverToBoxAdapter(
        child: DsResponsive(
          maxWidth: DsLayout.contentMax,
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg), child: child),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final String title = "tr_departure_label".tr;
    if (!_signedIn) {
      return DsScaffold(title: title, body: ListView(padding: const EdgeInsets.all(DsSpace.lg), children: const [TrGuestState(compact: true)]));
    }
    return StreamBuilder<TrDeparture?>(
      stream: _departure,
      builder: (context, snap) {
        if (snap.hasError) {
          return DsScaffold(
            title: title,
            body: DsErrorState(
              key: const Key('tr_dep_error'),
              message: "Could not load this departure. Check your connection and try again.".tr,
              onRetry: _retry,
            ),
          );
        }
        if (!snap.hasData && snap.connectionState != ConnectionState.done && snap.connectionState != ConnectionState.active) {
          return DsScaffold(title: title, body: const DsSkeletonDetail(key: Key('tr_dep_loading')));
        }
        final TrDeparture? d = snap.data;
        if (d == null) {
          return DsScaffold(
            title: title,
            bottomBar: _bookBar(context, null, null),
            body: DsEmptyState(key: const Key('tr_dep_missing'), icon: Icons.directions_bus_outlined, title: TrRules.departureMissingKey.tr, compact: true),
          );
        }
        final DateTime now = TrService.clock();
        final String? reason = _reason(d, now);
        final String when = trDayTime(d.date, d.time);
        return DsScaffold.collapsing(
          title: title,
          subtitle: when.isEmpty ? null : when,
          bottomBar: _bookBar(context, d, reason),
          slivers: [
            _pad(Padding(padding: const EdgeInsets.only(top: DsSpace.md), child: _summary(context, d))),
            if (d.classes.isNotEmpty) _pad(Padding(padding: const EdgeInsets.only(top: DsSpace.md), child: _classes(context, d))),
            _pad(Padding(padding: const EdgeInsets.only(top: DsSpace.md), child: _notice(context))),
            const SliverToBoxAdapter(child: DsGap(DsSpace.xl)),
          ],
        );
      },
    );
  }

  /// The route, the day, leaving and arriving with the places, the
  /// duration, the company.
  Widget _summary(BuildContext context, TrDeparture d) {
    final t = context.dsText;
    final (String arrival, bool _) = TrRules.arrival(d.time, d.durationMin);
    final int days = TrRules.arrivalDays(d.time, d.durationMin);
    final String duration = trDuration(d.durationMin);
    return DsCard.outlined(
      key: const Key('tr_dep_summary'),
      padding: const EdgeInsets.all(DsSpace.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TrRouteLine(key: const Key('tr_dep_route'), from: d.from, to: d.to, style: t.title),
        if (d.date.isNotEmpty) ...[
          const DsGap(DsSpace.sm),
          _TrFact(icon: Icons.event_outlined, label: "tr_day".tr, value: trDayOf(d.date), valueKey: const Key('tr_dep_day')),
        ],
        _TrStop(
          key: const Key('tr_dep_leave'),
          icon: Icons.trip_origin_rounded,
          label: "tr_departure_label".tr,
          time: trTime(d.time),
          place: d.from,
        ),
        _TrStop(
          key: const Key('tr_dep_arrive'),
          icon: Icons.place_rounded,
          label: "tr_arrival_label".tr,
          time: arrival.isEmpty ? '' : ltr(arrival),
          days: days,
          place: d.to,
        ),
        if (duration.isNotEmpty) _TrFact(icon: Icons.schedule_rounded, label: "Duration".tr, value: duration, valueKey: const Key('tr_dep_duration')),
        if (d.companyName.isNotEmpty) ...[
          const DsGap(DsSpace.sm),
          Text("tr_company".tr, style: t.caption.copyWith(color: context.dsColors.textMuted)),
          const DsGap(DsSpace.xxs),
          TrCompanyLine(key: const Key('tr_dep_company'), name: d.companyName, logo: d.companyLogo),
        ],
      ]),
    );
  }

  /// The classes: price per passenger and seats left; a full one greyed.
  Widget _classes(BuildContext context, TrDeparture d) => DsCard.outlined(
        key: const Key('tr_dep_classes'),
        padding: const EdgeInsets.all(DsSpace.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(header: true, child: Text("Classes".tr, style: context.dsText.titleSm)),
          const DsGap(DsSpace.sm),
          for (final TrClass k in d.classes)
            Padding(
              padding: const EdgeInsets.only(bottom: DsSpace.xs),
              child: TrClassTile(departure: d, travelClass: k),
            ),
        ]),
      );

  /// What a ticket is (spec 3.2's text under the button).
  Widget _notice(BuildContext context) {
    final c = context.dsColors;
    return DsCard.tinted(
      key: const Key('tr_dep_notice'),
      tone: DsTone.info,
      padding: const EdgeInsets.all(DsSpace.md),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(Icons.info_outline_rounded, size: 18, color: c.textSecondary)),
        const DsGap(DsSpace.sm),
        Expanded(
          child: Text(
            "One ticket for all the passengers, each with their seat number. Tickets are not refunded: you can cancel and rebook, or change the departure on the same route, until the end of the validity (the company's fees apply).".tr,
            style: context.dsText.bodySm.copyWith(color: c.textSecondary),
          ),
        ),
      ]),
    );
  }

  /// Book and pay, with why it is off ([reason]) or what comes next. [d]
  /// null: the departure is missing (the page says so).
  Widget _bookBar(BuildContext context, TrDeparture? d, String? reason) {
    final c = context.dsColors;
    final t = context.dsText;
    final bool can = d != null && reason == null;
    final String cancelReason = d != null && d.status == TrDepartureStatus.cancelled ? d.cancelReason : '';
    return DsStickyBar(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (reason != null) ...[
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: const EdgeInsets.only(top: 2), child: Icon(Icons.block_rounded, size: 16, color: c.dangerStrong)),
            const DsGap(DsSpace.xs),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(reason.tr, key: const Key('tr_book_reason'), style: t.bodySm.copyWith(color: c.dangerStrong)),
                if (cancelReason.isNotEmpty) Text('Reason: @reason'.trParams({'reason': reIso(cancelReason)}), key: const Key('tr_cancel_reason'), style: t.caption.copyWith(color: c.textSecondary)),
              ]),
            ),
          ]),
          const DsGap(DsSpace.sm),
        ],
        DsButton.primary(
          key: const Key('tr_book'),
          label: "Book and pay".tr,
          icon: Icons.confirmation_number_outlined,
          expand: true,
          loading: _busy,
          onPressed: can && !_busy ? () => _book(d) : null,
        ),
        if (can) ...[
          const DsGap(DsSpace.xs),
          Text(
            "You choose the class and the passengers on the next page, then pay.".tr,
            key: const Key('tr_book_hint'),
            textAlign: TextAlign.center,
            style: t.caption.copyWith(color: c.textSecondary),
          ),
        ],
      ]),
    );
  }
}

/// Leaving or arriving: the label, the local time ("+1" the next day, "+2"
/// the day after…) and the place.
class _TrStop extends StatelessWidget {
  final IconData icon;
  final String label;
  final String time;

  /// Days after the departure's day (0: none shown).
  final int days;
  final TrPlace place;

  const _TrStop({super.key, required this.icon, required this.label, required this.time, required this.place, this.days = 0});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final String where = trPlace(place);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 16, color: c.brandStrong)),
        const DsGap(DsSpace.sm),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: t.caption.copyWith(color: c.textMuted)),
            Wrap(spacing: DsSpace.sm, runSpacing: DsSpace.xxs, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (time.isNotEmpty) Text(time, style: t.titleSm.tabular),
              if (days > 0) DsBadge(label: ltr('+$days'), tone: DsTone.warning, small: true),
              if (where.isNotEmpty) Text(where, style: t.body),
            ]),
          ]),
        ),
      ]),
    );
  }
}

/// One fact: an icon, its label and its value (under the label when they
/// do not fit side by side).
class _TrFact extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Key? valueKey;

  const _TrFact({required this.icon, required this.label, required this.value, this.valueKey});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 16, color: c.textMuted)),
        const DsGap(DsSpace.sm),
        Expanded(
          child: Wrap(spacing: DsSpace.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(label, style: t.bodySm.copyWith(color: c.textSecondary)),
            Text(value, key: valueKey, style: t.bodyStrong),
          ]),
        ),
      ]),
    );
  }
}
