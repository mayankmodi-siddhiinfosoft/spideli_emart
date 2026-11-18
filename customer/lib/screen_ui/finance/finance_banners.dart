import 'package:customer/screen_ui/finance/fin_ds.dart' show FinSpace;
import 'package:customer/service/finance_banner_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_banner_rules.dart';
import 'package:customer/utils/network_image_widget.dart';
import 'package:flutter/material.dart';

/// The admin's banners on a Spideli Finance screen (client point F7), at one
/// of its three places, as on the other home screens: top and middle a
/// slider each; bottom Bottom Up, Bottom Left and Bottom Right side by side,
/// Bottom Down, then the plain Bottom. Several banners at one position slide.
/// A banner opens nothing. Takes no room when there is none.
class FinanceBannerArea extends StatefulWidget {
  final FinanceBannerScreen screen;
  final FinanceBannerPlace place;

  const FinanceBannerArea({super.key, required this.screen, required this.place});

  @override
  State<FinanceBannerArea> createState() => _FinanceBannerAreaState();
}

class _FinanceBannerAreaState extends State<FinanceBannerArea> {
  late final Stream<FinanceBannerLayout> _stream = FinanceBannerService.layout(widget.screen);

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<FinanceBannerLayout>(
      stream: _stream,
      // Shown at once when the area comes back into view (or the screen
      // opens again): never empty first, so nothing jumps.
      initialData: FinanceBannerService.last(widget.screen),
      builder: (context, snap) {
        final l = snap.data ?? FinanceBannerLayout.empty;
        if (!l.has(widget.place)) return const SizedBox.shrink();
        // As on the main home: a banner alone on its row 5:2, two side by
        // side 4:5 each.
        const double wide = 5 / 2, tall = 4 / 5;
        final bool pair = l.bottomLeft.isNotEmpty && l.bottomRight.isNotEmpty;
        final List<Widget> rows = switch (widget.place) {
          FinanceBannerPlace.top => [_Slider(l.top, key: const ValueKey('top'))],
          FinanceBannerPlace.middle => [_Slider(l.middle, key: const ValueKey('middle'))],
          FinanceBannerPlace.bottom => [
              if (l.bottomUp.isNotEmpty) _Slider(l.bottomUp, aspectRatio: wide, key: const ValueKey('bottom_up')),
              if (pair)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: _Slider(l.bottomLeft, aspectRatio: tall, key: const ValueKey('bottom_left'))),
                    const DsGap(DsSpace.md),
                    Expanded(child: _Slider(l.bottomRight, aspectRatio: tall, key: const ValueKey('bottom_right'))),
                  ],
                )
              else if (l.bottomLeft.isNotEmpty || l.bottomRight.isNotEmpty)
                _Slider(l.bottomLeft.isNotEmpty ? l.bottomLeft : l.bottomRight, aspectRatio: wide, key: const ValueKey('bottom_side')),
              if (l.bottomDown.isNotEmpty) _Slider(l.bottomDown, aspectRatio: wide, key: const ValueKey('bottom_down')),
              if (l.bottom.isNotEmpty) _Slider(l.bottom, aspectRatio: wide, key: const ValueKey('bottom')),
            ],
        };
        // Top and middle sit above the next card (the screens' blocks start
        // with no gap of their own); the bottom opens its own section.
        return Padding(
          padding: widget.place == FinanceBannerPlace.bottom ? const EdgeInsets.only(top: FinSpace.section) : const EdgeInsets.only(bottom: DsSpace.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, r) in rows.indexed) ...[if (i > 0) const DsGap(DsSpace.md), r],
            ],
          ),
        );
      },
    );
  }
}

/// Banners side by side that slide, with dots when there are several.
class _Slider extends StatefulWidget {
  final List<FinanceBanner> banners;

  /// Width / height; null: 160 high, as the other homes' top and middle sliders.
  final double? aspectRatio;

  const _Slider(this.banners, {super.key, this.aspectRatio});

  @override
  State<_Slider> createState() => _SliderState();
}

class _SliderState extends State<_Slider> {
  final PageController _pages = PageController();
  int _page = 0;

  @override
  void didUpdateWidget(covariant _Slider old) {
    super.didUpdateWidget(old);
    // The list is live: when the admin removes a banner, the dots follow.
    if (_page >= widget.banners.length) _page = widget.banners.isEmpty ? 0 : widget.banners.length - 1;
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Widget _sized(Widget child) => widget.aspectRatio == null ? SizedBox(height: 160, child: child) : AspectRatio(aspectRatio: widget.aspectRatio!, child: child);

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final list = widget.banners;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sized(
          PageView.builder(
            controller: _pages,
            physics: const BouncingScrollPhysics(),
            itemCount: list.length,
            onPageChanged: (i) => setState(() => _page = i),
            itemBuilder: (context, i) => Semantics(
              image: true,
              label: list[i].title.isEmpty ? null : list[i].title,
              child: DecoratedBox(
                decoration: BoxDecoration(borderRadius: DsRadius.brLg, boxShadow: DsShadows.sm(context)),
                child: ClipRRect(borderRadius: DsRadius.brLg, child: NetworkImageWidget(imageUrl: list[i].photo, fit: BoxFit.cover)),
              ),
            ),
          ),
        ),
        if (list.length > 1)
          Padding(
            padding: const EdgeInsets.only(top: DsSpace.sm),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (int i = 0; i < list.length; i++)
                  AnimatedContainer(
                    duration: DsMotion.of(context, DsMotion.fast),
                    curve: DsMotion.emphasized,
                    margin: const EdgeInsets.symmetric(horizontal: DsSpace.xxs),
                    height: 7,
                    width: _page == i ? 20 : 7,
                    decoration: BoxDecoration(borderRadius: DsRadius.brPill, color: _page == i ? c.brand : c.borderStrong),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
