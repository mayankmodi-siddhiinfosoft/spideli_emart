import 'package:customer/constant/constant.dart';
import 'package:customer/models/banner_model.dart';
import 'package:customer/models/event_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/screen_ui/events/event_widgets.dart';
import 'package:customer/screen_ui/events/my_event_tickets_screen.dart';
import 'package:customer/service/event_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/event_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:customer/screen_ui/service_home_screen/service_switch_button.dart';

// Spideli F5 (APP-SPEC-F5-EVENT-TICKETS section 3.1): the home of an Event
// section. The section's banners, the categories as filters, the featured
// events, then the upcoming ones, and a search by title or venue.
//
// Archetype **A - service home**: a ticket-office look (wide poster cards in
// the featured rail, dated rows below), unlike the other services' homes.

class EventsHomeScreen extends StatefulWidget {
  final SectionModel section;

  const EventsHomeScreen({super.key, required this.section});

  @override
  State<EventsHomeScreen> createState() => _EventsHomeScreenState();
}

class _EventsHomeScreenState extends State<EventsHomeScreen> {
  bool _loading = true;
  bool _failed = false;
  List<EventModel> _events = const [];
  List<EventCategory> _categories = const [];
  ({List<BannerModel> top, List<BannerModel> middle, List<BannerModel> bottom}) _banners = (top: <BannerModel>[], middle: <BannerModel>[], bottom: <BannerModel>[]);

  /// The category chip chosen (null: all).
  String? _categoryId;
  String _query = '';
  final TextEditingController _search = TextEditingController();

  String get _sectionId => widget.section.id ?? '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (mounted && !_loading) setState(() => _failed = false);
    // The banners and the categories are extras: the events show without them.
    final Future<List<EventCategory>> categories = EventService.categories().catchError((Object e) {
      debugPrint('events: categories not read: ${e.runtimeType}');
      return <EventCategory>[];
    });
    final banners = EventService.banners(_sectionId).catchError((Object e) {
      debugPrint('events: banners not read: ${e.runtimeType}');
      return (top: <BannerModel>[], middle: <BannerModel>[], bottom: <BannerModel>[]);
    });
    List<EventModel>? events;
    try {
      events = await EventService.events(_sectionId);
    } catch (e) {
      debugPrint('events: not read: ${e.runtimeType}');
    }
    final List<EventCategory> c = await categories;
    final b = await banners;
    if (!mounted) return;
    setState(() {
      _loading = false;
      _failed = events == null;
      _events = events ?? _events;
      // Only the categories that have an event here, so no chip shows nothing.
      final Set<String> used = {for (final e in _events) e.categoryId};
      _categories = c.where((x) => used.contains(x.id)).toList();
      if (_categoryId != null && !used.contains(_categoryId)) _categoryId = null;
      _banners = b;
    });
  }

  List<EventModel> get _matching => _events.where((e) => EventRules.matches(e, categoryId: _categoryId, query: _query)).toList();

  bool get _filtered => _categoryId != null || _query.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final DateTime now = EventService.now();
    final List<EventModel> matching = _matching;
    final List<EventModel> featured = _filtered ? const [] : matching.where((e) => e.isFeatured).toList();
    final List<EventModel> upcoming = _filtered ? matching : matching.where((e) => !e.isFeatured).toList();
    // F62: the admin's French or English name; the typed title without one.
    final String shown = widget.section.displayName;
    final String title = shown.isEmpty ? "Events".tr : shown;

    Widget pad(Widget child) => SliverToBoxAdapter(child: DsResponsive(maxWidth: DsLayout.wideMax, child: Padding(padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg), child: child)));

    return DsScaffold.collapsing(
      title: title,
      onRefresh: _load,
      actions: [
        const ServiceSwitchButton(),
        if (Constant.userModel != null)
          DsIconButton(
            icon: Icons.confirmation_number_outlined,
            semanticLabel: "My tickets".tr,
            onPressed: () => Get.to(() => const MyEventTicketsScreen()),
          ),
      ],
      slivers: [
        pad(Padding(
          padding: const EdgeInsets.only(bottom: DsSpace.md),
          child: DsSearchBar(
            controller: _search,
            hint: "Search an event or a venue".tr,
            onChanged: (v) => setState(() => _query = v),
            onClear: () => setState(() => _query = ''),
          ),
        )),
        if (_loading)
          pad(const DsSkeletonDashboard())
        else ...[
          if (_banners.top.isNotEmpty && !_filtered) pad(Padding(padding: const EdgeInsets.only(bottom: DsSpace.md), child: EventBannerRail(banners: _banners.top))),
          if (_categories.isNotEmpty)
            pad(Padding(
              padding: const EdgeInsets.only(bottom: DsSpace.sm),
              child: DsSegmentedTabs(
                scrollable: true,
                segments: [DsSegment("All".tr), for (final EventCategory x in _categories) DsSegment(x.title)],
                index: _categoryId == null ? 0 : 1 + _categories.indexWhere((x) => x.id == _categoryId),
                onChanged: (i) => setState(() => _categoryId = i <= 0 ? null : _categories[i - 1].id),
              ),
            )),
          if (_failed && _events.isEmpty)
            pad(DsErrorState(message: "Could not load the events. Check your connection and try again.".tr, onRetry: _load))
          else if (matching.isEmpty)
            pad(Padding(
              padding: const EdgeInsets.only(top: DsSpace.xl),
              child: DsEmptyState(
                icon: Icons.confirmation_number_outlined,
                title: _filtered ? "No event matches your search".tr : "No upcoming events".tr,
                message: _filtered ? null : "New events will show here.".tr,
                compact: true,
              ),
            ))
          else ...[
            if (featured.isNotEmpty) ...[
              pad(DsSectionHeader(title: "Featured".tr, icon: Icons.star_rounded)),
              SliverToBoxAdapter(
                child: DsResponsive(
                  maxWidth: DsLayout.wideMax,
                  child: SizedBox(
                    height: 340,
                    child: ListView.separated(
                      padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg),
                      scrollDirection: Axis.horizontal,
                      itemCount: featured.length,
                      separatorBuilder: (context, index) => const DsGap(DsSpace.md),
                      itemBuilder: (context, i) => DsFadeSlideIn(
                        index: i,
                        offset: const Offset(16, 0),
                        child: SizedBox(width: 280, child: EventCard(event: featured[i], now: now, wide: true)),
                      ),
                    ),
                  ),
                ),
              ),
            ],
            if (_banners.middle.isNotEmpty && !_filtered) pad(Padding(padding: const EdgeInsets.only(top: DsSpace.lg), child: EventBannerRail(banners: _banners.middle, height: 140))),
            if (upcoming.isNotEmpty) ...[
              pad(DsSectionHeader(title: _filtered ? "Events".tr : "Upcoming events".tr, icon: Icons.event_rounded, trailing: Text('${upcoming.length}', style: context.dsText.caption.copyWith(color: c.textMuted)))),
              SliverToBoxAdapter(
                child: DsResponsive(
                  maxWidth: DsLayout.wideMax,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg),
                    child: Column(children: [for (int i = 0; i < upcoming.length; i++) DsFadeSlideIn(index: i, child: EventCard(event: upcoming[i], now: now))]),
                  ),
                ),
              ),
            ],
          ],
          if (_banners.bottom.isNotEmpty && !_filtered) pad(Padding(padding: const EdgeInsets.only(top: DsSpace.lg), child: EventBannerRail(banners: _banners.bottom, height: 140))),
        ],
      ],
    );
  }
}
