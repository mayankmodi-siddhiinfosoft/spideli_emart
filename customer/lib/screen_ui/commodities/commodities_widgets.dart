import 'package:customer/models/commodities_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/screen_ui/auth_screens/login_screen.dart';
import 'package:customer/screen_ui/commodities/commodities_documents_screen.dart';
import 'package:customer/screen_ui/commodities/commodity_item_screen.dart';
import 'package:customer/screen_ui/commodities/my_commodities_screen.dart';
import 'package:customer/screen_ui/finance/finance_topup_screen.dart';
import 'package:customer/screen_ui/real_estate/real_estate_widgets.dart' show reIso, reMoney;
import 'package:customer/service/commodities_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/commodities_rules.dart';
import 'package:customer/utils/finance_rules.dart' show ltr, ltrRef;
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

// Spideli Commodities (APP-SPEC-CO-COMMODITIES section 3; design
// .qa/specs/COMMODITIES-DESIGN.md): what the Commodities screens share: the
// website's base, money, prices, dates, the post card (never the poster), the
// badges and status chip, the documents and region boxes, the sign-in
// question, and the five website pages of design D1 (I'm interested, Post,
// Edit / Extend, Withdraw, Pay a deal), each opened in the in-app browser with
// the customer's ID token and followed through Firestore.
//
// The openers are plain functions: the screens call them, and tests replace
// `openWebsitePage` and `websiteIdToken` (finance_topup_screen.dart) to read
// the browser each one builds (its page, headers, status and wording).

/// The website the Commodities pages are on: `CARPOOL_SITE_URL` in a build
/// on the local emulators (the QA kit's stand-in), else spideli.com.
String comSiteBase() {
  if (!const bool.fromEnvironment('USE_FIREBASE_EMULATOR')) return ComWebsite.siteBase;
  const String local = String.fromEnvironment('CARPOOL_SITE_URL');
  return local.isEmpty ? ComWebsite.siteBase : local;
}

/// [amount] in the post's currency ([item]'s region's when it is that one).
String comItemMoney(num amount, ComItem item) => reMoney(amount, regionId: item.regionId, currency: item.currency);

/// [amount] in the deal's currency.
String comDealMoney(num amount, ComDeal deal) => reMoney(amount, regionId: deal.regionId, currency: deal.currency);

/// [amount] proposed in an interest, in its region's currency.
String comInterestMoney(num amount, ComInterest interest) => reMoney(amount, regionId: interest.regionId, currency: interest.currency);

/// A day as the app's language writes it ("22 Dec 2026", "22 déc. 2026").
String comDay(DateTime d) => reIso(DateFormat('d MMM yyyy').format(d));

/// The day a post is valid until (spec 2.3: 23:59:59 UTC of the chosen day),
/// whatever the phone's time zone: in Cameroon or India that moment is
/// already the next morning, which [comDay] would show. Any other time is
/// the phone's own day.
String comUntilDay(DateTime d) {
  final DateTime u = d.toUtc();
  return comDay(u.hour == 23 && u.minute == 59 ? DateTime(u.year, u.month, u.day) : d.toLocal());
}

/// A quantity and its unit ("12 t"), '' without a quantity.
String comQuantity(num? quantity, String unit) {
  if (quantity == null) return '';
  return reIso('${ComRules.plain(quantity)} ${unit.trim()}'.trim());
}

/// The price line of [item] (spec 3.1): "₣1,200 / t", "Price on request",
/// or for a need "Target price: ₣1,200 / t"; '' for a need without a target
/// price. A service without a unit shows the amount alone.
String comPrice(ComItem item) {
  final num? price = item.price;
  if (item.isNeed && price == null) return '';
  if (price == null || (item.priceOnRequest && !item.isNeed)) return "Price on request".tr;
  final String money = ltr(comItemMoney(price, item));
  final String unit = item.unit.trim();
  final String line = unit.isNotEmpty
      ? '@amount / @unit'.trParams({'amount': money, 'unit': reIso(unit)})
      : item.isProduct
          ? '@amount per unit'.trParams({'amount': money})
          : money;
  return item.isNeed ? 'Target price: @price'.trParams({'price': line}) : line;
}

/// A post's (display) status in the app's language (spec 2.6).
String comStatusLabel(String status) => ComRules.statusKey(status).tr;

/// A deal's label for the customer [uid] (spec 2.6), its amounts in the
/// deal's currency.
String comDealLabel(ComDeal deal, String uid) {
  final (String key, Map<String, String> params) = ComRules.dealLabel(deal, uid, money: (n) => ltr(comDealMoney(n, deal)));
  return params.isEmpty ? key.tr : key.trParams(params);
}

/// An interest's status in the app's language (spec 3.4).
String comInterestLabel(String status) => ComRules.interestKey(status).tr;

/// Opens the post [itemId] (the card's tap, a push, a notice).
Future<void> comOpenItem(String itemId, {ComItem? initial, SectionModel? section}) async {
  await Get.to(() => CommodityItemScreen(itemId: itemId, initial: initial, section: section), preventDuplicates: false);
}

/// Opens Account verification (the documents, spec 3.5).
Future<void> comOpenDocuments() async {
  await Get.to(() => const CommoditiesDocumentsScreen(), preventDuplicates: false);
}

/// A guest is asked to log in (spec 4: Commodities is for signed-in
/// customers; design D3).
Future<void> comAskToSignIn() async {
  final bool logIn = await DsDialog.confirm(title: "Please log in to use Commodities".tr, confirmLabel: "Log In".tr, cancelLabel: "Cancel".tr, icon: Icons.login_rounded);
  if (logIn) Get.offAll(const LoginScreen());
}

/// Tells the customer why an action stopped: a refusal's own sentence, the
/// offline message, or that the website could not be opened. Never the
/// error's text.
void comShowError(Object e) {
  debugPrint('commodities: action stopped (${e.runtimeType})');
  if (e is ComException) {
    ShowToastDialog.showToast(e.key.tr);
  } else if (e is OfflineException) {
    TransactionGuard.show(e);
  } else {
    ShowToastDialog.showToast(ComRules.openFailedKey.tr);
  }
}

// -----------------------------------------------------------------------------
// Badges, status, the post card
// -----------------------------------------------------------------------------

/// The badges of a post: Available / Need, and Product / Service.
class ComBadges extends StatelessWidget {
  final ComItem item;
  final bool small;

  const ComBadges({super.key, required this.item, this.small = true});

  @override
  Widget build(BuildContext context) {
    return Wrap(spacing: DsSpace.xs, runSpacing: DsSpace.xxs, children: [
      if (item.isNeed)
        DsBadge(label: 'com_badge_need'.tr, tone: DsTone.info, icon: Icons.search_rounded, small: small)
      else
        DsBadge(label: 'com_badge_available'.tr, tone: DsTone.success, icon: Icons.sell_outlined, small: small),
      if (item.isService)
        DsBadge(label: 'com_badge_service'.tr, tone: DsTone.neutral, icon: Icons.handyman_outlined, small: small)
      else
        DsBadge(label: 'com_badge_product'.tr, tone: DsTone.neutral, icon: Icons.inventory_2_outlined, small: small),
    ]);
  }
}

/// A post's (display) status as the poster sees it (spec 2.6; design D7).
class ComStatusChip extends StatelessWidget {
  final String status;

  const ComStatusChip({super.key, required this.status});

  @override
  Widget build(BuildContext context) => DsStatusChip(label: comStatusLabel(status), tone: ComRules.statusTone(status));
}

/// A post in a list (spec 3.1): the first photo (or a placeholder), the
/// badges, the code and product, the title, the quantity and unit, the city,
/// the interested count and the price. Never the poster (C7). [showStatus]:
/// the poster's own list shows its status (design D7); [footer]: its
/// actions.
class ComItemCard extends StatelessWidget {
  final ComItem item;
  final VoidCallback? onTap;
  final bool showStatus;
  final Widget? footer;
  final SectionModel? section;

  /// The time the status is shown at (tests give their own).
  final DateTime? now;

  const ComItemCard({super.key, required this.item, this.onTap, this.showStatus = false, this.footer, this.section, this.now});

  void _open() {
    if (onTap != null) {
      onTap!();
    } else {
      comOpenItem(item.id, initial: item, section: section);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ComItem i = item;
    final String code = i.code.isEmpty ? '' : ltrRef(i.code);
    final String head = [code, if (i.productName.isNotEmpty) reIso(i.productName)].where((x) => x.isNotEmpty).join(' · ');
    final String quantity = comQuantity(i.quantity, i.unit);
    final String place = [quantity, if (i.city.isNotEmpty) reIso(i.city)].where((x) => x.isNotEmpty).join(' · ');
    final String price = comPrice(i);
    return DsCard.outlined(
      padding: EdgeInsets.zero,
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      onTap: _open,
      semanticLabel: i.title.isEmpty ? i.code : i.title,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Stack(
            children: [
              AspectRatio(
                aspectRatio: 16 / 9,
                child: DsImage(url: i.cover, radius: 0, errorIcon: i.isService ? Icons.handyman_outlined : Icons.inventory_2_outlined),
              ),
              if (i.photos.length > 1)
                PositionedDirectional(
                  bottom: DsSpace.sm,
                  end: DsSpace.sm,
                  child: DsBadge(label: '${i.photos.length}', tone: DsTone.neutral, style: DsBadgeStyle.solid, icon: Icons.photo_library_outlined, small: true),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.all(DsSpace.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // The status goes under the badges when they do not fit side
                // by side ("En cours de vérification" at 320 dp cut "Produit").
                Wrap(
                  spacing: DsSpace.xs,
                  runSpacing: DsSpace.xs,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ComBadges(item: i),
                    if (showStatus) ComStatusChip(status: ComRules.displayStatus(i, now ?? ComService.clock())),
                  ],
                ),
                if (head.isNotEmpty) ...[
                  const DsGap(DsSpace.xs),
                  Text(head, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption.copyWith(color: c.textMuted)),
                ],
                const DsGap(DsSpace.xxs),
                Text(i.title.isEmpty ? '-' : reIso(i.title), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm),
                if (place.isNotEmpty) ...[
                  const DsGap(DsSpace.xxs),
                  Row(children: [
                    Icon(Icons.place_outlined, size: 14, color: c.textMuted),
                    const DsGap(DsSpace.xs),
                    Expanded(child: Text(place, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySm.copyWith(color: c.textSecondary))),
                  ]),
                ],
                const DsGap(DsSpace.xs),
                Row(children: [
                  Icon(Icons.people_outline_rounded, size: 14, color: c.textMuted),
                  const DsGap(DsSpace.xs),
                  Expanded(child: Text(ComRules.interestCountText(i.interestCount), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption.copyWith(color: c.textMuted))),
                ]),
                if (price.isNotEmpty) ...[
                  const DsGap(DsSpace.xs),
                  Text(price, style: DsTypography.label.copyWith(color: c.brandStrong).tabular),
                ],
                if (footer != null) ...[
                  const DsGap(DsSpace.sm),
                  footer!,
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// The documents and region boxes (spec 3.1, 3.4, 3.5; design D2, D10)
// -----------------------------------------------------------------------------

/// Where the customer's documents stand, with Verify my account (or Account
/// verification once approved). [neededKey]: what a customer without
/// documents is told (posting's by default; I'm interested's on a post).
/// Once approved it shows only when [showApproved] (My Commodities).
class ComDocsBox extends StatelessWidget {
  final ComDocState state;
  final String neededKey;
  final VoidCallback? onVerify;
  final bool showApproved;

  const ComDocsBox({super.key, required this.state, this.neededKey = ComRules.docsNeededKey, this.onVerify, this.showApproved = false});

  @override
  Widget build(BuildContext context) {
    if (state == ComDocState.approved && !showApproved) return const SizedBox.shrink();
    final bool approved = state == ComDocState.approved;
    return DsInlineAlert(
      key: const Key('com_docs_box'),
      tone: ComRules.docStateTone(state),
      icon: approved ? Icons.verified_user_outlined : Icons.badge_outlined,
      message: (state == ComDocState.needed ? neededKey : ComRules.docStateKey(state)).tr,
      actionLabel: onVerify == null ? null : (approved || state == ComDocState.checking ? "Account verification".tr : "Verify my account".tr),
      onAction: onVerify,
    );
  }
}

/// The customer's region in the section (design D2): "Your region: Yaounde",
/// or "Commodities is not open in your region yet.".
class ComRegionLine extends StatelessWidget {
  final ComRegion? region;

  const ComRegionLine({super.key, required this.region});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ComRegion? r = region;
    return Row(key: const Key('com_region_line'), children: [
      Icon(r == null ? Icons.public_off_rounded : Icons.place_outlined, size: 16, color: c.textMuted),
      const DsGap(DsSpace.xs),
      Expanded(
        child: Text(
          r == null ? ComRules.noRegionKey.tr : 'Your region: @region'.trParams({'region': reIso(r.name.isEmpty ? r.id : r.name)}),
          style: t.bodySm.copyWith(color: c.textSecondary),
        ),
      ),
    ]);
  }
}

/// The home's box for a signed-in customer (spec 3.1): "Post an offer or a
/// need" with Post and My Commodities, the region, and, until the documents
/// are approved, their state with Verify my account. Post waits for the
/// region and the documents ([regionKnown], [docs] null: still read).
class ComPostBox extends StatelessWidget {
  final ComRegion? region;
  final bool regionKnown;
  final ComDocState? docs;
  final VoidCallback onPost;
  final VoidCallback onMine;
  final VoidCallback onVerify;

  const ComPostBox({super.key, required this.region, this.regionKnown = true, required this.docs, required this.onPost, required this.onMine, required this.onVerify});

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    final ComDocState? d = docs;
    final bool ready = regionKnown && d != null;
    final bool canPost = ready && region != null && d == ComDocState.approved;
    return DsCard.outlined(
      key: const Key('com_post_box'),
      padding: const EdgeInsets.all(DsSpace.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text("Post an offer or a need".tr, style: t.titleSm),
        const DsGap(DsSpace.xs),
        if (regionKnown) ComRegionLine(region: region),
        if (d != null && d != ComDocState.approved) ...[
          const DsGap(DsSpace.sm),
          ComDocsBox(state: d, onVerify: onVerify),
        ],
        const DsGap(DsSpace.md),
        LayoutBuilder(builder: (context, box) {
          final Widget post = DsButton.primary(
            key: const Key('com_post'),
            label: "Post".tr,
            icon: Icons.post_add_rounded,
            expand: true,
            loading: !ready,
            onPressed: canPost ? onPost : null,
          );
          final Widget mine = DsButton.secondary(key: const Key('com_mine'), label: "My Commodities".tr, icon: Icons.inventory_outlined, expand: true, onPressed: onMine);
          // Side by side when each name fits on one line in half the box
          // (a medium DsButton: 15 sp label, 20 dp icon, 8 dp gap, 20 dp
          // padding each side); else one under the other ("Mes matières
          // premières" is cut even on a 360 dp phone).
          double needs(String label) {
            final TextPainter p = TextPainter(
              text: TextSpan(text: label, style: DsTypography.label.copyWith(fontSize: 15)),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
              maxLines: 1,
            )..layout();
            final double w = p.width;
            p.dispose();
            return w + 20 + DsSpace.sm + 2 * DsSpace.xl + 2;
          }

          final double half = (box.maxWidth - DsSpace.sm) / 2;
          if (needs("Post".tr) <= half && needs("My Commodities".tr) <= half) {
            return Row(children: [Expanded(child: post), const DsGap(DsSpace.sm), Expanded(child: mine)]);
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [post, const DsGap(DsSpace.sm), mine]);
        }),
      ]),
    );
  }
}

// -----------------------------------------------------------------------------
// The website's pages (spec 3.6; design D1)
// -----------------------------------------------------------------------------

/// The in-app browser on a Commodities page of the website: [status] is
/// what the app reads of the result in Firestore, [isFinal] closes it,
/// [readNow] is read when the customer leaves first. A page that is not a
/// payment uses its own words (leave, could not open); Pay keeps the
/// payment's.
FinanceTopupScreen comBrowser({
  required String id,
  required String title,
  required Uri page,
  required String leaveMessage,
  required Stream<Map<String, dynamic>?> status,
  required Future<Map<String, dynamic>?> Function() readNow,
  required bool Function(Map<String, dynamic>? data) isFinal,
  Map<String, String>? headers,
  bool payment = false,
}) =>
    FinanceTopupScreen(
      topupId: id,
      title: title,
      barTitle: title,
      page: page,
      leaveMessage: leaveMessage,
      status: status,
      readNow: readNow,
      headers: headers,
      isFinal: isFinal,
      leaveTitle: payment ? null : "Leave this page?".tr,
      failedText: payment ? null : "Could not open this page.".tr,
      notFoundText: payment ? null : "This page is not available right now. Nothing was changed.".tr,
      serverErrorText: payment ? null : "The website did not answer. Please try again in a moment.".tr,
    );

/// The interest's data the browser follows (design D1).
Map<String, dynamic>? _interestData(ComInterest? i) => i?.toStatus();

/// The post's data Edit and Withdraw follow (design D1).
Map<String, dynamic>? comItemData(ComItem? i) =>
    i == null ? null : {'status': i.status, 'updatedAt': i.updatedAt?.millisecondsSinceEpoch, 'validUntil': i.validUntil?.millisecondsSinceEpoch};

/// The deal's data Pay follows (design D1).
Map<String, dynamic>? _dealData(ComDeal? d) => d?.toStatus();

/// "I'm interested" on the website's page of [item]: closes once the
/// customer's interest exists.
FinanceTopupScreen comInterestBrowser(ComItem item, {Map<String, String>? headers}) => comBrowser(
      id: item.id,
      title: "I'm interested".tr,
      page: ComWebsite.itemPage(item.id, base: comSiteBase()),
      leaveMessage: "If you already sent your interest, the post shows it, even if you leave.".tr,
      status: ComService.interestFor(item.id, confirmed: true).map(_interestData),
      readNow: () async => _interestData(await ComService.readInterestFor(item.id)),
      isFinal: (d) => d != null,
      headers: headers,
    );

/// Posting an offer or a need in [sectionId]: closes once a post of the
/// customer's that was not in [before] exists (`{id, code, status}`).
FinanceTopupScreen comPostBrowser({required String sectionId, required Set<String> before, Map<String, String>? headers}) => comBrowser(
      id: sectionId.isEmpty ? 'commodities_post' : sectionId,
      title: "Post an offer or a need".tr,
      page: ComWebsite.postPage(sectionId: sectionId, base: comSiteBase()),
      leaveMessage: "If you already sent your post, it shows in My Commodities, even if you leave.".tr,
      status: ComService.watchNewPost(before),
      readNow: () => ComService.readNewPost(before),
      isFinal: (d) => (d?['id'] ?? '').toString().isNotEmpty,
      headers: headers,
    );

/// Editing (or extending) [item], as the server had it ([before]): closes
/// once its status, `updatedAt` or `validUntil` changed.
FinanceTopupScreen comEditBrowser(ComItem item, {required Map<String, dynamic> before, bool extend = false, Map<String, String>? headers}) => comBrowser(
      id: item.id,
      title: extend ? "Extend my post".tr : "Edit my post".tr,
      page: ComWebsite.editPage(item.id, extend: extend, base: comSiteBase()),
      leaveMessage: "If you already saved your changes, your post shows them, even if you leave.".tr,
      status: ComService.watchItem(item.id, confirmed: true).map(comItemData),
      readNow: () async => comItemData(await ComService.readItem(item.id)),
      isFinal: (d) => comEdited(before, d),
      headers: headers,
    );

/// Whether the post's data [now] differs from [before] (Edit, Extend).
bool comEdited(Map<String, dynamic> before, Map<String, dynamic>? now) =>
    now != null && (now['status'] != before['status'] || now['updatedAt'] != before['updatedAt'] || now['validUntil'] != before['validUntil']);

/// Withdrawing [item] on the website's My Commodities: closes once it is
/// cancelled.
FinanceTopupScreen comWithdrawBrowser(ComItem item, {Map<String, String>? headers}) => comBrowser(
      id: item.id,
      title: "Withdraw my post".tr,
      page: ComWebsite.myPage(tab: 'posts', withdraw: item.id, base: comSiteBase()),
      leaveMessage: "If you already withdrew your post, it shows as cancelled in My Commodities, even if you leave.".tr,
      status: ComService.watchItem(item.id, confirmed: true).map(comItemData),
      readNow: () async => comItemData(await ComService.readItem(item.id)),
      isFinal: (d) => d?['status'] == ComStatus.cancelled,
      headers: headers,
    );

/// Paying [deal] (wallet or the region's gateways): closes once it is no
/// longer waiting for the payment. Keeps the payment's words.
FinanceTopupScreen comPayBrowser(ComDeal deal, {Map<String, String>? headers}) => comBrowser(
      id: deal.id,
      title: "Pay the deal".tr,
      page: ComWebsite.dealPayPage(deal.id, base: comSiteBase()),
      leaveMessage: "If you already paid, the deal shows it in My Commodities once the payment is confirmed, even if you leave.".tr,
      status: ComService.watchDeal(deal.id, confirmed: true).map(_dealData),
      readNow: () async => _dealData(await ComService.readDeal(deal.id)),
      isFinal: (d) => d != null && d['status'] != ComDealStatus.awaitingPayment,
      headers: headers,
      payment: true,
    );

/// The customer's ID token for the website (signed-in pages only, as the
/// event checkouts): refused when none can be read.
Future<Map<String, String>> _comHeaders() async {
  await TransactionGuard.requireOnline();
  final Map<String, String>? headers = await websiteAuthHeaders();
  if (headers == null) throw StateError('no_id_token');
  return headers;
}

/// A website page is being prepared ([_comOpen]).
bool _comPreparing = false;

/// Runs [prepare] (the checks and reads before a page opens) under the
/// loader, then opens the browser it returns: the browser's last data, or
/// null when it did not open (refused, a guest, offline, Get.to refusing a
/// second browser) or nothing was read.
Future<Map<String, dynamic>?> _comOpen(Future<FinanceTopupScreen> Function(String uid) prepare) async {
  final String uid = ComService.uid;
  if (uid.isEmpty) {
    await comAskToSignIn();
    return null;
  }
  // A second tap while a page is being prepared (My Commodities' buttons
  // have no busy state; the loader covers the screen one frame late) opens
  // nothing: the first one goes on. Once the browser is open, Get.to refuses
  // a second one.
  if (_comPreparing) return null;
  final FinanceTopupScreen browser;
  _comPreparing = true;
  ShowToastDialog.showLoader("Please wait...".tr);
  try {
    browser = await prepare(uid);
  } catch (e) {
    ShowToastDialog.closeLoader();
    comShowError(e);
    return null;
  } finally {
    _comPreparing = false;
  }
  ShowToastDialog.closeLoader();
  try {
    return await openWebsitePage(browser);
  } catch (e) {
    // The website may have done it: the lists show the result. Never "try
    // again" (it could be done twice).
    debugPrint('commodities: after the page (${e.runtimeType})');
    return null;
  }
}

/// The documents' state as a refusal ([neededKey] for "needed").
Future<void> _requireDocs(String neededKey) async {
  final ComDocState state = await ComService.readDocState();
  if (state == ComDocState.approved) return;
  throw ComException(state == ComDocState.needed ? neededKey : ComRules.docStateKey(state));
}

/// I'm interested (spec 3.2, 2.4; design D1): signed in, documents
/// approved, not the customer's own post, the post published (read from
/// the server), no interest yet. Returns the interest's data once sent
/// (`{id, price, quantity, message, status}`), else null.
Future<Map<String, dynamic>?> openComInterest(ComItem item) async {
  final Map<String, dynamic>? result = await _comOpen((uid) async {
    if (item.ownedBy(uid)) throw const ComException(ComRules.ownPostKey);
    await _requireDocs(ComRules.docsNeededForInterestKey);
    final ComItem? fresh = await ComService.readItem(item.id);
    if (fresh == null || !ComRules.isPublished(fresh, ComService.clock())) throw const ComException(ComRules.notAvailableKey);
    if (fresh.ownedBy(uid)) throw const ComException(ComRules.ownPostKey);
    if (await ComService.readInterestFor(item.id) != null) throw const ComException(ComRules.alreadyInterestedKey);
    return comInterestBrowser(fresh, headers: await _comHeaders());
  });
  if (result != null) ShowToastDialog.showToast("Your interest is sent. Spideli contacts you to make the deal.".tr);
  return result;
}

/// Post an offer or a need (spec 3.3; design D1) in [section]: signed in,
/// documents approved, a region (D2). Once sent: "Your post CMD-… is sent",
/// then My Commodities' My posts unless [openMine] is false (opened from
/// there). Returns `{id, code, status}` of the new post, else null.
Future<Map<String, dynamic>?> openComPost(SectionModel section, {bool openMine = true}) async {
  final Map<String, dynamic>? result = await _comOpen((uid) async {
    await _requireDocs(ComRules.docsNeededKey);
    if (await ComService.customerRegion(section) == null) throw const ComException(ComRules.noRegionKey);
    // Before the page opens: a post already there never closes it.
    final Set<String> before = await ComService.myItemIds();
    return comPostBrowser(sectionId: section.id ?? '', before: before, headers: await _comHeaders());
  });
  if (result == null || (result['id'] ?? '').toString().isEmpty) return null;
  final String code = (result['code'] ?? '').toString().trim();
  ShowToastDialog.showToast(code.isEmpty
      ? "Your post is sent. Spideli checks it before it is published.".tr
      : 'Your post @code is sent. Spideli checks it before it is published.'.trParams({'code': ltrRef(code)}));
  // Not awaited: the caller gets the new post at once (the lists are live).
  if (openMine) Get.to(() => MyCommoditiesScreen(section: section), preventDuplicates: false);
  return result;
}

/// Edit my post, or Extend it ([extend], spec 3.3, 2.6; design D1): the
/// customer's own post, in a status that allows it (read from the server).
/// Returns the post's new data once changed, else null (also when Spideli
/// took the post out of the customer's hands meanwhile).
Future<Map<String, dynamic>?> openComEdit(ComItem item, {bool extend = false}) async {
  Map<String, dynamic> before = const {};
  final Map<String, dynamic>? result = await _comOpen((uid) async {
    if (!item.ownedBy(uid)) throw const ComException(ComRules.cannotChangeKey);
    final ComItem? fresh = await ComService.readItem(item.id);
    final DateTime now = ComService.clock();
    if (fresh == null || !fresh.ownedBy(uid)) throw const ComException(ComRules.notAvailableKey);
    if (!(extend ? ComRules.canExtend(fresh, now) : ComRules.canEdit(fresh, now))) throw const ComException(ComRules.cannotChangeKey);
    before = comItemData(fresh)!;
    return comEditBrowser(fresh, before: before, extend: extend, headers: await _comHeaders());
  });
  if (!comEdited(before, result)) return null;
  final String status = (result!['status'] ?? '').toString();
  final Object? until = result['validUntil'];
  // Spideli cancelled the post, made a deal or settled it while the page was
  // open (the website's edit never does): not the customer's change.
  if (const {ComStatus.cancelled, ComStatus.inProgress, ComStatus.settled}.contains(status)) {
    ShowToastDialog.showToast(ComRules.cannotChangeKey.tr);
    return null;
  }
  if (status == ComStatus.waiting) {
    ShowToastDialog.showToast("Your post is sent back to Spideli's check.".tr);
  } else if (status == ComStatus.open && until is int && until != before['validUntil']) {
    ShowToastDialog.showToast('Your post is extended until @date.'.trParams({'date': comUntilDay(DateTime.fromMillisecondsSinceEpoch(until))}));
  } else {
    ShowToastDialog.showToast("Your post is updated.".tr);
  }
  return result;
}

/// Withdraw my post (spec 2.6; design D1): asks first ([ask]), then the
/// customer's own post, being checked or published (read from the server).
/// Returns the post's data once cancelled, else null.
Future<Map<String, dynamic>?> openComWithdraw(ComItem item, {bool ask = true}) async {
  if (ask && ComService.uid.isNotEmpty) {
    final bool ok = await DsDialog.confirm(
      title: "Withdraw this post?".tr,
      message: "Your post will no longer be published.".tr,
      // The post's own word (Arabic: not a money withdrawal).
      confirmLabel: 'com_withdraw_post'.tr,
      cancelLabel: "Cancel".tr,
      destructive: true,
    );
    if (!ok) return null;
  }
  final Map<String, dynamic>? result = await _comOpen((uid) async {
    if (!item.ownedBy(uid)) throw const ComException(ComRules.cannotWithdrawKey);
    final ComItem? fresh = await ComService.readItem(item.id);
    if (fresh == null || !fresh.ownedBy(uid)) throw const ComException(ComRules.notAvailableKey);
    if (!ComRules.canWithdraw(fresh, ComService.clock())) throw const ComException(ComRules.cannotWithdrawKey);
    return comWithdrawBrowser(fresh, headers: await _comHeaders());
  });
  if (result?['status'] != ComStatus.cancelled) return null;
  ShowToastDialog.showToast("Your post is withdrawn.".tr);
  return result;
}

/// Pay a deal (spec 3.4, 2.8; design D1): only the buyer's deal through
/// Spideli waiting for the payment, as the server has it (never from a
/// notification). Returns the deal's data once it moved on, else null.
Future<Map<String, dynamic>?> openComPay(ComDeal deal) async {
  final Map<String, dynamic>? result = await _comOpen((uid) async {
    final ComDeal? fresh = await ComService.readDeal(deal.id);
    if (fresh == null || !ComRules.canPay(fresh, uid)) throw const ComException(ComRules.notToPayKey);
    return comPayBrowser(fresh, headers: await _comHeaders());
  });
  switch (result?['status']) {
    case ComDealStatus.paid:
      ShowToastDialog.showToast("Payment received. Spideli holds the money until the deal is done.".tr);
    case ComDealStatus.cancelled:
      ShowToastDialog.showToast("This deal was cancelled.".tr);
  }
  return result != null && result['status'] != ComDealStatus.awaitingPayment ? result : null;
}
