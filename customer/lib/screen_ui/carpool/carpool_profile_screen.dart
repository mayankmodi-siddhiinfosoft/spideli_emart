import 'dart:io';

import 'package:customer/models/carpool_model.dart';
import 'package:customer/screen_ui/carpool/carpool_vehicle_screen.dart';
import 'package:customer/screen_ui/carpool/carpool_widgets.dart';
import 'package:customer/service/carpool_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/carpool_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

// Spideli Carpool for people (APP-SPEC-CARPOOL-PEOPLE.md 2.3, 2.4, 3.2):
// the customer's carpool profile, Poolmate's. Their rating; their bio,
// gender (for women-only rides) and travel preferences (Poolmate's
// sentences, stored as codes); the carpool documents Spideli asks for
// (Document Management, "Carpool users") with each one's state (not sent,
// waiting for review, approved, refused with the admin's reason) - sending
// one sets the customer pending (`carpoolDocumentVerify: false`) until the
// admin approves them all; their cars (add, change, remove).
//
// Archetype **D - form**.

/// The header's state of the carpool documents (a key and its tone):
/// [verify] is `users.carpoolDocumentVerify`; [uploads] the customer's
/// `documents_verify` entries (null until read); [carpoolTypeIds] carpool's
/// own document types (null until read). Only those count: the same record
/// holds the Commodities documents (and the other apps'), and a refused
/// Commodities document must not say a carpool one was refused, nor a sent
/// one that carpool's were sent (COMMODITIES-DESIGN D10). Until the uploads
/// and the types are read, a pending customer is "Waiting for Spideli's
/// review".
@visibleForTesting
(String, DsTone) cpProfileDocsState(bool? verify, Map<String, CpDocUpload>? uploads, Iterable<String>? carpoolTypeIds) {
  final Set<String>? ids = carpoolTypeIds?.toSet();
  final Iterable<CpDocUpload>? mine = uploads == null || ids == null ? null : uploads.entries.where((e) => ids.contains(e.key)).map((e) => e.value);
  final bool refused = (mine ?? const <CpDocUpload>[]).any((u) => u.rejected);
  final bool noneSent = mine != null && !mine.any((u) => CpRules.docState(u) != 'missing');
  return switch (verify) {
    true => ("Documents approved", DsTone.success),
    false when refused => ("A document was refused", DsTone.danger),
    // Pending with nothing sent: the admin asked for a new document.
    false when noneSent => ("Documents not sent", DsTone.neutral),
    false => ("Waiting for Spideli's review", DsTone.warning),
    null => ("Documents not sent", DsTone.neutral),
  };
}

class CarpoolProfileScreen extends StatefulWidget {
  /// The Carpool section (its vehicle types for the cars).
  final String sectionId;

  const CarpoolProfileScreen({super.key, required this.sectionId});

  @override
  State<CarpoolProfileScreen> createState() => _CarpoolProfileScreenState();
}

class _CarpoolProfileScreenState extends State<CarpoolProfileScreen> {
  late Stream<CpProfile> _me = CarpoolService.watchMyProfile();
  late Stream<Map<String, CpDocUpload>> _docs = CarpoolService.watchMyDocs();
  late Stream<List<CpVehicle>> _cars = CarpoolService.watchMyVehicles();
  late Future<List<CpDocType>> _docTypes = CarpoolService.docTypes();

  final TextEditingController _bio = TextEditingController();
  Map<String, String> _prefs = {};
  String _gender = '';
  bool _filled = false;
  bool _saving = false;

  /// The documents being sent (their ids).
  final Set<String> _sending = {};

  @override
  void dispose() {
    _bio.dispose();
    super.dispose();
  }

  void _reload() => setState(() {
    _me = CarpoolService.watchMyProfile();
    _docs = CarpoolService.watchMyDocs();
    _cars = CarpoolService.watchMyVehicles();
    _docTypes = CarpoolService.docTypes();
  });

  /// The form starts from what is saved (once).
  void _fill(CpProfile p) {
    if (_filled) return;
    _filled = true;
    _bio.text = p.bio;
    _prefs = {...p.preferences};
    _gender = p.gender;
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    setState(() => _saving = true);
    try {
      await CarpoolService.saveProfile(bio: _bio.text, preferences: _prefs, gender: _gender);
      ShowToastDialog.showToast("Your carpool profile is saved.".tr);
    } catch (e) {
      cpShowError(e, refused: "Your profile could not be saved. Please try again.");
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _send(CpDocType type) async {
    final File? front = await cpPickPhoto(type.backSide ? "Front of the document".tr : "Photo of the document".tr);
    if (front == null || !mounted) return;
    File? back;
    if (type.backSide) {
      back = await cpPickPhoto("Back of the document".tr);
      if (back == null || !mounted) return;
    }
    setState(() => _sending.add(type.id));
    try {
      await CarpoolService.sendDocument(type, front: front, back: back);
      ShowToastDialog.showToast("Document sent. Spideli reviews it soon.".tr);
    } catch (e) {
      cpShowError(e, refused: "Your document could not be sent. Please try again.");
    } finally {
      if (mounted) setState(() => _sending.remove(type.id));
    }
  }

  Future<void> _openCar([CpVehicle? car]) => Get.to(() => CarpoolVehicleScreen(sectionId: widget.sectionId, vehicle: car), preventDuplicates: false) ?? Future.value();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<CpProfile>(
      stream: _me,
      builder: (context, snap) {
        if (snap.hasError && !snap.hasData) {
          return DsScaffold(
            title: "My carpool profile".tr,
            body: DsErrorState(message: "Could not load your profile. Check your connection and try again.".tr, onRetry: _reload),
          );
        }
        if (!snap.hasData) return DsScaffold(title: "My carpool profile".tr, body: const DsSkeletonForm());
        _fill(snap.data!);
        // One listener for the documents, read by the header and the list:
        // Firestore's stream does not replay its last snapshot to a second
        // listener, so the list said "Not sent" for approved documents when
        // the header had listened first (AVD, 10 Dec 2026).
        return StreamBuilder<Map<String, CpDocUpload>>(stream: _docs, builder: (context, docs) => _body(context, snap.data!, docs.data));
      },
    );
  }

  /// [uploads]: null until the documents are read.
  Widget _body(BuildContext context, CpProfile me, Map<String, CpDocUpload>? uploads) {
    final c = context.dsColors;
    final t = context.dsText;
    return DsScaffold(
      title: "My carpool profile".tr,
      maxContentWidth: DsLayout.contentMax,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
        children: [
          DsCard.outlined(
            padding: const EdgeInsets.all(DsSpace.md),
            child: Row(
              children: [
                DsAvatar(imageUrl: me.photo.isEmpty ? null : me.photo, name: me.firstName, size: 56),
                const DsGap(DsSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(me.firstName.isEmpty ? '-' : me.firstName, style: t.titleSm),
                      const DsGap(DsSpace.xxs),
                      CpRatingLine(profile: me),
                      const DsGap(DsSpace.xs),
                      // Only carpool's own documents count (the record also
                      // holds Commodities' and others': COMMODITIES-DESIGN D10).
                      FutureBuilder<List<CpDocType>>(
                        future: _docTypes,
                        builder: (context, types) {
                          final (String label, DsTone tone) = cpProfileDocsState(me.documentVerify, uploads, types.data?.map((x) => x.id));
                          return DsBadge(key: const Key('cp_profile_state'), label: label.tr, tone: tone, small: true, icon: Icons.verified_user_outlined);
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // A section has no top margin: without this the header card and
          // "About you" touched (AVD, 10 Dec 2026).
          const DsGap(DsSpace.lg),
          DsFormSection(
            title: "About you".tr,
            icon: Icons.person_outline_rounded,
            children: [
              DsTextField(
                key: const Key('cp_profile_bio'),
                controller: _bio,
                directionFromText: true,
                label: "Bio".tr,
                hint: "A few words about you for your passengers and drivers".tr,
                maxLines: 5,
                minLines: 3,
                maxLength: CpRules.maxBio,
              ),
              DsDropdown<String>(
                key: const Key('cp_profile_gender'),
                label: "Gender".tr,
                hint: "Not said".tr,
                value: _gender.isEmpty ? null : _gender,
                items: [
                  DropdownMenuItem(value: CpGender.female, child: Text("Woman".tr)),
                  DropdownMenuItem(value: CpGender.male, child: Text("Man".tr)),
                ],
                onChanged: (g) => setState(() => _gender = g ?? ''),
              ),
              Text("For women-only rides: men do not see them, and only women book them.".tr, style: t.caption.copyWith(color: c.textMuted)),
            ],
          ),
          DsFormSection(
            title: "Travel preferences".tr,
            icon: Icons.tune_rounded,
            children: [
              for (final String category in CpPreferences.codes.keys)
                DsDropdown<String>(
                  key: Key('cp_pref_$category'),
                  label: (cpPreferenceTitles[category] ?? category).tr,
                  hint: "Not said".tr,
                  prefixIcon: cpPreferenceIcons[category],
                  value: _prefs[category],
                  items: [
                    for (final String code in CpPreferences.codes[category]!)
                      DropdownMenuItem(
                        value: code,
                        child: Text((cpPreferenceSentences[category]?[code] ?? code).tr, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (code) => setState(() {
                    if (code == null) {
                      _prefs.remove(category);
                    } else {
                      _prefs[category] = code;
                    }
                  }),
                ),
              DsButton.primary(key: const Key('cp_profile_save'), label: "Save".tr, icon: Icons.check_rounded, expand: true, loading: _saving, onPressed: _saving ? null : _save),
            ],
          ),
          _documents(context, uploads),
          _carsSection(context),
        ],
      ),
    );
  }

  Widget _documents(BuildContext context, Map<String, CpDocUpload>? uploads) {
    final c = context.dsColors;
    final t = context.dsText;
    return DsFormSection(
      title: "Carpool documents".tr,
      icon: Icons.badge_outlined,
      subtitle: "Spideli checks them before you publish a ride.".tr,
      children: [
        FutureBuilder<List<CpDocType>>(
          future: _docTypes,
          builder: (context, types) {
            if (types.hasError) {
              return DsErrorState(
                compact: true,
                message: "Could not load the documents. Check your connection and try again.".tr,
                onRetry: () => setState(() {
                  _docTypes = CarpoolService.docTypes();
                }),
              );
            }
            if (!types.hasData) return const DsSkeletonList(itemCount: 2);
            if (types.data!.isEmpty) return Text("Spideli asks for no document yet.".tr, style: t.bodySm.copyWith(color: c.textMuted));
            // Never "Not sent" before the uploads are read.
            if (uploads == null) return DsSkeletonList(itemCount: types.data!.length);
            return Column(children: [for (final CpDocType type in types.data!) _docTile(context, type, uploads[type.id])]);
          },
        ),
      ],
    );
  }

  Widget _docTile(BuildContext context, CpDocType type, CpDocUpload? upload) {
    final c = context.dsColors;
    final t = context.dsText;
    final String state = CpRules.docState(upload);
    final bool sending = _sending.contains(type.id);
    final (String label, DsTone tone) = switch (state) {
      'approved' => ("Approved", DsTone.success),
      'rejected' => ("Refused", DsTone.danger),
      'pending' => ("Waiting for review", DsTone.warning),
      _ => ("Not sent", DsTone.neutral),
    };
    return Container(
      key: Key('cp_doc_${type.id}'),
      margin: const EdgeInsets.only(bottom: DsSpace.sm),
      padding: const EdgeInsets.all(DsSpace.md),
      decoration: BoxDecoration(color: c.surfaceAlt, borderRadius: BorderRadius.circular(DsRadius.md)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(type.title.isEmpty ? '-' : type.title, style: t.bodyStrong)),
              DsBadge(key: Key('cp_doc_state_${type.id}'), label: label.tr, tone: tone, small: true),
            ],
          ),
          if (state == 'rejected' && upload!.rejectReason.isNotEmpty) ...[
            const DsGap(DsSpace.xs),
            Text(
              'Reason: @reason'.trParams({'reason': cpIsolate(context, upload.rejectReason)}),
              key: Key('cp_doc_reason_${type.id}'),
              style: t.bodySm.copyWith(color: c.dangerStrong),
            ),
          ],
          if (state != 'approved') ...[
            const DsGap(DsSpace.sm),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: DsButton.secondary(
                key: Key('cp_doc_send_${type.id}'),
                label: (state == 'missing' ? "Send" : "Send again").tr,
                icon: Icons.upload_file_rounded,
                size: DsButtonSize.sm,
                loading: sending,
                onPressed: sending ? null : () => _send(type),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _carsSection(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return DsFormSection(
      title: "My cars".tr,
      icon: Icons.directions_car_outlined,
      children: [
        StreamBuilder<List<CpVehicle>>(
          stream: _cars,
          builder: (context, snap) {
            if (snap.hasError && !snap.hasData) {
              return DsErrorState(compact: true, message: "Could not load your cars. Check your connection and try again.".tr, onRetry: _reload);
            }
            if (!snap.hasData) return const DsSkeletonList(itemCount: 1);
            final List<CpVehicle> cars = snap.data!;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (cars.isEmpty) Text("Add the car you drive to publish a ride.".tr, style: t.bodySm.copyWith(color: c.textMuted)),
                for (final CpVehicle car in cars)
                  DsListTile(
                    key: Key('cp_car_${car.id}'),
                    title: car.label.isEmpty ? '-' : car.label,
                    subtitle: '${cpIsolate(context, car.plateNumber)} · ${cpSeats(car.seats)}',
                    // The first photo as the thumbnail (phase 6: the website
                    // asks for one), the icon while a car has none.
                    leading: car.photos.isEmpty ? null : DsImage(url: car.photos.first, width: 44, height: 44, radius: DsRadius.sm),
                    leadingIcon: car.photos.isEmpty ? Icons.directions_car_filled_outlined : null,
                    showChevron: true,
                    padding: EdgeInsets.zero,
                    onTap: () => _openCar(car),
                  ),
                const DsGap(DsSpace.sm),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: DsButton.secondary(key: const Key('cp_add_car'), label: "Add a car".tr, icon: Icons.add_rounded, size: DsButtonSize.sm, onPressed: () => _openCar()),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}
