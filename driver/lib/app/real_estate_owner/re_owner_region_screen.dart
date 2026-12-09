import 'package:driver/constant/constant.dart';
import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/models/real_estate_model.dart';
import 'package:driver/models/region_model.dart';
import 'package:driver/services/real_estate_owner_service.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/utils/address_format.dart';
import 'package:driver/utils/region_service.dart';
import 'package:driver/utils/transaction_guard.dart';
import 'package:driver/widget/osm_map/map_picker_page.dart';
import 'package:driver/widget/osm_map/place_model.dart';
import 'package:driver/widget/place_picker/location_picker_screen.dart';
import 'package:driver/widget/place_picker/selected_location_model.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Spideli Real Estate (APP-SPEC-RE-REAL-ESTATE-MODULE sections 2.5, 5.6):
/// the owner's region (`regionId`, among the Real Estate section's regions;
/// a new property takes its currency) and their own address (`ownerAddress
/// {address, city, zipCode, location}`). Never `location` on the account:
/// there it is a driver's live position.
///
/// Archetype **C - form**. [standalone]: its own screen; else the owner
/// mode's page.
class ReOwnerRegionScreen extends StatefulWidget {
  final bool standalone;

  const ReOwnerRegionScreen({super.key, this.standalone = false});

  @override
  State<ReOwnerRegionScreen> createState() => _ReOwnerRegionScreenState();
}

class _ReOwnerRegionScreenState extends State<ReOwnerRegionScreen> {
  final TextEditingController _address = TextEditingController();
  final TextEditingController _city = TextEditingController();
  final TextEditingController _zip = TextEditingController();
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String? _regionId;
  String _savedRegionId = '';
  ReLocation? _location;
  List<RegionModel> _regions = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _address.dispose();
    _city.dispose();
    _zip.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      await RegionService.ensureLoaded();
      final ReOwnerProfile? me = await RealEstateOwnerService.profile().first;
      final List<ReSectionInfo> sections = await RealEstateOwnerService.sections();
      final List<ReSectionInfo> mine = sections.where((s) => me?.sectionIds.contains(s.id) ?? false).toList();
      // The regions of the owner's Real Estate section(s); a section listing
      // none serves every region.
      final Set<String> ids = {for (final s in mine) ...s.regionIds};
      final bool everyRegion = mine.isEmpty || mine.any((s) => s.regionIds.isEmpty);
      final List<RegionModel> regions = RegionService.publishedRegions.where((r) => everyRegion || ids.contains(r.id)).toList();
      if (!mounted) return;
      setState(() {
        _regions = regions;
        _savedRegionId = me?.regionId ?? '';
        _regionId = regions.any((r) => r.id == _savedRegionId) ? _savedRegionId : null;
        _address.text = me?.address ?? '';
        _city.text = me?.city ?? '';
        _zip.text = me?.zipCode ?? '';
        _location = me?.location;
        _loading = false;
      });
    } catch (e) {
      debugPrint('real estate: region page not loaded: ${e.runtimeType}');
      if (mounted) {
        setState(() {
          _loading = false;
          _error = "Could not load your region. Check your connection and try again.".tr;
        });
      }
    }
  }

  Future<void> _pickPlace() async {
    if (Constant.selectedMapType == 'osm') {
      final PlaceModel? place = await Get.to(() => MapPickerPage());
      if (place == null || !mounted) return;
      setState(() {
        _location = ReLocation.parse({'latitude': place.coordinates.latitude, 'longitude': place.coordinates.longitude});
        if (place.address.trim().isNotEmpty) _address.text = place.address.trim();
      });
      return;
    }
    final Object? picked = await Get.to(() => const LocationPickerScreen());
    if (picked is! SelectedLocationModel || !mounted) return;
    final p = picked.address;
    setState(() {
      if (picked.latLng != null) _location = ReLocation.parse({'latitude': picked.latLng!.latitude, 'longitude': picked.latLng!.longitude});
      if (p != null) {
        final String street = AddressFormat.join([p.name, p.street, p.subLocality]);
        if (street.isNotEmpty) _address.text = street;
        final String city = (p.locality ?? '').trim().isNotEmpty ? p.locality!.trim() : (p.administrativeArea ?? '').trim();
        if (city.isNotEmpty) _city.text = city;
        if ((p.postalCode ?? '').trim().isNotEmpty) _zip.text = p.postalCode!.trim();
      }
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    if (_regions.isNotEmpty && (_regionId ?? '').isEmpty) {
      setState(() => _error = "Choose your region.".tr);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await RealEstateOwnerService.saveRegionAndAddress(regionId: _regionId ?? '', address: _address.text, city: _city.text, zipCode: _zip.text, location: _location);
      _savedRegionId = _regionId ?? _savedRegionId;
      ShowToastDialog.showToast("Saved.".tr);
    } catch (e) {
      debugPrint('real estate: region not saved: ${e.runtimeType}');
      final String message = TransactionGuard.failureOf(e) == TransactionFailure.offline ? "You are offline: nothing was saved." : "Could not save. Please try again.";
      if (mounted) setState(() => _error = message.tr);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final Widget body = _loading
        ? const DsSkeletonForm(fields: 4)
        : ListView(
            padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
            children: [
              DsFormSection(
                title: "Region".tr,
                icon: Icons.public_rounded,
                children: [
                  Text("Your new properties are listed in this region, with its currency.".tr, style: t.bodySm.copyWith(color: c.textSecondary)),
                  const DsGap(DsSpace.sm),
                  if (_regions.isEmpty)
                    Text("No region is set up for Real Estate yet.".tr, style: t.body)
                  else
                    DsDropdown<String>(
                      key: const Key('re_region'),
                      label: "Region".tr,
                      requiredMark: true,
                      hint: "Choose your region".tr,
                      value: _regionId,
                      items: [for (final r in _regions) DropdownMenuItem(value: r.id, child: Text((r.name ?? r.id ?? '').tr))],
                      onChanged: (v) => setState(() => _regionId = v),
                    ),
                  if ((_regionId ?? '').isNotEmpty && _regionId != _savedRegionId && _savedRegionId.isNotEmpty)
                    Text("Your properties already saved keep their region.".tr, style: t.caption),
                ],
              ),
              DsFormSection(
                title: "My address".tr,
                icon: Icons.home_outlined,
                children: [
                  DsButton.secondary(label: "Find the address on the map".tr, icon: Icons.travel_explore_rounded, expand: true, onPressed: _pickPlace),
                  const DsGap(DsSpace.md),
                  DsTextField(key: const Key('re_owner_address'), controller: _address, label: "Address".tr),
                  DsTextField(key: const Key('re_owner_city'), controller: _city, label: "City".tr),
                  DsTextField(key: const Key('re_owner_zip'), controller: _zip, label: "Zip code".tr),
                  Row(children: [
                    Icon(_location == null ? Icons.location_off_outlined : Icons.location_on_rounded, size: 18, color: _location == null ? c.textMuted : c.success),
                    const DsGap(DsSpace.xs),
                    Expanded(child: Text(_location == null ? "No map position.".tr : "Map position set.".tr, style: t.bodySm.copyWith(color: c.textSecondary))),
                    if (_location != null) DsIconButton(icon: Icons.close_rounded, semanticLabel: "Clear".tr, onPressed: () => setState(() => _location = null)),
                  ]),
                ],
              ),
              if (_error != null) ...[
                const DsGap(DsSpace.sm),
                DsInlineAlert(tone: DsTone.danger, message: _error!),
              ],
              const DsGap(DsSpace.lg),
              DsButton.primary(key: const Key('re_region_save'), label: "Save".tr, icon: Icons.check_rounded, expand: true, loading: _saving, onPressed: _saving ? null : _save),
            ],
          );
    if (widget.standalone) return DsScaffold(title: "Region and address".tr, body: body);
    return body;
  }
}
