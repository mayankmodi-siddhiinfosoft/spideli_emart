/// Client point 72 (17 Dec 2026): the reward Refer a Friend shows.
///
/// The admin sets the referral reward per service (`sections/{id}`
/// `.referralAmount`, Sections > Referral amount). The Driver, Provider and
/// Worker apps pay it to the referrer on the friend's first completed order of
/// that service, read with num.tryParse: text such as "500 FCFA" pays 0, and
/// nothing is paid when the amount is 0 or less.
///
/// Opened from a service, the page shows that service's amount, as before.
/// Spideli Finance opens no service (FinanceSection), and neither does the
/// home menu bar's Profile before a service is opened: the page then shows
/// the rewards of the active services offered in the customer's regions,
/// Finance left out. When they all pay the same amount it shows that amount;
/// when they differ it shows "Up to" the highest; when none pays it shows 0.
/// The page used to read the open service with `!` and was an empty grey page
/// from Spideli Finance. Unit tested in test/referral_rules_test.dart.
library;

import 'dart:math' as math;

import 'package:customer/models/section_model.dart';
import 'package:customer/utils/finance_section.dart';
import 'package:customer/utils/region_service.dart';

/// The referral reward shown on Refer a Friend.
class ReferralReward {
  const ReferralReward(this.amount, {this.upTo = false});

  /// No service pays a referral reward.
  static const ReferralReward none = ReferralReward(0);

  /// The amount to show; 0 when nothing is paid.
  final num amount;

  /// The services pay different amounts and [amount] is the highest, shown
  /// with "Up to".
  final bool upTo;

  /// [section]'s reward as the apps that pay it read it (num.tryParse); an
  /// amount that is not a positive number is 0, and never throws.
  static num amountOf(SectionModel? section) {
    final num? amount = num.tryParse(section?.referralAmount ?? '');
    return amount != null && amount.isFinite && amount > 0 ? amount : 0;
  }

  /// The reward of [section], the service the page was opened from. Without
  /// one (or with Finance's own section), the rewards of [sections] that are
  /// active and offered in [customerRegions] (RegionService rule: no regions
  /// on either side means every region), Finance left out.
  static ReferralReward of({SectionModel? section, List<SectionModel> sections = const [], List<String> customerRegions = const []}) {
    if (section != null && !FinanceSection.isFinance(section)) return ReferralReward(amountOf(section));
    final Set<num> paid = {
      for (final SectionModel s in sections)
        if (s.isActive == true && !FinanceSection.isFinance(s) && RegionService.isAvailableInAnyRegion(s.regionIds, customerRegions) && amountOf(s) > 0) amountOf(s),
    };
    if (paid.isEmpty) return none;
    return ReferralReward(paid.reduce(math.max), upTo: paid.length > 1);
  }

  @override
  bool operator ==(Object other) => other is ReferralReward && other.amount == amount && other.upTo == upTo;

  @override
  int get hashCode => Object.hash(amount, upTo);

  @override
  String toString() => 'ReferralReward($amount, upTo: $upTo)';
}
