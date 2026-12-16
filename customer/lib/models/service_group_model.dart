import 'package:customer/utils/localized_name.dart';

/// A heading of the "More" services panel (spec 6.11 / 18.11), from the
/// admin-managed `service_groups` collection. The id is what
/// `sections.serviceGroup` stores; the name is what customers see and may be
/// changed by the client at any time, so it is never hardcoded in the app.
class ServiceGroupModel {
  String id;

  /// The English name (F62), HTML-decoded. Comparisons use it, never the
  /// shown name.
  String name;

  /// F62: `{en, fr}` from the admin; null on groups saved before F62.
  Map<String, String>? names;
  num order;
  bool publish;

  ServiceGroupModel({required this.id, required this.name, this.names, required this.order, required this.publish});

  factory ServiceGroupModel.fromJson(Map<String, dynamic> json, {required String docId}) {
    final dynamic rawOrder = json['order'];
    final dynamic rawName = json['name'];
    return ServiceGroupModel(
      id: (json['id']?.toString().isNotEmpty == true) ? json['id'].toString() : docId,
      name: _englishName(rawName),
      // An older shape kept the languages in `name` itself ({en: .., fr: ..}).
      names: LocalizedName.parse(json['names']) ?? LocalizedName.parse(rawName),
      order: rawOrder is num ? rawOrder : (num.tryParse(rawOrder?.toString() ?? '') ?? 0),
      // Only an explicit false hides a group.
      publish: json['publish'] != false,
    );
  }

  /// The heading to show, in the app's language (F62). Worked out when read,
  /// so it follows a change of language.
  String get displayName => LocalizedName.of(names, name);

  /// `name` is a plain string; a per-language map (`{en: .., fr: ..}`) is
  /// accepted too, and then its English entry is the name.
  static String _englishName(dynamic value) {
    if (value is Map) {
      final dynamic picked = value['en'] ?? (value.values.isNotEmpty ? value.values.first : null);
      return decodeHtmlEntities(picked?.toString() ?? '');
    }
    return decodeHtmlEntities(value?.toString() ?? '');
  }

  /// The panel saves names HTML-escaped ("Online Shopping &amp; Restaurant");
  /// shown as typed ([LocalizedName.decode]).
  static String decodeHtmlEntities(String text) => LocalizedName.decode(text);
}
