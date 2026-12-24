import 'package:driver/app/real_estate_owner/re_owner_widgets.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/models/company_route_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/services/company_route_rules.dart';
import 'package:driver/services/company_route_service.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/utils/address_format.dart';
import 'package:driver/utils/real_estate_rules.dart';
import 'package:driver/utils/region_service.dart';
import 'package:driver/utils/transaction_guard.dart';
import 'package:driver/widget/osm_map/map_picker_page.dart';
import 'package:driver/widget/osm_map/place_model.dart';
import 'package:driver/widget/place_picker/location_picker_screen.dart';
import 'package:driver/widget/place_picker/selected_location_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_google_places_hoc081098/flutter_google_places_hoc081098.dart';
import 'package:flutter_google_places_hoc081098/google_maps_webservice_places.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

// Routes between delivery companies (APP-SPEC-CARPOOL-COMPANY-ROUTES-4): the
// pieces the owner and driver screens share: amounts in the route's
// currency, kg, dates, the status labels and tones, the place picker, the
// route card and how a refusal is told.

/// The signed-in account's region as far as known now (the amounts): its
/// profile's, else where the app found it.
String crMyRegionId() {
  final String own = (Constant.userModel?.regionId ?? '').trim();
  return own.isNotEmpty ? own : (RegionService.driverRegionId ?? '').trim();
}

/// [amount] in the currency of [regionId] ([currency] its code).
String crMoney(num amount, {required String regionId, String currency = ''}) => reOwnerMoney(amount, regionId: regionId, currency: currency);

/// The decimals of [currency] (whole numbers for XAF, XOF, GNF, RWF).
int crDecimals(String currency) => ReMoney.decimals(currency);

/// "4 kg".
String crKg(num kg) => '@kg kg'.trParams({'kg': CrRules.kgText(kg)});

/// "Mon 14 Dec, 08:30".
String crWhen(DateTime d) => DateFormat('EEE d MMM, HH:mm', Get.locale?.toString()).format(d);

DsTone crHandoverTone(CrHandover h) => switch (h.status) {
  CrHandoverStatus.requested => DsTone.warning,
  CrHandoverStatus.accepted => h.isPaid ? DsTone.success : DsTone.info,
  CrHandoverStatus.collected => DsTone.brand,
  CrHandoverStatus.delivered => DsTone.success,
  CrHandoverStatus.refused || CrHandoverStatus.paymentFailed => DsTone.danger,
  _ => DsTone.neutral,
};

DsTone crRouteTone(String status) => switch (status) {
  CrRouteStatus.published => DsTone.success,
  CrRouteStatus.cancelled => DsTone.danger,
  _ => DsTone.neutral,
};

final Map<String, Future<UserModel?>> _crProfiles = {};
final Map<String, Future<CrRoute?>> _crRoutes = {};

/// The profile of [id] (a company or a driver), read once while the app
/// runs: the names and phones on the cards.
Future<UserModel?> crProfile(String id) => _crProfiles.putIfAbsent(
  id,
  () => CompanyRouteService.profile(id).catchError((Object e) {
    _crProfiles.remove(id);
    return null;
  }),
);

/// The route [id], read once while the app runs (the handover cards).
Future<CrRoute?> crRoute(String id) => _crRoutes.putIfAbsent(
  id,
  () => CompanyRouteService.route(id).catchError((Object e) {
    _crRoutes.remove(id);
    return null;
  }),
);

@visibleForTesting
void crClearCaches() {
  _crProfiles.clear();
  _crRoutes.clear();
}

/// The company name of [id], or "..." while it loads.
class CrCompanyName extends StatelessWidget {
  final String id;
  final String template;
  final TextStyle? style;

  /// [template] holds `@company`.
  const CrCompanyName(this.id, {super.key, this.template = '@company', this.style});

  @override
  Widget build(BuildContext context) => FutureBuilder<UserModel?>(
    future: crProfile(id),
    builder: (context, o) {
      final String name = o.connectionState == ConnectionState.done ? CompanyRouteService.companyName(o.data) : '';
      return Text(template.trParams({'company': name.isEmpty ? (o.connectionState == ConnectionState.done ? "another company".tr : '...') : name}), style: style ?? context.dsText.bodyStrong);
    },
  );
}

/// Tells the owner or the driver why [e] stopped an action.
void crShowError(Object e) {
  if (e is CrException) {
    ShowToastDialog.showToast(e.message.tr);
    return;
  }
  TransactionGuard.show(e, refused: "Something went wrong. Please try again.");
}

/// A place for a route: one found with Google's search, one chosen on the
/// map (the app's picker), or one of [known] (places already used). Null
/// when none was chosen.
Future<CrPoint?> pickCrPlace({required String title, List<CrPoint> known = const []}) async {
  final Object? chosen = await DsBottomSheet.show<Object>(
    title: title,
    child: _CrPlaceSheet(known: known),
  );
  if (chosen is CrPoint) return chosen;
  if (chosen == 'search') return _searchPlace();
  if (chosen != 'map') return null;
  if (Constant.selectedMapType == 'osm') {
    final Object? place = await Get.to(() => MapPickerPage());
    if (place is! PlaceModel) return null;
    final String address = place.address.trim();
    final String name = address.split(',').map((x) => x.trim()).firstWhere((x) => x.isNotEmpty, orElse: () => '');
    return CrPoint(
      name: name.isEmpty ? '${place.coordinates.latitude.toStringAsFixed(4)}, ${place.coordinates.longitude.toStringAsFixed(4)}' : name,
      address: address,
      latitude: place.coordinates.latitude,
      longitude: place.coordinates.longitude,
    );
  }
  final Object? value = await Get.to(() => const LocationPickerScreen());
  if (value is! SelectedLocationModel || value.latLng == null) return null;
  final double lat = value.latLng!.latitude, lng = value.latLng!.longitude;
  final p = value.address;
  final String town = AddressFormat.join([p?.subLocality, p?.locality]);
  final String address = AddressFormat.join([p?.name, p?.street, p?.subLocality, p?.locality]);
  return CrPoint(name: town.isNotEmpty ? town : (address.isNotEmpty ? address : '${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)}'), address: address, latitude: lat, longitude: lng);
}

Future<CrPoint?> _searchPlace() async {
  final BuildContext? context = Get.context;
  if (context == null) return null;
  String? failure;
  try {
    final Prediction? p = await PlacesAutocomplete.show(
      context: context,
      apiKey: Constant.mapAPIKey,
      mode: Mode.overlay,
      language: Get.locale?.languageCode ?? 'en',
      hint: "Search a place".tr,
      onError: (r) => failure = r.errorMessage ?? r.status,
    );
    if (p?.placeId == null) {
      if (failure != null) ShowToastDialog.showToast("Could not search the places. Choose the place on the map.".tr);
      return null;
    }
    final PlacesDetailsResponse detail = await GoogleMapsPlaces(apiKey: Constant.mapAPIKey).getDetailsByPlaceId(p!.placeId!, language: Get.locale?.languageCode ?? 'en');
    final PlaceDetails r = detail.result;
    final double? lat = r.geometry?.location.lat, lng = r.geometry?.location.lng;
    if (!detail.isOkay || lat == null || lng == null) {
      ShowToastDialog.showToast("Could not read this place. Choose it on the map.".tr);
      return null;
    }
    final String address = (r.formattedAddress ?? '').trim();
    final String name = r.name.trim().isNotEmpty ? r.name.trim() : address.split(',').first.trim();
    return CrPoint(name: name, address: address, latitude: lat, longitude: lng);
  } catch (e) {
    debugPrint('company routes: place search failed (${e.runtimeType})');
    ShowToastDialog.showToast("Could not search the places. Choose the place on the map.".tr);
    return null;
  }
}

class _CrPlaceSheet extends StatelessWidget {
  final List<CrPoint> known;

  const _CrPlaceSheet({required this.known});

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
      child: ListView(
        shrinkWrap: true,
        children: [
          DsListTile(
            key: const Key('cr_place_search'),
            title: "Search a place".tr,
            subtitle: "A town, a district, a depot...".tr,
            leadingIcon: Icons.search_rounded,
            leadingTone: DsTone.brand,
            showChevron: true,
            onTap: () => Get.back(result: 'search'),
          ),
          DsListTile(
            key: const Key('cr_place_map'),
            title: "Choose on the map".tr,
            subtitle: "Search an address or move the map".tr,
            leadingIcon: Icons.map_outlined,
            leadingTone: DsTone.brand,
            showChevron: true,
            onTap: () => Get.back(result: 'map'),
          ),
          if (known.isNotEmpty)
            DsSectionHeader(
              title: "Places already used".tr,
              padding: const EdgeInsets.only(top: DsSpace.md, bottom: DsSpace.xs),
            ),
          for (final CrPoint p in known)
            DsListTile(
              key: Key('cr_place_${p.name}'),
              title: p.name,
              subtitle: p.address.isEmpty || p.address == p.name ? null : p.address,
              leadingIcon: Icons.place_outlined,
              onTap: () => Get.back(result: p),
            ),
        ],
      ),
    );
  }
}

/// The places of [routes], each once (by name), for the place picker.
List<CrPoint> crKnownPlaces(Iterable<CrRoute> routes, {Iterable<CrPoint> more = const []}) {
  final Map<String, CrPoint> byName = {};
  for (final CrPoint p in [...more, for (final CrRoute r in routes) ...r.points]) {
    final String key = p.name.trim().toLowerCase();
    if (key.isNotEmpty) byName.putIfAbsent(key, () => p);
  }
  return byName.values.toList();
}

/// A route: from → to (and its stop-overs), the departure, the room and the
/// price per kg, its status.
class CrRouteCard extends StatelessWidget {
  final CrRoute route;

  /// The carrying company's name (the sending company's list).
  final String? company;

  /// The price of the parcel on this route (the sending company's list).
  final String? priceLine;
  final VoidCallback? onTap;
  final Widget? footer;

  const CrRouteCard({super.key, required this.route, this.company, this.priceLine, this.onTap, this.footer});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final CrRoute r = route;
    final int stops = r.stopOvers.length;
    return DsCard.outlined(
      key: Key('cr_route_${r.id}'),
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      onTap: onTap,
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
                    if (r.departureAt != null) Text(crWhen(r.departureAt!), style: t.caption.copyWith(color: c.textSecondary)),
                    const DsGap(DsSpace.xxs),
                    Text(r.label, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm),
                    if (stops > 0) Text(stops == 1 ? "1 stop-over".tr : '@n stop-overs'.trParams({'n': '$stops'}), style: t.caption.copyWith(color: c.textMuted)),
                    if ((company ?? '').isNotEmpty) Text(company!, style: t.bodySm.copyWith(color: c.textSecondary)),
                  ],
                ),
              ),
              const DsGap(DsSpace.sm),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (priceLine != null)
                    Text(
                      priceLine!,
                      key: Key('cr_route_price_${r.id}'),
                      style: t.title.copyWith(color: c.brandStrong),
                    )
                  else
                    DsBadge(label: CrRules.routeStatusLabel(r.status).tr, tone: crRouteTone(r.status), small: true),
                  const DsGap(DsSpace.xxs),
                  Text(
                    '@price / kg'.trParams({'price': crMoney(r.pricePerKg, regionId: r.regionId, currency: r.currency)}),
                    style: t.caption.copyWith(color: c.textMuted),
                  ),
                ],
              ),
            ],
          ),
          const DsGap(DsSpace.sm),
          Row(
            children: [
              Icon(Icons.scale_outlined, size: 18, color: c.iconDefault),
              const DsGap(DsSpace.xs),
              Expanded(
                child: Text(
                  '@booked of @capacity booked · @free free'.trParams({'booked': CrRules.kgText(r.bookedKg), 'capacity': crKg(r.capacityKg), 'free': crKg(r.freeKg)}),
                  key: Key('cr_route_room_${r.id}'),
                  style: t.bodySm,
                ),
              ),
            ],
          ),
          ?footer,
        ],
      ),
    );
  }
}

/// A label and its value on one line.
class CrLine extends StatelessWidget {
  final String label;
  final String value;
  final bool strong;

  const CrLine(this.label, this.value, {super.key, this.strong = false});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Padding(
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
            // Its lines start where a one-line value starts (end-aligned, a
            // value on two lines moved right of the others; AVD, 10 Dec 2026).
            child: Text(value, textAlign: TextAlign.start, style: strong ? t.title : t.bodyStrong),
          ),
        ],
      ),
    );
  }
}
