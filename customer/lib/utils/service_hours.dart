import 'package:customer/models/provider_serivce_model.dart';

/// When an On Demand service takes bookings: on its `days` (English day
/// names, as the provider app writes them), from its `startTime` to its
/// `endTime` ("HH:mm", within one day: the provider app never lets the end
/// come before the start), both minutes included - the website's rule
/// (client point 85), so a service reads the same on both.
///
/// The details screen hides Book Now while a service is closed; the service
/// lists show the same, so a customer sees it before opening one.
abstract final class ServiceHours {
  static const List<String> _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

  /// Whether [service] is open at [now] (the phone's time, as on the
  /// website), to the minute. Hours that are missing or cannot be read count
  /// as closed, as they always have on the details screen; so does a service
  /// its provider no longer offers (opened from a favourite).
  static bool isOpenAt(ProviderServiceModel service, DateTime now) {
    if (!service.isOffered) return false;
    final String today = _weekdays[now.weekday - 1].toLowerCase();
    if (!service.days.any((day) => '$day'.trim().toLowerCase() == today)) return false;
    final Duration? start = _timeOfDay(service.startTime);
    final Duration? end = _timeOfDay(service.endTime);
    if (start == null || end == null) return false;
    final Duration minute = Duration(hours: now.hour, minutes: now.minute);
    return minute >= start && minute <= end;
  }

  /// "HH:mm" (or an older "h:mm AM") as a time of day; null when it cannot
  /// be read.
  static Duration? _timeOfDay(String? value) {
    final Match? match = RegExp(r'^(\d{1,2}):(\d{2})(?::\d{2})?\s*([AaPp][Mm])?$').firstMatch((value ?? '').trim());
    if (match == null) return null;
    int hour = int.parse(match.group(1)!);
    final int minute = int.parse(match.group(2)!);
    final String? half = match.group(3)?.toLowerCase();
    if (half != null) {
      if (hour < 1 || hour > 12) return null;
      hour = hour % 12 + (half == 'pm' ? 12 : 0);
    }
    if (hour > 23 || minute > 59) return null;
    return Duration(hours: hour, minutes: minute);
  }
}
