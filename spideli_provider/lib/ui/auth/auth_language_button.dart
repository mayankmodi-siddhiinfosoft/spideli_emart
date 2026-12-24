import 'dart:async';

import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/utils/language_choice.dart';
import 'package:spideliprovider/utils/language_offer.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// The language button of the sign-in screens (Login, Sign Up), at the top
/// end of the screen: a globe and the code of the language in use. A tap
/// lists the app's languages in a sheet, the one in use marked; a choice
/// applies at once, exactly as the language screen's (LanguageChoice), so it
/// stays after signing in and at the next start.
///
/// Reads nothing from the server, so it works signed out. Hidden when there is
/// no other language to choose. The same widget in the five apps.
class AuthLanguageButton extends StatelessWidget {
  /// Drawn on the brand colour (a gradient hero) rather than on the page.
  final bool onBrand;

  const AuthLanguageButton({super.key, this.onBrand = false});

  @override
  Widget build(BuildContext context) {
    final List<String> languages = LanguageChoice.offered();
    if (languages.length < 2) return const SizedBox.shrink();
    final String inUse = LanguageChoice.inUse;
    final c = context.dsColors;
    final t = context.dsText;
    final Color foreground = onBrand ? c.onBrand : c.textPrimary;
    // One node for screen readers: "App language, English, button"; the
    // InkWell's tap is its action.
    return Semantics(
      container: true,
      button: true,
      label: 'App language'.tr,
      value: LanguageOffer.nameOf(inUse),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: const ValueKey('auth-language-button'),
          customBorder: const StadiumBorder(),
          onTap: () => _choose(languages, inUse),
          child: ExcludeSemantics(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    color: onBrand ? c.onBrand.withValues(alpha: 0.16) : c.surface,
                    shape: StadiumBorder(side: BorderSide(color: onBrand ? c.onBrand.withValues(alpha: 0.4) : c.border)),
                  ),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(DsSpace.md, DsSpace.sm, DsSpace.sm, DsSpace.sm),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.language_rounded, size: 18, color: onBrand ? foreground : c.brandStrong),
                        const DsGap(DsSpace.xs),
                        Text(inUse.toUpperCase(), maxLines: 1, style: t.label.withColor(foreground)),
                        Icon(Icons.arrow_drop_down_rounded, size: 20, color: foreground),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Lists [languages] in a sheet; a row closes it and applies its language.
  static Future<void> _choose(List<String> languages, String inUse) {
    return DsBottomSheet.show<void>(
      title: 'App language'.tr,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final String slug in languages) _LanguageRow(slug: slug, selected: slug == inUse)],
      ),
    );
  }
}

/// One language of the sheet: its code, its name in itself, a check when in use.
class _LanguageRow extends StatelessWidget {
  final String slug;
  final bool selected;

  const _LanguageRow({required this.slug, required this.selected});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpace.sm),
      child: Semantics(
        container: true,
        button: true,
        selected: selected,
        inMutuallyExclusiveGroup: true,
        label: LanguageOffer.nameOf(slug),
        child: Material(
          color: selected ? c.brandSoft : c.surface,
          shape: RoundedRectangleBorder(
            borderRadius: DsRadius.brMd,
            side: BorderSide(color: selected ? c.brandStrong : c.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('auth-language-$slug'),
            onTap: () {
              Navigator.of(context).pop();
              // Once this tap is over (a timer, as a tap on the language
              // screen): the whole app is rebuilt in the new language.
              if (slug != LanguageChoice.inUse) Timer.run(() => LanguageChoice.applySlug(slug));
            },
            child: ExcludeSemantics(
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg, vertical: DsSpace.sm),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(shape: BoxShape.circle, color: selected ? c.brand : c.surfaceAlt),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Padding(
                            padding: const EdgeInsets.all(DsSpace.xs),
                            child: Text(slug.toUpperCase(), style: t.labelSm.withColor(selected ? c.onBrand : c.textSecondary)),
                          ),
                        ),
                      ),
                      const DsGap(DsSpace.md),
                      Expanded(child: Text(LanguageOffer.nameOf(slug), style: selected ? t.label.withColor(c.brandStrong) : t.bodyStrong.withColor(c.textPrimary))),
                      if (selected) ...[const DsGap(DsSpace.sm), Icon(Icons.check_circle_rounded, size: 22, color: c.brandStrong)],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
