import 'package:customer/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// "Myself" and "From contacts" above a person's name and phone: they fill
/// those two fields and nothing else (the parcel form's sender and receiver,
/// the cab's rider). "Myself" is left out when [onMyself] is null - the cab's
/// rider is someone else, and a guest has no profile to fill from.
class ContactFillButtons extends StatelessWidget {
  final VoidCallback? onMyself;
  final VoidCallback onFromContacts;

  const ContactFillButtons({super.key, this.onMyself, required this.onFromContacts});

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: DsSpace.sm,
      runSpacing: DsSpace.sm,
      children: [
        if (onMyself != null) DsButton.tonal(label: "Myself".tr, icon: Icons.person_outline_rounded, size: DsButtonSize.sm, onPressed: onMyself),
        DsButton.tonal(label: "From contacts".tr, icon: Icons.contacts_outlined, size: DsButtonSize.sm, onPressed: onFromContacts),
      ],
    );
  }
}
