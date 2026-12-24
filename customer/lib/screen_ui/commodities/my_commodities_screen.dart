import 'package:customer/models/commodities_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/screen_ui/auth_screens/login_screen.dart';
import 'package:customer/screen_ui/commodities/commodities_widgets.dart';
import 'package:customer/screen_ui/real_estate/re_records_widgets.dart' show ReTermRow;
import 'package:customer/screen_ui/real_estate/real_estate_widgets.dart' show reIso;
import 'package:customer/service/commodities_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/commodities_rules.dart';
import 'package:customer/utils/finance_rules.dart' show ltr, ltrRef;
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// The tabs of My Commodities (spec 3.4).
enum MyCommoditiesTab { posts, interests, deals }

/// Spideli Commodities (APP-SPEC-CO-COMMODITIES section 3.4; design
/// .qa/specs/COMMODITIES-DESIGN.md D1, D4, D7-D9): the customer's own
/// posts (Edit, Extend, Withdraw), interests and deals (Pay for the buyer),
/// with the documents' state and Account verification. [initialTab] and
/// [focusDealId] come from a push (design D11); [section] is found when not
/// given (design D12).
///
/// Everything shown is read under the rules (My posts `ownerId`, My
/// interests `userId`, my deals `buyerId` / `sellerId`): never the other
/// side of a deal, nor anybody else's interest (C6, C7, D8). A deal from a
/// push is only highlighted when it is in the customer's own list, and Pay
/// is decided from the deal document alone (ComRules.canPay).
///
/// Archetype **A - list**.
class MyCommoditiesScreen extends StatefulWidget {
  final SectionModel? section;
  final MyCommoditiesTab initialTab;
  final String? focusDealId;

  const MyCommoditiesScreen({super.key, this.section, this.initialTab = MyCommoditiesTab.posts, this.focusDealId});

  @override
  State<MyCommoditiesScreen> createState() => _MyCommoditiesScreenState();
}

/// The section of the screen and the customer's region in it (design D2,
/// D12): Post needs both.
typedef _Place = ({SectionModel? section, ComRegion? region});

class _MyCommoditiesScreenState extends State<MyCommoditiesScreen> {
  late MyCommoditiesTab _tab = widget.initialTab;

  // One listener each (design: keep the stream in state).
  late Stream<List<ComItem>> _posts = ComService.watchMine();
  late Stream<List<ComInterest>> _interests = ComService.watchMyInterests();
  late Stream<List<ComDeal>> _deals = ComService.watchMyDeals();
  late Stream<ComDocState> _docs = ComService.watchDocState();
  late Future<_Place> _place = _loadPlace();

  final ScrollController _scroll = ScrollController();
  final GlobalKey _focusKey = GlobalKey();

  /// The deal of the push was scrolled to (once).
  bool _focused = false;

  String get _focusId => (widget.focusDealId ?? '').trim();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<_Place> _loadPlace() async {
    SectionModel? section = widget.section;
    try {
      section ??= await ComService.section();
      if (section == null) return (section: null, region: null);
      return (section: section, region: await ComService.customerRegion(section));
    } catch (e) {
      debugPrint('commodities: region of My Commodities not read (${e.runtimeType})');
      return (section: section, region: null);
    }
  }

  void _reload() {
    setState(() {
      _posts = ComService.watchMine();
      _interests = ComService.watchMyInterests();
      _deals = ComService.watchMyDeals();
      _docs = ComService.watchDocState();
      _place = _loadPlace();
    });
  }

  void _select(MyCommoditiesTab tab) {
    setState(() {
      _tab = tab;
    });
  }

  /// Scrolls the deal of the push into view, once, after the frame that
  /// draws it.
  void _scrollToFocus() {
    if (_focused) return;
    _focused = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final BuildContext? target = _focusKey.currentContext;
      if (!mounted || target == null) return;
      Scrollable.ensureVisible(target, alignment: 0.1, duration: DsMotion.of(context, DsMotion.base));
    });
  }

  @override
  Widget build(BuildContext context) {
    if (ComService.uid.isEmpty) {
      return DsScaffold(
        title: "My Commodities".tr,
        body: DsEmptyState(
          key: const Key('com_mine_guest'),
          icon: Icons.login_rounded,
          title: "Please log in to use Commodities".tr,
          actionLabel: "Log In".tr,
          onAction: () => Get.offAll(const LoginScreen()),
        ),
      );
    }
    return DsScaffold(
      title: "My Commodities".tr,
      maxContentWidth: DsLayout.contentMax,
      body: StreamBuilder<List<ComItem>>(
        stream: _posts,
        builder: (context, posts) => StreamBuilder<List<ComInterest>>(
          stream: _interests,
          builder: (context, interests) => StreamBuilder<List<ComDeal>>(
            stream: _deals,
            builder: (context, deals) => StreamBuilder<ComDocState>(
              stream: _docs,
              builder: (context, docs) => FutureBuilder<_Place>(
                future: _place,
                builder: (context, place) => _body(context, posts, interests, deals, docs, place.data),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    AsyncSnapshot<List<ComItem>> posts,
    AsyncSnapshot<List<ComInterest>> interests,
    AsyncSnapshot<List<ComDeal>> deals,
    AsyncSnapshot<ComDocState> docs,
    _Place? place,
  ) {
    final Widget list = switch (_tab) {
      MyCommoditiesTab.posts => _tabBody(posts, _postsList, empty: _empty(Icons.inventory_2_outlined, "No posts yet", "The offers and needs you post show here.")),
      MyCommoditiesTab.interests => _tabBody(interests, _interestsList, empty: _empty(Icons.front_hand_outlined, "No interests yet", "The posts you are interested in show here.")),
      MyCommoditiesTab.deals => _tabBody(deals, _dealsList, empty: _empty(Icons.handshake_outlined, "No deals yet", "The deals Spideli makes for you show here.")),
    };
    return SingleChildScrollView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _head(context, docs.data, place, docsFailed: docs.hasError && !docs.hasData),
          const DsGap(DsSpace.lg),
          DsSegmentedTabs(
            key: const Key('com_mine_tabs'),
            segments: [
              DsSegment("My posts".tr, count: posts.data?.length),
              DsSegment("My interests".tr, count: interests.data?.length),
              DsSegment("My deals".tr, count: deals.data?.length),
            ],
            index: _tab.index,
            onChanged: (i) => _select(MyCommoditiesTab.values[i]),
            // Chips that scroll: three equal pills cut every name at 320 dp
            // ("Mes …" three times in French); a push's tab stays in view.
            scrollable: true,
          ),
          const DsGap(DsSpace.md),
          list,
        ],
      ),
    );
  }

  /// The documents' state with Account verification, the region, and Post
  /// when the section, the documents and the region allow it (spec 3.4).
  /// [docsFailed]: the documents' state could not be read (no box, no
  /// Post; the lists still show).
  Widget _head(BuildContext context, ComDocState? docs, _Place? place, {bool docsFailed = false}) {
    final SectionModel? section = place?.section;
    final bool canPost = section != null && place?.region != null && docs == ComDocState.approved;
    return DsCard.outlined(
      key: const Key('com_mine_head'),
      padding: const EdgeInsets.all(DsSpace.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (docs == null)
          docsFailed ? const SizedBox.shrink() : const DsSkeletonList(itemCount: 1)
        else
          ComDocsBox(state: docs, showApproved: true, onVerify: comOpenDocuments),
        if (section != null) ...[
          const DsGap(DsSpace.sm),
          ComRegionLine(region: place?.region),
        ],
        if (canPost) ...[
          const DsGap(DsSpace.md),
          DsButton.primary(
            key: const Key('com_mine_post'),
            label: "Post an offer or a need".tr,
            icon: Icons.post_add_rounded,
            expand: true,
            onPressed: () => openComPost(section, openMine: false),
          ),
        ],
      ]),
    );
  }

  Widget _empty(IconData icon, String title, String message) => DsEmptyState(icon: icon, title: title.tr, message: message.tr, compact: true);

  Widget _tabBody<T>(AsyncSnapshot<List<T>> snap, Widget Function(List<T> rows) list, {required Widget empty}) {
    if (snap.hasError && !snap.hasData) {
      return DsErrorState(compact: true, message: "Could not load your commodities. Check your connection and try again.".tr, onRetry: _reload);
    }
    if (!snap.hasData) return const DsSkeletonList(itemCount: 2);
    if (snap.data!.isEmpty) return empty;
    return list(snap.data!);
  }

  // ---------------------------------------------------------------------------
  // My posts (spec 2.6; design D7)
  // ---------------------------------------------------------------------------

  Widget _postsList(List<ComItem> posts) {
    final DateTime now = ComService.clock();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final ComItem i in posts)
        ComItemCard(
          key: Key('com_post_${i.id}'),
          item: i,
          showStatus: true,
          now: now,
          section: widget.section,
          footer: _PostFooter(item: i, now: now),
        ),
    ]);
  }

  // ---------------------------------------------------------------------------
  // My interests (spec 3.4; design D9)
  // ---------------------------------------------------------------------------

  Widget _interestsList(List<ComInterest> interests) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final ComInterest i in interests) _InterestCard(key: Key('com_interest_${i.id}'), interest: i)]);

  // ---------------------------------------------------------------------------
  // My deals (spec 2.6, 3.4; design D8)
  // ---------------------------------------------------------------------------

  Widget _dealsList(List<ComDeal> deals) {
    final String uid = ComService.uid;
    final bool hasFocus = _focusId.isNotEmpty && deals.any((d) => d.id == _focusId);
    if (hasFocus) _scrollToFocus();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final ComDeal d in deals)
        KeyedSubtree(
          key: hasFocus && d.id == _focusId ? _focusKey : null,
          child: _DealCard(key: Key('com_deal_${d.id}'), deal: d, uid: uid, focused: hasFocus && d.id == _focusId),
        ),
    ]);
  }
}

/// Under a post of the customer's: the refusal's reason, until when it is
/// published, and what the poster may do with it now (spec 2.6; design D7).
class _PostFooter extends StatelessWidget {
  final ComItem item;
  final DateTime now;

  const _PostFooter({required this.item, required this.now});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ComItem i = item;
    final String status = ComRules.displayStatus(i, now);
    final bool edit = ComRules.canEdit(i, now);
    final bool extend = ComRules.canExtend(i, now);
    final bool withdraw = ComRules.canWithdraw(i, now);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (status == ComStatus.refused && i.refusedReason.isNotEmpty)
        Text(
          'Reason: @reason'.trParams({'reason': reIso(i.refusedReason)}),
          key: Key('com_post_reason_${i.id}'),
          style: t.bodySm.copyWith(color: c.dangerStrong),
        ),
      if (i.validUntil != null)
        Padding(
          padding: const EdgeInsets.only(top: DsSpace.xxs),
          child: Row(children: [
            Icon(Icons.event_outlined, size: 14, color: c.textMuted),
            const DsGap(DsSpace.xs),
            Expanded(
              child: Text(
                'Valid until @date'.trParams({'date': comUntilDay(i.validUntil!)}),
                key: Key('com_post_until_${i.id}'),
                style: t.caption.copyWith(color: c.textSecondary),
              ),
            ),
          ]),
        ),
      if (edit || extend || withdraw) ...[
        const DsGap(DsSpace.sm),
        Wrap(spacing: DsSpace.sm, runSpacing: DsSpace.sm, children: [
          if (edit)
            DsButton.secondary(key: Key('com_post_edit_${i.id}'), label: "Edit".tr, icon: Icons.edit_outlined, size: DsButtonSize.sm, onPressed: () => openComEdit(i)),
          if (extend)
            DsButton.secondary(
              key: Key('com_post_extend_${i.id}'),
              label: "Extend".tr,
              icon: Icons.event_repeat_outlined,
              size: DsButtonSize.sm,
              onPressed: () => openComEdit(i, extend: true),
            ),
          if (withdraw)
            DsButton.dangerTonal(key: Key('com_post_withdraw_${i.id}'), label: 'com_withdraw_post'.tr, icon: Icons.remove_circle_outline_rounded, size: DsButtonSize.sm, onPressed: () => openComWithdraw(i)),
        ]),
      ],
    ]);
  }
}

/// The code of a post and its title when the document has one (design D9:
/// the post itself may no longer be readable).
String _postLine(String code, String title) => [if (code.isNotEmpty) ltrRef(code), if (title.isNotEmpty) reIso(title)].join(' · ');

/// One of the customer's interests (spec 3.4): the post's code (and title),
/// its status, what they proposed, and when.
class _InterestCard extends StatelessWidget {
  final ComInterest interest;

  const _InterestCard({super.key, required this.interest});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ComInterest i = interest;
    final String head = _postLine(i.itemCode, i.itemTitle);
    final num? price = i.price;
    final String money = price == null ? '' : ltr(comInterestMoney(price, i));
    final String priceLine = price == null ? '' : (i.unit.trim().isEmpty ? money : '@amount / @unit'.trParams({'amount': money, 'unit': reIso(i.unit.trim())}));
    final String quantity = comQuantity(i.quantity, i.unit);
    final bool open = i.itemId.isNotEmpty && !i.itemId.contains('/');
    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      onTap: open ? () => comOpenItem(i.itemId) : null,
      semanticLabel: head.isEmpty ? null : head,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // The status goes under the code when they do not fit side by side
        // (at 320 dp with large text a Row cut both).
        Wrap(spacing: DsSpace.sm, runSpacing: DsSpace.xs, alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(head.isEmpty ? '-' : head, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm),
          DsStatusChip(key: Key('com_interest_state_${i.id}'), label: comInterestLabel(i.status), tone: ComRules.interestTone(i.status)),
        ]),
        const DsGap(DsSpace.xs),
        Text("Your proposal".tr, style: t.caption.copyWith(color: c.textMuted)),
        if (priceLine.isNotEmpty) ReTermRow("Your price".tr, priceLine, strong: true),
        if (quantity.isNotEmpty) ReTermRow("Quantity".tr, quantity),
        if (i.message.isNotEmpty) ReTermRow("Message".tr, reIso(i.message)),
        if (i.createdAt != null) ReTermRow("Date".tr, comDay(i.createdAt!)),
      ]),
    );
  }
}

/// One of the customer's deals (spec 2.6, 3.4): the post's code (and
/// title), whether they buy or sell, the amount, the status as their side
/// sees it, the seller's fee and what they receive, and Pay for the buyer of
/// a deal through Spideli waiting for the payment (from the deal document
/// only, design D8). [focused]: the deal of a push.
class _DealCard extends StatelessWidget {
  final ComDeal deal;
  final String uid;
  final bool focused;

  const _DealCard({super.key, required this.deal, required this.uid, this.focused = false});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ComDeal d = deal;
    final bool buyer = d.buyerIs(uid);
    final bool seller = d.sellerIs(uid) && !buyer;
    final String head = _postLine(d.itemCode, d.itemTitle);
    String money(num n) => ltr(comDealMoney(n, d));
    final num? fee = seller ? ComRules.feeAmount(d) : null;
    final num? receive = seller && d.payment == ComDealPayment.spideli && d.status != ComDealStatus.cancelled ? ComRules.sellerReceives(d) : null;
    final DsToneColors tone = c.tone(ComRules.dealTone(d));
    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      borderColor: focused ? c.brand : null,
      semanticLabel: head.isEmpty ? null : head,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(head.isEmpty ? '-' : head, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm),
        const DsGap(DsSpace.xs),
        Wrap(spacing: DsSpace.xs, runSpacing: DsSpace.xxs, children: [
          if (buyer || seller)
            DsBadge(
              key: Key('com_deal_role_${d.id}'),
              label: (buyer ? "You buy" : "You sell").tr,
              tone: buyer ? DsTone.info : DsTone.success,
              icon: buyer ? Icons.shopping_bag_outlined : Icons.sell_outlined,
              small: true,
            ),
          if (d.payment == ComDealPayment.spideli || d.payment == ComDealPayment.outside)
            DsBadge(label: (d.payment == ComDealPayment.spideli ? "Through Spideli" : "Outside Spideli").tr, tone: DsTone.neutral, small: true),
        ]),
        const DsGap(DsSpace.sm),
        // The status as this side sees it, wrapping (some are long).
        Container(
          key: Key('com_deal_label_${d.id}'),
          padding: const EdgeInsets.symmetric(horizontal: DsSpace.sm, vertical: DsSpace.xs),
          decoration: BoxDecoration(color: tone.soft, borderRadius: BorderRadius.circular(DsRadius.sm)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Container(width: 7, height: 7, decoration: BoxDecoration(color: tone.main, shape: BoxShape.circle)),
            ),
            const DsGap(DsSpace.sm),
            Expanded(child: Text(comDealLabel(d, uid), style: t.bodySm.copyWith(color: tone.strong, fontWeight: FontWeight.w600))),
          ]),
        ),
        const DsGap(DsSpace.xs),
        if (d.amount != null) ReTermRow("Total".tr, money(d.amount!), strong: true),
        if (fee != null) ReTermRow(key: Key('com_deal_fee_${d.id}'), "Fee".tr, money(fee)),
        if (receive != null)
          Padding(
            padding: const EdgeInsets.only(top: DsSpace.xxs),
            child: Text(
              'You receive @amount'.trParams({'amount': money(receive)}),
              key: Key('com_deal_receive_${d.id}'),
              style: t.bodySm.copyWith(color: c.successStrong, fontWeight: FontWeight.w600),
            ),
          ),
        if (d.createdAt != null) ReTermRow("Date".tr, comDay(d.createdAt!)),
        if (ComRules.canPay(d, uid)) ...[
          const DsGap(DsSpace.sm),
          DsButton.primary(
            key: Key('com_deal_pay_${d.id}'),
            label: "Pay".tr,
            icon: Icons.account_balance_wallet_outlined,
            expand: true,
            onPressed: () => openComPay(d),
          ),
        ],
      ]),
    );
  }
}
