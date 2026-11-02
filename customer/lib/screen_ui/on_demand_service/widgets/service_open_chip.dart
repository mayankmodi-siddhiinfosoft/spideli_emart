import 'package:customer/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Whether an On Demand service is open now ([ServiceHours]): the same chip
/// on its list cards and on its details screen.
class ServiceOpenChip extends StatelessWidget {
  final bool isOpen;

  const ServiceOpenChip({super.key, required this.isOpen});

  @override
  Widget build(BuildContext context) {
    return DsStatusChip(label: isOpen ? 'Open'.tr : 'Closed'.tr, tone: isOpen ? DsTone.success : DsTone.danger, pulse: isOpen);
  }
}
