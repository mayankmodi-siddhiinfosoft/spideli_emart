import 'dart:io';

import 'package:customer/models/carpool_model.dart' show CpDocType, CpDocUpload;
import 'package:customer/screen_ui/auth_screens/login_screen.dart';
import 'package:customer/screen_ui/carpool/carpool_vehicle_screen.dart' show cpPickPhoto;
import 'package:customer/screen_ui/commodities/commodities_widgets.dart';
import 'package:customer/screen_ui/real_estate/real_estate_widgets.dart' show reIso;
import 'package:customer/service/commodities_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/carpool_rules.dart' show CpRules;
import 'package:customer/utils/commodities_rules.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Spideli Commodities (APP-SPEC-CO-COMMODITIES sections 2.7, 3.5; design
/// .qa/specs/COMMODITIES-DESIGN.md D10): Account verification. The
/// documents Spideli asks Commodities customers for (`documents`, type
/// `commodities`, enabled), each with its state (Not sent, Waiting for
/// review, Approved, Refused and the admin's reason) and Send / Send again:
/// the front (and back) photo, JPG, PNG or WEBP under 8 MB, sent by
/// ComService.sendDocument (Storage `commodities_documents/{uid}/`, the
/// entry in `documents_verify/{uid}` with every other entry kept, and
/// `commoditiesDocumentVerify: false`). An approved document is locked; a
/// refused one is sent again. The header says where the documents stand.
///
/// The documents UI of carpool_profile_screen.dart, for Commodities' own
/// document types only (the record also holds carpool's and others').
///
/// Archetype **D - form**.
class CommoditiesDocumentsScreen extends StatefulWidget {
  const CommoditiesDocumentsScreen({super.key});

  /// A photo from the camera or the gallery, [title] on the choice; null
  /// when none was taken (tests give their own).
  @visibleForTesting
  static Future<File?> Function(String title) pickPhoto = cpPickPhoto;

  @override
  State<CommoditiesDocumentsScreen> createState() => _CommoditiesDocumentsScreenState();
}

class _CommoditiesDocumentsScreenState extends State<CommoditiesDocumentsScreen> {
  // One listener each: the header and the list read the same snapshots.
  late Future<List<CpDocType>> _types = ComService.docTypes();
  late Stream<Map<String, CpDocUpload>> _docs = ComService.watchMyDocs();
  late Stream<bool?> _flag = ComService.watchDocFlag();

  /// The documents being sent (their ids).
  final Set<String> _sending = {};

  void _reload() {
    setState(() {
      _types = ComService.docTypes();
      _docs = ComService.watchMyDocs();
      _flag = ComService.watchDocFlag();
    });
  }

  void _reloadTypes() {
    setState(() {
      _types = ComService.docTypes();
    });
  }

  Future<void> _send(CpDocType type) async {
    final File? front = await CommoditiesDocumentsScreen.pickPhoto(type.backSide ? "Front of the document".tr : "Photo of the document".tr);
    if (front == null || !mounted) return;
    File? back;
    if (type.backSide) {
      back = await CommoditiesDocumentsScreen.pickPhoto("Back of the document".tr);
      if (back == null || !mounted) return;
    }
    setState(() {
      _sending.add(type.id);
    });
    try {
      await ComService.sendDocument(type, front: front, back: back);
      ShowToastDialog.showToast("Document sent. Spideli reviews it soon.".tr);
    } catch (e) {
      _showError(e);
    } finally {
      if (mounted) {
        setState(() {
          _sending.remove(type.id);
        });
      }
    }
  }

  /// Why a document was not sent: the refusal's own sentence (too big, not
  /// a photo, back missing, approved), offline, or a plain failure. Never the
  /// error's text.
  void _showError(Object e) {
    debugPrint('commodities: document not sent (${e.runtimeType})');
    if (e is ComException) {
      ShowToastDialog.showToast(e.key.tr);
    } else if (e is StateError && e.message == 'sign_in_required') {
      comAskToSignIn();
    } else {
      TransactionGuard.show(e, refused: "Your document could not be sent. Please try again.".tr);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (ComService.uid.isEmpty) {
      return DsScaffold(
        title: "Account verification".tr,
        body: DsEmptyState(
          key: const Key('com_docs_guest'),
          icon: Icons.login_rounded,
          title: "Please log in to use Commodities".tr,
          actionLabel: "Log In".tr,
          onAction: () => Get.offAll(const LoginScreen()),
        ),
      );
    }
    return DsScaffold(
      title: "Account verification".tr,
      maxContentWidth: DsLayout.contentMax,
      body: StreamBuilder<bool?>(
        stream: _flag,
        builder: (context, flag) => StreamBuilder<Map<String, CpDocUpload>>(
          stream: _docs,
          builder: (context, docs) => FutureBuilder<List<CpDocType>>(
            future: _types,
            builder: (context, types) {
              if ((flag.hasError && !flag.hasData) || (docs.hasError && !docs.hasData)) {
                return DsErrorState(message: "Could not load the documents. Check your connection and try again.".tr, onRetry: _reload);
              }
              return _body(context, flag, docs.data, types);
            },
          ),
        ),
      ),
    );
  }

  /// [uploads]: null until read.
  Widget _body(BuildContext context, AsyncSnapshot<bool?> flag, Map<String, CpDocUpload>? uploads, AsyncSnapshot<List<CpDocType>> types) {
    final c = context.dsColors;
    final t = context.dsText;
    final List<CpDocType>? list = types.data;
    // Where the documents stand: the flag, and only Commodities' own uploads
    // (design D10). Never before all three are read.
    final bool read = flag.connectionState != ConnectionState.waiting && uploads != null && list != null;
    final ComDocState? state = read ? ComRules.docState(flag.data, uploads, [for (final CpDocType x in list) x.id]) : null;
    return ListView(
      padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
      children: [
        if (state != null && (list!.isNotEmpty || state == ComDocState.approved))
          ComDocsBox(state: state, showApproved: true)
        else if (!read && !types.hasError)
          const DsSkeletonList(itemCount: 1),
        const DsGap(DsSpace.lg),
        DsFormSection(
          title: "Documents".tr,
          icon: Icons.badge_outlined,
          subtitle: "Spideli checks them before you post or show your interest.".tr,
          children: [
            if (types.hasError)
              DsErrorState(compact: true, message: "Could not load the documents. Check your connection and try again.".tr, onRetry: _reloadTypes)
            else if (list == null)
              const DsSkeletonList(itemCount: 2)
            else if (list.isEmpty)
              Text("Spideli asks for no document yet.".tr, key: const Key('com_docs_none'), style: t.bodySm.copyWith(color: c.textMuted))
            // Never "Not sent" before the uploads are read.
            else if (uploads == null)
              DsSkeletonList(itemCount: list.length)
            else ...[
              Text("JPG, PNG or WEBP, up to 8 MB".tr, style: t.caption.copyWith(color: c.textMuted)),
              for (final CpDocType type in list) _docTile(context, type, uploads[type.id]),
            ],
          ],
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
      // "le document": masculine in French ("Refused" is feminine there).
      'rejected' => ('com_doc_refused', DsTone.danger),
      'pending' => ("Waiting for review", DsTone.warning),
      _ => ("Not sent", DsTone.neutral),
    };
    return Container(
      key: Key('com_doc_${type.id}'),
      margin: const EdgeInsets.only(bottom: DsSpace.sm),
      padding: const EdgeInsets.all(DsSpace.md),
      decoration: BoxDecoration(color: c.surfaceAlt, borderRadius: BorderRadius.circular(DsRadius.md)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The state goes under the title when they do not fit side by side
          // (at 320 dp with large text a Row cut "Waiting for review").
          Wrap(
            spacing: DsSpace.sm,
            runSpacing: DsSpace.xs,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(type.title.isEmpty ? '-' : reIso(type.title), style: t.bodyStrong),
              DsBadge(
                key: Key('com_doc_state_${type.id}'),
                label: label.tr,
                tone: tone,
                small: true,
                // Approved: locked, never sent again.
                icon: state == 'approved' ? Icons.lock_outline_rounded : null,
              ),
            ],
          ),
          if (state == 'rejected' && upload!.rejectReason.isNotEmpty) ...[
            const DsGap(DsSpace.xs),
            Text(
              'Reason: @reason'.trParams({'reason': reIso(upload.rejectReason)}),
              key: Key('com_doc_reason_${type.id}'),
              style: t.bodySm.copyWith(color: c.dangerStrong),
            ),
          ],
          if (state != 'approved') ...[
            const DsGap(DsSpace.sm),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: DsButton.secondary(
                key: Key('com_doc_send_${type.id}'),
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
}
