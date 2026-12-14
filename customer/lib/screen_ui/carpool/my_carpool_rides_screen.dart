import 'package:customer/models/carpool_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/screen_ui/carpool/carpool_widgets.dart';
import 'package:customer/screen_ui/carpool/driver_ride_screen.dart';
import 'package:customer/screen_ui/carpool/offer_ride_screen.dart';
import 'package:customer/service/carpool_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/carpool_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

// Spideli Carpool for people: the driver's rides, live, the coming ones
// first, each with its new requests to answer (spec 3.2). A ride opens its
// page: the bookings to accept or refuse, start, finish, cancel. Publish a
// ride when the Carpool section is known (opened from it).
//
// Archetype **A - list**.

class MyCarpoolRidesScreen extends StatefulWidget {
  /// The Carpool section, to offer a ride from here (null: not offered).
  final SectionModel? section;

  const MyCarpoolRidesScreen({super.key, this.section});

  @override
  State<MyCarpoolRidesScreen> createState() => _MyCarpoolRidesScreenState();
}

class _MyCarpoolRidesScreenState extends State<MyCarpoolRidesScreen> {
  late Stream<List<CpRide>> _rides = CarpoolService.myRides();
  late Stream<List<CpBooking>> _bookings = CarpoolService.driverBookings();

  Future<void> _reload() async {
    setState(() {
      _rides = CarpoolService.myRides();
      _bookings = CarpoolService.driverBookings();
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    return DsScaffold(
      title: "My carpool rides".tr,
      maxContentWidth: DsLayout.contentMax,
      floatingActionButton: widget.section == null
          ? null
          : FloatingActionButton.extended(
              key: const Key('cp_rides_offer'),
              heroTag: 'cp_rides_offer',
              backgroundColor: c.brand,
              foregroundColor: c.onBrand,
              onPressed: () => Get.to(() => OfferRideScreen(section: widget.section!)),
              icon: const Icon(Icons.add_road_rounded),
              label: Text("Publish a ride".tr),
            ),
      body: StreamBuilder<List<CpRide>>(
        stream: _rides,
        builder: (context, snap) {
          if (snap.hasError) {
            return DsErrorState(message: "Could not load your rides. Check your connection and try again.".tr, onRetry: _reload);
          }
          if (!snap.hasData) return const DsSkeletonList(itemCount: 4);
          final List<CpRide> rides = snap.data!;
          if (rides.isEmpty) {
            return DsEmptyState(icon: Icons.directions_car_outlined, title: "No ride offered yet".tr, message: "Offer the empty seats of your car on a trip between towns.".tr);
          }
          return StreamBuilder<List<CpBooking>>(
            stream: _bookings,
            builder: (context, bookingsSnap) {
              final List<CpBooking> bookings = bookingsSnap.data ?? const <CpBooking>[];
              return RefreshIndicator(
                onRefresh: _reload,
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, 96),
                  itemCount: rides.length,
                  itemBuilder: (context, i) {
                    final CpRide r = rides[i];
                    final int requests = bookings.where((b) => b.rideId == r.id && b.status == CpBookingStatus.requested).length;
                    return DsFadeSlideIn(
                      index: i,
                      child: _RideCard(key: ValueKey(r.id), ride: r, requests: requests),
                    );
                  },
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _RideCard extends StatelessWidget {
  final CpRide ride;
  final int requests;

  const _RideCard({super.key, required this.ride, required this.requests});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final CpRide r = ride;
    final bool departed = CpRules.departed(r.departureAt, CarpoolService.clock());
    return DsCard.outlined(
      key: Key('cp_my_ride_${r.id}'),
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      onTap: () => Get.to(() => CarpoolDriverRideScreen(rideId: r.id, initial: r), preventDuplicates: false),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${r.from.name} → ${r.to.name}', maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm),
                    if (r.departureAt != null) Text(cpWhen(r.departureAt!), style: t.bodySm.copyWith(color: c.textSecondary)),
                    if (r.stopOvers.isNotEmpty)
                      Text(r.stopOvers.length == 1 ? "1 stop-over".tr : '@n stop-overs'.trParams({'n': '${r.stopOvers.length}'}), style: t.caption.copyWith(color: c.textMuted)),
                  ],
                ),
              ),
              const DsGap(DsSpace.sm),
              Text(
                cpMoney(r.pricePerSeat, regionId: r.regionId, currency: r.currency),
                style: t.bodyStrong.copyWith(color: c.brand),
              ),
            ],
          ),
          const DsGap(DsSpace.sm),
          Wrap(
            spacing: DsSpace.xs,
            runSpacing: DsSpace.xs,
            children: [
              DsBadge(
                label: cpRideStatusLabel(r.status, departed: departed),
                tone: cpRideStatusTone(r.status, departed: departed),
                small: true,
              ),
              DsBadge(label: '@booked of @seats seats booked'.trParams({'booked': '${r.bookedSeats}', 'seats': '${r.totalSeats}'}), tone: DsTone.neutral, icon: Icons.event_seat_outlined, small: true),
              // The item types it carries (phase 5 3.1).
              if (r.parcelOffers.isNotEmpty) DsBadge(key: Key('cp_ride_parcels_${r.id}'), label: "Takes parcels".tr, tone: DsTone.neutral, icon: Icons.inventory_2_outlined, small: true),
              if (requests > 0)
                DsBadge(
                  key: Key('cp_requests_${r.id}'),
                  label: requests == 1 ? "1 request to answer".tr : '@n requests to answer'.trParams({'n': '$requests'}),
                  tone: DsTone.warning,
                  style: DsBadgeStyle.solid,
                  icon: Icons.notifications_active_outlined,
                  small: true,
                ),
            ],
          ),
        ],
      ),
    );
  }
}
