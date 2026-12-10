import 'dart:math';

import 'package:customer/constant/constant.dart';
import 'package:customer/models/carpool_model.dart';
import 'package:customer/screen_ui/carpool/carpool_widgets.dart';
import 'package:customer/screen_ui/carpool/driver_ride_screen.dart';
import 'package:customer/screen_ui/carpool/my_carpool_trips_screen.dart';
import 'package:customer/screen_ui/finance/finance_topup_screen.dart';
import 'package:customer/service/carpool_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/carpool_rules.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

// Spideli Carpool for people (APP-SPEC-CARPOOL-PEOPLE-2 sections 1, 3.1,
// 3.4): a ride's page. Its route and stop-overs, the departure, the driver,
// the car without its plate (the plate once the driver accepted one of the
// passenger's bookings), the notes; the passenger chooses the pick-up, the
// drop-off and the seats and sees the price. "Book and pay" opens the
// website's ride page in the app's browser (spec 3.1 a: the website's
// server books and takes the payment; the app never creates a booking),
// then My trips once the booking is there. The terms (spec 3.4).
//
// Archetype **B - detail**.

class CarpoolRideScreen extends StatefulWidget {
  final String rideId;
  final CpRide? initial;
  final int? pickupIndex;
  final int? dropoffIndex;
  final int seats;

  const CarpoolRideScreen({super.key, required this.rideId, this.initial, this.pickupIndex, this.dropoffIndex, this.seats = 1});

  @override
  State<CarpoolRideScreen> createState() => _CarpoolRideScreenState();
}

class _CarpoolRideScreenState extends State<CarpoolRideScreen> {
  late Stream<CpRide?> _ride = CarpoolService.watchRide(widget.rideId);
  late Stream<List<CpBooking>> _mine = CarpoolService.myBookingsOn(widget.rideId);
  Future<CpSettings>? _settings;
  late int _pickup = widget.pickupIndex ?? 0;
  late int _dropoff = widget.dropoffIndex ?? -1;
  late int _seats = max(1, widget.seats);
  bool _opening = false;

  String get _uid => CarpoolService.uid;

  void _reload() => setState(() {
    _ride = CarpoolService.watchRide(widget.rideId);
    _mine = CarpoolService.myBookingsOn(widget.rideId);
  });

  Future<void> _book(CpRide ride, int pickup, int dropoff, int seats) async {
    if (Constant.userModel == null || _uid.isEmpty) {
      await cpAskToSignIn();
      return;
    }
    setState(() => _opening = true);
    final Set<String> before;
    final Set<String> returned;
    final Map<String, String>? headers;
    try {
      await TransactionGuard.requireOnline();
      // The bookings already there: the one the website makes is the new one.
      before = await CarpoolService.myBookingIdsOn(ride.id);
      // And the payments given back so far (seats gone while paying).
      returned = await CarpoolService.myReturnedPaymentIds();
      // The website identifies the passenger by it (else they sign in there).
      headers = await websiteAuthHeaders();
    } catch (e) {
      debugPrint('carpool: booking page not opened (${e.runtimeType})');
      TransactionGuard.show(e);
      if (mounted) setState(() => _opening = false);
      return;
    }
    if (!mounted) return;
    setState(() => _opening = false);
    final Map<String, dynamic>? result = await openWebsitePage(
      FinanceTopupScreen(
        topupId: ride.id,
        title: "Book and pay".tr,
        page: CpRules.bookingPage(ride.id, pickupIndex: pickup, dropoffIndex: dropoff, seats: seats, base: cpSiteBase()),
        leaveMessage: "If you already paid, your booking shows in My trips once the payment is confirmed, even if you leave.".tr,
        status: CarpoolService.watchBookingOutcome(ride.id, bookings: before, returned: returned),
        readNow: () => CarpoolService.readBookingOutcome(ride.id, bookings: before, returned: returned),
        headers: headers,
        isFinal: (d) => (d?['id'] ?? '').toString().isNotEmpty || d?['returned'] != null,
      ),
    );
    if (!mounted) return;
    if ((result?['id'] ?? '').toString().isNotEmpty) {
      ShowToastDialog.showToast("Your seat is booked and paid. The driver answers before departure.".tr);
      Get.off(() => const MyCarpoolTripsScreen());
    } else if (result?['returned'] is num) {
      // Paid, but the seats went meanwhile: the website gave the money back.
      await DsDialog.show<void>(
        DsDialog(
          title: "Seats no longer available".tr,
          message: "Those seats were taken while you were paying, so @amount is back in your Spideli wallet.".trParams({
            'amount': cpMoney(result!['returned'] as num, regionId: ride.regionId, currency: ride.currency),
          }),
          icon: Icons.event_busy_outlined,
          tone: DsTone.info,
          primaryLabel: "Close".tr,
          onPrimary: () => Get.back(),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<CpRide?>(
      stream: _ride,
      initialData: widget.initial,
      builder: (context, snap) {
        if (snap.hasError && widget.initial == null) {
          return DsScaffold(
            title: "Carpool ride".tr,
            body: DsErrorState(message: "Could not load this ride. Check your connection and try again.".tr, onRetry: _reload),
          );
        }
        final CpRide? ride = snap.data;
        if (ride == null) {
          return DsScaffold(
            title: "Carpool ride".tr,
            body: snap.connectionState == ConnectionState.waiting
                ? const DsSkeletonList(itemCount: 3)
                : DsEmptyState(icon: Icons.directions_car_outlined, title: "This ride is no longer available".tr),
          );
        }
        _settings ??= CarpoolService.settings(ride.sectionId);
        // The passenger's bookings of this ride: the plate once one is accepted.
        return StreamBuilder<List<CpBooking>>(stream: _mine, builder: (context, mine) => _body(context, ride, mine.data ?? const <CpBooking>[]));
      },
    );
  }

  Widget _body(BuildContext context, CpRide ride, List<CpBooking> mine) {
    final c = context.dsColors;
    final t = context.dsText;
    final DateTime now = CarpoolService.clock();
    final List<CpPoint> points = ride.points;
    final int last = points.length - 1;
    final int pickup = _pickup.clamp(0, last - 1);
    final int dropoff = (_dropoff <= pickup || _dropoff > last) ? last : _dropoff;
    final int seatsMax = max(1, min(CpRules.maxSeats, ride.seatsLeft));
    final int seats = _seats.clamp(1, seatsMax);
    final num seatPrice = CpRules.seatPrice(ride, pickup, dropoff);
    final bool own = _uid.isNotEmpty && ride.driverId == _uid;
    final bool bookable = CpRules.bookable(ride, uid: _uid, now: now, seats: seats);
    final String? notBookable = own
        ? null
        : !ride.isPublished
        ? "This ride is no longer open for booking.".tr
        : CpRules.departed(ride.departureAt, now)
        ? "This ride has left.".tr
        : ride.seatsLeft == 0
        ? "This ride is full.".tr
        : null;
    String money(num v) => cpMoney(v, regionId: ride.regionId, currency: ride.currency);

    return DsScaffold(
      title: "Carpool ride".tr,
      maxContentWidth: DsLayout.contentMax,
      bottomBar: DsStickyBar(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (notBookable != null) ...[
              Text(
                notBookable,
                key: const Key('cp_not_bookable'),
                textAlign: TextAlign.center,
                style: t.bodySm.copyWith(color: c.textSecondary),
              ),
              const DsGap(DsSpace.xs),
            ],
            if (own)
              DsButton.secondary(
                key: const Key('cp_manage_ride'),
                label: "Manage my ride".tr,
                icon: Icons.tune_rounded,
                expand: true,
                onPressed: () => Get.off(() => CarpoolDriverRideScreen(rideId: ride.id, initial: ride)),
              )
            else
              DsButton.primary(
                key: const Key('cp_book'),
                label: 'Book and pay @amount'.trParams({'amount': money(seatPrice * seats)}),
                icon: Icons.lock_outline_rounded,
                expand: true,
                loading: _opening,
                onPressed: bookable && !_opening ? () => _book(ride, pickup, dropoff, seats) : null,
              ),
          ],
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
        children: [
          Wrap(
            spacing: DsSpace.xs,
            runSpacing: DsSpace.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (!ride.isPublished) DsBadge(label: cpRideStatusLabel(ride.status), tone: cpRideStatusTone(ride.status), small: true),
              DsBadge(
                label: ride.seatsLeft == 1 ? "1 seat left".tr : '@n seats left'.trParams({'n': '${ride.seatsLeft}'}),
                tone: ride.seatsLeft == 0 ? DsTone.danger : DsTone.brand,
                icon: Icons.event_seat_outlined,
                small: true,
              ),
            ],
          ),
          const DsGap(DsSpace.md),
          CpRouteView(points: points, pickup: own ? null : pickup, dropoff: own ? null : dropoff, departureAt: ride.departureAt),
          if (!own) ...[
            DsFormSection(
              title: "Your trip".tr,
              icon: Icons.alt_route_rounded,
              children: [
                DsDropdown<int>(
                  key: const Key('cp_pickup'),
                  label: "Pick-up".tr,
                  value: pickup,
                  items: [
                    for (int i = 0; i < last; i++)
                      DropdownMenuItem(
                        value: i,
                        child: Text(points[i].name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (i) => setState(() {
                    _pickup = i ?? 0;
                    if (_dropoff <= _pickup) _dropoff = -1;
                  }),
                ),
                DsDropdown<int>(
                  key: const Key('cp_dropoff'),
                  label: "Drop-off".tr,
                  value: dropoff,
                  items: [
                    for (int i = pickup + 1; i <= last; i++)
                      DropdownMenuItem(
                        value: i,
                        child: Text(points[i].name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (i) => setState(() => _dropoff = i ?? -1),
                ),
                Row(
                  children: [
                    Expanded(child: Text("Seats".tr, style: t.bodyStrong)),
                    CpSeatsStepper(value: seats, max: seatsMax, onChanged: (n) => setState(() => _seats = n), keyPrefix: 'cp_ride_seats'),
                  ],
                ),
                const DsGap(DsSpace.sm),
                _row(context, "Price per seat".tr, money(seatPrice), key: const Key('cp_seat_price')),
                _row(context, seats == 1 ? "Total for 1 seat".tr : 'Total for @n seats'.trParams({'n': '$seats'}), money(seatPrice * seats), strong: true, key: const Key('cp_total')),
              ],
            ),
          ],
          DsFormSection(
            title: "Driver and car".tr,
            icon: Icons.directions_car_outlined,
            children: [
              CpPersonLine(uid: ride.driverId, role: own ? "You".tr : "cp_driver".tr),
              const DsGap(DsSpace.md),
              if (ride.car.label.isNotEmpty) _row(context, "Car".tr, ride.car.label),
              if ((own || mine.any(CpRules.showsPlate)) && ride.car.plate.isNotEmpty)
                _row(context, "Plate".tr, ride.car.plate, key: const Key('cp_plate'))
              else
                Text(
                  "The plate shows once the driver accepts your booking.".tr,
                  key: const Key('cp_plate_hidden'),
                  style: t.caption.copyWith(color: c.textMuted),
                ),
              if (ride.notes.isNotEmpty) ...[const DsGap(DsSpace.sm), Text(ride.notes, style: t.body.copyWith(color: c.textSecondary))],
            ],
          ),
          if (!own && mine.isNotEmpty)
            DsFormSection(
              title: "Your bookings of this ride".tr,
              icon: Icons.confirmation_number_outlined,
              children: [
                for (final CpBooking b in mine)
                  DsListTile(
                    title: '${cpSeats(b.seats)} · ${b.pickup.name} → ${b.dropoff.name}',
                    subtitle: cpBookingStatusLabel(b),
                    leadingIcon: Icons.event_seat_outlined,
                    showChevron: true,
                    padding: EdgeInsets.zero,
                    onTap: () => Get.to(() => const MyCarpoolTripsScreen()),
                  ),
              ],
            ),
          const DsGap(DsSpace.md),
          FutureBuilder<CpSettings>(
            future: _settings,
            builder: (context, s) => CpTermsNote(freeCancelHours: (s.data ?? const CpSettings()).freeCancelHours),
          ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, String label, String value, {bool strong = false, Key? key}) {
    final c = context.dsColors;
    final t = context.dsText;
    return Padding(
      key: key,
      padding: const EdgeInsets.symmetric(vertical: DsSpace.xxs),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: t.body.copyWith(color: c.textSecondary)),
          ),
          Text(value, style: strong ? t.title : t.bodyStrong),
        ],
      ),
    );
  }
}
