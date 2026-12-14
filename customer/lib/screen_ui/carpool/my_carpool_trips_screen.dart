import 'package:customer/models/carpool_model.dart';
import 'package:customer/screen_ui/carpool/carpool_request_screen.dart';
import 'package:customer/screen_ui/carpool/carpool_ride_screen.dart';
import 'package:customer/screen_ui/carpool/carpool_widgets.dart';
import 'package:customer/service/carpool_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/carpool_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

// Spideli Carpool for people (APP-SPEC-CARPOOL-PEOPLE-2 sections 3.3, 3.4):
// the passenger's bookings, live, the coming ones first. For each: the
// pick-up and drop-off, the departure, the seats and the price, the status,
// where the money is (held / refunded / paid to the driver) and the refund
// reason as a sentence, the driver and the car (its plate once accepted).
// Cancel an open booking of a ride still published and not departed, after
// being told whether it will be refunded (the free cancellation hours).
// Once the ride is completed, rate the driver (APP-SPEC-CARPOOL-PEOPLE 2.7,
// 3.6); report a problem to Spideli (a complaint with the ride's id) and,
// while on the way, send an SOS (3.7). Phase 3 (APP-SPEC-CARPOOL-PARCELS-3
// 3.3): a parcel shows its weight, category, receiver, status and money and,
// while it is requested or accepted, its delivery code (read from
// `carpool_parcel_codes`, the sender's only) to give to the receiver only.
// Phase 5 (APP-SPEC-CARPOOL-PARCELS-QUISHIBA-5 3.3, 3.4.6): a parcel's
// quantity in its item type's unit; "My shipping requests" with their state
// (open, offer accepted, closed, expired), each opening its offers.
//
// Archetype **A - list**.

class MyCarpoolTripsScreen extends StatefulWidget {
  /// Opens on My shipping requests.
  final bool requests;

  const MyCarpoolTripsScreen({super.key, this.requests = false});

  @override
  State<MyCarpoolTripsScreen> createState() => _MyCarpoolTripsScreenState();
}

class _MyCarpoolTripsScreenState extends State<MyCarpoolTripsScreen> {
  late Stream<List<CpBooking>> _trips = CarpoolService.myTrips();
  late Stream<List<CpParcelRequest>> _requests = CarpoolService.myRequests();
  late bool _requestsTab = widget.requests;

  /// The item types by id: a parcel's icon (phase 5).
  late final Future<Map<String, CpItemType>> _types = CarpoolService.itemTypes();

  /// The rides read, by id (null: not available any more).
  final Map<String, Future<CpRide?>> _rides = {};

  /// The bookings being cancelled, rated or complained about.
  final Set<String> _cancelling = {};

  /// Whether the passenger rated the driver / complained, per booking.
  final Map<String, Future<bool>> _reviewed = {};
  final Map<String, Future<bool>> _complained = {};

  Future<bool> _isReviewed(String id) => _reviewed.putIfAbsent(id, () => CarpoolService.hasReviewed(id));

  Future<bool> _hasComplained(String id) => _complained.putIfAbsent(id, () async {
    try {
      return await CarpoolService.complaintSent(id);
    } catch (e) {
      debugPrint('carpool: complaints not read (${e.runtimeType})');
      return false;
    }
  });

  /// The passenger rates the driver of [b] (phase 1 2.7).
  Future<void> _rate(CpBooking b) async {
    final CpProfile who = await CarpoolService.profile(b.driverId);
    final ({int rating, String comment})? review = await cpAskReview(
      title: "Rate your driver".tr,
      message: 'How was the ride with @name?'.trParams({'name': who.firstName.isEmpty ? "your driver".tr : who.firstName}),
    );
    if (review == null || !mounted) return;
    setState(() => _cancelling.add('review_${b.id}'));
    try {
      await CarpoolService.submitReview(b, rating: review.rating, comment: review.comment);
      ShowToastDialog.showToast("Thank you, your review is sent.".tr);
      if (mounted) {
        setState(() {
          _reviewed[b.id] = Future.value(true);
        });
      }
    } catch (e) {
      cpShowError(e, refused: "This booking can no longer be rated.");
    } finally {
      if (mounted) setState(() => _cancelling.remove('review_${b.id}'));
    }
  }

  /// The passenger reports a problem with the ride of [b] (phase 1 3.7).
  Future<void> _complain(CpBooking b) async {
    final ({String title, String description})? c = await cpAskComplaint();
    if (c == null || !mounted) return;
    setState(() => _cancelling.add('complaint_${b.id}'));
    try {
      await CarpoolService.sendComplaint(b, title: c.title, description: c.description);
      ShowToastDialog.showToast("Your complaint is sent. Spideli's team will contact you.".tr);
      if (mounted) {
        setState(() {
          _complained[b.id] = Future.value(true);
        });
      }
    } catch (e) {
      cpShowError(e, refused: "Your complaint could not be sent. Please try again.");
    } finally {
      if (mounted) setState(() => _cancelling.remove('complaint_${b.id}'));
    }
  }

  Future<CpRide?> _ride(String id) => _rides.putIfAbsent(id, () async {
    try {
      return await CarpoolService.ride(id);
    } catch (e) {
      debugPrint('carpool: ride not read (${e.runtimeType})');
      Future<void>.delayed(Duration.zero, () => _rides.remove(id));
      return null;
    }
  });

  Future<void> _reload() async {
    setState(() {
      _rides.clear();
      _trips = CarpoolService.myTrips();
      _requests = CarpoolService.myRequests();
    });
  }

  Future<void> _cancel(CpBooking b, CpRide ride) async {
    final CpSettings settings = await CarpoolService.settings(b.sectionId.isNotEmpty ? b.sectionId : ride.sectionId);
    final DateTime departure = ride.departureAt ?? b.departureAt!;
    final DateTime now = CarpoolService.clock();
    final int hours = settings.freeCancelHours;
    final bool free = CpRules.freeCancel(departureAt: departure, freeCancelHours: hours, now: now);
    final String amount = cpMoney(b.total, regionId: b.regionId, currency: b.currency);
    // Near the limit the server's time of the cancel decides.
    final bool close = CpRules.freeCancelUntil(departure, hours).difference(now).inMinutes.abs() < 10;
    final String message = [
      free
          ? (hours == 0
                ? 'You are refunded in full (@amount) to your Spideli wallet.'.trParams({'amount': amount})
                : 'You are refunded in full (@amount) to your Spideli wallet: you cancel at least @time before departure.'.trParams({'amount': amount, 'time': cpHours(hours)}))
          : (hours == 0
                ? 'You will not be refunded (@amount). The driver is paid when the ride is completed.'.trParams({'amount': amount})
                : 'You will not be refunded (@amount): free cancellation ended @time before departure. The driver is paid when the ride is completed.'.trParams({
                    'amount': amount,
                    'time': cpHours(hours),
                  })),
      if (close) "It is close to the limit: the time of the server when you cancel decides.".tr,
    ].join('\n\n');
    if (!mounted) return;
    final bool sure = await DsDialog.confirm(title: "Cancel this booking?".tr, message: message, confirmLabel: "Cancel the booking".tr, cancelLabel: "Keep the booking".tr, destructive: true);
    if (!sure || !mounted) return;
    setState(() => _cancelling.add(b.id));
    try {
      await CarpoolService.cancelBooking(b.id);
      ShowToastDialog.showToast((free ? "Your booking is cancelled. The refund reaches your wallet within minutes." : "Your booking is cancelled.").tr);
    } catch (e) {
      cpShowError(e, refused: "This booking can no longer be cancelled.");
    } finally {
      if (mounted) setState(() => _cancelling.remove(b.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    return DsScaffold(
      title: "My carpool trips".tr,
      maxContentWidth: DsLayout.contentMax,
      body: StreamBuilder<List<CpParcelRequest>>(
        stream: _requests,
        builder: (context, req) {
          // The tabs once the customer has posted a request (phase 5 3.4.6).
          final bool tabs = _requestsTab || (req.data?.isNotEmpty ?? false);
          final Widget content = _requestsTab ? _requestList(context, req) : _tripList(context);
          // One layout with or without the tabs: the list stays where it is
          // when the requests arrive. Moved, the trips list would listen
          // again to the same live stream, which repeats nothing: it would
          // show its placeholders until a booking changes (seen on the AVD,
          // 10 Dec 2026, when the trips came before the requests).
          return Column(
            children: [
              if (tabs)
                Padding(
                  padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.sm, DsSpace.lg, 0),
                  child: DsSegmentedTabs(
                    key: const Key('cp_trips_tabs'),
                    segments: [
                      DsSegment("Trips".tr, icon: Icons.confirmation_number_outlined),
                      DsSegment("My shipping requests".tr, icon: Icons.post_add_rounded),
                    ],
                    index: _requestsTab ? 1 : 0,
                    onChanged: (i) => setState(() {
                      _requestsTab = i == 1;
                    }),
                  ),
                ),
              Expanded(key: const ValueKey('cp_trips_body'), child: content),
            ],
          );
        },
      ),
    );
  }

  /// The customer's shipping requests, newest first (phase 5 3.4.6).
  Widget _requestList(BuildContext context, AsyncSnapshot<List<CpParcelRequest>> snap) {
    if (snap.hasError) return DsErrorState(message: "Could not load your shipping requests. Check your connection and try again.".tr, onRetry: _reload);
    if (!snap.hasData) return const DsSkeletonList(itemCount: 3);
    final List<CpParcelRequest> list = snap.data!;
    if (list.isEmpty) {
      return DsEmptyState(
        key: const Key('cp_my_requests_empty'),
        icon: Icons.post_add_rounded,
        title: "No shipping request yet".tr,
        message: "Post one from Send a parcel > Shipping requests: travellers make offers.".tr,
      );
    }
    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
        children: [
          for (int i = 0; i < list.length; i++)
            DsFadeSlideIn(
              index: i,
              child: _MyRequestCard(key: ValueKey(list[i].id), request: list[i]),
            ),
        ],
      ),
    );
  }

  Widget _tripList(BuildContext context) {
    return StreamBuilder<List<CpBooking>>(
      stream: _trips,
      builder: (context, snap) {
        if (snap.hasError) {
          return DsErrorState(message: "Could not load your trips. Check your connection and try again.".tr, onRetry: _reload);
        }
        if (!snap.hasData) return const DsSkeletonList(itemCount: 4);
        final List<CpBooking> trips = snap.data!;
        if (trips.isEmpty) {
          return DsEmptyState(icon: Icons.confirmation_number_outlined, title: "No carpool trip yet".tr, message: "Book a seat or send a parcel from a ride's page: your bookings show here.".tr);
        }
        return RefreshIndicator(
          onRefresh: _reload,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
            children: [
              FutureBuilder<CpSettings>(
                future: CarpoolService.settings(trips.first.sectionId),
                builder: (context, s) => Padding(
                  padding: const EdgeInsets.only(bottom: DsSpace.md),
                  child: CpTermsNote(freeCancelHours: (s.data ?? const CpSettings()).freeCancelHours),
                ),
              ),
              for (int i = 0; i < trips.length; i++)
                DsFadeSlideIn(
                  index: i,
                  child: _TripCard(
                    key: ValueKey(trips[i].id),
                    booking: trips[i],
                    types: _types,
                    ride: _ride(trips[i].rideId),
                    cancelling: _cancelling.contains(trips[i].id),
                    onCancel: (ride) => _cancel(trips[i], ride),
                    reviewed: _isReviewed(trips[i].id),
                    rating: _cancelling.contains('review_${trips[i].id}'),
                    onRate: () => _rate(trips[i]),
                    complained: _hasComplained(trips[i].id),
                    complaining: _cancelling.contains('complaint_${trips[i].id}'),
                    onComplain: () => _complain(trips[i]),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// One of the customer's shipping requests: from → to, the item type and
/// quantity, its state, the window; it opens the offers.
class _MyRequestCard extends StatelessWidget {
  final CpParcelRequest request;

  const _MyRequestCard({super.key, required this.request});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final CpParcelRequest r = request;
    final (String, DsTone) state = cpRequestState(r);
    return DsCard.outlined(
      key: Key('cp_my_request_${r.id}'),
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      onTap: () => Get.to(() => CarpoolRequestScreen(requestId: r.id, initial: r), preventDuplicates: false),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text('${r.from.name} → ${r.to.name}', maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm),
              ),
              const DsGap(DsSpace.sm),
              DsBadge(key: Key('cp_my_request_state_${r.id}'), label: state.$1, tone: state.$2, small: true),
            ],
          ),
          const DsGap(DsSpace.sm),
          CpItemTypeLabel(
            icon: r.categoryIcon,
            title: r.categoryTitle,
            detail: cpQuantity(r.countUnit, r.quantity, bagKg: r.bagKg),
            size: 24,
          ),
          const DsGap(DsSpace.xs),
          Text('Needed between @dates'.trParams({'dates': cpWindow(r.dateFrom, r.dateTo)}), style: t.caption.copyWith(color: c.textSecondary)),
          Text(cpPosted(r.createdAt), style: t.caption.copyWith(color: c.textMuted)),
          if (r.status == CpRequestStatus.cancelled && r.cancelReason.isNotEmpty)
            Text('@who: @reason'.trParams({'who': "Spideli's reason".tr, 'reason': cpIsolate(context, r.cancelReason)}), style: t.bodySm.copyWith(color: c.textSecondary)),
          const DsGap(DsSpace.xs),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Text("See the offers".tr, style: t.bodySm.copyWith(color: c.brand)),
          ),
        ],
      ),
    );
  }
}

class _TripCard extends StatelessWidget {
  final CpBooking booking;
  final Future<Map<String, CpItemType>> types;
  final Future<CpRide?> ride;
  final bool cancelling;
  final ValueChanged<CpRide> onCancel;
  final Future<bool> reviewed;
  final bool rating;
  final VoidCallback onRate;
  final Future<bool> complained;
  final bool complaining;
  final VoidCallback onComplain;

  const _TripCard({
    super.key,
    required this.booking,
    required this.types,
    required this.ride,
    required this.cancelling,
    required this.onCancel,
    required this.reviewed,
    required this.rating,
    required this.onRate,
    required this.complained,
    required this.complaining,
    required this.onComplain,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final CpBooking b = booking;
    String money(num v) => cpMoney(v, regionId: b.regionId, currency: b.currency);
    return FutureBuilder<CpRide?>(
      future: ride,
      builder: (context, rideSnap) {
        final CpRide? r = rideSnap.data;
        final bool canCancel = CpRules.canCancelBooking(b, ride: r, uid: CarpoolService.uid, now: CarpoolService.clock());
        return DsCard.outlined(
          key: Key('cp_trip_${b.id}'),
          margin: const EdgeInsets.only(bottom: DsSpace.md),
          padding: const EdgeInsets.all(DsSpace.md),
          onTap: r == null
              ? null
              : () => Get.to(
                  () => CarpoolRideScreen(
                    rideId: r.id,
                    initial: r,
                    pickupIndex: b.fromOffer ? null : b.pickupIndex,
                    dropoffIndex: b.fromOffer ? null : b.dropoffIndex,
                    seats: b.seats,
                    // A parcel booked on the ride: its item type and quantity.
                    parcel: b.isParcel && !b.fromOffer,
                    itemTypeId: b.isParcel && !b.fromOffer ? b.categoryId : null,
                    quantity: b.isParcel && !b.fromOffer ? b.quantity : null,
                  ),
                  preventDuplicates: false,
                ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DsIconWell(icon: b.isParcel ? Icons.inventory_2_outlined : Icons.directions_car_outlined, size: 44),
                  const DsGap(DsSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${b.pickup.name} → ${b.dropoff.name}', maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm),
                        if (b.departureAt != null) Text(cpWhen(b.departureAt!), style: t.bodySm.copyWith(color: c.textSecondary)),
                      ],
                    ),
                  ),
                ],
              ),
              const DsGap(DsSpace.sm),
              Wrap(
                spacing: DsSpace.xs,
                runSpacing: DsSpace.xs,
                children: [
                  DsBadge(key: Key('cp_trip_status_${b.id}'), label: cpBookingStatusLabel(b), tone: cpBookingStatusTone(b.status), small: true),
                  if (b.paymentStatus.isNotEmpty)
                    DsBadge(key: Key('cp_trip_payment_${b.id}'), label: cpPaymentLabel(b.paymentStatus), tone: cpPaymentTone(b.paymentStatus), icon: cpPaymentIcon(b.paymentStatus), small: true),
                  if (r != null && r.status == CpRideStatus.cancelled) DsBadge(label: "Ride cancelled".tr, tone: DsTone.danger, small: true),
                ],
              ),
              const DsGap(DsSpace.sm),
              if (b.isParcel) ...[
                FutureBuilder<Map<String, CpItemType>>(
                  future: types,
                  builder: (context, s) => Padding(
                    padding: const EdgeInsets.only(bottom: DsSpace.xxs),
                    child: CpItemTypeLabel(
                      key: Key('cp_trip_parcel_${b.id}'),
                      icon: s.data?[b.categoryId]?.icon ?? CpItemType.defaultIcon,
                      title: b.categoryTitle.isEmpty ? "Parcel".tr : b.categoryTitle,
                      detail: cpQuantity(b.countUnit, b.quantity, bagKg: b.bagKg),
                      size: 24,
                    ),
                  ),
                ),
                if (b.fromOffer)
                  Text(
                    "From an offer on your shipping request".tr,
                    key: Key('cp_trip_from_offer_${b.id}'),
                    style: t.bodySm.copyWith(color: c.textSecondary),
                  ),
                if (b.contents.isNotEmpty) _line(context, "Contents".tr, cpIsolate(context, b.contents)),
                if (b.receiverName.isNotEmpty || b.receiverPhone.isNotEmpty)
                  _line(context, "Receiver".tr, [b.receiverName, b.receiverPhone].where((s) => s.isNotEmpty).map((s) => cpIsolate(context, s)).join(' · ')),
              ] else
                _line(context, "Seats".tr, '${cpSeats(b.seats)} × ${money(b.seatPrice)}'),
              _line(context, "Paid".tr, money(b.total)),
              if (b.isParcel && b.isOpen) _ParcelCodeBox(key: ValueKey('code_${b.id}'), bookingId: b.id),
              if (b.isParcel && b.status == CpBookingStatus.accepted && b.deliveryCodeLocked)
                Padding(
                  padding: const EdgeInsets.only(top: DsSpace.xs),
                  child: Text("The driver typed 5 wrong codes: Spideli will check the delivery with you.".tr, style: t.bodySm.copyWith(color: c.warningStrong)),
                ),
              FutureBuilder<CpSettings>(
                future: CarpoolService.settings(b.sectionId),
                builder: (context, s) {
                  final String? sentence = cpRefundSentence(b, freeCancelHours: s.data?.freeCancelHours);
                  if (sentence == null) return const SizedBox.shrink();
                  return Container(
                    key: Key('cp_trip_refund_${b.id}'),
                    margin: const EdgeInsets.only(top: DsSpace.sm),
                    padding: const EdgeInsets.all(DsSpace.sm),
                    decoration: BoxDecoration(color: b.paymentStatus == CpPayment.refunded ? c.infoSoft : c.surfaceAlt, borderRadius: BorderRadius.circular(DsRadius.md)),
                    child: Text(sentence, style: t.bodySm.copyWith(color: c.textPrimary)),
                  );
                },
              ),
              if (r != null && r.cancelReason.isNotEmpty && r.status == CpRideStatus.cancelled) ...[
                const DsGap(DsSpace.xs),
                _line(context, (r.cancelledBy == 'admin' ? "Spideli's reason" : "The driver's reason").tr, r.cancelReason),
              ],
              const DsGap(DsSpace.sm),
              CpPersonLine(uid: b.driverId, role: (r?.vehicle.label ?? '').isEmpty ? "cp_driver".tr : r!.vehicle.label, size: 32),
              if (r != null && CpRules.showsPlate(b) && r.vehicle.plateNumber.isNotEmpty) ...[const DsGap(DsSpace.xs), _line(context, "Plate".tr, r.vehicle.plateNumber)],
              if (r != null && CpRules.canReview(b, ride: r, uid: CarpoolService.uid))
                FutureBuilder<bool>(
                  future: reviewed,
                  builder: (context, done) {
                    if (!done.hasData) return const SizedBox.shrink();
                    if (done.data!) {
                      return Padding(
                        padding: const EdgeInsets.only(top: DsSpace.xs),
                        child: Text(
                          "You rated this driver.".tr,
                          key: Key('cp_trip_rated_${b.id}'),
                          style: t.caption.copyWith(color: c.textMuted),
                        ),
                      );
                    }
                    return Padding(
                      padding: const EdgeInsets.only(top: DsSpace.sm),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: DsButton.secondary(
                          key: Key('cp_trip_rate_${b.id}'),
                          label: "Rate the driver".tr,
                          icon: Icons.star_outline_rounded,
                          size: DsButtonSize.sm,
                          loading: rating,
                          onPressed: rating ? null : onRate,
                        ),
                      ),
                    );
                  },
                ),
              if (r != null && (b.status == CpBookingStatus.accepted || b.status == CpBookingStatus.completed || b.status == CpBookingStatus.delivered))
                Padding(
                  padding: const EdgeInsets.only(top: DsSpace.sm),
                  child: Wrap(
                    spacing: DsSpace.sm,
                    runSpacing: DsSpace.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      // An SOS is for those in the car: not for a parcel's sender.
                      if (!b.isParcel && r.status == CpRideStatus.ongoing && b.status == CpBookingStatus.accepted) CpSosButton(ride: r, bookingId: b.id),
                      FutureBuilder<bool>(
                        future: complained,
                        builder: (context, sent) => sent.data == true
                            ? Text(
                                "Complaint sent to Spideli.".tr,
                                key: Key('cp_trip_complained_${b.id}'),
                                style: t.caption.copyWith(color: c.textMuted),
                              )
                            : DsButton.ghost(
                                key: Key('cp_trip_complain_${b.id}'),
                                label: "Report a problem".tr,
                                icon: Icons.report_outlined,
                                size: DsButtonSize.sm,
                                loading: complaining,
                                onPressed: complaining || !sent.hasData ? null : onComplain,
                              ),
                      ),
                    ],
                  ),
                ),
              if (canCancel) ...[
                const DsGap(DsSpace.sm),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: DsButton.dangerTonal(
                    key: Key('cp_cancel_${b.id}'),
                    label: "Cancel the booking".tr,
                    size: DsButtonSize.sm,
                    loading: cancelling,
                    onPressed: cancelling ? null : () => onCancel(r!),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _line(BuildContext context, String label, String value) {
    final c = context.dsColors;
    final t = context.dsText;
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$label: ',
            style: t.bodySm.copyWith(color: c.textMuted),
          ),
          TextSpan(
            text: value,
            style: t.bodySm.copyWith(color: c.textPrimary),
          ),
        ],
      ),
    );
  }
}

/// The parcel's delivery code, live (phase 3 3.3): the sender's only.
class _ParcelCodeBox extends StatefulWidget {
  final String bookingId;

  const _ParcelCodeBox({super.key, required this.bookingId});

  @override
  State<_ParcelCodeBox> createState() => _ParcelCodeBoxState();
}

class _ParcelCodeBoxState extends State<_ParcelCodeBox> {
  // One listener for the box's life (Firestore's stream does not replay its
  // last snapshot to a second listener).
  late final Stream<String?> _code = CarpoolService.watchParcelCode(widget.bookingId);

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return StreamBuilder<String?>(
      stream: _code,
      builder: (context, snap) {
        final String? code = snap.data;
        return Container(
          key: Key('cp_parcel_code_box_${widget.bookingId}'),
          margin: const EdgeInsets.only(top: DsSpace.sm),
          padding: const EdgeInsets.all(DsSpace.md),
          decoration: BoxDecoration(color: c.brandSoft, borderRadius: BorderRadius.circular(DsRadius.md)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text("Delivery code".tr, style: t.caption.copyWith(color: c.textSecondary)),
              const DsGap(DsSpace.xxs),
              if (code != null)
                SelectableText(
                  code.length == 6 ? '${code.substring(0, 3)} ${code.substring(3)}' : code,
                  key: Key('cp_parcel_code_${widget.bookingId}'),
                  style: t.headline.copyWith(color: c.brand, letterSpacing: 4).tabular,
                )
              else
                Text(
                  snap.hasError ? "Could not load the delivery code. Check your connection.".tr : "Your delivery code shows here once your payment is confirmed.".tr,
                  key: Key('cp_parcel_code_waiting_${widget.bookingId}'),
                  style: t.bodySm.copyWith(color: c.textSecondary),
                ),
              const DsGap(DsSpace.xs),
              Text("Give this code to the receiver only. The driver types it when handing the parcel over.".tr, style: t.bodySm.copyWith(color: c.textPrimary)),
            ],
          ),
        );
      },
    );
  }
}
