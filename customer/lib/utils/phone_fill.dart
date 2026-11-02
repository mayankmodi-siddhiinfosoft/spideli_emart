import 'package:country_code_picker/country_code_picker.dart' show codes;

/// A phone number as a mobile field takes it: national digits, plus the
/// country when the number says which one it is.
///
/// Stored and contact numbers come in every shape. Phone sign-ups store
/// `phoneNumber` as `+237699…`, e-mail sign-ups as national digits, and a
/// contact can be `+237 6 99 12 34 56`, `00237 699…` or `699 12 34 56`. A
/// leading `+` (or `00`) and the country code are stripped, and that country
/// becomes the field's country; a number without one is taken as national
/// digits and the field keeps its country.
class PhoneFill {
  /// Digits only, without the country code.
  final String national;

  /// `+237`, when the number carried a country code (or the caller's hint
  /// applies). Null: leave the field's country as it is.
  final String? dialCode;

  /// `CM`, alongside [dialCode].
  final String? isoCode;

  const PhoneFill({required this.national, this.dialCode, this.isoCode});

  bool get isEmpty => national.isEmpty;

  /// Splits [raw]. [dialHint] / [isoHint] are the country the number most
  /// likely belongs to (the signed-in user's own `countryCode` /
  /// `countryISOCode`): an international number with that code is split on
  /// it first, and they are the country of a national number.
  static PhoneFill parse(String? raw, {String? dialHint, String? isoHint}) {
    String value = (raw ?? '').trim().replaceAll(RegExp(r'[^\d+]'), '');
    if (value.startsWith('00')) value = '+${value.substring(2)}';
    final bool international = value.startsWith('+');
    final String digits = value.replaceAll('+', '');
    final String hintDigits = (dialHint ?? '').replaceAll(RegExp(r'\D'), '');
    final String? hintIso = (isoHint ?? '').trim().isEmpty ? null : isoHint!.trim().toUpperCase();

    if (!international) {
      // National digits (e-mail sign-ups, most contacts): the hint is their
      // country when there is one.
      return PhoneFill(national: digits, dialCode: hintDigits.isEmpty ? null : '+$hintDigits', isoCode: hintDigits.isEmpty ? null : hintIso ?? _isoFor(hintDigits));
    }

    if (hintDigits.isNotEmpty && digits.startsWith(hintDigits) && digits.length > hintDigits.length) {
      return PhoneFill(national: digits.substring(hintDigits.length), dialCode: '+$hintDigits', isoCode: hintIso ?? _isoFor(hintDigits));
    }

    // The longest dial code the number starts with (+1 684 before +1).
    String? dial;
    for (final Map<String, String> country in codes) {
      final String code = (country['dial_code'] ?? '').replaceAll(RegExp(r'\D'), '');
      if (code.isEmpty || !digits.startsWith(code) || digits.length <= code.length) continue;
      if (dial == null || code.length > dial.length) dial = code;
    }
    if (dial == null) return PhoneFill(national: digits);
    return PhoneFill(national: digits.substring(dial.length), dialCode: '+$dial', isoCode: _isoFor(dial, prefer: hintIso));
  }

  /// The country for a dial code: [prefer] when it has that code (+1 is the
  /// US, Canada and more), else the first listed.
  static String? _isoFor(String dialDigits, {String? prefer}) {
    String? first;
    for (final Map<String, String> country in codes) {
      if ((country['dial_code'] ?? '').replaceAll(RegExp(r'\D'), '') != dialDigits) continue;
      final String? iso = country['code'];
      if (prefer != null && iso == prefer) return iso;
      first ??= iso;
    }
    return first;
  }
}

/// A contact the customer picked: their name and the one number chosen.
class PickedContact {
  final String name;
  final String phone;

  const PickedContact({required this.name, required this.phone});
}
