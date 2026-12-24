import 'package:customer/models/advertisement_model.dart';

/// Client point #113 (.qa/specs/APP-SPEC-113-ADVERT-PAYMENT.md 3.5, Q1;
/// the coordinator's decision of 23 Dec 2026): the adverts customers see,
/// as the website shows them. Only approved, paid (`paymentStatus == true`,
/// set by the website's server or by the admin), not paused, within their
/// dates; ranked by the admin's priority "1", "2", "3", then "N/A" or none,
/// in the order they came otherwise.
///
/// The query reads only `status == approved` and `paymentStatus == true`
/// (equality filters: no composite index to deploy) and this does the rest:
/// an `orderBy('priority')` query never returned an advert without a
/// priority.
abstract final class AdvertDisplay {
  static const String approved = 'approved';

  /// Whether [ad] shows to customers at [now].
  static bool shows(AdvertisementModel ad, DateTime now) {
    final DateTime? start = ad.startDate?.toDate();
    final DateTime? end = ad.endDate?.toDate();
    return ad.status == approved && ad.paymentStatus == true && ad.isPaused != true && start != null && end != null && !start.isAfter(now) && end.isAfter(now);
  }

  /// "1" first, then "2", "3", then anything else ("N/A", none).
  static int rank(String? priority) => switch ((priority ?? '').trim()) {
        '1' => 1,
        '2' => 2,
        '3' => 3,
        _ => 4,
      };

  /// The adverts of [ads] that show at [now], by priority; adverts of the
  /// same priority keep their order.
  static List<AdvertisementModel> shown(Iterable<AdvertisementModel> ads, DateTime now) {
    final List<AdvertisementModel> list = ads.where((a) => shows(a, now)).toList();
    final List<int> at = List<int>.generate(list.length, (i) => i);
    at.sort((a, b) {
      final int byRank = rank(list[a].priority).compareTo(rank(list[b].priority));
      return byRank != 0 ? byRank : a.compareTo(b);
    });
    return [for (final int i in at) list[i]];
  }
}
