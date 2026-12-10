import 'package:customer/constant/constant.dart';
import 'package:customer/models/carpool_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/screen_ui/auth_screens/login_screen.dart';
import 'package:customer/screen_ui/carpool/carpool_ride_screen.dart';
import 'package:customer/screen_ui/carpool/carpool_widgets.dart';
import 'package:customer/screen_ui/carpool/my_carpool_rides_screen.dart';
import 'package:customer/screen_ui/carpool/my_carpool_trips_screen.dart';
import 'package:customer/screen_ui/carpool/offer_ride_screen.dart';
import 'package:customer/service/carpool_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/carpool_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

// Spideli Carpool for people (OF3 a; APP-SPEC-CARPOOL-PEOPLE-2 section 1):
// Find a ride. From, to (a published ride's place or one on the map), the
// day and the seats; the published rides that match, soonest first, each
// with the passenger's pick-up and drop-off. Offer a ride, My trips (the
// passenger's bookings) and My rides (the driver's). A guest is asked to
// sign in (the rides carry the car's plate: signed-in users only).
//
// Archetype **A - list**.

class CarpoolHomeScreen extends StatefulWidget {
  final SectionModel section;

  const CarpoolHomeScreen({super.key, required this.section});

  @override
  State<CarpoolHomeScreen> createState() => _CarpoolHomeScreenState();
}

class _CarpoolHomeScreenState extends State<CarpoolHomeScreen> {
  List<CpRide> _rides = const [];
  bool _loading = true;
  bool _failed = false;
  CpSearch _search = const CpSearch();

  String get _sectionId => widget.section.id ?? '';

  bool get _signedIn => Constant.userModel != null && CarpoolService.uid.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!_signedIn) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final List<CpRide> rides = await CarpoolService.rides(_sectionId);
      if (!mounted) return;
      setState(() {
        _rides = rides;
        _loading = false;
      });
    } catch (e) {
      debugPrint('carpool: rides not read (${e.runtimeType})');
      if (!mounted) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  Future<void> _pickPlace({required bool from}) async {
    final CpPoint? p = await pickCarpoolPlace(title: (from ? "Leaving from" : "Going to").tr, known: cpKnownPlaces(_rides));
    if (p == null || !mounted) return;
    setState(() => _search = from ? _search.copyWith(from: p) : _search.copyWith(to: p));
  }

  Future<void> _pickDay() async {
    final DateTime today = DateUtils.dateOnly(DateTime.now());
    final DateTime? day = await showDatePicker(context: context, initialDate: _search.day ?? today, firstDate: today, lastDate: today.add(CpRules.maxAhead), helpText: "Day of the ride".tr);
    if (day != null && mounted) setState(() => _search = _search.copyWith(day: day));
  }

  Future<void> _open(CpMatch m) async {
    await Get.to(() => CarpoolRideScreen(rideId: m.ride.id, initial: m.ride, pickupIndex: m.pickupIndex, dropoffIndex: m.dropoffIndex, seats: _search.seats), preventDuplicates: false);
    if (mounted) _load();
  }

  Future<void> _offer() async {
    await Get.to(() => OfferRideScreen(section: widget.section));
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final String title = (widget.section.name ?? '').trim().isEmpty ? "Carpool".tr : widget.section.name!.tr;
    final List<CpMatch> matches = CarpoolService.matches(_rides, _search, sectionId: _sectionId);

    Widget pad(Widget child) => SliverToBoxAdapter(
      child: DsResponsive(
        maxWidth: DsLayout.wideMax,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg),
          child: child,
        ),
      ),
    );

    Widget field({required Key key, required IconData icon, required String label, required String value, required VoidCallback onTap, VoidCallback? onClear}) => InkWell(
      key: key,
      borderRadius: BorderRadius.circular(DsRadius.md),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.sm),
        child: Row(
          children: [
            Icon(icon, size: 22, color: c.brand),
            const DsGap(DsSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: t.caption.copyWith(color: c.textMuted)),
                  Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyStrong),
                ],
              ),
            ),
            if (onClear != null) DsIconButton(icon: Icons.close_rounded, semanticLabel: "Clear".tr, size: 32, onPressed: onClear),
          ],
        ),
      ),
    );

    final Widget searchCard = DsCard.outlined(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.xs),
      child: Column(
        children: [
          field(
            key: const Key('cp_search_from'),
            icon: Icons.trip_origin_rounded,
            label: "Leaving from".tr,
            value: _search.from?.name ?? "Anywhere".tr,
            onTap: () => _pickPlace(from: true),
            onClear: _search.from == null ? null : () => setState(() => _search = _search.copyWith(clearFrom: true)),
          ),
          const DsDivider(spacing: 0),
          field(
            key: const Key('cp_search_to'),
            icon: Icons.place_rounded,
            label: "Going to".tr,
            value: _search.to?.name ?? "Anywhere".tr,
            onTap: () => _pickPlace(from: false),
            onClear: _search.to == null ? null : () => setState(() => _search = _search.copyWith(clearTo: true)),
          ),
          const DsDivider(spacing: 0),
          Row(
            children: [
              Expanded(
                child: field(
                  key: const Key('cp_search_day'),
                  icon: Icons.event_rounded,
                  label: "Day".tr,
                  value: _search.day == null ? "Any day".tr : cpDay(_search.day!),
                  onTap: _pickDay,
                  onClear: _search.day == null ? null : () => setState(() => _search = _search.copyWith(clearDay: true)),
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text("Seats".tr, style: t.caption.copyWith(color: c.textMuted)),
                  CpSeatsStepper(
                    value: _search.seats,
                    max: CpRules.maxSeats,
                    onChanged: (n) => setState(() => _search = _search.copyWith(seats: n)),
                    keyPrefix: 'cp_search_seats',
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );

    return DsScaffold.collapsing(
      title: title,
      onRefresh: _load,
      actions: [
        if (_signedIn) ...[
          DsIconButton(key: const Key('cp_my_trips'), icon: Icons.hail_rounded, semanticLabel: "My carpool trips".tr, onPressed: () => Get.to(() => const MyCarpoolTripsScreen())),
          DsIconButton(
            key: const Key('cp_my_rides'),
            icon: Icons.directions_car_outlined,
            semanticLabel: "My carpool rides".tr,
            onPressed: () => Get.to(() => MyCarpoolRidesScreen(section: widget.section)),
          ),
        ],
      ],
      floatingActionButton: _signedIn
          ? FloatingActionButton.extended(
              key: const Key('cp_offer'),
              heroTag: 'cp_offer',
              backgroundColor: c.brand,
              foregroundColor: c.onBrand,
              onPressed: _offer,
              icon: const Icon(Icons.add_road_rounded),
              label: Text("Offer a ride".tr),
            )
          : null,
      slivers: [
        if (!_signedIn)
          pad(
            Padding(
              padding: const EdgeInsets.only(top: DsSpace.xl),
              child: DsEmptyState(
                icon: Icons.directions_car_filled_outlined,
                title: "Log in to find a ride or offer one".tr,
                message: "Share a car between towns: book a seat, or offer the empty seats of your car.".tr,
                actionLabel: "Log In".tr,
                onAction: () => Get.offAll(const LoginScreen()),
              ),
            ),
          )
        else ...[
          pad(
            Padding(
              padding: const EdgeInsets.only(top: DsSpace.sm),
              child: searchCard,
            ),
          ),
          if (_loading)
            pad(
              const Padding(
                padding: EdgeInsets.only(top: DsSpace.lg),
                child: DsSkeletonList(itemCount: 3),
              ),
            )
          else if (_failed && _rides.isEmpty)
            pad(DsErrorState(message: "Could not load the rides. Check your connection and try again.".tr, onRetry: _load))
          else if (matches.isEmpty)
            pad(
              Padding(
                padding: const EdgeInsets.only(top: DsSpace.xl),
                child: DsEmptyState(
                  icon: Icons.directions_car_outlined,
                  title: _search.filtered ? "No ride matches your search".tr : "No ride yet".tr,
                  message: _search.filtered ? "Try another day or a place nearby.".tr : "New rides will show here. You can offer one too.".tr,
                  actionLabel: _search.filtered ? "Clear the search".tr : null,
                  onAction: _search.filtered ? () => setState(() => _search = const CpSearch()) : null,
                  compact: true,
                ),
              ),
            )
          else ...[
            pad(
              DsSectionHeader(
                title: _search.filtered ? "Results".tr : "Coming rides".tr,
                icon: Icons.directions_car_outlined,
                trailing: Text('${matches.length}', style: t.caption.copyWith(color: c.textMuted)),
              ),
            ),
            pad(
              Column(
                children: [
                  for (int i = 0; i < matches.length; i++)
                    DsFadeSlideIn(
                      index: i,
                      child: CpRideCard(match: matches[i], onTap: () => _open(matches[i])),
                    ),
                ],
              ),
            ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 96)),
        ],
      ],
    );
  }
}
