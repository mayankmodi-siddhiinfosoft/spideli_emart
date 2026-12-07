import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;

// Spideli F5 (APP-SPEC-F5-EVENT-TICKETS section 2): an Event section's
// events, their ticket types, categories and organizers, as the admin panel
// writes them. Read tolerantly: a missing field takes its default, a number
// may arrive as text, a date as a Timestamp, a DateTime, milliseconds or
// ISO text. The customer never writes them. Unit tested in
// test/events_test.dart.

String _text(Object? value) => value == null ? '' : value.toString().trim();

/// A number as stored (a number or its text); [fallback] when it is neither.
num eventNum(Object? value, [num fallback = 0]) {
  if (value is num) return value;
  return num.tryParse(_text(value)) ?? fallback;
}

/// A whole number as stored; [fallback] when it is none.
int eventInt(Object? value, [int fallback = 0]) => eventNum(value, fallback).round();

/// A number that may be absent (`fromPrice`, `latitude`): null when it is.
num? _numOrNull(Object? value) {
  if (value is num) return value;
  final String t = _text(value);
  return t.isEmpty ? null : num.tryParse(t);
}

/// A switch that is on unless set off (`isActive != false`).
bool _notOff(Object? value) => value != false && value != 'false' && value != 0;

/// A switch that is off unless set on.
bool _on(Object? value) => value == true || value == 'true' || value == 1;

/// A date as stored: a Timestamp, a DateTime, milliseconds or ISO text.
DateTime? eventDate(Object? value) {
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
  if (value is Map) {
    // A Timestamp serialised by a server ({_seconds, _nanoseconds}).
    final Object? s = value['_seconds'] ?? value['seconds'];
    if (s is num) return DateTime.fromMillisecondsSinceEpoch((s * 1000).round());
  }
  final String t = _text(value);
  return t.isEmpty ? null : DateTime.tryParse(t);
}

/// One ticket type of an event (`events.ticketTypes.{typeId}`): Classic,
/// VIP, Premium... `price` in the event's currency, `quantity` tickets on
/// sale, `sold` tickets sold.
class EventTicketType {
  final String id;
  final String name;
  final num price;
  final int quantity;
  final int sold;
  final int order;

  /// `isActive != false`.
  final bool isActive;

  const EventTicketType({required this.id, required this.name, required this.price, required this.quantity, required this.sold, this.order = 0, this.isActive = true});

  factory EventTicketType.fromJson(Map<String, dynamic> json, {String? id}) => EventTicketType(
        id: (id ?? '').isNotEmpty ? id! : _text(json['id']),
        name: _text(json['name']),
        price: eventNum(json['price']),
        quantity: eventInt(json['quantity']),
        sold: eventInt(json['sold']),
        order: eventInt(json['order']),
        isActive: _notOff(json['isActive']),
      );

  /// Tickets still on sale: `quantity - sold`, never below 0.
  int get left => quantity - sold < 0 ? 0 : quantity - sold;
}

/// A PDF of an event (`events.documents[]`): its name and https link.
class EventDocument {
  final String name;
  final String url;

  const EventDocument({required this.name, required this.url});
}

/// `events/{eventId}` (spec 2.3).
class EventModel {
  /// `maxPerOrder` when it is not set (spec 2.3: 1-100, default 10).
  static const int defaultMaxPerOrder = 10;

  final String id;
  final String title;
  final String sectionId;
  final String regionId;

  /// e.g. "XAF": the ticket prices are in it.
  final String currency;

  /// IANA, e.g. "Africa/Douala": the dates were typed in this local time.
  final String timezone;
  final String categoryId;
  final String categoryName;
  final String organizerId;
  final String organizerName;
  final String image;
  final DateTime? startAt;
  final DateTime? endAt;
  final String venueName;
  final String venueAddress;
  final double? latitude;
  final double? longitude;
  final String description;
  final String program;
  final String accessInfo;
  final String practicalInfo;
  final String conditions;
  final List<EventDocument> documents;

  /// By `order`, then name.
  final List<EventTicketType> ticketTypes;
  final num? fromPrice;
  final int totalQuantity;
  final int ticketsSold;

  /// "active" (scheduled), "postponed" or "canceled".
  final String status;
  final String statusNote;
  final bool isPublished;
  final bool isFeatured;
  final int maxPerOrder;

  const EventModel({
    required this.id,
    this.title = '',
    this.sectionId = '',
    this.regionId = '',
    this.currency = '',
    this.timezone = '',
    this.categoryId = '',
    this.categoryName = '',
    this.organizerId = '',
    this.organizerName = '',
    this.image = '',
    this.startAt,
    this.endAt,
    this.venueName = '',
    this.venueAddress = '',
    this.latitude,
    this.longitude,
    this.description = '',
    this.program = '',
    this.accessInfo = '',
    this.practicalInfo = '',
    this.conditions = '',
    this.documents = const [],
    this.ticketTypes = const [],
    this.fromPrice,
    this.totalQuantity = 0,
    this.ticketsSold = 0,
    this.status = 'active',
    this.statusNote = '',
    this.isPublished = false,
    this.isFeatured = false,
    this.maxPerOrder = defaultMaxPerOrder,
  });

  /// [json] as stored; [id]: the document's id, which wins over the field.
  factory EventModel.fromJson(Map<String, dynamic> json, {String? id}) {
    final int max = eventInt(json['maxPerOrder'], defaultMaxPerOrder);
    final String status = _text(json['status']).toLowerCase();
    return EventModel(
      id: (id ?? '').isNotEmpty ? id! : _text(json['id']),
      title: _text(json['title']),
      sectionId: _text(json['sectionId']),
      regionId: _text(json['regionId']),
      currency: _text(json['currency']).toUpperCase(),
      timezone: _text(json['timezone']),
      categoryId: _text(json['categoryId']),
      categoryName: _text(json['categoryName']),
      organizerId: _text(json['organizerId']),
      organizerName: _text(json['organizerName']),
      image: _text(json['image']),
      startAt: eventDate(json['startAt']),
      endAt: eventDate(json['endAt']),
      venueName: _text(json['venueName']),
      venueAddress: _text(json['venueAddress']),
      latitude: _numOrNull(json['latitude'])?.toDouble(),
      longitude: _numOrNull(json['longitude'])?.toDouble(),
      // Plain text: the line breaks are kept (only the ends are trimmed).
      description: _text(json['description']),
      program: _text(json['program']),
      accessInfo: _text(json['accessInfo']),
      practicalInfo: _text(json['practicalInfo']),
      conditions: _text(json['conditions']),
      documents: documentsOf(json['documents']),
      ticketTypes: ticketTypesOf(json['ticketTypes']),
      fromPrice: _numOrNull(json['fromPrice']),
      totalQuantity: eventInt(json['totalQuantity']),
      ticketsSold: eventInt(json['ticketsSold']),
      status: status.isEmpty ? 'active' : status,
      statusNote: _text(json['statusNote']),
      isPublished: _on(json['isPublished']),
      isFeatured: _on(json['isFeatured']),
      // 1-100 (spec 2.3); anything else reads as the default.
      maxPerOrder: max < 1 || max > 100 ? defaultMaxPerOrder : max,
    );
  }

  /// `ticketTypes`: a map {typeId: {...}} (spec 2.3), or a list of maps (an
  /// older or hand-made document). Ordered by `order`, then name.
  static List<EventTicketType> ticketTypesOf(Object? value) {
    final List<EventTicketType> out = [];
    if (value is Map) {
      value.forEach((key, v) {
        if (v is Map) out.add(EventTicketType.fromJson(Map<String, dynamic>.from(v), id: _text(v['id']).isNotEmpty ? _text(v['id']) : _text(key)));
      });
    } else if (value is List) {
      for (final Object? v in value) {
        if (v is Map) out.add(EventTicketType.fromJson(Map<String, dynamic>.from(v)));
      }
    }
    out.removeWhere((t) => t.id.isEmpty);
    out.sort((a, b) {
      final int byOrder = a.order.compareTo(b.order);
      return byOrder != 0 ? byOrder : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return out;
  }

  /// `documents`: [{name, url}], https links only (spec 2.3), up to 10.
  static List<EventDocument> documentsOf(Object? value) {
    if (value is! List) return const [];
    final List<EventDocument> out = [];
    for (final Object? v in value) {
      if (v is! Map) continue;
      final String url = _text(v['url']);
      if (!url.startsWith('https://')) continue;
      out.add(EventDocument(name: _text(v['name']), url: url));
    }
    return out.take(10).toList();
  }

  /// The type [typeId], or null.
  EventTicketType? type(String typeId) {
    for (final EventTicketType t in ticketTypes) {
      if (t.id == typeId) return t;
    }
    return null;
  }

  bool get hasLocation => latitude != null && longitude != null && !(latitude == 0 && longitude == 0);
}

/// `event_categories/{id}` (spec 2.2): concert, show, sport, conference...
class EventCategory {
  final String id;
  final String title;
  final String description;
  final String photo;
  final int order;
  final bool isActive;

  const EventCategory({required this.id, this.title = '', this.description = '', this.photo = '', this.order = 0, this.isActive = true});

  factory EventCategory.fromJson(Map<String, dynamic> json, {String? id}) => EventCategory(
        id: (id ?? '').isNotEmpty ? id! : _text(json['id']),
        title: _text(json['title']),
        description: _text(json['description']),
        photo: _text(json['photo']),
        order: eventInt(json['order']),
        isActive: _notOff(json['isActive']),
      );

  /// By `order`, then title (spec 3.1).
  static int byOrder(EventCategory a, EventCategory b) {
    final int byOrder = a.order.compareTo(b.order);
    return byOrder != 0 ? byOrder : a.title.toLowerCase().compareTo(b.title.toLowerCase());
  }
}

/// `event_organizers/{id}` (spec 2.2).
class EventOrganizer {
  final String id;
  final String name;
  final String logo;
  final String description;
  final String phone;
  final String email;
  final String website;
  final bool isActive;

  const EventOrganizer({required this.id, this.name = '', this.logo = '', this.description = '', this.phone = '', this.email = '', this.website = '', this.isActive = true});

  factory EventOrganizer.fromJson(Map<String, dynamic> json, {String? id}) => EventOrganizer(
        id: (id ?? '').isNotEmpty ? id! : _text(json['id']),
        name: _text(json['name']),
        logo: _text(json['logo']),
        description: _text(json['description']),
        phone: _text(json['phone']).isNotEmpty ? _text(json['phone']) : '${_text(json['countryCode'])} ${_text(json['phoneNumber'])}'.trim(),
        email: _text(json['email']),
        website: _text(json['website']),
        isActive: _notOff(json['isActive']),
      );
}
