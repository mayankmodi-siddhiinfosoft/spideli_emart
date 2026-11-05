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
    final String? zone = firstTimeZoneOfCountry[(countryCode ?? '').trim().toUpperCase()];
    if (zone != null) {
      try {
        if (!_loaded) {
          tz_data.initializeTimeZones();
          _loaded = true;
        }
        final tz.TZDateTime local = tz.TZDateTime.from(when, tz.getLocation(zone));
        return (weekday: local.weekday, minuteOfDay: local.hour * 60 + local.minute);
      } catch (_) {
        // An unknown zone name reads as the phone's time, below.
      }
    }
    final DateTime local = when.toLocal();
    return (weekday: local.weekday, minuteOfDay: local.hour * 60 + local.minute);
  }
}
