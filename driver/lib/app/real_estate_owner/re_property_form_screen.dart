import 'dart:io';

import 'package:driver/app/real_estate_owner/re_owner_agencies_screen.dart';
import 'package:driver/app/real_estate_owner/re_owner_records_widgets.dart';
import 'package:driver/app/real_estate_owner/re_owner_widgets.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/models/real_estate_model.dart';
import 'package:driver/models/real_estate_records.dart';
import 'package:driver/services/real_estate_owner_records_service.dart';
import 'package:driver/services/real_estate_owner_service.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/utils/address_format.dart';
import 'package:driver/utils/real_estate_records_rules.dart';
import 'package:driver/utils/real_estate_rules.dart';
import 'package:driver/utils/region_service.dart';
import 'package:driver/utils/transaction_guard.dart';
import 'package:driver/widget/osm_map/map_picker_page.dart';
import 'package:driver/widget/osm_map/place_model.dart';
import 'package:driver/widget/place_picker/location_picker_screen.dart';
import 'package:driver/widget/place_picker/selected_location_model.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';

/// Spideli Real Estate (APP-SPEC-RE-REAL-ESTATE-MODULE sections 2.6, 2.7,
/// 5.4): add or change one of the owner's properties. Type, for rent / sale /
/// both, prices in the region's currency, available from, description; the
/// address from the map's place suggestions (its position kept), district,
/// landmark, city; features, photos (up to the region's `maxPhotos`, the first
/// is the cover), video link; the proof of ownership (a kind from the
/// region's list and an image or PDF, kept private). "Save as draft" /
/// "Send for review" with the status rule of spec 2.7. A property managed by
/// an agency, or rented, sold or archived, is shown read-only, with the
/// agency and until when (RE4 3.2); an owner's property can be handed to an
/// agency from here.
///
/// Archetype **C - form**.
class RePropertyFormScreen extends StatefulWidget {
  /// The property to change; null to add one.
  final ReProperty? property;

  const RePropertyFormScreen({super.key, this.property});

  @override
  State<RePropertyFormScreen> createState() => _RePropertyFormScreenState();
}

class _RePropertyFormScreenState extends State<RePropertyFormScreen> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _rent = TextEditingController();
  final _deposit = TextEditingController();
  final _charges = TextEditingController();
  final _price = TextEditingController();
  final _address = TextEditingController();
  final _district = TextEditingController();
  final _landmark = TextEditingController();
  final _city = TextEditingController();
  final _area = TextEditingController();
  final _landArea = TextEditingController();
  final _bedrooms = TextEditingController();
  final _bathrooms = TextEditingController();
  final _floors = TextEditingController();
  final _other = TextEditingController();
  final _video = TextEditingController();

  bool _loading = true;
  String? _loadError;
  bool _saving = false;
  String? _error;

  late String _id;
  String _sectionId = '';
  String _regionId = '';
  String _currency = '';
  String? _typeId;
  String _purpose = RePurpose.rent;
  bool _onRequest = false;
  DateTime? _availableFrom;
  ReLocation? _location;
  bool _furnished = false;
  bool _parking = false;
  bool _water = false;
  bool _electricity = false;
  final List<RePhoto> _photos = [];
  String _proofType = '';
  ReProofFile? _proofFile;
  ReOwnership? _storedProof;
  List<RePropertyType> _types = const [];
  ReSettings _settings = const ReSettings();

  /// The owner's mandates (RE4: who manages a stored property).
  late final Stream<List<ReMandate>> _mandates = ReOwnerRecordsService.myMandates();

  ReProperty? get _stored => widget.property;
  bool get _isNew => _stored == null;
  String get _uid => RealEstateOwnerService.uid;

  /// Read-only: an agency's property, or rented / sold / archived.
  bool get _readOnly => _stored != null && !ReRules.ownerCanEdit(_stored!, _uid);

  bool get _canDraft => ReRules.canSaveAsDraft(_stored?.status);

  @override
  void initState() {
    super.initState();
    _id = _stored?.id ?? ReRules.newPropertyId(RealEstateOwnerService.now());
    _fill();
    _load();
  }

  static String _num(num? v) => v == null ? '' : (v == v.roundToDouble() ? v.round().toString() : v.toString());

  void _fill() {
    final ReProperty? p = _stored;
    if (p == null) return;
    _sectionId = p.sectionId;
    _regionId = p.regionId;
    _currency = p.currency;
    _typeId = p.typeId.isEmpty ? null : p.typeId;
    _purpose = RePurpose.all.contains(p.purpose) ? p.purpose : RePurpose.rent;
    _title.text = p.title;
    _description.text = p.description;
    if (p.rent != null) {
      _rent.text = _num(p.rent!.amount);
      _deposit.text = p.rent!.depositMonths == 0 ? '' : '${p.rent!.depositMonths}';
      _charges.text = p.rent!.charges == 0 ? '' : _num(p.rent!.charges);
    }
    if (p.sale != null) {
      _onRequest = p.sale!.onRequest;
      _price.text = _num(p.sale!.price);
    }
    _availableFrom = p.availableFrom;
    _address.text = p.address.address;
    _district.text = p.address.locality.isNotEmpty ? p.address.locality : p.district;
    _landmark.text = p.address.landmark;
    _city.text = p.city;
    _location = p.location;
    final ReFeatures f = p.features;
    _area.text = _num(f.area);
    _landArea.text = _num(f.landArea);
    _bedrooms.text = _num(f.bedrooms);
    _bathrooms.text = _num(f.bathrooms);
    _floors.text = _num(f.floors);
    _furnished = f.furnished;
    _parking = f.parking;
    _water = f.water;
    _electricity = f.electricity;
    _other.text = f.other.join(', ');
    _photos.addAll(p.photos.map(RePhoto.stored));
    _video.text = p.videoUrl;
  }

  /// The types, the region's settings, the proof saved, and for a new
  /// property the owner's Real Estate section, region and currency.
  Future<void> _load() async {
    try {
      if (_isNew) {
        final ReOwnerProfile? me = await RealEstateOwnerService.profile().first;
        final List<ReSectionInfo> sections = await RealEstateOwnerService.sections();
        final ReSectionInfo? section = sections.where((s) => me?.sectionIds.contains(s.id) ?? false).firstOrNull;
        _sectionId = section?.id ?? '';
        _regionId = me?.regionId ?? '';
        await RegionService.ensureLoaded();
        _currency = (RegionService.currencyForRegion(_regionId)?.code ?? '').toUpperCase();
        if (_sectionId.isEmpty) throw const ReOwnerException('Your account is not in a Real Estate section. Please contact the administrator.');
        if (_regionId.isEmpty) throw const ReOwnerException("Choose your region before adding a property: its prices are in the region's currency.");
      }
      final List<RePropertyType> types = await RealEstateOwnerService.types();
      final ReSettings settings = await RealEstateOwnerService.settings(_regionId);
      final ReOwnership? proof = _isNew ? null : await RealEstateOwnerService.ownership(_id);
      if (!mounted) return;
      setState(() {
        _types = types;
        _settings = settings;
        _storedProof = proof;
        _proofType = proof?.type.isNotEmpty == true ? proof!.type : (settings.ownershipProofs.isEmpty ? '' : settings.ownershipProofs.first);
        _loading = false;
      });
    } on ReOwnerException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadError = e.message.tr;
        });
      }
    } catch (e) {
      debugPrint('real estate: form not loaded: ${e.runtimeType}');
      if (mounted) {
        setState(() {
          _loading = false;
          _loadError = "Could not load the form. Check your connection and try again.".tr;
        });
      }
    }
  }

  @override
  void dispose() {
    for (final c in [_title, _description, _rent, _deposit, _charges, _price, _address, _district, _landmark, _city, _area, _landArea, _bedrooms, _bathrooms, _floors, _other, _video]) {
      c.dispose();
    }
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Picking
  // ---------------------------------------------------------------------------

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
        // The place's parts one by one (never a fixed position in a list).
        final String street = AddressFormat.join([p.name, p.street]);
        if (street.isNotEmpty) _address.text = street;
        final String district = (p.subLocality ?? '').trim().isNotEmpty ? p.subLocality!.trim() : (p.subAdministrativeArea ?? '').trim();
        if (district.isNotEmpty) _district.text = district;
        final String city = (p.locality ?? '').trim().isNotEmpty ? p.locality!.trim() : (p.administrativeArea ?? '').trim();
        if (city.isNotEmpty) _city.text = city;
      }
    });
  }

  int get _room => _settings.maxPhotos - _photos.length;

  Future<void> _addPhotos(ImageSource source) async {
    if (_room <= 0) {
      ShowToastDialog.showToast("Too many photos for this region.".tr);
      return;
    }
    try {
      final ImagePicker picker = ImagePicker();
      final List<XFile> files;
      if (source == ImageSource.camera || _room == 1) {
        final XFile? one = await picker.pickImage(source: source, imageQuality: 80, maxWidth: 2000, maxHeight: 2000);
        files = one == null ? const [] : [one];
      } else {
        files = await picker.pickMultiImage(imageQuality: 80, maxWidth: 2000, maxHeight: 2000, limit: _room);
      }
      if (files.isEmpty || !mounted) return;
      setState(() {
        for (final XFile f in files.take(_room)) {
          _photos.add(RePhoto.picked(File(f.path)));
        }
        _error = null;
      });
    } catch (e) {
      ShowToastDialog.showToast("Could not open the camera / gallery".tr);
    }
  }

  Future<void> _photoActions(int index) async {
    final String? action = await DsBottomSheet.show<String>(
      title: "Photo @n".trParams({'n': '${index + 1}'}),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (index > 0) DsListTile(leadingIcon: Icons.star_outline_rounded, title: "Make it the cover".tr, onTap: () => Get.back(result: 'cover')),
        DsListTile(leadingIcon: Icons.delete_outline_rounded, title: "Remove".tr, destructive: true, onTap: () => Get.back(result: 'remove')),
      ]),
    );
    if (action == null || !mounted) return;
    setState(() {
      if (action == 'cover') {
        _photos.insert(0, _photos.removeAt(index));
      } else if (action == 'remove') {
        _photos.removeAt(index);
      }
    });
  }

  static const int _proofMaxBytes = 15 * 1024 * 1024;

  Future<void> _pickProof({required bool camera}) async {
    try {
      if (camera) {
        final XFile? photo = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 85, maxWidth: 2400, maxHeight: 2400);
        if (photo == null || !mounted) return;
        _setProof(ReProofFile(file: File(photo.path), name: photo.name.isEmpty ? 'proof.jpg' : photo.name));
        return;
      }
      final PlatformFile? file = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png', 'webp', 'heic']);
      if (file == null || file.path == null || !mounted) return;
      // The Storage rules take a proof under 15 MB (storage.rules.draft).
      if (await File(file.path!).length() >= _proofMaxBytes) {
        ShowToastDialog.showToast("The file is too large (15 MB at most).".tr);
        return;
      }
      if (!mounted) return;
      _setProof(ReProofFile(file: File(file.path!), name: file.name));
    } catch (e) {
      ShowToastDialog.showToast("Could not open the file".tr);
    }
  }

  /// A picked proof answers the "add the proof" message at once (any other
  /// message stays until the next try).
  void _setProof(ReProofFile file) => setState(() {
        _proofFile = file;
        if (_error == RePropertyProblem.proofRequired.message.tr) _error = null;
      });

  Future<void> _pickAvailableFrom() async {
    final DateTime today = DateTime.now();
    final DateTime? day = await showDatePicker(
      context: context,
      initialDate: _availableFrom ?? today,
      firstDate: DateTime(today.year - 1),
      lastDate: DateTime(today.year + 5),
      helpText: "Available from".tr,
    );
    if (day != null && mounted) setState(() => _availableFrom = day);
  }

  // ---------------------------------------------------------------------------
  // Saving
  // ---------------------------------------------------------------------------

  /// The property as the form has it, or the text of what is wrong with it.
  (ReProperty?, String?) _read() {
    String? bad;
    num? amount(TextEditingController c, String field) {
      if (c.text.trim().isEmpty) return null;
      final num? v = ReMoney.parse(c.text);
      if (v == null) bad ??= 'Enter a valid number in "@field".'.trParams({'field': field});
      return v;
    }

    int? whole(TextEditingController c, String field) {
      if (c.text.trim().isEmpty) return null;
      final int? v = ReMoney.parseWhole(c.text);
      if (v == null) bad ??= 'Enter a whole number in "@field".'.trParams({'field': field});
      return v;
    }

    final bool rent = RePurpose.forRent(_purpose);
    final bool sale = RePurpose.forSale(_purpose);
    final num? rentAmount = rent ? amount(_rent, "Rent per month".tr) : null;
    final int? deposit = rent ? whole(_deposit, "Deposit (months)".tr) : null;
    final num? charges = rent ? amount(_charges, "Monthly charges".tr) : null;
    final num? price = sale && !_onRequest ? amount(_price, "Sale price".tr) : null;
    final num? area = amount(_area, "Area (m²)".tr);
    final num? landArea = amount(_landArea, "Land area (m²)".tr);
    final int? bedrooms = whole(_bedrooms, "Bedrooms".tr);
    final int? bathrooms = whole(_bathrooms, "Bathrooms".tr);
    final int? floors = whole(_floors, "Floors".tr);
    if (bad != null) return (null, bad);
    final List<String> other = [];
    for (final String o in _other.text.split(',')) {
      final String t = o.trim();
      if (t.isNotEmpty && !other.contains(t)) other.add(t);
    }
    final ReProperty p = ReProperty(
      id: _id,
      sectionId: _sectionId,
      regionId: _regionId,
      currency: _currency,
      typeId: _typeId ?? '',
      purpose: _purpose,
      title: _title.text,
      description: _description.text,
      rent: rent ? ReRent(amount: rentAmount ?? 0, depositMonths: deposit ?? 0, charges: charges ?? 0) : null,
      sale: sale ? ReSale(price: _onRequest ? null : price, onRequest: _onRequest) : null,
      address: ReAddress(address: _address.text.trim(), locality: _district.text.trim(), landmark: _landmark.text.trim()),
      city: _city.text.trim(),
      district: _district.text.trim(),
      location: _location,
      features: ReFeatures(
        area: area,
        landArea: landArea,
        bedrooms: bedrooms,
        bathrooms: bathrooms,
        floors: floors,
        furnished: _furnished,
        parking: _parking,
        water: _water,
        electricity: _electricity,
        other: other,
      ),
      // The count and the cover only: the files are uploaded when saving.
      photos: [for (int i = 0; i < _photos.length; i++) _photos[i].isNew ? 'new:$i' : _photos[i].url],
      videoUrl: _video.text.trim(),
      availableFrom: _availableFrom,
      ownerId: _uid,
    );
    return (p, null);
  }

  Future<void> _save({required bool send}) async {
    if (_saving || _readOnly) return;
    FocusScope.of(context).unfocus();
    final (ReProperty? form, String? bad) = _read();
    if (form == null) {
      setState(() => _error = bad);
      return;
    }
    final bool sending = send || !_canDraft;
    final bool hasProof = _proofFile != null || _storedProof != null;
    final RePropertyProblem? problem = ReRules.propertyProblem(form, sending: sending, hasProof: hasProof, maxPhotos: _settings.maxPhotos);
    if (problem != null) {
      setState(() => _error = problem.message.tr);
      return;
    }
    if (_proofFile != null && _proofType.isEmpty) {
      setState(() => _error = "Choose the kind of proof of ownership.".tr);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final String status = await RealEstateOwnerService.saveProperty(
        form: form,
        isNew: _isNew,
        send: send,
        photos: List.of(_photos),
        proofType: _proofType,
        proofFile: _proofFile,
      );
      if (!mounted) return;
      final String said = switch (status) {
        ReStatus.published => "Your property is published.",
        ReStatus.pending => "Sent for review: the admin checks it before it is published.",
        _ => "Saved as a draft.",
      };
      ShowToastDialog.showToast(said.tr);
      Get.back(result: status);
    } on ReOwnerException catch (e) {
      if (mounted) setState(() => _error = e.message.tr);
    } catch (e) {
      debugPrint('real estate: property not saved: ${e.runtimeType} $e');
      final String message = switch (TransactionGuard.failureOf(e)) {
        TransactionFailure.offline => "You are offline: nothing was saved.",
        TransactionFailure.unconfirmed => "We could not confirm the save. Check My properties before saving again.",
        _ => "Your property could not be saved. Please try again.",
      };
      if (mounted) setState(() => _error = message.tr);
    } finally {
      if (mounted && _saving) setState(() => _saving = false);
    }
  }

  // ---------------------------------------------------------------------------
  // Screen
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final String title = _isNew ? "Add a property".tr : (_readOnly ? "Property".tr : "Edit the property".tr);
    if (_loading) return DsScaffold(title: title, body: const DsSkeletonForm(fields: 8));
    if (_loadError != null) {
      return DsScaffold(
        title: title,
        body: DsEmptyState(icon: Icons.info_outline_rounded, title: _loadError!, actionLabel: "Back".tr, onAction: () => Get.back()),
      );
    }
    return DsScaffold(
      title: title,
      maxContentWidth: DsLayout.contentMax,
      bottomBar: _readOnly ? null : DsStickyBar(avoidKeyboard: true, child: _buttons()),
      body: AbsorbPointer(
        absorbing: _saving,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
          children: [
            ..._banners(),
            _section("The property".tr, Icons.home_work_outlined, [
              DsDropdown<String>(
                key: const Key('re_form_type'),
                label: "Type".tr,
                requiredMark: true,
                hint: "Choose the type".tr,
                value: _types.any((t) => t.id == _typeId) ? _typeId : null,
                items: [for (final t in _types) DropdownMenuItem(value: t.id, child: Text(t.name(Get.locale?.languageCode ?? 'en')))],
                onChanged: _readOnly ? null : (v) => setState(() => _typeId = v),
              ),
              DsFieldLabel("For".tr, required: true),
              const DsGap(DsSpace.xs),
              IgnorePointer(
                ignoring: _readOnly,
                child: DsSegmentedTabs(
                  index: RePurpose.all.indexOf(_purpose),
                  onChanged: (i) => setState(() => _purpose = RePurpose.all[i]),
                  // Its own key: the shared "Both" (a vehicle's services) is "Toutes prestations" in French.
                  segments: [DsSegment("Rent".tr), DsSegment("Sale".tr), DsSegment("re_purpose_both".tr)],
                ),
              ),
              const DsGap(DsSpace.md),
              DsTextField(key: const Key('re_form_title'), controller: _title, label: "Title".tr, requiredMark: true, maxLength: ReRules.titleMax, readOnly: _readOnly, textCapitalization: TextCapitalization.sentences, directionFromText: true),
              DsTextField(
                key: const Key('re_form_description'),
                controller: _description,
                label: "Description".tr,
                minLines: 3,
                maxLines: 8,
                maxLength: ReRules.descriptionMax,
                readOnly: _readOnly,
                directionFromText: true,
                textCapitalization: TextCapitalization.sentences,
              ),
            ]),
            _section('Prices (@currency)'.trParams({'currency': _currency.isEmpty ? '-' : _currency}), Icons.payments_outlined, _prices()),
            _section("Available from".tr, Icons.event_available_rounded, [
              Row(children: [
                Expanded(child: Text(_availableFrom == null ? "Now".tr : reOwnerDay(_availableFrom!), style: context.dsText.body)),
                if (!_readOnly) DsButton.tonal(label: "Choose a date".tr, size: DsButtonSize.sm, icon: Icons.event_rounded, onPressed: _pickAvailableFrom),
                if (!_readOnly && _availableFrom != null) DsIconButton(icon: Icons.close_rounded, semanticLabel: "Clear".tr, onPressed: () => setState(() => _availableFrom = null)),
              ]),
            ]),
            _section("Address".tr, Icons.place_outlined, [
              if (!_readOnly) ...[
                DsButton.secondary(key: const Key('re_form_place'), label: "Find the address on the map".tr, icon: Icons.travel_explore_rounded, expand: true, onPressed: _pickPlace),
                const DsGap(DsSpace.md),
              ],
              DsTextField(key: const Key('re_form_address'), controller: _address, label: "Address".tr, readOnly: _readOnly, directionFromText: true),
              DsTextField(key: const Key('re_form_district'), controller: _district, label: "District".tr, readOnly: _readOnly, directionFromText: true),
              DsTextField(key: const Key('re_form_landmark'), controller: _landmark, label: "Landmark".tr, readOnly: _readOnly, directionFromText: true),
              DsTextField(key: const Key('re_form_city'), controller: _city, label: "City".tr, requiredMark: true, readOnly: _readOnly, directionFromText: true),
              Row(children: [
                Icon(_location == null ? Icons.location_off_outlined : Icons.location_on_rounded, size: 18, color: _location == null ? context.dsColors.textMuted : context.dsColors.success),
                const DsGap(DsSpace.xs),
                Expanded(
                  child: Text(
                    _location == null ? "No map position: clients see the address only.".tr : "Map position set.".tr,
                    style: context.dsText.bodySm.copyWith(color: context.dsColors.textSecondary),
                  ),
                ),
                if (_location != null && !_readOnly) DsIconButton(icon: Icons.close_rounded, semanticLabel: "Clear".tr, onPressed: () => setState(() => _location = null)),
              ]),
            ]),
            _section("Features".tr, Icons.checklist_rounded, _features()),
            _section('Photos (@n/@max)'.trParams({'n': '${_photos.length}', 'max': '${_settings.maxPhotos}'}), Icons.photo_library_outlined, _photoGrid()),
            _section("Video link".tr, Icons.smart_display_outlined, [
              DsTextField(key: const Key('re_form_video'), controller: _video, hint: 'https://', keyboardType: TextInputType.url, readOnly: _readOnly),
            ]),
            if (!_readOnly) _section("Proof of ownership".tr, Icons.verified_outlined, _proof()),
            if (_error != null) ...[
              const DsGap(DsSpace.sm),
              DsInlineAlert(key: const Key('re_form_error'), tone: DsTone.danger, message: _error!),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _banners() {
    final ReProperty? p = _stored;
    if (p == null) {
      return [DsInlineAlert(tone: DsTone.info, message: "Save it as a draft, or send it for review: the admin checks it before it is published.".tr), const DsGap(DsSpace.md)];
    }
    final List<Widget> out = [
      Align(alignment: AlignmentDirectional.centerStart, child: DsBadge(label: rePropertyStatusLabel(p.status), tone: rePropertyStatusTone(p.status))),
      const DsGap(DsSpace.sm),
    ];
    if (p.managedByAgency) {
      out.add(DsInlineAlert(tone: DsTone.info, message: "This property is managed by an agency: only the agency can change it.".tr));
    } else if (ReStatus.locked.contains(p.status)) {
      out.add(DsInlineAlert(tone: DsTone.warning, message: "This property is closed: it can no longer be changed.".tr));
    } else if (p.status == ReStatus.refused) {
      out.add(DsInlineAlert(
        tone: DsTone.danger,
        title: "Refused by the admin".tr,
        message: p.refusedReason.isEmpty ? "Correct it and send it again.".tr : '${p.refusedReason}\n${"Correct it and send it again.".tr}',
      ));
    } else if (p.status == ReStatus.published) {
      out.add(DsInlineAlert(tone: DsTone.info, message: "Changing a published property sends it back to the admin for review.".tr));
    } else if (p.status == ReStatus.pending) {
      out.add(DsInlineAlert(tone: DsTone.info, message: "Waiting for the admin's review. You can still change it.".tr));
    }
    out.add(_agencyBlock(p));
    out.add(const DsGap(DsSpace.md));
    return out;
  }

  /// Who manages it (RE4 3.2): the agency and until when, with a link to the
  /// agency management; a property the owner can hand to an agency offers it.
  Widget _agencyBlock(ReProperty p) => StreamBuilder<List<ReMandate>>(
        stream: _mandates,
        builder: (context, snap) {
          final List<ReMandate> mandates = snap.data ?? const [];
          final String line = reManagedLine(p, ReMandateRules.of(p, mandates));
          final bool canHand = snap.hasData && ReMandateRules.canHand(p, _uid, mandates);
          if (line.isEmpty && !canHand) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(top: DsSpace.sm),
            child: DsCard.outlined(
              padding: const EdgeInsets.all(DsSpace.md),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  const DsIconWell(icon: Icons.apartment_rounded, size: 36),
                  const DsGap(DsSpace.md),
                  Expanded(child: Text(line.isEmpty ? "An agency can manage it for you: it answers the clients and collects the rent.".tr : line, key: const Key('re_form_managed'), style: context.dsText.bodySm)),
                ]),
                const DsGap(DsSpace.sm),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: canHand
                      ? DsButton.tonal(key: const Key('re_form_hand'), label: "Hand it to an agency".tr, icon: Icons.handshake_outlined, size: DsButtonSize.sm, onPressed: () => Get.to(() => ReHandToAgencyScreen(propertyId: p.id)))
                      : DsButton.tonal(key: const Key('re_form_agencies'), label: "Agency management".tr, icon: Icons.apartment_rounded, size: DsButtonSize.sm, onPressed: () => Get.to(() => const ReOwnerAgenciesScreen(standalone: true))),
                ),
              ]),
            ),
          );
        },
      );

  Widget _section(String title, IconData icon, List<Widget> children) => DsFormSection(title: title, icon: icon, children: children);

  List<Widget> _prices() {
    final bool whole = ReMoney.isWhole(_currency);
    final List<TextInputFormatter> money = [FilteringTextInputFormatter.allow(whole ? RegExp(r'[0-9]') : RegExp(r'[0-9.,]'))];
    final List<TextInputFormatter> digits = [FilteringTextInputFormatter.digitsOnly];
    final TextInputType moneyKeys = TextInputType.numberWithOptions(decimal: !whole);
    return [
      Text(whole ? "Whole numbers only.".tr : "Up to 2 decimals.".tr, style: context.dsText.caption),
      const DsGap(DsSpace.sm),
      if (RePurpose.forRent(_purpose)) ...[
        DsTextField(key: const Key('re_form_rent'), controller: _rent, label: "Rent per month".tr, requiredMark: true, keyboardType: moneyKeys, inputFormatters: money, readOnly: _readOnly),
        Row(children: [
          Expanded(child: DsTextField(key: const Key('re_form_deposit'), controller: _deposit, label: "Deposit (months)".tr, hint: '0-24', keyboardType: TextInputType.number, inputFormatters: digits, readOnly: _readOnly)),
          const DsGap(DsSpace.md),
          Expanded(child: DsTextField(key: const Key('re_form_charges'), controller: _charges, label: "Monthly charges".tr, keyboardType: moneyKeys, inputFormatters: money, readOnly: _readOnly)),
        ]),
      ],
      if (RePurpose.forSale(_purpose)) ...[
        SwitchListTile.adaptive(
          key: const Key('re_form_on_request'),
          contentPadding: EdgeInsets.zero,
          title: Text("Price on request".tr),
          value: _onRequest,
          onChanged: _readOnly ? null : (v) => setState(() => _onRequest = v),
        ),
        if (!_onRequest)
          DsTextField(key: const Key('re_form_price'), controller: _price, label: "Sale price".tr, requiredMark: true, keyboardType: moneyKeys, inputFormatters: money, readOnly: _readOnly),
      ],
    ];
  }

  List<Widget> _features() {
    final List<TextInputFormatter> area = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))];
    final List<TextInputFormatter> digits = [FilteringTextInputFormatter.digitsOnly];
    const TextInputType areaKeys = TextInputType.numberWithOptions(decimal: true);
    Widget toggle(String label, bool value, ValueChanged<bool> set) => SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: Text(label),
          value: value,
          onChanged: _readOnly ? null : (v) => setState(() => set(v)),
        );
    return [
      Row(children: [
        Expanded(child: DsTextField(key: const Key('re_form_area'), controller: _area, label: "Area (m²)".tr, keyboardType: areaKeys, inputFormatters: area, readOnly: _readOnly)),
        const DsGap(DsSpace.md),
        Expanded(child: DsTextField(key: const Key('re_form_land_area'), controller: _landArea, label: "Land area (m²)".tr, keyboardType: areaKeys, inputFormatters: area, readOnly: _readOnly)),
      ]),
      Row(children: [
        Expanded(child: DsTextField(key: const Key('re_form_bedrooms'), controller: _bedrooms, label: "Bedrooms".tr, keyboardType: TextInputType.number, inputFormatters: digits, readOnly: _readOnly)),
        const DsGap(DsSpace.sm),
        Expanded(child: DsTextField(key: const Key('re_form_bathrooms'), controller: _bathrooms, label: "Bathrooms".tr, keyboardType: TextInputType.number, inputFormatters: digits, readOnly: _readOnly)),
        const DsGap(DsSpace.sm),
        Expanded(child: DsTextField(key: const Key('re_form_floors'), controller: _floors, label: "Floors".tr, keyboardType: TextInputType.number, inputFormatters: digits, readOnly: _readOnly)),
      ]),
      toggle("Furnished".tr, _furnished, (v) => _furnished = v),
      toggle("Parking".tr, _parking, (v) => _parking = v),
      toggle("Water".tr, _water, (v) => _water = v),
      toggle("Electricity".tr, _electricity, (v) => _electricity = v),
      DsTextField(key: const Key('re_form_other'), controller: _other, label: "Other features".tr, hint: "Garden, pool, security (separated by commas)".tr, readOnly: _readOnly, directionFromText: true),
    ];
  }

  List<Widget> _photoGrid() {
    final c = context.dsColors;
    return [
      if (_photos.isEmpty) Text("Add at least one photo before sending. The first one is the cover.".tr, style: context.dsText.bodySm.copyWith(color: c.textSecondary)),
      if (_photos.isNotEmpty)
        GridView.count(
          crossAxisCount: 3,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: DsSpace.sm,
          crossAxisSpacing: DsSpace.sm,
          children: [
            for (int i = 0; i < _photos.length; i++)
              GestureDetector(
                key: Key('re_form_photo_$i'),
                onTap: _readOnly ? null : () => _photoActions(i),
                child: Stack(fit: StackFit.expand, children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(DsRadius.md),
                    child: _photos[i].isNew ? Image.file(_photos[i].file!, fit: BoxFit.cover) : DsImage(url: _photos[i].url, radius: DsRadius.md),
                  ),
                  if (i == 0)
                    PositionedDirectional(top: DsSpace.xs, start: DsSpace.xs, child: DsBadge(label: "Cover".tr, tone: DsTone.brand, style: DsBadgeStyle.solid, small: true)),
                ]),
              ),
          ],
        ),
      if (!_readOnly) ...[
        const DsGap(DsSpace.md),
        Row(children: [
          Expanded(child: DsButton.tonal(key: const Key('re_form_add_photos'), label: "Gallery".tr, icon: Icons.photo_library_outlined, onPressed: _room <= 0 ? null : () => _addPhotos(ImageSource.gallery))),
          const DsGap(DsSpace.sm),
          Expanded(child: DsButton.tonal(label: "Camera".tr, icon: Icons.photo_camera_outlined, onPressed: _room <= 0 ? null : () => _addPhotos(ImageSource.camera))),
        ]),
      ],
    ];
  }

  List<Widget> _proof() {
    final c = context.dsColors;
    final t = context.dsText;
    final List<String> kinds = [..._settings.ownershipProofs, if (_proofType.isNotEmpty && !_settings.ownershipProofs.contains(_proofType)) _proofType];
    return [
      Text("Kept private: only you and the admin see it. Required to send the property.".tr, style: t.bodySm.copyWith(color: c.textSecondary)),
      const DsGap(DsSpace.sm),
      DsDropdown<String>(
        key: const Key('re_form_proof_type'),
        label: "Kind of proof".tr,
        value: kinds.contains(_proofType) ? _proofType : null,
        items: [for (final k in kinds) DropdownMenuItem(value: k, child: Text(k.tr))],
        onChanged: (v) => setState(() => _proofType = v ?? ''),
      ),
      if (_proofFile != null)
        DsListTile(leadingIcon: Icons.upload_file_rounded, leadingTone: DsTone.success, title: _proofFile!.name, subtitle: "Sent when you save".tr, trailing: DsIconButton(icon: Icons.close_rounded, semanticLabel: "Remove".tr, onPressed: () => setState(() => _proofFile = null)))
      else if (_storedProof != null)
        DsListTile(leadingIcon: Icons.verified_outlined, leadingTone: DsTone.success, title: "A proof is saved".tr, subtitle: _storedProof!.type.tr)
      else
        DsListTile(leadingIcon: Icons.report_gmailerrorred_rounded, leadingTone: DsTone.warning, title: "No proof yet".tr),
      const DsGap(DsSpace.sm),
      Row(children: [
        Expanded(child: DsButton.tonal(key: const Key('re_form_proof_file'), label: "Image or PDF".tr, icon: Icons.attach_file_rounded, onPressed: () => _pickProof(camera: false))),
        const DsGap(DsSpace.sm),
        Expanded(child: DsButton.tonal(label: "Camera".tr, icon: Icons.photo_camera_outlined, onPressed: () => _pickProof(camera: true))),
      ]),
    ];
  }

  Widget _buttons() {
    if (!_canDraft) {
      return DsButton.primary(
        key: const Key('re_form_send'),
        label: "Save and send for review".tr,
        icon: Icons.send_rounded,
        expand: true,
        loading: _saving,
        onPressed: _saving ? null : () => _save(send: true),
      );
    }
    return Row(children: [
      Expanded(child: DsButton.secondary(key: const Key('re_form_draft'), label: "Save as draft".tr, onPressed: _saving ? null : () => _save(send: false))),
      const DsGap(DsSpace.md),
      Expanded(child: DsButton.primary(key: const Key('re_form_send'), label: "Send for review".tr, loading: _saving, onPressed: _saving ? null : () => _save(send: true))),
    ]);
  }
}
