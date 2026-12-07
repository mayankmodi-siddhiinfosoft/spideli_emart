import 'package:intl/intl.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

/// Spideli F5 (event tickets): an event's dates were typed in the event's own
/// time zone (`events/{id}.timezone`, an IANA name such as "Africa/Douala"),
/// so a ticket shows them in that zone wherever the phone is. A zone the
/// database does not know (or none) reads in the phone's own time.
abstract final class EventTicketTime {
  static bool _loaded = false;

  /// The time zone database, loaded once.
  static void _ensureLoaded() {
    if (_loaded) return;
    tz_data.initializeTimeZones();
    _loaded = true;
  }

  /// The zone [name] when the database knows it, else null.
  static tz.Location? locationOf(String? name) {
    final String zone = (name ?? '').trim();
    if (zone.isEmpty) return null;
    try {
      _ensureLoaded();
      return tz.getLocation(zone);
    } catch (_) {
      return null;
    }
  }

  /// [when] as the clock reads it in [zone] (the phone's time when the zone
  /// is unknown). The result's year, month, day, hour and minute are the
  /// local ones, so `DateFormat` prints them as they are.
  static DateTime inZone(DateTime when, String? zone) {
    final tz.Location? location = locationOf(zone);
    if (location == null) return when.toLocal();
    return tz.TZDateTime.from(when, location);
  }

  /// "Thu 24 Dec 2026, 20:00" in [zone]; empty for no date.
  static String format(DateTime? when, String? zone, {String pattern = 'EEE d MMM yyyy, HH:mm'}) {
    if (when == null) return '';
    return DateFormat(pattern).format(inZone(when, zone));
  }

  /// The event's date and time: "Thu 24 Dec 2026, 20:00 - 23:30" when it ends
  /// the same day, "Thu 24 Dec 2026, 20:00 - Fri 25 Dec 2026, 02:00" when it
  /// ends another day, the start alone without an end.
  static String range(DateTime? start, DateTime? end, String? zone) {
    if (start == null) return '';
    final String from = format(start, zone);
    if (end == null || !end.isAfter(start)) return from;
    final DateTime a = inZone(start, zone);
    final DateTime b = inZone(end, zone);
    final bool sameDay = a.year == b.year && a.month == b.month && a.day == b.day;
    return sameDay ? '$from - ${DateFormat('HH:mm').format(b)}' : '$from - ${format(end, zone)}';
  }
}
