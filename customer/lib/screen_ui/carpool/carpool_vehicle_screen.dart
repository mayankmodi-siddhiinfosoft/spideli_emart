import 'dart:io';

import 'package:customer/models/carpool_model.dart';
import 'package:customer/screen_ui/carpool/carpool_widgets.dart';
import 'package:customer/service/carpool_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/carpool_rules.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';

// Spideli Carpool for people (APP-SPEC-CARPOOL-PEOPLE.md 2.4, 3.2): one of
// the customer's cars, Poolmate's vehicle. Its vehicle type (the Carpool
// section's: its price per km gives the suggested seat prices), make and
// model (the Car Make / Car Model catalogue; typed when the catalogue is
// empty), plate, colour, year, seats (the driver's included: a ride in it
// offers one seat fewer) and 1 to 3 photos (phase 6). No approval of the car itself;
// its papers are carpool documents. Saved as `carpool_vehicles/{cpv_...}`;
// removing it leaves the published rides their copy.
//
// Archetype **D - form**.

/// A photo from the camera or the gallery, [title] on the choice; null when
/// none was taken.
Future<File?> cpPickPhoto(String title) async {
  final ImageSource? source = await DsBottomSheet.show<ImageSource>(
    title: title,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DsListTile(
          key: const Key('cp_photo_camera'),
          title: "Take a photo".tr,
          leadingIcon: Icons.photo_camera_outlined,
          leadingTone: DsTone.brand,
          onTap: () => Get.back(result: ImageSource.camera),
        ),
        DsListTile(
          key: const Key('cp_photo_gallery'),
          title: "Choose from the gallery".tr,
          leadingIcon: Icons.photo_library_outlined,
          leadingTone: DsTone.brand,
          onTap: () => Get.back(result: ImageSource.gallery),
        ),
      ],
    ),
  );
  if (source == null) return null;
  try {
    final XFile? picked = await ImagePicker().pickImage(source: source, imageQuality: 80, maxWidth: 1800, maxHeight: 1800);
    return picked == null ? null : File(picked.path);
  } catch (e) {
    debugPrint('carpool: no photo (${e.runtimeType})');
    ShowToastDialog.showToast("Could not open the camera or the gallery.".tr);
    return null;
  }
}

class CarpoolVehicleScreen extends StatefulWidget {
  /// The Carpool section, whose vehicle types the car takes.
  final String sectionId;

  /// The car to change; null: a new one.
  final CpVehicle? vehicle;

  const CarpoolVehicleScreen({super.key, required this.sectionId, this.vehicle});

  @override
  State<CarpoolVehicleScreen> createState() => _CarpoolVehicleScreenState();
}

class _CarpoolVehicleScreenState extends State<CarpoolVehicleScreen> {
  late final CpVehicle? _old = widget.vehicle;
  List<CpVehicleType>? _types;
  List<CpCatalogItem>? _makes;
  List<CpCatalogItem>? _models;
  bool _failed = false;
  bool _modelsLoading = false;

  late String _typeId = _old?.vehicleTypeId ?? '';
  late String _makeId = _old?.makeId ?? '';
  late String _makeName = _old?.makeName ?? '';
  late String _modelId = _old?.modelId ?? '';
  late String _modelName = _old?.modelName ?? '';
  late final TextEditingController _makeText = TextEditingController(text: _old?.makeName ?? '');
  late final TextEditingController _modelText = TextEditingController(text: _old?.modelName ?? '');
  late final TextEditingController _plate = TextEditingController(text: _old?.plateNumber ?? '');
  late final TextEditingController _color = TextEditingController(text: _old?.color ?? '');
  late final TextEditingController _year = TextEditingController(text: _old?.year == null ? '' : '${_old!.year}');
  late int _seats = (_old?.seats ?? 5).clamp(CpRules.minCarSeats, CpRules.maxCarSeats);
  late final List<String> _photos = [...?_old?.photos];
  final List<File> _newPhotos = [];
  bool _saving = false;
  String? _problem;

  /// The catalogue has makes: chosen from it, else typed.
  bool get _fromCatalogue => (_makes ?? const []).isNotEmpty;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final TextEditingController c in [_makeText, _modelText, _plate, _color, _year]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    try {
      final List<Object> both = await Future.wait<Object>([CarpoolService.vehicleTypes(), CarpoolService.carMakes()]);
      if (!mounted) return;
      setState(() {
        _types = both[0] as List<CpVehicleType>;
        _makes = both[1] as List<CpCatalogItem>;
        if (_typeId.isEmpty && _types!.length == 1) _typeId = _types!.first.id;
      });
      if (_fromCatalogue && (_makeId.isNotEmpty || _makeName.isNotEmpty)) await _loadModels();
    } catch (e) {
      debugPrint('carpool: car lists not read (${e.runtimeType})');
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _loadModels() async {
    setState(() {
      _modelsLoading = true;
      _models = null;
    });
    try {
      final List<CpCatalogItem> models = await CarpoolService.carModels(makeId: _makeId);
      if (mounted) setState(() => _models = models);
    } catch (e) {
      debugPrint('carpool: models not read (${e.runtimeType})');
      if (mounted) setState(() => _models = const []);
    } finally {
      if (mounted) setState(() => _modelsLoading = false);
    }
  }

  Future<void> _addPhoto() async {
    final File? f = await cpPickPhoto("Photo of the car".tr);
    if (f == null || !mounted) return;
    setState(() {
      _newPhotos.add(f);
      // A photo answers "Add at least one photo of the car.": that warning goes.
      if (_problem == "Add at least one photo of the car.".tr) _problem = null;
    });
  }

  CpVehicle get _draft => CpVehicle(
    id: _old?.id ?? '',
    regionId: _old?.regionId ?? '',
    vehicleTypeId: _typeId,
    makeId: _fromCatalogue ? _makeId : '',
    makeName: _fromCatalogue ? _makeName : _makeText.text.trim(),
    modelId: _fromCatalogue ? _modelId : '',
    modelName: _fromCatalogue ? _modelName : _modelText.text.trim(),
    plateNumber: _plate.text,
    color: _color.text,
    year: int.tryParse(_year.text.trim()),
    seats: _seats,
    photos: _photos,
    source: _old?.source ?? '',
    createdAt: _old?.createdAt,
  );

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    final CpVehicle v = _draft;
    final CpProblem? problem = CpRules.vehicleProblem(v, now: DateTime.now(), photoCount: _photos.length + _newPhotos.length, typesAvailable: (_types ?? const []).isNotEmpty);
    if (problem != null) {
      setState(() => _problem = cpProblemText(problem));
      ShowToastDialog.showToast(cpProblemText(problem));
      return;
    }
    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      final CpVehicle car = await CarpoolService.saveVehicle(v, newPhotos: _newPhotos, typesAvailable: (_types ?? const []).isNotEmpty);
      ShowToastDialog.showToast("Your car is saved.".tr);
      Get.back(result: car);
    } catch (e) {
      cpShowError(e, refused: "Your car could not be saved. Please try again.");
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final bool sure = await DsDialog.confirm(title: "Remove this car?".tr, message: "Your published rides keep its details.".tr, confirmLabel: "Remove".tr, cancelLabel: "Back".tr, destructive: true);
    if (!sure || !mounted) return;
    setState(() => _saving = true);
    try {
      await CarpoolService.deleteVehicle(_old!.id);
      ShowToastDialog.showToast("The car is removed.".tr);
      Get.back(result: 'deleted');
    } catch (e) {
      cpShowError(e, refused: "The car could not be removed. Please try again.");
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final String title = _old == null ? "Add a car".tr : "Edit the car".tr;
    if (_failed) {
      return DsScaffold(
        title: title,
        body: DsErrorState(message: "Could not load the car lists. Check your connection and try again.".tr, onRetry: _load),
      );
    }
    if (_types == null || _makes == null) return DsScaffold(title: title, body: const DsSkeletonForm());
    return _form(context, title);
  }

  Widget _form(BuildContext context, String title) {
    final c = context.dsColors;
    final t = context.dsText;
    final List<CpVehicleType> types = _types!;
    final List<CpCatalogItem> makes = _makes!;
    final List<CpCatalogItem> models = _models ?? const [];
    final int photoCount = _photos.length + _newPhotos.length;

    // A stored make / model the catalogue no longer lists stays choosable.
    final List<CpCatalogItem> makeItems = [...makes, if (_makeId.isNotEmpty && !makes.any((m) => m.id == _makeId)) CpCatalogItem(id: _makeId, name: _makeName)];
    final List<CpCatalogItem> modelItems = [...models, if (_modelId.isNotEmpty && !models.any((m) => m.id == _modelId)) CpCatalogItem(id: _modelId, name: _modelName)];

    return DsScaffold(
      title: title,
      maxContentWidth: DsLayout.contentMax,
      bottomBar: DsStickyBar(
        avoidKeyboard: true,
        child: DsButton.primary(key: const Key('cp_car_save'), label: "Save the car".tr, icon: Icons.check_rounded, expand: true, loading: _saving, onPressed: _saving ? null : _save),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
        children: [
          // No vehicle type on live yet (phase 6 2.1): the car is saved
          // without one and rides get no suggested price.
          if (types.isEmpty) DsInlineAlert(key: const Key('cp_car_no_types'), tone: DsTone.info, message: "Spideli has not set Carpool's vehicle types yet: your car is saved without one, and your rides get no suggested price.".tr),
          DsFormSection(
            title: "The car".tr,
            icon: Icons.directions_car_outlined,
            children: [
              if (types.isNotEmpty)
                DsDropdown<String>(
                  key: const Key('cp_car_type'),
                  label: "Vehicle type".tr,
                  hint: "Choose the type".tr,
                  value: types.any((x) => x.id == _typeId) ? _typeId : null,
                  items: [
                    for (final CpVehicleType x in types)
                      DropdownMenuItem(
                        value: x.id,
                        child: Text(x.name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (id) => setState(() => _typeId = id ?? ''),
                ),
              if (_fromCatalogue) ...[
                DsDropdown<String>(
                  key: const Key('cp_car_make'),
                  label: "Make".tr,
                  hint: "Choose the make".tr,
                  value: _makeId.isEmpty ? null : _makeId,
                  items: [
                    for (final CpCatalogItem m in makeItems)
                      DropdownMenuItem(
                        value: m.id,
                        child: Text(m.name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (id) {
                    final CpCatalogItem? m = makeItems.where((x) => x.id == id).firstOrNull;
                    if (m == null || m.id == _makeId) return;
                    setState(() {
                      _makeId = m.id;
                      _makeName = m.name;
                      _modelId = '';
                      _modelName = '';
                    });
                    _loadModels();
                  },
                ),
                if (_makeId.isNotEmpty && _modelsLoading)
                  const Padding(
                    padding: EdgeInsets.only(bottom: DsSpace.md),
                    child: DsProgressBar(),
                  )
                else if (_makeId.isNotEmpty && modelItems.isEmpty)
                  DsTextField(
                    key: const Key('cp_car_model_text'),
                    label: "Model".tr,
                    initialValue: _modelName,
                    textCapitalization: TextCapitalization.words,
                    maxLength: 40,
                    onChanged: (v) => _modelName = v.trim(),
                  )
                else if (_makeId.isNotEmpty)
                  DsDropdown<String>(
                    key: const Key('cp_car_model'),
                    label: "Model".tr,
                    hint: "Choose the model".tr,
                    value: _modelId.isEmpty ? null : _modelId,
                    items: [
                      for (final CpCatalogItem m in modelItems)
                        DropdownMenuItem(
                          value: m.id,
                          child: Text(m.name, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (id) {
                      final CpCatalogItem? m = modelItems.where((x) => x.id == id).firstOrNull;
                      if (m == null) return;
                      setState(() {
                        _modelId = m.id;
                        _modelName = m.name;
                      });
                    },
                  ),
              ] else ...[
                DsTextField(key: const Key('cp_car_make_text'), controller: _makeText, label: "Make".tr, hint: "Toyota", textCapitalization: TextCapitalization.words, maxLength: 40),
                DsTextField(key: const Key('cp_car_model_text'), controller: _modelText, label: "Model".tr, hint: "Corolla", textCapitalization: TextCapitalization.words, maxLength: 40),
              ],
              DsTextField(key: const Key('cp_car_plate'), controller: _plate, label: "Plate number".tr, textCapitalization: TextCapitalization.characters, maxLength: 20),
              DsTextField(key: const Key('cp_car_color'), controller: _color, label: "Colour".tr, textCapitalization: TextCapitalization.words, maxLength: 40),
              DsTextField(
                key: const Key('cp_car_year'),
                controller: _year,
                label: "Year (optional)".tr,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
              ),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text("Seats in the car".tr, style: t.bodyStrong),
                        Text("Yours included".tr, style: t.caption.copyWith(color: c.textMuted)),
                      ],
                    ),
                  ),
                  CpSeatsStepper(value: _seats, min: CpRules.minCarSeats, max: CpRules.maxCarSeats, onChanged: (n) => setState(() => _seats = n), keyPrefix: 'cp_car_seats'),
                ],
              ),
              const DsGap(DsSpace.xs),
              Text("Passengers see the plate once you accept their booking.".tr, style: t.caption.copyWith(color: c.textMuted)),
            ],
          ),
          DsFormSection(
            title: "Photos".tr,
            icon: Icons.photo_library_outlined,
            subtitle: '1 to @n photos'.trParams({'n': '${CpRules.maxCarPhotos}'}),
            children: [
              Wrap(
                spacing: DsSpace.sm,
                runSpacing: DsSpace.sm,
                children: [
                  for (int i = 0; i < _photos.length; i++)
                    _Thumb(
                      key: Key('cp_car_photo_$i'),
                      child: DsImage(url: _photos[i], width: 84, height: 84, radius: DsRadius.md),
                      onRemove: () => setState(() => _photos.removeAt(i)),
                    ),
                  for (int i = 0; i < _newPhotos.length; i++)
                    _Thumb(
                      key: Key('cp_car_new_photo_$i'),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(DsRadius.md),
                        child: Image.file(_newPhotos[i], width: 84, height: 84, fit: BoxFit.cover),
                      ),
                      onRemove: () => setState(() => _newPhotos.removeAt(i)),
                    ),
                  if (photoCount < CpRules.maxCarPhotos)
                    Material(
                      color: c.surfaceAlt,
                      borderRadius: BorderRadius.circular(DsRadius.md),
                      child: InkWell(
                        key: const Key('cp_car_add_photo'),
                        borderRadius: BorderRadius.circular(DsRadius.md),
                        onTap: _addPhoto,
                        child: SizedBox(width: 84, height: 84, child: Icon(Icons.add_a_photo_outlined, color: c.brand)),
                      ),
                    ),
                ],
              ),
            ],
          ),
          if (_problem != null) ...[const DsGap(DsSpace.sm), DsInlineAlert(key: const Key('cp_car_problem'), tone: DsTone.danger, message: _problem!)],
          if (_old != null) ...[
            const DsGap(DsSpace.lg),
            DsButton.dangerTonal(key: const Key('cp_car_delete'), label: "Remove this car".tr, icon: Icons.delete_outline_rounded, expand: true, onPressed: _saving ? null : _delete),
          ],
        ],
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  final Widget child;
  final VoidCallback onRemove;

  const _Thumb({super.key, required this.child, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    return SizedBox(
      width: 84,
      height: 84,
      child: Stack(
        children: [
          Positioned.fill(child: child),
          PositionedDirectional(
            top: 2,
            end: 2,
            child: Material(
              color: c.surface.withValues(alpha: 0.9),
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onRemove,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(Icons.close_rounded, size: 18, semanticLabel: "Remove".tr, color: c.textPrimary),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
