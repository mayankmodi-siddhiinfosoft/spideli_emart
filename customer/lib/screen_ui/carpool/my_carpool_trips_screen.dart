import 'package:customer/models/carpool_model.dart';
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
//
// Archetype **A - list**.

class MyCarpoolTripsScreen extends StatefulWidget {
  const MyCarpoolTripsScreen({super.key});

  @override
  State<MyCarpoolTripsScreen> createState() => _MyCarpoolTripsScreenState();
}

class _MyCarpoolTripsScreenState extends State<MyCarpoolTripsScreen> {
  late Stream<List<CpBooking>> _trips = CarpoolService.myTrips();

  /// The rides read, by id (null: not available any more).
  final Map<String, Future<CpRide?>> _rides = {};

  /// The bookings being cancelled.
  final Set<String> _cancelling = {};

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
      body: StreamBuilder<List<CpBooking>>(
        stream: _trips,
        builder: (context, snap) {
          if (snap.hasError) {
            return DsErrorState(message: "Could not load your trips. Check your connection and try again.".tr, onRetry: _reload);
          }
          if (!snap.hasData) return const DsSkeletonList(itemCount: 4);
          final List<CpBooking> trips = snap.data!;
          if (trips.isEmpty) {
            return DsEmptyState(icon: Icons.confirmation_number_outlined, title: "No carpool trip yet".tr, message: "Book a seat from a ride's page: your bookings show here.".tr);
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
                      ride: _ride(trips[i].rideId),
                      cancelling: _cancelling.contains(trips[i].id),
                      onCancel: (ride) => _cancel(trips[i], ride),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _TripCard extends StatelessWidget {
  final CpBooking booking;
  final Future<CpRide?> ride;
  final bool cancelling;
  final ValueChanged<CpRide> onCancel;

  const _TripCard({super.key, required this.booking, required this.ride, required this.cancelling, required this.onCancel});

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
          onTap: r == null ? null : () => Get.to(() => CarpoolRideScreen(rideId: r.id, initial: r, pickupIndex: b.pickupIndex, dropoffIndex: b.dropoffIndex, seats: b.seats), preventDuplicates: false),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const DsIconWell(icon: Icons.directions_car_outlined, size: 44),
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
              _line(context, "Seats".tr, '${cpSeats(b.seats)} × ${money(b.seatPrice)}'),
              _line(context, "Paid".tr, money(b.total)),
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
              if (r != null && r.cancelReason.isNotEmpty && r.status == CpRideStatus.cancelled) ...[const DsGap(DsSpace.xs), _line(context, "The driver's reason".tr, r.cancelReason)],
              const DsGap(DsSpace.sm),
              CpPersonLine(uid: b.driverId, role: (r?.car.label ?? '').isEmpty ? "cp_driver".tr : r!.car.label, size: 32),
              if (r != null && CpRules.showsPlate(b) && r.car.plate.isNotEmpty) ...[const DsGap(DsSpace.xs), _line(context, "Plate".tr, r.car.plate)],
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
