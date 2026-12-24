/// The Bottom positions of a banner, as the admin panel saves them in
/// `banner_items.position`. Older banners hold the plain [bottom].
abstract final class BottomBannerPosition {
  static const String bottom = 'bottom';
  static const String up = 'bottom_up';
  static const String left = 'bottom_left';
  static const String right = 'bottom_right';
  static const String down = 'bottom_down';

  static const List<String> all = [up, left, right, bottom, down];
}

/// `banner_items.set_order`, also saved as text; a banner without one comes last.
num bannerOrder(Object? setOrder) => num.tryParse('$setOrder') ?? double.infinity;

/// Every place a banner shows (client point 82, APP-SPEC-F82-BANNER-SEVERAL-
/// POSITIONS): the admin's ticks in `banner_items.positions`, e.g. ["top",
/// "bottom_up"]. A banner saved before them has only `position`, which counts
/// as [position]; one with neither counts as ["top"]. Trimmed, in lower case,
/// each place once, in the admin's order.
List<String> bannerPositionsOf(Map<dynamic, dynamic>? json) {
  List<String> clean(Iterable<Object?> values) => {
    for (final Object? v in values)
      if (v is String && v.trim().isNotEmpty) v.trim().toLowerCase(),
  }.toList();
  final Object? listed = json?['positions'];
  final List<String> positions = listed is List ? clean(listed) : const [];
  if (positions.isNotEmpty) return positions;
  final List<String> single = clean([json?['position']]);
  return single.isNotEmpty ? single : const ['top'];
}

class BannerModel {
  String? id;
  int? setOrder;

  /// `banner_items.position`: the first of [positions], kept for older apps.
  String? position;

  /// Every place the banner shows (client point 82, [bannerPositionsOf]).
  List<String> positions;
  String? sectionId;
  String? photo;
  String? title;
  String? redirect_type;
  String? redirect_id;
  bool? isPublish;

  /// The regions the banner is shown in; empty = every region (client point
  /// 82, `RegionService.isBannerShown`).
  List<String> regionIds;

  /// Whether a tap opens anything (client point 76, APP-SPEC-F76): a store,
  /// a product or an external link with its `redirect_id`. The admin's "No
  /// link" saves `redirect_type` "" and `redirect_id` ""; older banners have
  /// no `redirect_type`. Those, an unknown type or an empty id open nothing.
  bool get opensSomething =>
      const {'store', 'product', 'external_link'}.contains((redirect_type ?? '').trim()) && (redirect_id ?? '').trim().isNotEmpty;

  BannerModel({this.id, this.setOrder, this.position, List<String>? positions, this.redirect_type, this.redirect_id, this.sectionId, this.photo, this.title, this.isPublish, this.regionIds = const []})
    : positions = positions ?? bannerPositionsOf({'position': position});

  BannerModel.fromJson(Map<String, dynamic> json)
    : regionIds = json['regionIds'] is List ? (json['regionIds'] as List).map((e) => '$e').where((e) => e.isNotEmpty).toList() : const [],
      positions = bannerPositionsOf(json) {
    id = json['id'];
    position = json['position'];
    sectionId = json['sectionId'];
    // Also saved as text by the panel (F82: one read now holds every place of
    // the section, so one such banner must not stop the others).
    final num order = bannerOrder(json['set_order']);
    setOrder = order.isFinite ? order.toInt() : null;
    photo = json['photo'];
    title = json['title'];
    isPublish = json['is_publish'];
    redirect_type = json['redirect_type'];
    redirect_id = json['redirect_id'];
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['id'] = id;
    data['position'] = position;
    data['positions'] = positions;
    data['sectionId'] = sectionId;
    data['set_order'] = setOrder;
    data['photo'] = photo;
    data['title'] = title;
    data['is_publish'] = isPublish;
    data['redirect_type'] = redirect_type;
    data['redirect_id'] = redirect_id;
    data['regionIds'] = regionIds;
    return data;
  }
}
