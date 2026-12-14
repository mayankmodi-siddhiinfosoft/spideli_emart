import 'package:customer/models/real_estate_model.dart';
import 'package:customer/screen_ui/real_estate/property_details_screen.dart';
import 'package:customer/screen_ui/real_estate/re_projects_screen.dart';
import 'package:customer/screen_ui/real_estate/real_estate_widgets.dart';
import 'package:customer/service/real_estate_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/address_format.dart';
import 'package:customer/utils/real_estate_rules.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

// Spideli Real Estate (APP-SPEC-RE-REAL-ESTATE-MODULE section 4.4): the
// client's requests, latest first and live. For each: the property (title,
// place, cover; "no longer available" once it is not published), the kind,
// the status, the date, the offered price, the message, the preferred dates
// and the answer with the planned visit. Cancel while the request is new.
//
// The paid estimates too (APP-SPEC-RE3-PAID-ESTIMATE 3.1, RE3b 3.1), asked
// and paid on the website: the agency, the place and its photos, the price
// paid and where the money is, the agency's deadline, then its range or its
// reason. Never cancelled here.
//
// And the pre-sale reservations (APP-SPEC-RE6-PROJECTS-PRESALES 3.4), in
// their own tab.
//
// Archetype **A - list**.

class MyPropertyRequestsScreen extends StatefulWidget {
  /// 0: the requests; 1: the pre-sale reservations.
  final int initialTab;

  const MyPropertyRequestsScreen({super.key, this.initialTab = 0});

  @override
  State<MyPropertyRequestsScreen> createState() => _MyPropertyRequestsScreenState();
}

class _MyPropertyRequestsScreenState extends State<MyPropertyRequestsScreen> {
  late Stream<List<ReRequest>> _requests = RealEstateService.myRequests();
  late int _tab = widget.initialTab == 1 ? 1 : 0;

  /// The properties read, by id (null: not available any more).
  final Map<String, Future<ReProperty?>> _properties = {};

  /// The requests being cancelled.
  final Set<String> _cancelling = {};

  /// The agencies asked for an estimate, by id (null: not read).
  final Map<String, Future<ReAgency?>> _agencies = {};

  /// The property types, for what an estimate is of (read once).
  Future<List<RePropertyType>>? _typeList;

  Future<ReAgency?> _agency(String id) => _agencies.putIfAbsent(id, () async {
        try {
          return await RealEstateService.agency(id);
        } catch (e) {
          debugPrint('real estate: agency not read: ${e.runtimeType}');
          _agencies.remove(id);
          return null;
        }
      });

  Future<List<RePropertyType>> get _types => _typeList ??= RealEstateService.types().catchError((Object e) {
        debugPrint('real estate: types not read: ${e.runtimeType}');
        _typeList = null;
        return <RePropertyType>[];
      });

  Future<ReProperty?> _property(String id) => _properties.putIfAbsent(id, () async {
        try {
          final ReProperty? p = await RealEstateService.property(id);
          return p != null && p.isPublished ? p : null;
        } catch (e) {
          debugPrint('real estate: property not read: ${e.runtimeType}');
          _properties.remove(id);
          return null;
        }
      });

  Future<void> _reload() async {
    setState(() {
      _properties.clear();
      _agencies.clear();
      _typeList = null;
      _requests = RealEstateService.myRequests();
    });
  }

  Future<void> _cancel(ReRequest r) async {
    final bool sure = await DsDialog.confirm(
      title: "Cancel this request?".tr,
      message: "The one answering it will see it is cancelled.".tr,
      confirmLabel: "Cancel the request".tr,
      cancelLabel: "re_keep_request".tr,
      destructive: true,
    );
    if (!sure || !mounted) return;
    setState(() => _cancelling.add(r.id));
    try {
      await RealEstateService.cancelRequest(r.id);
      ShowToastDialog.showToast("Your request was cancelled.".tr);
    } on StateError catch (e) {
      ShowToastDialog.showToast((e.message == 'not_new' ? "This request was already answered: it can no longer be cancelled." : "Your request could not be cancelled. Please try again.").tr);
    } catch (e) {
      debugPrint('real estate: request not cancelled: ${e.runtimeType}');
      ShowToastDialog.showToast((TransactionGuard.failureOf(e) == TransactionFailure.offline ? "You are offline: nothing was changed." : "Your request could not be cancelled. Please try again.").tr);
    } finally {
      if (mounted) setState(() => _cancelling.remove(r.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    return DsScaffold(
      title: "My property requests".tr,
      maxContentWidth: DsLayout.contentMax,
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, 0),
          child: DsSegmentedTabs(
            key: const Key('re_requests_tabs'),
            index: _tab,
            onChanged: (i) => setState(() => _tab = i),
            segments: [DsSegment("Requests".tr), DsSegment("Pre-sale reservations".tr)],
          ),
        ),
        Expanded(child: _tab == 1 ? const MyReservationsList() : _requestsList()),
      ]),
    );
  }

  Widget _requestsList() {
    return StreamBuilder<List<ReRequest>>(
        stream: _requests,
        builder: (context, snap) {
          if (snap.hasError) {
            return DsErrorState(message: "Could not load your requests. Check your connection and try again.".tr, onRetry: _reload);
          }
          if (!snap.hasData) return const DsSkeletonList(itemCount: 4);
          final List<ReRequest> requests = snap.data!;
          if (requests.isEmpty) {
            return DsEmptyState(
              icon: Icons.assignment_outlined,
              title: "No property request yet".tr,
              message: "Ask for a visit, to rent or to buy from a property's page.".tr,
            );
          }
          return RefreshIndicator(
            onRefresh: _reload,
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
              itemCount: requests.length,
              itemBuilder: (context, i) => DsFadeSlideIn(
                index: i,
                child: requests[i].isEstimate
                    ? _EstimateCard(key: ValueKey(requests[i].id), request: requests[i], agency: _agency(requests[i].agencyId), types: _types)
                    : _RequestCard(
                        key: ValueKey(requests[i].id),
                        request: requests[i],
                        property: _property(requests[i].propertyId),
                        cancelling: _cancelling.contains(requests[i].id),
                        onCancel: () => _cancel(requests[i]),
                      ),
              ),
            ),
          );
        },
      );
  }
}

class _RequestCard extends StatelessWidget {
  final ReRequest request;
  final Future<ReProperty?> property;
  final bool cancelling;
  final VoidCallback onCancel;

  const _RequestCard({super.key, required this.request, required this.property, required this.cancelling, required this.onCancel});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ReRequest r = request;
    final ReAnswer? answer = r.answer;
    final bool hasAnswer = answer != null && (answer.text.isNotEmpty || answer.visitAt != null);
    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FutureBuilder<ReProperty?>(
            future: property,
            builder: (context, snap) {
              final bool waiting = snap.connectionState != ConnectionState.done;
              final ReProperty? p = snap.data;
              return InkWell(
                borderRadius: BorderRadius.circular(DsRadius.md),
                onTap: p == null ? null : () => Get.to(() => PropertyDetailsScreen(propertyId: p.id, initial: p), preventDuplicates: false),
                child: Row(children: [
                  DsImage(url: p?.cover ?? '', width: 56, height: 56, radius: DsRadius.md, errorIcon: Icons.home_work_outlined),
                  const DsGap(DsSpace.md),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(
                        waiting ? '...' : (p == null ? "This property is no longer available".tr : (p.title.isEmpty ? '-' : p.title)),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: t.titleSm.copyWith(color: p == null && !waiting ? c.textMuted : null),
                      ),
                      if (p != null && rePlaceLine(p).isNotEmpty) Text(rePlaceLine(p), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySm.copyWith(color: c.textSecondary)),
                    ]),
                  ),
                ]),
              );
            },
          ),
          const DsGap(DsSpace.sm),
          Wrap(spacing: DsSpace.xs, runSpacing: DsSpace.xs, crossAxisAlignment: WrapCrossAlignment.center, children: [
            DsBadge(label: reKindLabel(r.kind), tone: DsTone.brand, small: true),
            ReRequestStatusPill(status: r.status),
            if (r.createdAt != null) Text(reDayTime(r.createdAt!), style: t.caption.copyWith(color: c.textMuted)),
          ]),
          if (r.offeredPrice != null) ...[
            const DsGap(DsSpace.xs),
            _line(context, "Offered price".tr, reMoney(r.offeredPrice!, regionId: r.regionId, currency: r.currency)),
          ],
          if (r.preferredSlots.isNotEmpty) ...[
            const DsGap(DsSpace.xs),
            _line(context, "Preferred dates".tr, r.preferredSlots.map(reSlotLabel).join(' · ')),
          ],
          if (r.message.isNotEmpty) ...[
            const DsGap(DsSpace.xs),
            _line(context, "Your message".tr, reIso(r.message)),
          ],
          if (hasAnswer) ...[
            const DsGap(DsSpace.sm),
            Container(
              padding: const EdgeInsets.all(DsSpace.md),
              decoration: BoxDecoration(color: r.status == ReRequestStatus.refused ? c.dangerSoft : c.successSoft, borderRadius: BorderRadius.circular(DsRadius.md)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text((r.answeredByAgency ? "The agency's answer" : "The owner's answer").tr, style: t.caption.copyWith(color: c.textSecondary)),
                if (answer.visitAt != null) ...[
                  const DsGap(DsSpace.xxs),
                  Row(children: [
                    Icon(Icons.event_available_rounded, size: 18, color: c.successStrong),
                    const DsGap(DsSpace.xs),
                    Expanded(child: Text('Visit on @date'.trParams({'date': reDayTime(answer.visitAt!)}), style: t.bodyStrong.copyWith(color: c.textPrimary))),
                  ]),
                ],
                if (answer.text.isNotEmpty) ...[
                  const DsGap(DsSpace.xxs),
                  Text(reIso(answer.text), style: t.body.copyWith(color: c.textPrimary)),
                ],
              ]),
            ),
          ],
          if (r.status == ReRequestStatus.newRequest) ...[
            const DsGap(DsSpace.sm),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: DsButton.dangerTonal(
                key: Key('re_cancel_${r.id}'),
                label: "Cancel the request".tr,
                size: DsButtonSize.sm,
                loading: cancelling,
                onPressed: cancelling ? null : onCancel,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _line(BuildContext context, String label, String value) {
    final c = context.dsColors;
    final t = context.dsText;
    return Text.rich(TextSpan(children: [
      TextSpan(text: '$label: ', style: t.bodySm.copyWith(color: c.textMuted)),
      TextSpan(text: value, style: t.bodySm.copyWith(color: c.textPrimary)),
    ]));
  }
}

/// A paid estimate (APP-SPEC-RE3-PAID-ESTIMATE 3.1, RE3b 3.1).
class _EstimateCard extends StatelessWidget {
  final ReRequest request;
  final Future<ReAgency?> agency;
  final Future<List<RePropertyType>> types;

  const _EstimateCard({super.key, required this.request, required this.agency, required this.types});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ReRequest r = request;
    final ReEstimateOf of = r.estimateOf ?? const ReEstimateOf();
    final String place = formatAddressLine([of.address, of.city]);
    final List<String> photos = ReRules.estimatePhotos(of.photos, alsoStart: reTestStorageLinkStart);
    final String money = reEstimateMoneyLabel(r.paymentStatus);
    final (num, num)? range = ReRules.estimateRange(r);
    final String answerText = r.answer?.text ?? '';
    final bool refused = r.status == ReRequestStatus.refused;
    final (IconData, Color) moneyLook = switch (r.paymentStatus) {
      ReEstimatePayment.settled => (Icons.check_circle_outline_rounded, c.successStrong),
      ReEstimatePayment.refunded => (Icons.undo_rounded, c.infoStrong),
      _ => (Icons.lock_clock_outlined, c.textSecondary),
    };
    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            const DsIconWell(icon: Icons.price_check_rounded, size: 56),
            const DsGap(DsSpace.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                FutureBuilder<ReAgency?>(
                  future: agency,
                  builder: (context, snap) {
                    final String name = snap.data?.name ?? '';
                    final String title = snap.connectionState != ConnectionState.done
                        ? '...'
                        : (name.isEmpty ? "re_kind_estimate".tr : 'Estimate by @agency'.trParams({'agency': reIso(name)}));
                    return Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm);
                  },
                ),
                if (place.isNotEmpty) Text(place, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodySm.copyWith(color: c.textSecondary)),
              ]),
            ),
          ]),
          FutureBuilder<List<RePropertyType>>(
            future: types,
            builder: (context, snap) {
              final String language = Get.locale?.languageCode ?? 'en';
              final String typeName = (snap.data ?? const <RePropertyType>[]).where((x) => x.id == of.typeId).map((x) => x.name(language)).firstOrNull ?? '';
              final String facts = [
                if (typeName.isNotEmpty) reIso(typeName),
                if (of.area != null) reIso('${reArea(of.area!)} m²'),
                if (of.landArea != null) '@area m² of land'.trParams({'area': reArea(of.landArea!)}),
                if (of.bedrooms != null) '@count bedrooms'.trParams({'count': '${of.bedrooms}'}),
              ].join(' · ');
              if (facts.isEmpty) return const SizedBox.shrink();
              return Padding(padding: const EdgeInsets.only(top: DsSpace.xs), child: Text(facts, style: t.bodySm.copyWith(color: c.textSecondary)));
            },
          ),
          const DsGap(DsSpace.sm),
          Wrap(spacing: DsSpace.xs, runSpacing: DsSpace.xs, crossAxisAlignment: WrapCrossAlignment.center, children: [
            DsBadge(label: reKindLabel(r.kind), tone: DsTone.brand, small: true),
            ReRequestStatusPill(status: r.status),
            if (r.createdAt != null) Text(reDayTime(r.createdAt!), style: t.caption.copyWith(color: c.textMuted)),
          ]),
          if (photos.isNotEmpty) ...[
            const DsGap(DsSpace.sm),
            SizedBox(
              height: 64,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: photos.length,
                separatorBuilder: (context, i) => const DsGap(DsSpace.xs),
                itemBuilder: (context, i) => Semantics(
                  button: true,
                  label: '${"Photos of the property".tr} ${i + 1}/${photos.length}',
                  child: InkWell(
                    key: Key('re_estimate_photo_${r.id}_$i'),
                    borderRadius: BorderRadius.circular(DsRadius.sm),
                    onTap: () => Get.to(() => RePhotoViewer(photos: photos, initial: i)),
                    child: DsImage(url: photos[i], width: 64, height: 64, radius: DsRadius.sm, errorIcon: Icons.image_not_supported_outlined),
                  ),
                ),
              ),
            ),
          ],
          if (r.price != null) ...[
            const DsGap(DsSpace.sm),
            _line(context, "Price paid".tr, reMoney(r.price!, regionId: r.regionId, currency: r.currency)),
          ],
          if (money.isNotEmpty) ...[
            const DsGap(DsSpace.xxs),
            Row(children: [
              Icon(moneyLook.$1, size: 16, color: moneyLook.$2),
              const DsGap(DsSpace.xs),
              Expanded(child: Text(money, style: t.bodySm.copyWith(color: moneyLook.$2))),
            ]),
          ],
          if (ReRules.estimateAwaitsAnswer(r) && r.answerBy != null) ...[
            const DsGap(DsSpace.xxs),
            Row(children: [
              Icon(Icons.schedule_rounded, size: 16, color: c.textSecondary),
              const DsGap(DsSpace.xs),
              Expanded(child: Text('The agency answers by @date'.trParams({'date': reDayTime(r.answerBy!)}), style: t.bodySm.copyWith(color: c.textSecondary))),
            ]),
          ],
          if (r.message.isNotEmpty) ...[
            const DsGap(DsSpace.xs),
            _line(context, "Your message".tr, reIso(r.message)),
          ],
          if (range != null || answerText.isNotEmpty) ...[
            const DsGap(DsSpace.sm),
            Container(
              padding: const EdgeInsets.all(DsSpace.md),
              decoration: BoxDecoration(color: refused ? c.dangerSoft : c.successSoft, borderRadius: BorderRadius.circular(DsRadius.md)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text((range != null ? "The agency's estimate" : "The agency's answer").tr, style: t.caption.copyWith(color: c.textSecondary)),
                if (range != null) ...[
                  const DsGap(DsSpace.xxs),
                  Text(
                    '@min – @max'.trParams({
                      'min': reMoney(range.$1, regionId: r.regionId, currency: r.currency),
                      'max': reMoney(range.$2, regionId: r.regionId, currency: r.currency),
                    }),
                    style: t.titleSm.copyWith(color: c.textPrimary),
                  ),
                ],
                if (answerText.isNotEmpty) ...[
                  const DsGap(DsSpace.xxs),
                  Text(answerText, style: t.body.copyWith(color: c.textPrimary)),
                ],
              ]),
            ),
          ],
        ],
      ),
    );
  }

  Widget _line(BuildContext context, String label, String value) {
    final c = context.dsColors;
    final t = context.dsText;
    return Text.rich(TextSpan(children: [
      TextSpan(text: '$label: ', style: t.bodySm.copyWith(color: c.textMuted)),
      TextSpan(text: value, style: t.bodySm.copyWith(color: c.textPrimary)),
    ]));
  }
}
