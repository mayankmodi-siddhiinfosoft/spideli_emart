import 'dart:convert';

import 'package:vendor/models/product_model.dart' show parseWholesaleBool, parseWholesaleString;
import 'package:vendor/models/tax_model.dart';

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

  /// Add-ons with their OWN quantities (`addons`), independent of [quantity].
  /// Null on a legacy line, whose add-ons are the names in [extras] charged
  /// [extrasPrice] per product unit - see [addonsTotal]. Must round-trip:
  /// this app rewrites the products array from this model.
  List<CartAddon>? addons;
  VariantInfo? variantInfo;
  List<TaxModel>? taxSetting;

  /// Written by the customer app / POS: true when [price] is the wholesale
  /// unit price actually charged (line quantity reached [wholesaleMinQty]).
  /// Must round-trip: accepting an order rewrites the products array from
  /// this model.
  bool? isWholesale;
  String? wholesaleMinQty;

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

    extras = json['extras'] == "null" || json['extras'] == null
        ? null
        : "String" == json['extras'].runtimeType.toString()
        ? List<dynamic>.from(jsonDecode(json['extras']))
        : List<dynamic>.from(json['extras']);

    addons = CartAddon.tryParseList(json['addons']);

    variantInfo = json['variant_info'] == "null" || json['variant_info'] == null
        ? null
        : "String" == json['variant_info'].runtimeType.toString()
        ? VariantInfo.fromJson(jsonDecode(json['variant_info']))
        : VariantInfo.fromJson(json['variant_info']);

    taxSetting = json['taxSetting'] == null
        ? []
        : json['taxSetting'] is String
        ? (jsonDecode(json['taxSetting']) as List).map((e) => TaxModel.fromJson(e)).toList()
        : json['taxSetting'] is List
        ? (json['taxSetting'] as List).map((e) => TaxModel.fromJson(e)).toList()
        : [];

    isWholesale = parseWholesaleBool(json['isWholesale']);
    wholesaleMinQty = parseWholesaleString(json['wholesaleMinQty']);
  }

  /// Unit price actually charged on this line. For a wholesale line the
  /// stored [price] is the wholesale price charged, so it is used as-is and
  /// never re-derived; otherwise the legacy rule applies (discountPrice when
  /// set, else price).
  double get unitPrice {
    final double linePrice = double.tryParse(price.toString()) ?? 0;
    if (isWholesale == true) return linePrice;
    final double lineDiscount = double.tryParse(discountPrice.toString()) ?? 0;
    return lineDiscount > 0 ? lineDiscount : linePrice;
  }

  /// What this line's add-ons cost in all. With [addons] each one is charged
  /// at its own quantity and the product's [quantity] does not enter into it;
  /// a legacy line (no [addons]) is [extrasPrice] per product unit, as it
  /// always was - existing orders keep their totals.
  double get addonsTotal {
    if (addons != null) return addons!.fold(0.0, (sum, e) => sum + e.subtotal);
    return (double.tryParse(extrasPrice.toString()) ?? 0) * (quantity ?? 0);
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
    data['extras_price'] = extrasPrice;
    data['extras'] = extras;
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
}

/// One add-on on an order line, with its own [quantity] - ordered
/// independently of the product's quantity (written by the customer app as
/// `addons` on each `products[]` line).
class CartAddon {
  String name;

  /// Unit price charged, commission-inclusive (the same basis as the line's
  /// price).
  String price;
  int quantity;

  CartAddon({required this.name, required this.price, required this.quantity});

  double get unitPrice => double.tryParse(price) ?? 0;

  double get subtotal => unitPrice * quantity;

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

class VariantInfo {
  String? variantId;
  String? variantPrice;
  String? variantSku;
  String? variantImage;
  Map<String, dynamic>? variantOptions;

  VariantInfo({this.variantId, this.variantPrice, this.variantSku, this.variantImage, this.variantOptions});

  VariantInfo.fromJson(Map<String, dynamic> json) {
    variantId = json['variant_id'] ?? '';
    variantPrice = getString(json['variant_price'] ?? '');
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

String getString(dynamic value) {
  if (value == null) return '';
  return value.toString();
}
