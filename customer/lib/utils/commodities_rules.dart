import 'package:customer/models/carpool_model.dart' show CpDocUpload;
import 'package:customer/models/commodities_model.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/utils/search_text.dart';
import 'package:customer/themes/ds/tokens/ds_colors.dart' show DsTone;
import 'package:customer/utils/carpool_rules.dart' show CpRules;
import 'package:get/get.dart';

// Spideli Commodities (APP-SPEC-CO-COMMODITIES; design
// .qa/specs/COMMODITIES-DESIGN.md D2-D10): the pure rules the screens show.
// No Firestore: the service (lib/service/commodities_service.dart) reads, these
// decide. Statuses saved in Firestore are never translated: the screens show
// the code-style keys these return (`com_item_waiting` ...), translated where
// they are drawn.
//
// Unit tested in test/commodities_rules_test.dart; the keys in three languages
// in test/commodities_words_test.dart.

/// Where the customer's Commodities documents stand (spec 2.7; design D10).
enum ComDocState {
  /// Not sent (or nothing of a Commodities type sent): "Verify my account".
  needed,

  /// Sent, Spideli checks them.
  checking,

  /// A Commodities document was refused: send it again.
  refused,

  /// Approved by the admin (`commoditiesDocumentVerify == true`).
  approved,
}

/// Why an action is refused or failed: [key] is the sentence to show (a
/// translation key, translated where it is shown).
class ComException implements Exception {
  final String key;

  const ComException(this.key);

  @override
  String toString() => 'ComException($key)';
}

abstract final class ComRules {
  /// A Commodities photo or document is at most this big (spec 3.5; the
  /// Storage rule refuses 8 MB and more).
  static const int maxPhotoBytes = 8 * 1024 * 1024;

  /// The file types a document may be (spec 3.5).
  static const List<String> photoExtensions = ['.jpg', '.jpeg', '.png', '.webp'];

  // Sentences the rules and the service return (keys of lib/lang).
  static const String noRegionKey = "Commodities is not open in your region yet.";
  static const String docsNeededKey = "Your documents are needed to post.";
  static const String docsNeededForInterestKey = "Your documents are needed to show your interest.";
  static const String docsCheckingKey = "Spideli is checking your documents.";
  static const String docsRefusedKey = "A document was refused. Please send it again.";
  static const String docsApprovedKey = "Documents approved";
  static const String notAvailableKey = "This post is not available.";
  static const String ownPostKey = "This is your post.";
  static const String alreadyInterestedKey = "You already showed your interest in this post.";
  static const String cannotChangeKey = "This post cannot be changed now.";
  static const String cannotWithdrawKey = "This post cannot be withdrawn now.";
  static const String notToPayKey = "This deal is not waiting for your payment.";
  static const String openFailedKey = "Could not open the website. Check your connection and try again.";
  static const String photoTooBigKey = "The photo is larger than 8 MB. Please choose a smaller one.";
  static const String photoTypeKey = "Send a JPG, PNG or WEBP photo.";
  static const String approvedLockedKey = "This document is approved: it cannot be sent again.";
  static const String backMissingKey = "Add the back of the document.";

  // ---------------------------------------------------------------------------
  // The customer's region (spec 2.1; design D2)
  // ---------------------------------------------------------------------------

  /// The customer's region in the Commodities section, never chosen: among
  /// the section's [sectionRegionIds] (in order) whose currency resolves
  /// ([currencyOf]: the region's currency code, '' when none), 1 the first of
  /// [userRegionIds] (`users.regionIds`), 2 the region picker's
  /// [pickedRegionId], 3 the first whose country ([countryOf]: the region's
  /// `countryCode`) is [countryIso] (`users.countryISOCode`), 4 the first
  /// whose country's dial code has the digits of [phoneCode]
  /// (`users.countryCode`, e.g. "+237"), 5 the only one; else null:
  /// "Commodities is not open in your region yet" ([noRegionKey]). An empty
  /// section list gives none.
  static ComRegion? customerRegion({
    required List<String> sectionRegionIds,
    List<String> userRegionIds = const [],
    String? pickedRegionId,
    String countryIso = '',
    String phoneCode = '',
    required String Function(String regionId) currencyOf,
    String? Function(String regionId)? countryOf,
    String Function(String regionId)? nameOf,
  }) {
    final List<String> candidates = [];
    for (final String raw in sectionRegionIds) {
      final String id = raw.trim();
      if (id.isNotEmpty && !candidates.contains(id) && currencyOf(id).trim().isNotEmpty) candidates.add(id);
    }
    ComRegion region(String id) => ComRegion(id: id, name: nameOf?.call(id) ?? id, currency: currencyOf(id).trim().toUpperCase());
    for (final String raw in userRegionIds) {
      if (candidates.contains(raw.trim())) return region(raw.trim());
    }
    final String picked = (pickedRegionId ?? '').trim();
    if (picked.isNotEmpty && candidates.contains(picked)) return region(picked);
    String country(String id) => (countryOf?.call(id) ?? '').trim().toUpperCase();
    final String iso = countryIso.trim().toUpperCase();
    if (iso.isNotEmpty) {
      for (final String id in candidates) {
        if (country(id) == iso) return region(id);
      }
    }
    // "+237", "237" and the international prefix "00237" are one code.
    final String phone = digits(phoneCode).replaceFirst(RegExp(r'^0+'), '');
    if (phone.isNotEmpty) {
      for (final String id in candidates) {
        final String dial = digits(CpRules.dialCode(country(id)));
        if (dial.isNotEmpty && dial == phone) return region(id);
      }
    }
    return candidates.length == 1 ? region(candidates.single) : null;
  }

  /// The digits of [s] ("+237 " -> "237").
  static String digits(String s) => s.replaceAll(RegExp(r'[^0-9]'), '');

  // ---------------------------------------------------------------------------
  // Posts (spec 2.3, 2.6; design D4, D5, D7)
  // ---------------------------------------------------------------------------

  /// Published: `open`, and no `validUntil` or one still ahead of [now] (an
  /// expired post stays `open` until the admin's hourly job).
  static bool isPublished(ComItem item, DateTime now) => item.status == ComStatus.open && (item.validUntil == null || item.validUntil!.isAfter(now));

  /// The published ones of [items], newest first ([newestFirst]).
  static List<ComItem> published(Iterable<ComItem> items, DateTime now) => [
        for (final ComItem i in items)
          if (isPublished(i, now)) i,
      ]..sort(newestFirst);

  /// The status the poster sees: an `open` post past its `validUntil` is
  /// [ComStatus.expired] (design D7); any other its own.
  static String displayStatus(ComItem item, DateTime now) {
    if (item.status == ComStatus.open && item.validUntil != null && !item.validUntil!.isAfter(now)) return ComStatus.expired;
    return item.status;
  }

  /// The poster edits a post being checked, published, expired or not
  /// published (spec 2.6; a refused one goes back to the check).
  static bool canEdit(ComItem item, DateTime now) =>
      const {ComStatus.waiting, ComStatus.open, ComStatus.expired, ComStatus.refused}.contains(displayStatus(item, now));

  /// The poster extends a published or expired post (spec 2.6, 3.3).
  static bool canExtend(ComItem item, DateTime now) => const {ComStatus.open, ComStatus.expired}.contains(displayStatus(item, now));

  /// The poster withdraws a post being checked or published (spec 2.6; C8).
  static bool canWithdraw(ComItem item, DateTime now) => const {ComStatus.waiting, ComStatus.open}.contains(displayStatus(item, now));

  /// Whether [item] is of the [kind] chosen (null or '': any), the product
  /// [productId] chosen (null or '': any), and has every one of the [words]
  /// in its code, title, product, city or description (any case).
  static bool matches(ComItem item, {String? kind, String? productId, String words = ''}) {
    if ((kind ?? '').isNotEmpty && item.kind != kind) return false;
    if ((productId ?? '').isNotEmpty && item.productId != productId) return false;
    // F87: case and accents ignored.
    final List<String> wanted = SearchText.fold(words).split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (wanted.isEmpty) return true;
    final String text = SearchText.fold([item.code, item.title, item.productName, item.city, item.description].join('\n'));
    return wanted.every(text.contains);
  }

  /// The home's order (design D5): `publishedAt` (else `createdAt`) newest
  /// first, undated last, then by id.
  static int newestFirst(ComItem a, ComItem b) => _newest(a.publishedAt ?? a.createdAt, b.publishedAt ?? b.createdAt, a.id, b.id);

  /// My posts' order (design D5): `updatedAt` (else `createdAt`) newest first.
  static int mineNewestFirst(ComItem a, ComItem b) => _newest(a.updatedAt ?? a.createdAt, b.updatedAt ?? b.createdAt, a.id, b.id);

  /// My interests, newest first.
  static int interestsNewestFirst(ComInterest a, ComInterest b) => _newest(a.updatedAt ?? a.createdAt, b.updatedAt ?? b.createdAt, a.id, b.id);

  /// My deals, newest first.
  static int dealsNewestFirst(ComDeal a, ComDeal b) => _newest(a.updatedAt ?? a.createdAt, b.updatedAt ?? b.createdAt, a.id, b.id);

  /// The deals of both queries (the customer buys, sells), each once, newest
  /// first (design D4).
  static List<ComDeal> mergeDeals(Iterable<ComDeal> bought, Iterable<ComDeal> sold) {
    final Map<String, ComDeal> byId = {for (final ComDeal d in bought) d.id: d};
    for (final ComDeal d in sold) {
      byId.putIfAbsent(d.id, () => d);
    }
    return byId.values.toList()..sort(dealsNewestFirst);
  }

  static int _newest(DateTime? x, DateTime? y, String idX, String idY) {
    if (x != null && y != null && x != y) return y.compareTo(x);
    if (x == null && y != null) return 1;
    if (x != null && y == null) return -1;
    return idX.compareTo(idY);
  }

  /// The label key of a post's (display) [status] (spec 2.6).
  static String statusKey(String status) => switch (status) {
        ComStatus.waiting => 'com_item_waiting',
        ComStatus.open => 'com_item_open',
        ComStatus.inProgress => 'com_item_in_progress',
        ComStatus.settled => 'com_item_settled',
        ComStatus.cancelled => 'com_item_cancelled',
        ComStatus.expired => 'com_item_expired',
        ComStatus.refused => 'com_item_refused',
        _ => 'com_status_other',
      };

  /// The tone of a post's (display) [status].
  static DsTone statusTone(String status) => switch (status) {
        ComStatus.waiting => DsTone.warning,
        ComStatus.open => DsTone.success,
        ComStatus.inProgress => DsTone.info,
        ComStatus.settled => DsTone.success,
        ComStatus.refused => DsTone.danger,
        _ => DsTone.neutral,
      };

  // ---------------------------------------------------------------------------
  // Interests (spec 2.4) and the interested count (spec 3.1)
  // ---------------------------------------------------------------------------

  /// The label key of an interest's [status] (spec 3.4).
  static String interestKey(String status) => switch (status) {
        ComInterestStatus.chosen => 'com_interest_chosen',
        ComInterestStatus.declined => 'com_interest_declined',
        _ => 'com_interest_new',
      };

  /// The tone of an interest's [status].
  static DsTone interestTone(String status) => switch (status) {
        ComInterestStatus.chosen => DsTone.success,
        ComInterestStatus.declined => DsTone.neutral,
        _ => DsTone.info,
      };

  /// "Nobody interested yet", "1 person interested", "12 people interested"
  /// (spec 3.1: everyone sees only the number, C6).
  static String interestCountText(int n) {
    if (n <= 0) return "Nobody interested yet".tr;
    if (n == 1) return "1 person interested".tr;
    return '@n people interested'.trParams({'n': '$n'});
  }

  // ---------------------------------------------------------------------------
  // Deals (spec 2.5, 2.6, 2.8)
  // ---------------------------------------------------------------------------

  /// Spideli's fee on [deal] (paid by the seller, C9): its `fee.amount`, else
  /// worked out from `fee.type` and `fee.value`; null when not known.
  static num? feeAmount(ComDeal deal) {
    final ComFee? fee = deal.fee;
    if (fee == null) return null;
    if (fee.amount != null) return fee.amount;
    if (fee.value == null) return null;
    if (fee.type == ComFee.percent) return deal.amount == null ? null : deal.amount! * fee.value! / 100;
    return fee.value;
  }

  /// What the seller receives: `sellerPaid` once paid out, else the amount
  /// less Spideli's fee; null when either is not known.
  static num? sellerReceives(ComDeal deal) {
    if (deal.sellerPaid != null) return deal.sellerPaid;
    final num? fee = feeAmount(deal);
    if (deal.amount == null || fee == null) return null;
    return deal.amount! - fee;
  }

  /// The buyer pays through Spideli (spec 3.4): their deal through Spideli
  /// waiting for the payment. Decided from the deal document only, never
  /// from a notification (design D8).
  static bool canPay(ComDeal deal, String uid) =>
      deal.buyerIs(uid) && deal.status == ComDealStatus.awaitingPayment && deal.payment == ComDealPayment.spideli;

  /// The label of [deal] for the customer [uid] (spec 2.6, the buyer's and
  /// the seller's columns): a key and its parameters; [money] writes an
  /// amount (the screens give the deal's currency, `ltr`).
  static (String, Map<String, String>) dealLabel(ComDeal deal, String uid, {String Function(num amount)? money}) {
    final String Function(num amount) write = money ?? plain;
    final bool buyer = deal.buyerIs(uid);
    final bool seller = deal.sellerIs(uid) && !buyer;
    switch (deal.status) {
      case ComDealStatus.awaitingPayment:
        return (buyer ? 'com_deal_wait_your_payment' : 'com_deal_wait_buyer_payment', const {});
      case ComDealStatus.agreed:
        final num? fee = feeAmount(deal);
        if (seller && fee != null) return ('com_deal_agreed_fee', {'amount': write(fee)});
        return ('com_deal_agreed_outside', const {});
      case ComDealStatus.paid:
        final num? receive = sellerReceives(deal);
        if (seller && receive != null) return ('com_deal_paid_receive', {'amount': write(receive)});
        return ('com_deal_paid_held', const {});
      case ComDealStatus.settled:
        if (seller && deal.payment == ComDealPayment.spideli) return ('com_deal_settled_wallet', const {});
        return ('com_deal_settled', const {});
      case ComDealStatus.cancelled:
        if (buyer && (deal.refunded ?? 0) > 0) return ('com_deal_cancelled_refunded', {'amount': write(deal.refunded!)});
        return ('com_deal_cancelled', const {});
      default:
        return ('com_status_other', const {});
    }
  }

  /// The tone of a deal's status.
  static DsTone dealTone(ComDeal deal) => switch (deal.status) {
        ComDealStatus.awaitingPayment => DsTone.warning,
        ComDealStatus.agreed => DsTone.info,
        ComDealStatus.paid => DsTone.brand,
        ComDealStatus.settled => DsTone.success,
        _ => DsTone.neutral,
      };

  /// [n] without needless decimals ("12", "12.5").
  static String plain(num n) {
    if (n == n.roundToDouble()) return n.round().toString();
    // 12.001 rounds to "12.00": no dot is left behind ("12", never "12.").
    return n.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  }

  // ---------------------------------------------------------------------------
  // Documents (spec 2.7, 3.5; design D10)
  // ---------------------------------------------------------------------------

  /// The uploads of [uploads] whose document is one of the Commodities
  /// document types [typeIds] (the record also holds carpool's and others').
  static Map<String, CpDocUpload> commoditiesUploads(Map<String, CpDocUpload> uploads, Iterable<String> typeIds) {
    final Set<String> ids = typeIds.toSet();
    return {
      for (final MapEntry<String, CpDocUpload> e in uploads.entries)
        if (ids.contains(e.key)) e.key: e.value,
    };
  }

  /// Where the documents stand: [flag] (`users.commoditiesDocumentVerify`)
  /// true -> approved; false with a refused Commodities upload -> refused;
  /// false with a Commodities upload -> checking; missing, or false with no
  /// Commodities upload -> needed. Only uploads of the Commodities types
  /// [typeIds] count.
  static ComDocState docState(bool? flag, Map<String, CpDocUpload> uploads, Iterable<String> typeIds) {
    if (flag == true) return ComDocState.approved;
    if (flag == null) return ComDocState.needed;
    final Iterable<CpDocUpload> mine = commoditiesUploads(uploads, typeIds).values.where((u) => CpRules.docState(u) != 'missing');
    if (mine.any((u) => u.rejected)) return ComDocState.refused;
    if (mine.isNotEmpty) return ComDocState.checking;
    return ComDocState.needed;
  }

  /// The sentence of a documents' state.
  static String docStateKey(ComDocState s) => switch (s) {
        ComDocState.needed => docsNeededKey,
        ComDocState.checking => docsCheckingKey,
        ComDocState.refused => docsRefusedKey,
        ComDocState.approved => docsApprovedKey,
      };

  /// The tone of a documents' state.
  static DsTone docStateTone(ComDocState s) => switch (s) {
        ComDocState.needed => DsTone.warning,
        ComDocState.checking => DsTone.info,
        ComDocState.refused => DsTone.danger,
        ComDocState.approved => DsTone.success,
      };

  /// The file extension of a photo at [path] ('.jpg' for none), or null when
  /// it is not a JPG, PNG or WEBP (spec 3.5).
  static String? photoExtension(String path) {
    final String name = path.split(RegExp(r'[/\\]')).last.toLowerCase();
    final int dot = name.lastIndexOf('.');
    if (dot < 0) return '.jpg';
    final String ext = name.substring(dot);
    if (!photoExtensions.contains(ext)) return null;
    return ext == '.jpeg' ? '.jpg' : ext;
  }

  /// The Storage content type of [extension] ('.jpg', '.png', '.webp').
  static String contentType(String extension) => switch (extension) {
        '.png' => 'image/png',
        '.webp' => 'image/webp',
        _ => 'image/jpeg',
      };
}

/// The website's Commodities pages (spec 3.6; design D1). The app writes
/// nothing of a post, an interest or a deal: these pages do, signed in with
/// the app's account.
abstract final class ComWebsite {
  static const String siteBase = 'https://spideli.com';

  /// The tabs of My Commodities on the website.
  static const List<String> tabs = ['posts', 'interests', 'deals'];

  /// [base] without its trailing slashes ([siteBase] when empty).
  static String _root(String base) {
    final String b = base.trim().replaceFirst(RegExp(r'/+$'), '');
    return b.isEmpty ? siteBase : b;
  }

  static String _id(String id) => Uri.encodeComponent(id.trim());

  static Uri _page(String base, String path, [Map<String, String> query = const {}]) {
    final Uri u = Uri.parse('${_root(base)}$path');
    return query.isEmpty ? u : u.replace(queryParameters: query);
  }

  /// A post's page, where "I'm interested" is sent.
  static Uri itemPage(String itemId, {String base = siteBase}) => _page(base, '/commodities/item/${_id(itemId)}');

  /// Posting an offer or a need in the Commodities section [sectionId].
  static Uri postPage({String? sectionId, String base = siteBase}) =>
      _page(base, '/commodities/post', {if ((sectionId ?? '').trim().isNotEmpty) 'sectionId': sectionId!.trim()});

  /// Editing the post [itemId]; [extend] proposes a new "Valid until".
  static Uri editPage(String itemId, {bool extend = false, String base = siteBase}) =>
      _page(base, '/commodities/post/${_id(itemId)}/edit', {if (extend) 'extend': '1'});

  /// My Commodities on the website, on [tab] (posts, interests, deals;
  /// anything else: none), withdrawing the post [withdraw] when set.
  static Uri myPage({String? tab, String? withdraw, String base = siteBase}) => _page(base, '/my-commodities', {
        if (tabs.contains(tab)) 'tab': tab!,
        if ((withdraw ?? '').trim().isNotEmpty) 'withdraw': withdraw!.trim(),
      });

  /// Paying the deal [dealId] (wallet or the region's gateways).
  static Uri dealPayPage(String dealId, {String base = siteBase}) => _page(base, '/commodities/deal/${_id(dealId)}/pay');

  /// Account verification on the website (the app sends the documents
  /// itself, spec 3.5).
  static Uri documentsPage({String base = siteBase}) => _page(base, '/commodities/documents');
}

/// A Commodities line of the wallet history (spec 2.8: the website and the
/// admin write them): the buyer's payment `com_{dealId}_b`, the seller's sale
/// `com_{dealId}_s`, a refund `refund_com_{dealId}`, or a line whose
/// `serviceType` is Commodities or whose `order_id` is a deal (`cmdd_…`, as
/// the rules' comWalletLine). Its order id is never an order: a tap opens My
/// deals on the deal, which lists only the customer's own deals (23 Dec 2026:
/// the line opened nothing).
abstract final class ComWalletLine {
  static final RegExp _lineId = RegExp(r'^(?:refund_com_(.+)|com_(.+)_[bs])$');

  static bool isCommodities(WalletTransactionModel l) =>
      (l.serviceType ?? '').trim().toLowerCase() == commoditiesFlag || _lineId.hasMatch((l.id ?? '').trim()) || (l.orderId ?? '').trim().startsWith('cmdd_');

  /// The deal the line is about, from its order id or its own id; null when
  /// neither names one.
  static String? dealId(WalletTransactionModel l) {
    final String order = (l.orderId ?? '').trim();
    final RegExpMatch? m = _lineId.firstMatch((l.id ?? '').trim());
    final String id = order.startsWith('cmdd_') ? order : (m?[1] ?? m?[2] ?? '');
    final bool docId = id.isNotEmpty && !id.contains('/') && id != '.' && id != '..' && !(id.startsWith('__') && id.endsWith('__'));
    return docId ? id : null;
  }
}
