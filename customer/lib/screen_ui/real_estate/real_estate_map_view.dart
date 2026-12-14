import 'package:customer/constant/constant.dart';
import 'package:customer/models/real_estate_model.dart';
import 'package:customer/screen_ui/real_estate/property_details_screen.dart';
import 'package:customer/screen_ui/real_estate/real_estate_widgets.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart' as fm;
import 'package:get/get.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gm;
import 'package:latlong2/latlong.dart' as ll;

// Spideli Real Estate (APP-SPEC-RE-REAL-ESTATE-MODULE section 4.1): the
// properties of the search on a map (their `location`), with the app's map
// (Google, or OpenStreetMap when the admin chose it). A pin shows the
// property's card; the card opens its page. A screen of its own, so dragging
// the map never scrolls a page.

class ReMapScreen extends StatefulWidget {
  final List<ReProperty> properties;
  final Map<String, String> typeNames;
  final String? purpose;

  const ReMapScreen({super.key, required this.properties, this.typeNames = const {}, this.purpose});

  @override
  State<ReMapScreen> createState() => _ReMapScreenState();
}

class _ReMapScreenState extends State<ReMapScreen> {
  ReProperty? _selected;

  List<ReProperty> get _placed => widget.properties.where((p) => p.location != null).toList();

  static gm.LatLng _g(ReLocation l) => gm.LatLng(l.latitude, l.longitude);
  static ll.LatLng _o(ReLocation l) => ll.LatLng(l.latitude, l.longitude);

  Future<void> _fitGoogle(gm.GoogleMapController controller, List<ReProperty> placed) async {
    if (placed.length < 2) return;
    double south = 90, north = -90, west = 180, east = -180;
    for (final ReProperty p in placed) {
      final ReLocation l = p.location!;
      if (l.latitude < south) south = l.latitude;
      if (l.latitude > north) north = l.latitude;
      if (l.longitude < west) west = l.longitude;
      if (l.longitude > east) east = l.longitude;
    }
    // The map needs its size before it can fit the bounds.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    try {
      await controller.animateCamera(gm.CameraUpdate.newLatLngBounds(gm.LatLngBounds(southwest: gm.LatLng(south, west), northeast: gm.LatLng(north, east)), 56));
    } catch (e) {
      debugPrint('real estate map: bounds not fitted: ${e.runtimeType}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<ReProperty> placed = _placed;
    return DsScaffold(
      title: "Map".tr,
      body: placed.isEmpty
          ? DsEmptyState(
              icon: Icons.map_outlined,
              title: "No property to show on the map".tr,
              message: "These properties have no map position.".tr,
            )
          : Stack(
              children: [
                Positioned.fill(child: Constant.selectedMapType == 'osm' ? _osm(context, placed) : _google(context, placed)),
                if (_selected != null)
                  PositionedDirectional(
                    start: DsSpace.md,
                    end: DsSpace.md,
                    bottom: DsSpace.lg,
                    child: SafeArea(top: false, child: _MapCard(property: _selected!, typeName: widget.typeNames[_selected!.typeId] ?? '', purpose: widget.purpose)),
                  ),
              ],
            ),
    );
  }

  Widget _google(BuildContext context, List<ReProperty> placed) {
    return gm.GoogleMap(
      initialCameraPosition: gm.CameraPosition(target: _g(placed.first.location!), zoom: 14),
      myLocationButtonEnabled: false,
      zoomControlsEnabled: false,
      mapToolbarEnabled: false,
      onMapCreated: (controller) => _fitGoogle(controller, placed),
      onTap: (_) => setState(() => _selected = null),
      markers: {
        for (final ReProperty p in placed)
          gm.Marker(
            markerId: gm.MarkerId(p.id),
            position: _g(p.location!),
            infoWindow: gm.InfoWindow(title: p.title),
            onTap: () => setState(() => _selected = p),
          ),
      },
    );
  }

  Widget _osm(BuildContext context, List<ReProperty> placed) {
    final c = context.dsColors;
    final List<ll.LatLng> points = [for (final p in placed) _o(p.location!)];
    return fm.FlutterMap(
      options: fm.MapOptions(
        initialCenter: points.first,
        initialZoom: 14,
        initialCameraFit: points.length > 1 ? fm.CameraFit.bounds(bounds: fm.LatLngBounds.fromPoints(points), padding: const EdgeInsets.all(56)) : null,
        onTap: (_, _) => setState(() => _selected = null),
      ),
      children: [
        fm.TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.app.spideli.customer.services'),
        fm.MarkerLayer(markers: [
          for (final ReProperty p in placed)
            fm.Marker(
              point: _o(p.location!),
              width: 44,
              height: 44,
              alignment: Alignment.topCenter,
              child: GestureDetector(
                onTap: () => setState(() => _selected = p),
                child: Icon(Icons.location_on_rounded, size: 44, color: _selected?.id == p.id ? c.danger : c.brand, semanticLabel: p.title),
              ),
            ),
        ]),
      ],
    );
  }
}

/// The chosen pin's property: cover, title, place and price; opens its page.
class _MapCard extends StatelessWidget {
  final ReProperty property;
  final String typeName;
  final String? purpose;

  const _MapCard({required this.property, required this.typeName, this.purpose});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ReProperty p = property;
    final String price = purpose == RePurpose.sale ? [reSaleLine(p), reRentLine(p)].firstWhere((x) => x.isNotEmpty, orElse: () => '') : [reRentLine(p), reSaleLine(p)].firstWhere((x) => x.isNotEmpty, orElse: () => '');
    return DsCard(
      padding: const EdgeInsets.all(DsSpace.sm),
      onTap: () => Get.to(() => PropertyDetailsScreen(propertyId: p.id, initial: p), preventDuplicates: false),
      semanticLabel: p.title,
      child: Row(children: [
        DsImage(url: p.cover, width: 76, height: 76, radius: DsRadius.md, errorIcon: Icons.home_work_outlined),
        const DsGap(DsSpace.md),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (typeName.isNotEmpty) Text(typeName, style: t.caption.copyWith(color: c.textMuted)),
            Text(p.title.isEmpty ? '-' : reIso(p.title), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm),
            if (rePlaceLine(p).isNotEmpty) Text(rePlaceLine(p), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySm.copyWith(color: c.textSecondary)),
            if (price.isNotEmpty) Text(price, style: DsTypography.label.copyWith(color: c.brandStrong).tabular),
          ]),
        ),
        Icon(Icons.chevron_right_rounded, color: c.textMuted),
      ]),
    );
  }
}
