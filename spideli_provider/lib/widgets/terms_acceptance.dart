import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// "I accept the Terms and Conditions and the Privacy Policy" on registration
/// (client point 103). It must be ticked, its links open this app's documents,
/// and the acceptance is saved on the user as `termsAcceptedAt`.
abstract final class TermsAcceptance {
  static const String sentence = 'I accept the @terms and the @privacy';
  static const String terms = 'Terms and Conditions';
  static const String privacy = 'Privacy Policy';
  static const String required = 'Please accept the Terms and Conditions and the Privacy Policy.';

  /// [translated] cut around its two links, so each language keeps its own
  /// word order: the links are `@terms` and `@privacy`, the rest is plain text.
  static List<String> parts(String translated) {
    final List<String> parts = [];
    translated.splitMapJoin(
      RegExp(r'@terms|@privacy'),
      onMatch: (match) {
        parts.add(match.group(0)!);
        return '';
      },
      onNonMatch: (text) {
        if (text.isNotEmpty) parts.add(text);
        return '';
      },
    );
    return parts;
  }
}

/// The checkbox and its sentence. A tap on the sentence ticks it, a tap on a
/// link opens that document.
class TermsAcceptanceBox extends StatefulWidget {
  const TermsAcceptanceBox({super.key, required this.accepted, required this.onChanged, required this.onOpenTerms, required this.onOpenPrivacy});

  final bool accepted;
  final ValueChanged<bool> onChanged;
  final VoidCallback onOpenTerms;
  final VoidCallback onOpenPrivacy;

  @override
  State<TermsAcceptanceBox> createState() => _TermsAcceptanceBoxState();
}

class _TermsAcceptanceBoxState extends State<TermsAcceptanceBox> {
  late final TapGestureRecognizer _terms = TapGestureRecognizer()..onTap = () => widget.onOpenTerms();
  late final TapGestureRecognizer _privacy = TapGestureRecognizer()..onTap = () => widget.onOpenPrivacy();

  @override
  void dispose() {
    _terms.dispose();
    _privacy.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 28,
          height: 28,
          child: Checkbox(value: widget.accepted, onChanged: (value) => widget.onChanged(value ?? false)),
        ),
        const DsGap(DsSpace.sm),
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => widget.onChanged(!widget.accepted),
            child: Padding(
              padding: const EdgeInsets.only(top: DsSpace.xs),
              child: Text.rich(
                TextSpan(
                  style: t.bodySm,
                  children: [
                    for (final String part in TermsAcceptance.parts(TermsAcceptance.sentence.tr))
                      if (part == '@terms')
                        TextSpan(text: TermsAcceptance.terms.tr, style: t.link, recognizer: _terms)
                      else if (part == '@privacy')
                        TextSpan(text: TermsAcceptance.privacy.tr, style: t.link, recognizer: _privacy)
                      else
                        TextSpan(text: part),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
