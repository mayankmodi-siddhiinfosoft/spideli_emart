import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/phone_fill.dart';
import 'package:customer/utils/search_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:get/get.dart';

/// "From contacts": the phone's contacts in a list inside the app, to pick
/// one number from. Null when the customer backs out, has not allowed
/// contacts, or has none with a phone number.
///
/// In the app, not the phone's own picker: that is another app, and on a
/// phone short of memory Android stopped this one behind it - the pick then
/// came back to a restarted app and was lost, with the form. The contacts are
/// read on the phone while the list is open; nothing is saved or sent.
Future<PickedContact?> pickPhoneContact() async {
  final PermissionStatus status = await FlutterContacts.permissions.request(PermissionType.read);
  if (status == PermissionStatus.permanentlyDenied) {
    ShowToastDialog.showToast("Allow access to your contacts in your phone's settings".tr);
    return null;
  }
  if (status != PermissionStatus.granted && status != PermissionStatus.limited) {
    ShowToastDialog.showToast("Allow access to your contacts to pick one".tr);
    return null;
  }
  final List<PickedContact> entries;
  try {
    entries = contactEntries(await FlutterContacts.getAll(properties: {ContactProperty.phone}));
  } on PlatformException {
    ShowToastDialog.showToast("Could not open your contacts".tr);
    return null;
  }
  if (entries.isEmpty) {
    ShowToastDialog.showToast("No contacts with a phone number".tr);
    return null;
  }
  return DsBottomSheet.show<PickedContact>(title: "From contacts".tr, child: ContactListSheet(entries: entries));
}

/// One row per phone number (a contact with two numbers is two rows), by
/// name; the same number twice under one name is listed once.
List<PickedContact> contactEntries(Iterable<Contact> contacts) {
  final Set<String> seen = <String>{};
  final List<PickedContact> entries = <PickedContact>[];
  for (final Contact contact in contacts) {
    final String name = (contact.displayName ?? '').trim();
    for (final Phone phone in contact.phones) {
      final String number = phone.number.trim();
      final String digits = number.replaceAll(RegExp(r'[^\d+]'), '');
      if (digits.isEmpty || !seen.add('$name|$digits')) continue;
      entries.add(PickedContact(name: name, phone: number));
    }
  }
  entries.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return entries;
}

/// Whether [entry] matches what was typed: part of the name, or digits of
/// the number.
bool contactMatches(PickedContact entry, String query) {
  final String q = SearchText.fold(query);
  if (q.isEmpty) return true;
  // F87: case and accents ignored.
  if (SearchText.fold(entry.name).contains(q)) return true;
  final String digits = q.replaceAll(RegExp(r'\D'), '');
  return digits.isNotEmpty && entry.phone.replaceAll(RegExp(r'\D'), '').contains(digits);
}

/// The list: a search box over the contacts, one tap picks a number.
class ContactListSheet extends StatefulWidget {
  final List<PickedContact> entries;

  const ContactListSheet({super.key, required this.entries});

  @override
  State<ContactListSheet> createState() => _ContactListSheetState();
}

class _ContactListSheetState extends State<ContactListSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final List<PickedContact> shown = widget.entries.where((e) => contactMatches(e, _query)).toList();
    // A fixed height inside the sheet's scroll view, so the list itself is
    // built lazily - an address book can hold thousands of numbers.
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.6,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DsTextField(hint: "Search name or number".tr, prefixIcon: Icons.search_rounded, onChanged: (value) => setState(() => _query = value)),
          Expanded(
            child: shown.isEmpty
                ? Center(child: Text("No contact found".tr, style: t.bodySecondary))
                : ListView.separated(
                    itemCount: shown.length,
                    separatorBuilder: (context, index) => const DsDivider(spacing: 0),
                    itemBuilder: (context, index) {
                      final PickedContact entry = shown[index];
                      return DsPressable(
                        onTap: () => Navigator.of(context).pop(entry),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: DsSpace.md),
                          child: Row(
                            children: [
                              Icon(Icons.person_outline_rounded, color: c.iconDefault),
                              const DsGap(DsSpace.md),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(entry.name.isEmpty ? entry.phone : entry.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyStrong),
                                    if (entry.name.isNotEmpty) Text(entry.phone, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption.tabular),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
