import 'dart:math';

import 'package:customer/constant/constant.dart';
import 'package:customer/models/carpool_model.dart';
import 'package:customer/screen_ui/carpool/carpool_profile_screen.dart';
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
import 'package:flutter/services.dart';
import 'package:get/get.dart';

// Spideli Carpool for people (APP-SPEC-CARPOOL-PEOPLE 3.4;
// APP-SPEC-CARPOOL-PEOPLE-2 sections 1, 3.1, 3.4): a ride's page. Its route
// on the map with the stop-overs, the departure, the price per seat, the
// free seats, the driver (photo, first name, rating, bio, travel
// preferences), the car without its plate (the plate once the driver
// accepted one of the passenger's bookings), luggage, women only, the
// notes; the passenger chooses the pick-up, the drop-off and the seats and
// sees the price. "Book and pay" opens the website's ride page in the app's
// browser (spec 3.1 a: the website's server books and takes the payment;
// the app never creates a booking), then My trips once the booking is
// there; only a woman books a women-only ride, and only with approved
// documents when the section asks for them (Verify Booking). The terms
// (spec 3.4). Phase 5 (APP-SPEC-CARPOOL-PARCELS-QUISHIBA-5 3.3, replacing
// phase 3's weight): on a ride that carries item types with room left, the
// sender switches to "Parcel", chooses the item type, types the quantity in
// its unit and sees the price (price per unit × quantity) and what is left;
// "Send and pay" opens the website's parcel page (contents, receiver,
// payment), then My trips, where the delivery code shows.
//
// Archetype **B - detail**.

class CarpoolRideScreen extends StatefulWidget {
  final String rideId;
  final CpRide? initial;
  final int? pickupIndex;
  final int? dropoffIndex;
  final int seats;

  /// The page opens on sending a parcel (phase 5), of [itemTypeId] and
  /// [quantity] when known.
  final bool parcel;
  final String? itemTypeId;
  final num? quantity;

  const CarpoolRideScreen({super.key, required this.rideId, this.initial, this.pickupIndex, this.dropoffIndex, this.seats = 1, this.parcel = false, this.itemTypeId, this.quantity});

  @override
  State<CarpoolRideScreen> createState() => _CarpoolRideScreenState();
}

class _CarpoolRideScreenState extends State<CarpoolRideScreen> {
  late Stream<CpRide?> _ride = CarpoolService.watchRide(widget.rideId);
  late Stream<List<CpBooking>> _mine = CarpoolService.myBookingsOn(widget.rideId);
  late Stream<CpProfile> _me = CarpoolService.watchMyProfile();
  Future<CpSettings>? _settings;
  Future<CpRouteInfo>? _route;
  late int _pickup = widget.pickupIndex ?? 0;
  late int _dropoff = widget.dropoffIndex ?? -1;
  late int _seats = max(1, widget.seats);
  bool _opening = false;

  /// Sending a parcel, not booking seats (phase 5): the item type chosen
  /// and the quantity typed.
  late bool _parcelMode = widget.parcel || widget.itemTypeId != null;
  late String? _typeId = widget.itemTypeId;
  late final TextEditingController _qtyField = TextEditingController(text: widget.quantity == null ? '' : CpRules.quantityText(widget.quantity!));
  Future<Map<String, CpItemType>>? _types;

  String get _uid => CarpoolService.uid;

  @override
  void dispose() {
    _qtyField.dispose();
    super.dispose();
  }

  void _reload() => setState(() {
    _ride = CarpoolService.watchRide(widget.rideId);
    _mine = CarpoolService.myBookingsOn(widget.rideId);
    _me = CarpoolService.watchMyProfile();
  });

  Future<void> _book(CpRide ride, int pickup, int dropoff, int seats) => _pay(
    ride,
    page: CpRules.bookingPage(ride.id, pickupIndex: pickup, dropoffIndex: dropoff, seats: seats, base: cpSiteBase()),
    parcel: false,
  );

  Future<void> _sendParcel(CpRide ride, int pickup, int dropoff, CpItemType type, num quantity) => _pay(
    ride,
    page: CpRules.parcelPage(ride.id, pickupIndex: pickup, dropoffIndex: dropoff, itemTypeId: type.id, quantity: quantity, base: cpSiteBase()),
    parcel: true,
  );

  /// Opens the website's [page] (a booking, or a [parcel]) in the app's
  /// browser and follows what the website's server does with the payment.
  Future<void> _pay(CpRide ride, {required Uri page, required bool parcel}) async {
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
      // Verify Booking, as the server has it now.
      final String? problem = await CarpoolService.bookingProblem(ride.sectionId);
      if (problem != null) {
        ShowToastDialog.showToast(problem.tr);
        if (mounted) {
          setState(() {
            _opening = false;
            // The settings just read: the page then says why and links the
            // profile (it kept the ones read when it opened; AVD, 10 Dec 2026).
            _settings = CarpoolService.settings(ride.sectionId);
          });
        }
        return;
      }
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
        title: (parcel ? "Send and pay" : "Book and pay").tr,
        // "Pay with Book and pay" read badly (AVD, 10 Dec 2026).
        barTitle: (parcel ? "Send and pay" : "Book and pay").tr,
        page: page,
        leaveMessage:
            (parcel
                    ? "If you already paid, your parcel shows in My trips with its delivery code once the payment is confirmed, even if you leave."
                    : "If you already paid, your booking shows in My trips once the payment is confirmed, even if you leave.")
                .tr,
        status: CarpoolService.watchBookingOutcome(ride.id, bookings: before, returned: returned),
        readNow: () => CarpoolService.readBookingOutcome(ride.id, bookings: before, returned: returned),
        headers: headers,
        isFinal: (d) => (d?['id'] ?? '').toString().isNotEmpty || d?['returned'] != null,
      ),
    );
    if (!mounted) return;
    if ((result?['id'] ?? '').toString().isNotEmpty) {
      ShowToastDialog.showToast((parcel ? "Your parcel is booked and paid. Your delivery code is in My trips." : "Your seat is booked and paid. The driver answers before departure.").tr);
      Get.off(() => const MyCarpoolTripsScreen());
    } else if (result?['returned'] is num) {
      // Paid, but the room went meanwhile: the website gave the money back.
      final String amount = cpMoney(result!['returned'] as num, regionId: ride.regionId, currency: ride.currency);
      await DsDialog.show<void>(
        DsDialog(
          title: (parcel ? "Parcel space no longer available" : "Seats no longer available").tr,
          message:
              (parcel
                      ? "That room was taken while you were paying, so @amount is back in your Spideli wallet."
                      : "Those seats were taken while you were paying, so @amount is back in your Spideli wallet.")
                  .trParams({'amount': amount}),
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
        // Read once per section; read again when they would block the booking
        // (Verify Booking), so that a setting the admin turned off since does
        // not keep blocking until the app restarts (AVD, 10 Dec 2026). A normal
        // read: offline it gives the device's copy, never the defaults.
        _settings ??= CarpoolService.settings(ride.sectionId).then((s) {
          if (!s.bookingNeedsVerification) return s;
          CarpoolService.forgetSettings(ride.sectionId);
          return CarpoolService.settings(ride.sectionId);
        });
        _route ??= CarpoolService.routeOf(ride);
        _types ??= CarpoolService.itemTypes();
        // The passenger's bookings of this ride: the plate once one is
        // accepted. Their profile: gender and documents.
        return StreamBuilder<List<CpBooking>>(
          stream: _mine,
          builder: (context, mine) => StreamBuilder<CpProfile>(
            stream: _me,
            builder: (context, me) => FutureBuilder<CpSettings>(
              future: _settings,
              builder: (context, s) => FutureBuilder<Map<String, CpItemType>>(
                future: _types,
                builder: (context, types) => _body(
                  context,
                  ride,
                  mine.data ?? const <CpBooking>[],
                  me.data,
                  s.data ?? const CpSettings(),
                  types.data ?? const <String, CpItemType>{},
                  settingsKnown: s.hasData && types.hasData,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _body(BuildContext context, CpRide ride, List<CpBooking> mine, CpProfile? me, CpSettings settings, Map<String, CpItemType> types, {bool settingsKnown = true}) {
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
    final String gender = me?.gender ?? '';
    // Verify Booking: approved documents (not known yet: the service checks).
    final bool needsDocs = !own && me != null && !CpRules.mayBook(settings, approved: me.approved);
    final bool womenOnlyRefused = !own && !CpRules.mayBookWomenOnly(ride, gender);
    final bool bookable = CpRules.bookable(ride, uid: _uid, now: now, seats: seats) && !womenOnlyRefused && !needsDocs;
    final String? notBookable = own
        ? null
        : !ride.isPublished
        ? "This ride is no longer open for booking.".tr
        : CpRules.departed(ride.departureAt, now)
        ? "This ride has left.".tr
        : ride.seatsLeft == 0
        ? "This ride is full.".tr
        : womenOnlyRefused
        ? (gender.isEmpty ? "This ride is for women only. Set your gender in your carpool profile." : "This ride is for women only.").tr
        : needsDocs
        ? "Spideli must approve your carpool documents before you book.".tr
        : null;
    String money(num v) => cpMoney(v, regionId: ride.regionId, currency: ride.currency);
    // A parcel (phase 5 3.3): the item types with room left, the one chosen
    // (the first by default), the quantity in its unit.
    final CpParcelSettings ps = settings.parcel;
    final List<CpParcelLine> lines = CpRules.offeredLines(ride, types, ps);
    final bool takesParcels = lines.isNotEmpty;
    final bool parcelMode = !own && _parcelMode;
    final String? typeId = lines.any((l) => l.categoryId == _typeId) ? _typeId : (lines.isEmpty ? null : lines.first.categoryId);
    final CpItemType? type = typeId == null ? null : types[typeId];
    final CpParcelLine? line = typeId == null ? null : ride.lineOf(typeId);
    final num? qty = type == null ? null : CpRules.parseQuantity(_qtyField.text, type.countUnit);
    final num left = type == null ? 0 : ride.leftOf(type.id);
    String inUnit(num q) => type == null ? CpRules.quantityText(q) : cpQuantity(type.countUnit, q, bagKg: type.bagKg);
    final String? notSendable = !parcelMode
        ? null
        : !ride.isPublished
        ? "This ride is no longer open for booking.".tr
        : CpRules.departed(ride.departureAt, now)
        ? "This ride has left.".tr
        : !settingsKnown
        ? null
        : !takesParcels || type == null
        ? "This ride does not take parcels.".tr
        : qty == null
        ? (type.countUnit == CpUnit.kg ? "Enter the parcel's weight." : "Enter how many.").tr
        : type.countUnit == CpUnit.kg && qty > (type.maxWeightKg ?? CpItemType.defaultMaxWeightKg)
        ? 'A parcel of this type weighs at most @max kg.'.trParams({'max': CpRules.kgText(type.maxWeightKg ?? CpItemType.defaultMaxWeightKg)})
        : left < qty
        ? 'Not enough room for this parcel: @left left.'.trParams({'left': inUnit(left)})
        : womenOnlyRefused
        ? (gender.isEmpty ? "This ride is for women only. Set your gender in your carpool profile." : "This ride is for women only.").tr
        : needsDocs
        ? "Spideli must approve your carpool documents before you send a parcel.".tr
        : null;
    final bool sendable =
        parcelMode &&
        settingsKnown &&
        notSendable == null &&
        qty != null &&
        CpRules.parcelBookable(ride, uid: _uid, now: now, type: type, quantity: qty, parcel: ps) &&
        !womenOnlyRefused &&
        !needsDocs;
    final num parcelPrice = line == null || qty == null ? 0 : CpRules.linePrice(ride, line, qty);
    final String? notice = parcelMode ? notSendable : notBookable;

    return DsScaffold(
      title: "Carpool ride".tr,
      maxContentWidth: DsLayout.contentMax,
      bottomBar: DsStickyBar(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (notice != null) ...[
              Text(
                notice,
                key: const Key('cp_not_bookable'),
                textAlign: TextAlign.center,
                style: t.bodySm.copyWith(color: c.textSecondary),
              ),
              const DsGap(DsSpace.xs),
            ],
            if (!own && (needsDocs || (womenOnlyRefused && gender.isEmpty)))
              DsButton.secondary(
                key: const Key('cp_open_profile'),
                label: "My carpool profile".tr,
                icon: Icons.badge_outlined,
                expand: true,
                onPressed: () => Get.to(() => CarpoolProfileScreen(sectionId: ride.sectionId)),
              )
            else if (own)
              DsButton.secondary(
                key: const Key('cp_manage_ride'),
                label: "Manage my ride".tr,
                icon: Icons.tune_rounded,
                expand: true,
                onPressed: () => Get.off(() => CarpoolDriverRideScreen(rideId: ride.id, initial: ride)),
              )
            else if (parcelMode)
              DsButton.primary(
                key: const Key('cp_send_parcel'),
                label: qty == null || line == null ? "Send and pay".tr : 'Send and pay @amount'.trParams({'amount': money(parcelPrice)}),
                icon: Icons.lock_outline_rounded,
                expand: true,
                loading: _opening,
                onPressed: sendable && !_opening ? () => _sendParcel(ride, pickup, dropoff, type!, qty) : null,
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
              if (!parcelMode)
                DsBadge(
                  label: ride.seatsLeft == 1 ? "1 seat left".tr : '@n seats left'.trParams({'n': '${ride.seatsLeft}'}),
                  tone: ride.seatsLeft == 0 ? DsTone.danger : DsTone.brand,
                  icon: Icons.event_seat_outlined,
                  small: true,
                ),
              if (parcelMode && type != null)
                DsBadge(
                  key: const Key('cp_parcel_left'),
                  label: '@left left'.trParams({'left': inUnit(left)}),
                  tone: left <= 0 ? DsTone.danger : DsTone.brand,
                  icon: Icons.inventory_2_outlined,
                  small: true,
                )
              else if (!parcelMode && takesParcels)
                DsBadge(key: const Key('cp_takes_parcels'), label: "Takes parcels".tr, tone: DsTone.neutral, icon: Icons.inventory_2_outlined, small: true),
              if (ride.womenOnly) DsBadge(key: const Key('cp_women_only'), label: "Women only".tr, tone: DsTone.info, icon: Icons.female_rounded, small: true),
              // Poolmate's "at most 2 in the back", set by rides published
              // on spideli.com (phase 6 2.3).
              if (ride.maxTwoInBack) DsBadge(key: const Key('cp_max_two_back'), label: "Max. 2 people in the back".tr, tone: DsTone.neutral, icon: Icons.airline_seat_recline_extra_rounded, small: true),
            ],
          ),
          const DsGap(DsSpace.md),
          FutureBuilder<CpRouteInfo>(
            future: _route,
            builder: (context, route) => CpRouteMap(points: points, path: route.data?.path ?? const [], pickup: own ? null : pickup, dropoff: own ? null : dropoff),
          ),
          const DsGap(DsSpace.md),
          CpRouteView(points: points, pickup: own ? null : pickup, dropoff: own ? null : dropoff, departureAt: ride.departureAt),
          if (!own) ...[
            DsFormSection(
              title: "Your trip".tr,
              icon: Icons.alt_route_rounded,
              children: [
                if (takesParcels)
                  Padding(
                    padding: const EdgeInsets.only(bottom: DsSpace.sm),
                    child: DsSegmentedTabs(
                      key: const Key('cp_mode'),
                      segments: [
                        DsSegment("Seats".tr, icon: Icons.event_seat_outlined),
                        DsSegment("Parcel".tr, icon: Icons.inventory_2_outlined),
                      ],
                      index: parcelMode ? 1 : 0,
                      onChanged: (i) => setState(() {
                        _parcelMode = i == 1;
                      }),
                    ),
                  ),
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
                if (parcelMode && type != null && line != null) ...[
                  DsDropdown<String>(
                    key: const Key('cp_parcel_type'),
                    label: "Item type".tr,
                    value: type.id,
                    items: [
                      for (final CpParcelLine l in lines)
                        DropdownMenuItem<String>(
                          value: l.categoryId,
                          child: Row(
                            children: [
                              CpItemIcon(types[l.categoryId]?.icon ?? CpItemType.defaultIcon, size: 24),
                              const DsGap(DsSpace.sm),
                              Flexible(child: Text(types[l.categoryId]?.title ?? '-', overflow: TextOverflow.ellipsis)),
                            ],
                          ),
                        ),
                    ],
                    onChanged: (id) => setState(() {
                      if (id != null && id != _typeId) {
                        _typeId = id;
                        _qtyField.clear();
                      }
                    }),
                  ),
                  DsTextField(
                    key: const Key('cp_parcel_quantity'),
                    controller: _qtyField,
                    label: cpQuantityLabel(type),
                    keyboardType: TextInputType.numberWithOptions(decimal: type.countUnit == CpUnit.kg),
                    inputFormatters: [FilteringTextInputFormatter.allow(type.countUnit == CpUnit.kg ? RegExp(r'[0-9.,]') : RegExp(r'[0-9]'))],
                    suffix: type.countUnit == CpUnit.kg
                        ? Center(
                            widthFactor: 1,
                            child: Padding(
                              padding: const EdgeInsetsDirectional.only(end: DsSpace.md),
                              child: Text("kg".tr, style: t.bodySm.copyWith(color: c.textMuted)),
                            ),
                          )
                        : null,
                    helper: [
                      if (type.countUnit == CpUnit.kg) 'At most @max kg per parcel'.trParams({'max': CpRules.kgText(type.maxWeightKg ?? CpItemType.defaultMaxWeightKg)}),
                      '@left left'.trParams({'left': inUnit(left)}),
                    ].join(' · '),
                    onChanged: (_) => setState(() {}),
                  ),
                  _row(context, "Price per unit".tr, cpPerUnit(money(line.price), type.countUnit, bagKg: type.bagKg), key: const Key('cp_unit_price')),
                  _row(
                    context,
                    qty == null ? "Total".tr : 'Total for @quantity'.trParams({'quantity': inUnit(qty)}),
                    qty == null ? '-' : money(parcelPrice),
                    strong: true,
                    key: const Key('cp_parcel_total'),
                  ),
                  const DsGap(DsSpace.xs),
                  Text("On the next page you describe the contents and give the receiver's name and phone.".tr, style: t.caption.copyWith(color: c.textMuted)),
                ] else if (parcelMode) ...[
                  Text("This ride does not take parcels.".tr, style: t.body.copyWith(color: c.textSecondary)),
                ] else ...[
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
              ],
            ),
          ],
          DsFormSection(
            title: "cp_driver".tr,
            icon: Icons.person_outline_rounded,
            children: [CpDriverCard(uid: ride.driverId, own: own)],
          ),
          DsFormSection(
            title: "Car and options".tr,
            icon: Icons.directions_car_outlined,
            children: [
              if (ride.vehicle.label.isNotEmpty) _row(context, "Car".tr, ride.vehicle.label, key: const Key('cp_car_label')),
              if ((own || mine.any(CpRules.showsPlate)) && ride.vehicle.plateNumber.isNotEmpty)
                _row(context, "Plate".tr, ride.vehicle.plateNumber, key: const Key('cp_plate'))
              else
                Text(
                  "The plate shows once the driver accepts your booking.".tr,
                  key: const Key('cp_plate_hidden'),
                  style: t.caption.copyWith(color: c.textMuted),
                ),
              _row(context, "Luggage".tr, cpLuggage(ride.luggage), key: const Key('cp_luggage')),
              if (ride.womenOnly) _row(context, "Women only".tr, "Yes".tr),
              if (takesParcels) ...[
                const DsGap(DsSpace.xs),
                Text("Parcels".tr, style: t.body.copyWith(color: c.textSecondary)),
                CpParcelOffersList(key: const Key('cp_ride_parcels'), ride: ride, types: types),
                const DsGap(DsSpace.xs),
              ],
              if (ride.distanceKm != null || ride.durationMin != null)
                _row(
                  context,
                  "Whole ride".tr,
                  [
                    if (ride.distanceKm != null) cpKm(ride.distanceKm!),
                    if (ride.durationMin != null) 'about @time'.trParams({'time': cpDuration(ride.durationMin!)}),
                  ].join(' · '),
                ),
              if (ride.notes.isNotEmpty) ...[const DsGap(DsSpace.sm), Text(cpIsolate(context, ride.notes), style: t.body.copyWith(color: c.textSecondary))],
            ],
          ),
          if (!own && mine.isNotEmpty)
            DsFormSection(
              title: "Your bookings of this ride".tr,
              icon: Icons.confirmation_number_outlined,
              children: [
                for (final CpBooking b in mine)
                  DsListTile(
                    title:
                        '${b.isParcel ? [if (b.categoryTitle.isNotEmpty) cpIsolate(context, b.categoryTitle), cpQuantity(b.countUnit, b.quantity, bagKg: b.bagKg)].join(' · ') : cpSeats(b.seats)} · ${cpIsolate(context, '${b.pickup.name} → ${b.dropoff.name}')}',
                    subtitle: cpBookingStatusLabel(b),
                    leadingIcon: b.isParcel ? Icons.inventory_2_outlined : Icons.event_seat_outlined,
                    showChevron: true,
                    padding: EdgeInsets.zero,
                    onTap: () => Get.to(() => const MyCarpoolTripsScreen()),
                  ),
              ],
            ),
          const DsGap(DsSpace.md),
          CpTermsNote(freeCancelHours: settings.freeCancelHours),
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
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 3,
            child: Text(label, style: t.body.copyWith(color: c.textSecondary)),
          ),
          const DsGap(DsSpace.sm),
          Flexible(
            flex: 4,
            child: Text(value, textAlign: TextAlign.start, style: strong ? t.title : t.bodyStrong),
          ),
        ],
      ),
    );
  }
}
