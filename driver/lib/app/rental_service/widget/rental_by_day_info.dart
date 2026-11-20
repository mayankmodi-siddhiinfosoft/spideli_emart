import 'package:driver/constant/constant.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/utils/rental_by_day.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// A rental booked by the day on a rental card (client point 112): "By the
/// day", the number of days and the return date, and the customer's note on
/// any booking, all as plain text. Nothing at all for an hourly booking
/// without a note, so its card looks exactly as before.
class RentalByDayInfo extends StatelessWidget {
  final RentalByDay info;

  /// Tone of the values (the job card's are brand).
  final DsTone? valueTone;

  /// Lines of the note on a list row; null shows all of it.
  final int? noteMaxLines;

  const RentalByDayInfo({super.key, required this.info, this.valueTone, this.noteMaxLines});

  @override
  Widget build(BuildContext context) {
    if (info.isEmpty) return const SizedBox.shrink();
    final t = context.dsText;
    Widget line(String label, String value) => DsInfoRow(label: label, value: value, valueTone: valueTone);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (info.isDaily) line("Rental type".tr, "By the day".tr),
        if (info.days != null) line("Number of days".tr, '${info.days}'),
        if (info.returnAt != null) line("Return date".tr, Constant.timestampToDateTime(info.returnAt!)),
        if (info.note != null) ...[
          const DsGap(DsSpace.xs),
          Text("Customer note".tr, style: t.caption),
          const DsGap(DsSpace.xxs),
          Text(
            info.note!,
            maxLines: noteMaxLines,
            overflow: noteMaxLines == null ? null : TextOverflow.ellipsis,
            style: t.body,
          ),
        ],
      ],
    );
  }
}
