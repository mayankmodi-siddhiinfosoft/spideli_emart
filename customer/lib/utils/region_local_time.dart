import 'package:customer/utils/country_time_zones.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

/// The time in a region: regions keep no time zone, so it is the first time
/// zone of the region's `countryCode` (spec section 4.4; CM -> Africa/Douala,
/// IN -> Asia/Kolkata), as on the website. A region without a known country
/// uses the phone's own time.
abstract final class RegionLocalTime {
  static bool _loaded = false;

  /// The day (1 = Monday ... 7 = Sunday) and the minute of the day at [when]
  /// in the country [countryCode].
  static ({int weekday, int minuteOfDay}) of(String? countryCode, DateTime when) {
    final DateTime local = wallClock(countryCode, when);
    return (weekday: local.weekday, minuteOfDay: local.hour * 60 + local.minute);
  }

  /// [when] as a clock in the country [countryCode] shows it (its first time
  /// zone), as a plain local DateTime to format; the phone's own time for a
  /// country without a known zone.
  static DateTime wallClock(String? countryCode, DateTime when) {
    final String? zone = firstTimeZoneOfCountry[(countryCode ?? '').trim().toUpperCase()];
    if (zone != null) {
      try {
        if (!_loaded) {
          tz_data.initializeTimeZones();
          _loaded = true;
        }
        final tz.TZDateTime l = tz.TZDateTime.from(when, tz.getLocation(zone));
        return DateTime(l.year, l.month, l.day, l.hour, l.minute, l.second);
      } catch (_) {
        // An unknown zone name reads as the phone's time, below.
      }
    }
    return when.toLocal();
  }
}
