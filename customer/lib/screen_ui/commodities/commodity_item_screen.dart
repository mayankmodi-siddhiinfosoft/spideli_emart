import 'dart:async';

import 'package:customer/models/commodities_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/screen_ui/auth_screens/login_screen.dart';
import 'package:customer/screen_ui/commodities/commodities_widgets.dart';
import 'package:customer/screen_ui/real_estate/real_estate_widgets.dart' show reIso, reMoney;
import 'package:customer/service/commodities_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/commodities_rules.dart';
import 'package:customer/utils/finance_rules.dart' show ltr, ltrRef;
import 'package:customer/utils/region_service.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Spideli Commodities (APP-SPEC-CO-COMMODITIES section 3.2; design
/// .qa/specs/COMMODITIES-DESIGN.md D1, D7, D8): one post, live: the photos,
/// the summary and the details, I'm interested (the website's page), and for
/// its poster its status, the refusal reason and Edit / Extend / Withdraw.
/// Never the poster's identity. [initial] shows at once (from a list);
/// [section] is found when not given (a push, design D12).
///
/// Who sees what:
/// - the poster: their post in any status (D7), with its status, the
///   refusal reason and the actions its status allows (spec 2.6);
/// - another signed-in customer: a published post (D4) only; "I'm
///   interested" once their documents are approved, else the documents'
///   state and Verify my account; once sent, "You are interested" with what
///   they proposed and its status (their own interest only, C6);
/// - a guest: the Log in line (D3);
/// - a post that is missing, not readable or no longer published: "This
///   post is not available.".
class CommodityItemScreen extends StatefulWidget {
  final String itemId;
  final ComItem? initial;
  final SectionModel? section;

  const CommodityItemScreen({super.key, required this.itemId, this.initial, this.section});

  @override
  State<CommodityItemScreen> createState() => _CommodityItemScreenState();
}

class _CommodityItemScreenState extends State<CommodityItemScreen> {
  /// One listener per stream: kept here, made again by Retry.
  late Stream<ComItem?> _item;
  late Stream<ComInterest?> _interest;
  late Stream<ComDocState> _docs;

  /// The section's name under the title (found once when not given).
  SectionModel? _section;
  bool _sectionAsked = false;

  /// An action is opening (the loader shows; a second tap waits).
  bool _busy = false;

  bool get _signedIn => ComService.uid.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _section = widget.section;
    _listen();
  }

  void _listen() {
    _item = ComService.watchItem(widget.itemId);
    _interest = ComService.interestFor(widget.itemId);
    _docs = ComService.watchDocState();
  }

  void _retry() {
    setState(() {
      _listen();
    });
  }

  /// The Commodities section of [item], for its name (D12): never sets the
  /// app's current section.
  void _findSection(ComItem item) {
    if (_section != null || _sectionAsked) return;
    _sectionAsked = true;
    unawaited(ComService.section(sectionId: item.sectionId).then((s) {
      if (s == null || !mounted) return;
      setState(() {
        _section = s;
      });
    }));
  }

  /// Runs one of the website's pages ([open]); the post and the interest
  /// are live, so the page shows the result by itself.
  Future<void> _run(Future<Object?> Function() open) async {
    if (_busy) return;
    setState(() {
      _busy = true;
    });
    try {
      await open();
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_signedIn) return _guest(context);
    return StreamBuilder<ComItem?>(
      stream: _item,
      initialData: widget.initial,
      builder: (context, snap) {
        final ComItem? shown = snap.data;
        final String code = shown?.code ?? '';
        final String title = code.isEmpty ? "Commodities".tr : ltrRef(code);
        final String subtitle = _section?.displayName ?? '';
        if (snap.hasError) {
          return DsScaffold(
            title: title,
            body: DsErrorState(
              key: const Key('com_item_error'),
              message: "Could not load this post. Check your connection and try again.".tr,
              onRetry: _retry,
            ),
          );
        }
        if (shown == null && snap.connectionState == ConnectionState.waiting) {
          return DsScaffold(title: title, body: const DsSkeletonDetail(key: Key('com_item_loading')));
        }
        final DateTime now = ComService.clock();
        final String me = ComService.uid;
        // Another customer sees a published post only (D4, D8); the rules
        // refuse the rest anyway.
        if (shown == null || (!shown.ownedBy(me) && !ComRules.isPublished(shown, now))) {
          return DsScaffold(
            title: title,
            body: DsEmptyState(
              key: const Key('com_item_not_available'),
              icon: Icons.inventory_2_outlined,
              title: ComRules.notAvailableKey.tr,
              compact: true,
            ),
          );
        }
        _findSection(shown);
        return _page(context, shown, title: title, subtitle: subtitle, now: now, me: me);
      },
    );
  }

  Widget _guest(BuildContext context) {
    final ComItem? i = widget.initial;
    final Widget login = DsInlineAlert(
      key: const Key('com_item_guest'),
      tone: DsTone.info,
      icon: Icons.login_rounded,
      message: "Log in to show your interest.".tr,
      actionLabel: "Log In".tr,
      onAction: () => Get.offAll(const LoginScreen()),
    );
    final String code = i?.code ?? '';
    final String title = code.isEmpty ? "Commodities".tr : ltrRef(code);
    if (i == null || !ComRules.isPublished(i, ComService.clock())) {
      return DsScaffold(title: title, body: ListView(padding: const EdgeInsets.all(DsSpace.lg), children: [login]));
    }
    return DsScaffold.collapsing(
      title: title,
      slivers: [
        ..._post(context, i, owner: false, now: ComService.clock()),
        _pad(Padding(padding: const EdgeInsets.only(top: DsSpace.lg), child: login)),
        const SliverToBoxAdapter(child: DsGap(DsSpace.xl)),
      ],
    );
  }

  Widget _pad(Widget child) => SliverToBoxAdapter(
        child: DsResponsive(
          maxWidth: DsLayout.contentMax,
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg), child: child),
        ),
      );

  Widget _page(BuildContext context, ComItem i, {required String title, required String subtitle, required DateTime now, required String me}) {
    final bool owner = i.ownedBy(me);
    if (owner) {
      return DsScaffold.collapsing(
        title: title,
        subtitle: subtitle.isEmpty ? null : subtitle,
        slivers: [
          ..._post(context, i, owner: true, now: now),
          _pad(Padding(padding: const EdgeInsets.only(top: DsSpace.lg), child: _ownerBox(context, i, now))),
          const SliverToBoxAdapter(child: DsGap(DsSpace.xl)),
        ],
      );
    }
    return StreamBuilder<ComInterest?>(
      stream: _interest,
      builder: (context, interestSnap) => StreamBuilder<ComDocState>(
        stream: _docs,
        builder: (context, docsSnap) {
          final ComInterest? interest = interestSnap.data;
          final bool interestKnown = interestSnap.hasData || interestSnap.connectionState == ConnectionState.active || interestSnap.hasError;
          // Not readable now (offline): the documents screen says where they
          // stand; I'm interested checks them again on the server anyway.
          final ComDocState? docs = docsSnap.hasError ? ComDocState.needed : docsSnap.data;
          final bool canAsk = interest == null && docs == ComDocState.approved;
          final bool waiting = interest == null && (!interestKnown || docs == null);
          return DsScaffold.collapsing(
            title: title,
            subtitle: subtitle.isEmpty ? null : subtitle,
            bottomBar: interest == null && (canAsk || waiting) ? _interestBar(context, i, loading: waiting || _busy) : null,
            slivers: [
              ..._post(context, i, owner: false, now: now),
              if (interest != null)
                _pad(Padding(padding: const EdgeInsets.only(top: DsSpace.lg), child: _interestCard(context, i, interest)))
              else if (docs != null && docs != ComDocState.approved)
                _pad(Padding(
                  padding: const EdgeInsets.only(top: DsSpace.lg),
                  child: ComDocsBox(state: docs, neededKey: ComRules.docsNeededForInterestKey, onVerify: comOpenDocuments),
                )),
              const SliverToBoxAdapter(child: DsGap(DsSpace.xl)),
            ],
          );
        },
      ),
    );
  }

  /// I'm interested, with what happens to the customer's details (spec 3.2).
  Widget _interestBar(BuildContext context, ComItem i, {required bool loading}) {
    final c = context.dsColors;
    return DsStickyBar(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.lock_outline_rounded, size: 16, color: c.textMuted),
          const DsGap(DsSpace.xs),
          Expanded(
            child: Text(
              "Only Spideli sees your price and your details. Spideli contacts you to make the deal.".tr,
              key: const Key('com_privacy'),
              style: context.dsText.caption.copyWith(color: c.textSecondary),
            ),
          ),
        ]),
        const DsGap(DsSpace.sm),
        DsButton.primary(
          key: const Key('com_interest'),
          label: "I'm interested".tr,
          icon: Icons.handshake_outlined,
          expand: true,
          loading: loading,
          onPressed: loading ? null : () => _run(() => openComInterest(i)),
        ),
      ]),
    );
  }

  /// "You are interested" with what the customer proposed and where it
  /// stands (spec 3.2, 3.4). Their own interest only (C6).
  Widget _interestCard(BuildContext context, ComItem i, ComInterest interest) {
    final c = context.dsColors;
    final t = context.dsText;
    final String unit = interest.unit.isNotEmpty ? interest.unit : i.unit;
    // In the interest's currency, else the post's.
    final String money = interest.price == null
        ? ''
        : ltr(reMoney(
            interest.price!,
            regionId: interest.regionId.isNotEmpty ? interest.regionId : i.regionId,
            currency: interest.currency.isNotEmpty ? interest.currency : i.currency,
          ));
    final String price = money.isEmpty || unit.isEmpty ? money : '@amount / @unit'.trParams({'amount': money, 'unit': reIso(unit)});
    final String quantity = comQuantity(interest.quantity, unit);
    return DsCard.tinted(
      key: const Key('com_you_are_interested'),
      tone: DsTone.success,
      padding: const EdgeInsets.all(DsSpace.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // The status goes under the words when they do not fit side by side.
        Wrap(spacing: DsSpace.sm, runSpacing: DsSpace.xs, alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.check_circle_outline_rounded, size: 20, color: c.successStrong),
            const DsGap(DsSpace.sm),
            Flexible(child: Semantics(header: true, child: Text("You are interested".tr, style: t.titleSm))),
          ]),
          DsStatusChip(key: const Key('com_interest_status'), label: comInterestLabel(interest.status), tone: ComRules.interestTone(interest.status)),
        ]),
        if (price.isNotEmpty || quantity.isNotEmpty || interest.message.isNotEmpty) ...[
          const DsGap(DsSpace.sm),
          Text("Your proposal".tr, style: t.caption.copyWith(color: c.textMuted, fontWeight: FontWeight.w600)),
          if (price.isNotEmpty) _ComFact(icon: Icons.payments_outlined, label: "Your price".tr, value: price, valueKey: const Key('com_interest_price')),
          if (quantity.isNotEmpty) _ComFact(icon: Icons.scale_outlined, label: "Quantity".tr, value: quantity),
          if (interest.message.isNotEmpty) _ComFact(icon: Icons.chat_bubble_outline_rounded, label: "Your message".tr, value: reIso(interest.message), multiline: true),
        ],
        const DsGap(DsSpace.sm),
        Text("Only Spideli sees your price and your details. Spideli contacts you to make the deal.".tr, style: t.caption.copyWith(color: c.textSecondary)),
      ]),
    );
  }

  /// The poster's view (spec 3.2, 2.6; D7): the status, the refusal reason,
  /// and Edit my post / Extend / Withdraw as the status allows.
  Widget _ownerBox(BuildContext context, ComItem i, DateTime now) {
    final t = context.dsText;
    final c = context.dsColors;
    final String status = ComRules.displayStatus(i, now);
    final bool edit = ComRules.canEdit(i, now);
    final bool extend = ComRules.canExtend(i, now);
    final bool withdraw = ComRules.canWithdraw(i, now);
    return DsCard.outlined(
      key: const Key('com_owner_box'),
      padding: const EdgeInsets.all(DsSpace.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // The status goes under the words when they do not fit side by side.
        Wrap(spacing: DsSpace.sm, runSpacing: DsSpace.xs, alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.person_pin_outlined, size: 18, color: c.textMuted),
            const DsGap(DsSpace.xs),
            Flexible(child: Text(ComRules.ownPostKey.tr, style: t.bodyStrong)),
          ]),
          ComStatusChip(key: const Key('com_item_status'), status: status),
        ]),
        if (status == ComStatus.refused && i.refusedReason.isNotEmpty) ...[
          const DsGap(DsSpace.sm),
          DsInlineAlert(
            key: const Key('com_refused_reason'),
            tone: DsTone.danger,
            title: comStatusLabel(status),
            message: 'Reason: @reason'.trParams({'reason': reIso(i.refusedReason)}),
          ),
        ] else if (status == ComStatus.waiting) ...[
          const DsGap(DsSpace.sm),
          DsInlineAlert(tone: DsTone.info, message: "Spideli publishes each post once it has checked it.".tr),
        ],
        if (edit || extend || withdraw) ...[
          const DsGap(DsSpace.md),
          Wrap(spacing: DsSpace.sm, runSpacing: DsSpace.sm, children: [
            if (edit)
              DsButton.primary(
                key: const Key('com_edit'),
                label: "Edit my post".tr,
                icon: Icons.edit_outlined,
                size: DsButtonSize.sm,
                onPressed: _busy ? null : () => _run(() => openComEdit(i)),
              ),
            if (extend)
              DsButton.secondary(
                key: const Key('com_extend'),
                label: "Extend".tr,
                icon: Icons.event_repeat_outlined,
                size: DsButtonSize.sm,
                onPressed: _busy ? null : () => _run(() => openComEdit(i, extend: true)),
              ),
            if (withdraw)
              DsButton.dangerTonal(
                key: const Key('com_withdraw'),
                label: 'com_withdraw_post'.tr,
                icon: Icons.remove_circle_outline_rounded,
                size: DsButtonSize.sm,
                onPressed: _busy ? null : () => _run(() => openComWithdraw(i)),
              ),
          ]),
        ],
      ]),
    );
  }

  /// The post itself (spec 3.2): the photos, the badges, the code and
  /// product, the title, the summary and the details. Never the poster.
  List<Widget> _post(BuildContext context, ComItem i, {required bool owner, required DateTime now}) {
    final t = context.dsText;
    final c = context.dsColors;
    final String head = [if (i.code.isNotEmpty) ltrRef(i.code), if (i.productName.isNotEmpty) reIso(i.productName)].join(' · ');
    final String quantity = comQuantity(i.quantity, i.unit);
    final String regionName = RegionService.regionById(i.regionId)?.name?.trim() ?? '';
    // Each part isolated, and Arabic's own comma ("،"): a Latin comma in a
    // right-to-left line read "Douala (QA) ,Douala" (23 Dec 2026).
    final List<String> placeParts = [if (i.city.isNotEmpty) reIso(i.city), if (regionName.isNotEmpty && regionName.toLowerCase() != i.city.toLowerCase()) reIso(regionName)];
    final String place = placeParts.length == 2 ? '@a, @b'.trParams({'a': placeParts[0], 'b': placeParts[1]}) : placeParts.join();
    final String price = comPrice(i);
    final String service = i.isNeed ? "What is looked for".tr : "What is offered".tr;
    return [
      if (i.photos.isNotEmpty) SliverToBoxAdapter(child: DsResponsive(maxWidth: DsLayout.contentMax, child: _ComPhotos(photos: i.photos, title: i.title))),
      _pad(Padding(
        padding: const EdgeInsets.only(top: DsSpace.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ComBadges(item: i, small: false),
          if (head.isNotEmpty) ...[
            const DsGap(DsSpace.sm),
            Text(head, key: const Key('com_item_head'), style: t.caption.copyWith(color: c.textMuted)),
          ],
          const DsGap(DsSpace.xxs),
          Text(i.title.isEmpty ? '-' : reIso(i.title), key: const Key('com_item_title'), style: t.title),
        ]),
      )),
      _pad(Padding(
        padding: const EdgeInsets.only(top: DsSpace.md),
        child: DsCard.outlined(
          key: const Key('com_summary'),
          padding: const EdgeInsets.all(DsSpace.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (price.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: DsSpace.xs),
                child: Text(price, key: const Key('com_item_price'), style: DsTypography.title.copyWith(color: c.brandStrong).tabular),
              ),
            if (quantity.isNotEmpty) _ComFact(icon: Icons.scale_outlined, label: "Quantity".tr, value: quantity),
            if (place.isNotEmpty) _ComFact(icon: Icons.place_outlined, label: "Place".tr, value: place),
            if (i.validUntil != null) _ComFact(icon: Icons.event_outlined, label: 'Valid until @date'.trParams({'date': comUntilDay(i.validUntil!)}), value: ''),
            _ComFact(icon: Icons.people_outline_rounded, label: ComRules.interestCountText(i.interestCount), value: '', valueKey: const Key('com_item_interested')),
          ]),
        ),
      )),
      if (i.productName.isNotEmpty || i.quality.isNotEmpty || i.lookingFor.isNotEmpty || i.description.isNotEmpty)
        _pad(Padding(
          padding: const EdgeInsets.only(top: DsSpace.md),
          child: DsCard.outlined(
            key: const Key('com_details'),
            padding: const EdgeInsets.all(DsSpace.md),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Semantics(header: true, child: Text("Details".tr, style: t.titleSm)),
              const DsGap(DsSpace.xs),
              if (i.isProduct && i.productName.isNotEmpty) _ComFact(icon: Icons.category_outlined, label: "Product".tr, value: reIso(i.productName)),
              if (i.quality.isNotEmpty) _ComFact(icon: Icons.verified_outlined, label: "Quality".tr, value: reIso(i.quality)),
              if (i.isService && i.lookingFor.isNotEmpty) _ComFact(icon: Icons.handyman_outlined, label: service, value: reIso(i.lookingFor), multiline: true),
              if (i.description.isNotEmpty) _ComFact(icon: Icons.notes_rounded, label: "Description".tr, value: reIso(i.description), multiline: true),
            ]),
          ),
        )),
    ];
  }
}

/// One fact of a post: an icon, its label and its value (on its own lines
/// when [multiline], or when it does not fit beside the label). A fact
/// whose [value] is '' is its label alone ("Valid until 30 Dec 2026").
class _ComFact extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final bool multiline;
  final Key? valueKey;

  const _ComFact({required this.icon, required this.label, required this.value, this.multiline = false, this.valueKey});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 16, color: c.textMuted)),
        const DsGap(DsSpace.sm),
        Expanded(
          child: value.isEmpty
              ? Text(label, key: valueKey, style: t.body)
              : multiline
                  ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(label, style: t.caption.copyWith(color: c.textMuted)),
                      const DsGap(DsSpace.xxs),
                      Text(value, key: valueKey, style: t.body),
                    ])
                  : Wrap(spacing: DsSpace.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
                      Text(label, style: t.bodySm.copyWith(color: c.textSecondary)),
                      Text(value, key: valueKey, style: t.bodyStrong.tabular),
                    ]),
        ),
      ]),
    );
  }
}

/// The post's photos, one page each, with "2 / 5" on them.
class _ComPhotos extends StatefulWidget {
  final List<String> photos;
  final String title;

  const _ComPhotos({required this.photos, required this.title});

  @override
  State<_ComPhotos> createState() => _ComPhotosState();
}

class _ComPhotosState extends State<_ComPhotos> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final int n = widget.photos.length;
    return AspectRatio(
      key: const Key('com_photos'),
      aspectRatio: 16 / 9,
      child: Stack(children: [
        PageView.builder(
          itemCount: n,
          onPageChanged: (i) {
            setState(() {
              _index = i;
            });
          },
          itemBuilder: (context, i) => DsImage(url: widget.photos[i], radius: 0, semanticLabel: widget.title.isEmpty ? null : widget.title),
        ),
        if (n > 1)
          PositionedDirectional(
            bottom: DsSpace.sm,
            end: DsSpace.sm,
            child: DsBadge(label: ltr('${_index + 1} / $n'), tone: DsTone.neutral, style: DsBadgeStyle.solid, icon: Icons.photo_library_outlined, small: true),
          ),
      ]),
    );
  }
}
