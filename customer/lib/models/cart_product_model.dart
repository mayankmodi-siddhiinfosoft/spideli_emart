import 'dart:convert';

import 'package:customer/models/product_model.dart' show ProductModel, WholesaleTier, parseWholesaleBool, parseWholesaleString;
import 'package:customer/models/tax_model.dart';
import 'package:customer/utils/wholesale_entitlement.dart';

class CartProductModel {
  String? id;
  String? categoryId;
  String? name;
  String? photo;
  String? price;
  String? discountPrice;
  String? vendorID;
  int? quantity;
  String? extrasPrice;
  List<dynamic>? extras;

  /// Add-ons with their OWN quantities (`addons` on the order line, `addons`
  /// column in the local cart), independent of [quantity]. Null on a legacy
  /// line, whose add-ons are the names in [extras] charged [extrasPrice] per
  /// product unit - see [addonsTotal].
  List<CartAddon>? addons;
  VariantInfo? variantInfo;
  List<TaxModel>? taxSetting;

  /// Order line only (vendor_orders.products[]): true when [price] is the
  /// wholesale unit price actually charged; [wholesaleMinQty] is that tier's
  /// minQty. Same fields the Store app reads (vendor CartProductModel).
  bool? isWholesale;
  String? wholesaleMinQty;

  /// Cart only (local sqflite column `line_meta`, never written to Firestore):
  /// the product's wholesale tiers / sale type / fulfilment captured when the
  /// line was added, so the cart can reprice when the quantity changes.
  CartLineMeta? lineMeta;

  CartProductModel({
    this.id,
    this.categoryId,
    this.name,
    this.photo,
    this.price,
    this.discountPrice,
    this.vendorID,
    this.quantity,
    this.extrasPrice,
    this.variantInfo,
    this.extras,
    this.addons,
    this.taxSetting,
    this.isWholesale,
    this.wholesaleMinQty,
    this.lineMeta,
  });

  CartProductModel.fromJson(Map<String, dynamic> json) {
    id = json['id'];
    categoryId = json['category_id'];
    name = json['name'];
    photo = json['photo'];
    price = json['price'] ?? "0.0";
    discountPrice = json['discountPrice'] ?? "0.0";
    vendorID = json['vendorID'];
    quantity = json['quantity'];
    extrasPrice = json['extras_price'];

    extras =
        json['extras'] == "null" || json['extras'] == null
            ? null
            : "String" == json['extras'].runtimeType.toString()
            ? List<dynamic>.from(jsonDecode(json['extras']))
            : List<dynamic>.from(json['extras']);
    addons = CartAddon.tryParseList(json['addons']);

    variantInfo =
        json['variant_info'] == "null" || json['variant_info'] == null
            ? null
            : "String" == json['variant_info'].runtimeType.toString()
            ? VariantInfo.fromJson(jsonDecode(json['variant_info']))
            : VariantInfo.fromJson(json['variant_info']);

    taxSetting =
        json['taxSetting'] == null
            ? []
            : json['taxSetting'] is String
            ? (jsonDecode(json['taxSetting']) as List).map((e) => TaxModel.fromJson(e)).toList()
            : json['taxSetting'] is List
            ? (json['taxSetting'] as List).map((e) => TaxModel.fromJson(e)).toList()
            : [];

    isWholesale = parseWholesaleBool(json['isWholesale']);
    wholesaleMinQty = parseWholesaleString(json['wholesaleMinQty']);
    lineMeta = CartLineMeta.tryParse(json['line_meta']);
  }

  /// Firestore order line.
  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['id'] = id;
    data['category_id'] = categoryId;
    data['name'] = name;
    data['photo'] = photo;
    data['price'] = price;
    data['discountPrice'] = discountPrice;
    data['vendorID'] = vendorID;
    data['quantity'] = quantity;
    // A line with [addons] still writes `extras` / `extras_price` the legacy
    // way, so a reader that predates [addons] (an older app install, the admin
    // panel) shows the same names and computes the same total.
    data['extras_price'] = addons == null ? extrasPrice : legacyExtrasPrice;
    data['extras'] = addons == null ? extras : addons!.map((e) => e.name).toList();
    if (addons != null) data['addons'] = addons!.map((e) => e.toJson()).toList();
    if (variantInfo != null) {
      data['variant_info'] = variantInfo?.toJson(); // Handle null value
    }
    // ✅ Convert List<Map> to String
    data['taxSetting'] = taxSetting == null ? [] : taxSetting!.map((e) => e.toJson()).toList();
    data['isWholesale'] = isWholesale ?? false;
    data['wholesaleMinQty'] = wholesaleMinQty ?? '';
    return data;
  }

  /// Local cart row (sqflite `cart_products` columns only).
  Map<String, dynamic> toDbJson() {
    final Map<String, dynamic> data = toJson()
      ..remove('isWholesale')
      ..remove('wholesaleMinQty');
    data['variant_info'] = jsonEncode(variantInfo);
    data['extras'] = jsonEncode(data['extras']);
    data['addons'] = addons == null ? null : jsonEncode(data['addons']);
    data['taxSetting'] = jsonEncode(taxSetting);
    data['line_meta'] = lineMeta == null ? null : jsonEncode(lineMeta!.toJson());
    return data;
  }

  static double _num(String? value) => double.tryParse(value ?? '') ?? 0;

  /// What this line's add-ons cost in all. With [addons] each one is charged
  /// at its own quantity and the product's [quantity] does not enter into it;
  /// a legacy line (no [addons]) is [extrasPrice] per product unit, as it
  /// always was - existing orders keep their totals.
  double get addonsTotal {
    if (addons != null) return addons!.fold(0.0, (sum, e) => sum + e.subtotal);
    return _num(extrasPrice) * (quantity ?? 0);
  }

  /// [addonsTotal] spread over the product units - the `extras_price` a
  /// legacy reader multiplies by `quantity`, so its total matches ours.
  String get legacyExtrasPrice {
    final int qty = quantity ?? 0;
    if (qty <= 0) return "0";
    return _plain(addonsTotal / qty);
  }

  /// The add-ons to list for this line: each with its own quantity, or - on a
  /// legacy line - every name once per product unit, priced as a group by
  /// [addonsTotal].
  List<CartAddon> get addonLines {
    if (addons != null) return addons!;
    return (extras ?? const [])
        .map((e) => e.toString().replaceAll('"', '').trim())
        .where((e) => e.isNotEmpty)
        .map((e) => CartAddon(name: e, price: '', quantity: quantity ?? 0))
        .toList();
  }

  /// True when the line carries its own per-add-on quantities and prices.
  bool get hasAddonQuantities => addons != null;

  /// Unit price actually charged on a stored ORDER line: the wholesale price
  /// when [isWholesale] (never re-derived), else discountPrice when set, else
  /// price - the Store app's `unitPrice`.
  double get unitPrice {
    final double linePrice = _num(price);
    if (isWholesale == true) return linePrice;
    final double lineDiscount = _num(discountPrice);
    return lineDiscount > 0 ? lineDiscount : linePrice;
  }

  /// Retail unit price of a CART line: discountPrice when set and lower than
  /// price, else price.
  double get retailUnitPrice {
    final double linePrice = _num(price);
    final double lineDiscount = _num(discountPrice);
    if (lineDiscount > 0 && (linePrice <= 0 || lineDiscount < linePrice)) return lineDiscount;
    return linePrice;
  }

  /// Wholesale pricing of a CART line for its current [quantity] (spec 8.2):
  /// the highest tier whose minQty <= quantity, only when its price is lower
  /// than [retailUnitPrice] - the customer always pays the lower price.
  /// Each cart line (product or product variant) is priced on its own.
  LinePrice get linePrice => LinePrice.resolve(retail: retailUnitPrice, tiers: activeTiers, quantity: quantity ?? 0);

  /// The tiers this line may be priced at for the customer signed in NOW.
  ///
  /// [lineMeta] is a LOCAL snapshot (sqflite) taken when the line was added,
  /// so it can carry the tiers of an account that has since lost its approval,
  /// or of another account signed in on the same phone. Wholesale is for
  /// approved business accounts only (BUG-REPORT-01-APP.md section 4), so the
  /// session's entitlement is checked here on every read: no approval, no
  /// tier, at any quantity - the cart and the order line both charge retail.
  List<WholesaleTier> get activeTiers {
    final List<WholesaleTier> tiers = lineMeta?.tiers ?? const <WholesaleTier>[];
    if (tiers.isEmpty || !WholesaleEntitlement.mayBuyWholesale) return const <WholesaleTier>[];
    return tiers;
  }

  /// Unit price charged for this cart line right now.
  double get chargedUnitPrice => linePrice.unit;

  /// Minimum quantity for this line (wholesale-only products), else 1.
  int get minOrderQuantity {
    final int min = lineMeta?.minOrderQty ?? 1;
    return min < 1 ? 1 : min;
  }

  /// The order line to write: the charged unit price in [price] (and
  /// discountPrice "0" so any reader using "discountPrice when > 0, else
  /// price" gets the same figure), plus isWholesale / wholesaleMinQty.
  CartProductModel toOrderLine() {
    final LinePrice p = linePrice;
    final bool discountApplies = !p.isWholesale && _num(discountPrice) > 0 && _num(discountPrice) == p.unit;
    return CartProductModel(
      id: id,
      categoryId: categoryId,
      name: name,
      photo: photo,
      price: p.isWholesale ? _plain(p.unit) : price,
      discountPrice: p.isWholesale ? "0" : (discountApplies ? discountPrice : "0"),
      vendorID: vendorID,
      quantity: quantity,
      extrasPrice: extrasPrice,
      variantInfo: variantInfo,
      extras: extras,
      addons: addons?.map((e) => e.copy()).toList(),
      taxSetting: taxSetting,
      isWholesale: p.isWholesale,
      wholesaleMinQty: p.isWholesale ? p.minQty : '',
    );
  }

  static String _plain(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();
}

/// One add-on on a cart / order line, with its own [quantity] - ordered
/// independently of the product's quantity (2 eggs trays, 3 cold packs, 1
/// insulated bag).
class CartAddon {
  String name;

  /// Unit price charged, commission-inclusive (the same basis as the line's
  /// price).
  String price;
  int quantity;

  CartAddon({required this.name, required this.price, required this.quantity});

  double get unitPrice => double.tryParse(price) ?? 0;

  double get subtotal => unitPrice * quantity;

  CartAddon copy() => CartAddon(name: name, price: price, quantity: quantity);

  Map<String, dynamic> toJson() => {'name': name, 'price': price, 'quantity': quantity};

  static CartAddon? tryParse(dynamic raw) {
    if (raw is! Map) return null;
    final String name = (raw['name'] ?? '').toString();
    if (name.isEmpty) return null;
    final int quantity = raw['quantity'] is num ? (raw['quantity'] as num).toInt() : int.tryParse('${raw['quantity']}') ?? 0;
    if (quantity <= 0) return null;
    return CartAddon(name: name, price: (raw['price'] ?? '0').toString(), quantity: quantity);
  }

  /// Null when there is no list (a legacy line), so callers can tell "no
  /// add-ons" from "add-ons the old way".
  static List<CartAddon>? tryParseList(dynamic raw) {
    try {
      dynamic value = raw;
      if (value is String) {
        if (value.isEmpty || value == 'null') return null;
        value = jsonDecode(value);
      }
      if (value is! List) return null;
      return value.map(tryParse).whereType<CartAddon>().toList();
    } catch (_) {
      return null;
    }
  }
}

/// Price of one cart line at its quantity.
class LinePrice {
  final double unit;
  final bool isWholesale;
  final String minQty;

  const LinePrice({required this.unit, required this.isWholesale, required this.minQty});

  /// The HIGHEST tier where `quantity >= minQty` AND the tier is cheaper than
  /// [retail]; otherwise [retail] (WEB spec §10, `applyWholesalePrice()`).
  ///
  /// The cheaper-than-retail test is PER TIER, not a blanket skip: a discount
  /// can beat tier 1 while a deeper tier still applies. Walking the sorted
  /// list forwards and keeping the last match gives both rules in one pass -
  /// and never "take the highest tier reached, then clamp to retail", which
  /// would charge retail for a quantity that a lower tier prices below it.
  static LinePrice resolve({required double retail, required List<WholesaleTier> tiers, required int quantity}) {
    final List<WholesaleTier> sorted = tiers.where((t) => t.isUsable).toList()..sort((a, b) => a.minQtyValue.compareTo(b.minQtyValue));
    WholesaleTier? reached;
    for (final WholesaleTier tier in sorted) {
      if (tier.minQtyValue <= quantity && (retail <= 0 || tier.priceValue < retail)) reached = tier;
    }
    if (reached != null) return LinePrice(unit: reached.priceValue, isWholesale: true, minQty: reached.minQty);
    return LinePrice(unit: retail, isWholesale: false, minQty: '');
  }

  /// The next tier UP from [quantity] that would cost less than [currentUnit]
  /// (the price the customer pays now), or null when there is nothing better
  /// to offer - the step-up is suppressed rather than advertising a tier that
  /// is not actually cheaper.
  static WholesaleTier? nextTier({required List<WholesaleTier> tiers, required int quantity, required double currentUnit}) {
    final List<WholesaleTier> sorted = tiers.where((t) => t.isUsable).toList()..sort((a, b) => a.minQtyValue.compareTo(b.minQtyValue));
    for (final WholesaleTier tier in sorted) {
      if (tier.minQtyValue > quantity && (currentUnit <= 0 || tier.priceValue < currentUnit)) return tier;
    }
    return null;
  }
}

/// Product data a cart line needs to reprice itself (local cart only).
class CartLineMeta {
  /// Usable wholesale tiers for this line, commission-inclusive (the same
  /// basis as the line's price), the whole ladder SHIFTED to the variant's
  /// wholesale price when it carries one - it is tier one's price, not the
  /// variant's only price. Empty when wholesale does not apply to this
  /// customer (WEB spec §19: no approved business account, no tiers).
  List<WholesaleTier> tiers;

  /// Effective sale type of the product ("retail" | "wholesale" | "both").
  String saleType;

  /// Minimum order quantity (first tier's minQty for wholesale-only products).
  int minOrderQty;

  /// Effective fulfilment modes of the product (["delivery", "takeaway"]).
  List<String> fulfilment;

  CartLineMeta({required this.tiers, required this.saleType, required this.minOrderQty, required this.fulfilment});

  bool get isWholesaleOnly => saleType == ProductModel.saleTypeWholesale;

  Map<String, dynamic> toJson() => {'tiers': tiers.map((e) => e.toJson()).toList(), 'saleType': saleType, 'minOrderQty': minOrderQty, 'fulfilment': fulfilment};

  static CartLineMeta? tryParse(dynamic raw) {
    try {
      dynamic value = raw;
      if (value is String) {
        if (value.isEmpty || value == 'null') return null;
        value = jsonDecode(value);
      }
      if (value is! Map) return null;
      final Map<String, dynamic> json = Map<String, dynamic>.from(value);
      return CartLineMeta(
        tiers: WholesaleTier.parseList(json['tiers']),
        saleType: parseWholesaleString(json['saleType']).isEmpty ? ProductModel.saleTypeRetail : parseWholesaleString(json['saleType']),
        minOrderQty: int.tryParse(parseWholesaleString(json['minOrderQty'])) ?? 1,
        fulfilment: json['fulfilment'] is List ? List<String>.from((json['fulfilment'] as List).map((e) => e.toString())) : <String>[],
      );
    } catch (_) {
      return null;
    }
  }
}

class VariantInfo {
  String? variantId;
  String? variantPrice;
  String? variantSku;
  String? variantImage;
  Map<String, dynamic>? variantOptions;

  VariantInfo({this.variantId, this.variantPrice, this.variantSku, this.variantImage, this.variantOptions});

  VariantInfo.fromJson(Map<String, dynamic> json) {
    variantId = json['variant_id'] ?? '';
    variantPrice = json['variant_price'].toString();
    variantSku = json['variant_sku'] ?? '';
    variantImage = json['variant_image'] ?? '';
    variantOptions = json['variant_options'] ?? {};
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['variant_id'] = variantId;
    data['variant_price'] = variantPrice;
    data['variant_sku'] = variantSku;
    data['variant_image'] = variantImage;
    data['variant_options'] = variantOptions;
    return data;
  }
}
