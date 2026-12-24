import 'dart:async';

import 'package:customer/models/commodities_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/screen_ui/auth_screens/login_screen.dart';
import 'package:customer/screen_ui/commodities/commodities_widgets.dart';
import 'package:customer/screen_ui/commodities/my_commodities_screen.dart';
import 'package:customer/screen_ui/real_estate/real_estate_widgets.dart' show reIso;
import 'package:customer/service/commodities_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/commodities_rules.dart';
import 'package:customer/utils/search_text.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:customer/screen_ui/service_home_screen/service_switch_button.dart';

/// Spideli Commodities (APP-SPEC-CO-COMMODITIES section 3.1; design
/// .qa/specs/COMMODITIES-DESIGN.md D2-D6): the Commodities section's home,
/// opened from the section list (D13): the Available / Needs tabs with their
/// counts, the filters, the published posts of the customer's region, and
/// the Post box. A guest sees the Log in state (D3).
///
/// The posts are those published (D4: `open` and not past `validUntil`,
/// checked again at each build) in the section, in the customer's region
/// (D2), or in every region when none is known; newest first (D5), a page
/// at a time. The tab counts follow the kind, product and words filters
/// (D6). Never the poster (C7): the cards show the post only.
class CommoditiesHomeScreen extends StatefulWidget {
  final SectionModel section;

  const CommoditiesHomeScreen({super.key, required this.section});

  @override
  State<CommoditiesHomeScreen> createState() => CommoditiesHomeScreenState();
}

class CommoditiesHomeScreenState extends State<CommoditiesHomeScreen> {
  /// The posts shown at first, and added by each "View more".
  static const int page = 10;

  bool _loading = true;

  /// The customer's region (D2); null: none, every region is listed.
  ComRegion? _region;
  bool _regionKnown = false;

  /// One listener per stream: kept here, made again on a refresh.
  Stream<List<ComItem>>? _items;
  Stream<ComDocState>? _docs;

  List<ComCategory> _categories = const [];
  List<ComProduct> _products = const [];

  /// 0: Available, 1: Needs.
  int _tab = 0;

  /// The filters (D6): the kind (null: any), the product (null: any), the
  /// words.
  String? _kind;
  String? _productId;
  final TextEditingController _words = TextEditingController();
  int _shown = page;

  /// Bumped by each load, so an older load's answer is dropped.
  int _generation = 0;

  String get _sectionId => widget.section.id ?? '';

  bool get _signedIn => ComService.uid.isNotEmpty;

  /// The filters, for tests.
  @visibleForTesting
  ({int tab, String? kind, String? productId, String words}) get filters => (tab: _tab, kind: _kind, productId: _productId, words: _words.text);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  /// The region first (it filters the list), then the posts and the
  /// documents' state, live; the catalogue is an extra (the product filter).
  Future<void> _load() async {
    final int generation = ++_generation;
    if (!_signedIn) {
      setState(() {
        _loading = false;
      });
      return;
    }
    setState(() {
      _loading = true;
    });
    final Future<({List<ComCategory> categories, List<ComProduct> products})?> catalogue = ComService.catalogue().then<({List<ComCategory> categories, List<ComProduct> products})?>((c) => c).catchError((Object e) {
      debugPrint('commodities: catalogue not read (${e.runtimeType})');
      return null;
    });
    ComRegion? region;
    try {
      region = await ComService.customerRegion(widget.section);
    } catch (e) {
      debugPrint('commodities: region not read (${e.runtimeType})');
    }
    final got = await catalogue;
    if (!mounted || generation != _generation) return;
    setState(() {
      _region = region;
      _regionKnown = true;
      _items = ComService.watchPublished(_sectionId, regionId: region?.id);
      _docs = ComService.watchDocState();
      if (got != null) {
        _categories = got.categories;
        _products = got.products;
      }
      _loading = false;
    });
  }

  bool get _filtered => _kind != null || _productId != null || _words.text.trim().isNotEmpty;

  void _clearFilters() {
    _words.clear();
    setState(() {
      _kind = null;
      _productId = null;
      _shown = page;
    });
  }

  /// The product chosen, by name: from the catalogue, else from a post.
  String _productName(String id, List<ComItem> items) {
    for (final ComProduct p in _products) {
      if (p.id == id) return p.name;
    }
    for (final ComItem i in items) {
      if (i.productId == id && i.productName.isNotEmpty) return i.productName;
    }
    return id;
  }

  Future<void> _pickProduct(List<ComItem> items) async {
    // The catalogue's products; without it (not read), the posts' ones.
    final List<ComProduct> products = _products.isNotEmpty
        ? _products
        : [
            for (final ComItem i in items)
              if (i.productId.isNotEmpty) ComProduct(id: i.productId, name: i.productName.isEmpty ? i.productId : i.productName, active: true),
          ];
    final Map<String, ComProduct> unique = {for (final ComProduct p in products) p.id: p};
    final String? chosen = await DsBottomSheet.show<String>(
      title: "Choose a product".tr,
      child: ComProductSheet(categories: _categories, products: unique.values.toList(), selected: _productId),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      _productId = chosen.isEmpty ? null : chosen;
      _shown = page;
    });
  }

  Future<void> _post() async {
    await openComPost(widget.section);
  }

  Future<void> _mine() async {
    await Get.to(() => MyCommoditiesScreen(section: widget.section), preventDuplicates: false);
  }

  @override
  Widget build(BuildContext context) {
    // F62: the admin's French or English name; the typed title without one.
    final String shown = widget.section.displayName;
    final String title = shown.isEmpty ? "Commodities".tr : shown;

    Widget pad(Widget child) => SliverToBoxAdapter(
          child: DsResponsive(
            maxWidth: DsLayout.wideMax,
            child: Padding(padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg), child: child),
          ),
        );

    if (!_signedIn) {
      return DsScaffold.collapsing(
        title: title,
        slivers: [
          pad(Padding(
            padding: const EdgeInsets.only(top: DsSpace.xl),
            child: DsEmptyState(
              key: const Key('com_guest'),
              icon: Icons.inventory_2_outlined,
              title: "Log in to see the offers and needs.".tr,
              message: "Offers and needs of raw materials, checked by Spideli.".tr,
              actionLabel: "Log In".tr,
              onAction: () => Get.offAll(const LoginScreen()),
            ),
          )),
        ],
      );
    }

    return DsScaffold.collapsing(
      title: title,
      onRefresh: _load,
      actions: const [ServiceSwitchButton()],
      slivers: [
        pad(StreamBuilder<ComDocState>(
          stream: _docs,
          builder: (context, snap) => ComPostBox(
            region: _region,
            regionKnown: _regionKnown,
            // Not readable now (offline): the documents screen says where
            // they stand; Post checks them again on the server anyway.
            docs: snap.hasError ? ComDocState.needed : snap.data,
            onPost: _post,
            onMine: _mine,
            onVerify: comOpenDocuments,
          ),
        )),
        if (_loading || _items == null)
          pad(const Padding(
            padding: EdgeInsets.only(top: DsSpace.lg),
            child: DsSkeletonList(key: Key('com_loading'), itemCount: 3, leading: false, trailing: false),
          ))
        else
          StreamBuilder<List<ComItem>>(
            stream: _items,
            builder: (context, snap) {
              if (snap.hasError) {
                return pad(Padding(
                  padding: const EdgeInsets.only(top: DsSpace.lg),
                  child: DsErrorState(
                    key: const Key('com_error'),
                    message: "Could not load the posts. Check your connection and try again.".tr,
                    onRetry: _load,
                    compact: true,
                  ),
                ));
              }
              if (!snap.hasData) {
                return pad(const Padding(
                  padding: EdgeInsets.only(top: DsSpace.lg),
                  child: DsSkeletonList(key: Key('com_loading'), itemCount: 3, leading: false, trailing: false),
                ));
              }
              return SliverMainAxisGroup(slivers: _list(context, snap.data!, pad));
            },
          ),
        const SliverToBoxAdapter(child: DsGap(DsSpace.xl)),
      ],
    );
  }

  List<Widget> _list(BuildContext context, List<ComItem> all, Widget Function(Widget) pad) {
    final c = context.dsColors;
    final DateTime now = ComService.clock();
    // Published, checked again now (D4): an expired post stays open until the
    // admin's hourly job.
    final List<ComItem> published = [
      for (final ComItem i in all)
        if (ComRules.isPublished(i, now)) i,
    ]..sort(ComRules.newestFirst);
    final List<ComItem> matching = [
      for (final ComItem i in published)
        if (ComRules.matches(i, kind: _kind, productId: _productId, words: _words.text)) i,
    ];
    final List<ComItem> available = [for (final ComItem i in matching) if (!i.isNeed) i];
    final List<ComItem> needs = [for (final ComItem i in matching) if (i.isNeed) i];
    final List<ComItem> tab = _tab == 0 ? available : needs;
    final List<ComItem> visible = tab.take(_shown).toList();
    final ComRegion? region = _region;
    final String regionName = region == null ? '' : (region.name.isEmpty ? region.id : region.name);

    return [
      pad(Padding(
        padding: const EdgeInsets.only(top: DsSpace.lg, bottom: DsSpace.sm),
        child: DsSegmentedTabs(
          key: const Key('com_tabs'),
          segments: [
            DsSegment('com_tab_available'.tr, count: available.length),
            DsSegment('com_tab_needs'.tr, count: needs.length),
          ],
          index: _tab,
          onChanged: (i) {
            setState(() {
              _tab = i;
              _shown = page;
            });
          },
        ),
      )),
      pad(DsSearchBar(
        key: const Key('com_words'),
        controller: _words,
        hint: "Search a code, a title, a product or a city".tr,
        onChanged: (_) {
          setState(() {
            _shown = page;
          });
        },
      )),
      pad(Padding(
        padding: const EdgeInsets.only(top: DsSpace.sm),
        child: SingleChildScrollView(
          key: const Key('com_filters'),
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final (String? kind, String label, Key key) in [
              (null, "All".tr, const Key('com_kind_all')),
              (ComKind.product, "Product".tr, const Key('com_kind_product')),
              (ComKind.service, "Service".tr, const Key('com_kind_service')),
            ])
              Padding(
                padding: const EdgeInsetsDirectional.only(end: DsSpace.xs),
                child: ChoiceChip(
                  key: key,
                  label: Text(label),
                  selected: _kind == kind,
                  onSelected: (_) {
                    setState(() {
                      _kind = kind;
                      // A service has no product.
                      if (kind == ComKind.service) _productId = null;
                      _shown = page;
                    });
                  },
                ),
              ),
            if (_kind != ComKind.service)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: DsSpace.xs),
                child: InputChip(
                  key: const Key('com_product'),
                  avatar: const Icon(Icons.category_outlined, size: 18),
                  label: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 180),
                    child: Text(_productId == null ? "Any product".tr : reIso(_productName(_productId!, all)), maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  selected: _productId != null,
                  showCheckmark: false,
                  onPressed: () => _pickProduct(all),
                  onDeleted: _productId == null
                      ? null
                      : () {
                          setState(() {
                            _productId = null;
                            _shown = page;
                          });
                        },
                  deleteButtonTooltipMessage: "Clear".tr,
                ),
              ),
          ]),
        ),
      )),
      if (_filtered)
        pad(Align(
          alignment: AlignmentDirectional.centerStart,
          child: DsButton.ghost(key: const Key('com_clear'), label: "Clear the filters".tr, icon: Icons.filter_alt_off_outlined, size: DsButtonSize.sm, onPressed: _clearFilters),
        )),
      pad(DsSectionHeader(
        key: const Key('com_list_header'),
        title: region == null ? "All regions".tr : 'Posts in @region'.trParams({'region': reIso(regionName)}),
        icon: Icons.inventory_2_outlined,
        padding: const EdgeInsets.only(top: DsSpace.lg, bottom: DsSpace.md),
        trailing: Text('${tab.length}', style: context.dsText.caption.copyWith(color: c.textMuted)),
      )),
      if (tab.isEmpty)
        pad(DsEmptyState(
          key: const Key('com_empty'),
          icon: _tab == 0 ? Icons.sell_outlined : Icons.search_rounded,
          title: _filtered
              ? "No post matches your search".tr
              : region != null
                  ? (_tab == 0 ? "No offers in your region yet".tr : "No needs in your region yet".tr)
                  : (_tab == 0 ? "No offers yet".tr : "No needs yet".tr),
          message: _filtered ? null : "Spideli publishes each post once it has checked it.".tr,
          actionLabel: _filtered ? "Clear the filters".tr : null,
          onAction: _filtered ? _clearFilters : null,
          compact: true,
        ))
      else ...[
        SliverToBoxAdapter(
          child: DsResponsive(
            maxWidth: DsLayout.wideMax,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg),
              child: Column(children: [
                for (int i = 0; i < visible.length; i++)
                  DsFadeSlideIn(
                    index: i,
                    child: ComItemCard(
                      key: Key('com_item_${visible[i].id}'),
                      item: visible[i],
                      section: widget.section,
                      now: now,
                    ),
                  ),
              ]),
            ),
          ),
        ),
        if (tab.length > visible.length)
          pad(Center(
            child: DsButton.secondary(
              key: const Key('com_more'),
              label: "View more".tr,
              icon: Icons.expand_more_rounded,
              onPressed: () {
                setState(() {
                  _shown += page;
                });
              },
            ),
          )),
      ],
    ];
  }
}

/// The product filter (spec 3.1): the products grouped by their category
/// (in the categories' order; others last), searchable by the product's or
/// the category's name. Closes with the product's id, '' for any product.
class ComProductSheet extends StatefulWidget {
  final List<ComCategory> categories;
  final List<ComProduct> products;
  final String? selected;

  const ComProductSheet({super.key, required this.categories, required this.products, this.selected});

  @override
  State<ComProductSheet> createState() => _ComProductSheetState();
}

class _ComProductSheetState extends State<ComProductSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final Map<String, ComCategory> byId = {for (final ComCategory x in widget.categories) x.id: x};
    // F87: case and accents ignored.
    bool shows(ComProduct p) => SearchText.any([p.name, byId[p.categoryId]?.name], _query);
    // The groups in the categories' order, the products by name in each;
    // a product of no known category goes last.
    final List<(String, List<ComProduct>)> groups = [
      for (final ComCategory x in widget.categories) (x.name, [for (final ComProduct p in widget.products) if (p.categoryId == x.id && shows(p)) p]),
      ('', [for (final ComProduct p in widget.products) if (!byId.containsKey(p.categoryId) && shows(p)) p]),
    ];
    for (final (_, List<ComProduct> list) in groups) {
      list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    }
    final bool none = groups.every((g) => g.$2.isEmpty);
    final bool named = widget.categories.isNotEmpty;

    Widget row({required Key key, required String label, required bool on, required String value}) => InkWell(
          key: key,
          onTap: () => Navigator.of(context).pop(value),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: DsSpace.sm),
              child: Row(children: [
                Expanded(child: Text(label, style: (on ? t.bodyStrong : t.body).copyWith(color: c.textPrimary))),
                if (on) Icon(Icons.check_rounded, color: c.brandStrong, semanticLabel: "Selected".tr),
              ]),
            ),
          ),
        );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DsSearchBar(
          key: const Key('com_product_search'),
          hint: "Search a product".tr,
          onChanged: (v) {
            setState(() {
              _query = v;
            });
          },
        ),
        const DsGap(DsSpace.sm),
        row(key: const Key('com_product_any'), label: "Any product".tr, on: widget.selected == null, value: ''),
        if (none)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: DsSpace.xl),
            child: Text("No match.".tr, textAlign: TextAlign.center, style: t.body.copyWith(color: c.textSecondary)),
          ),
        for (final (String name, List<ComProduct> list) in groups)
          if (list.isNotEmpty) ...[
            if (named)
              Padding(
                padding: const EdgeInsets.only(top: DsSpace.md, bottom: DsSpace.xxs),
                child: Semantics(
                  header: true,
                  child: Text(name.isEmpty ? "Other".tr : reIso(name), style: t.caption.copyWith(color: c.textMuted, fontWeight: FontWeight.w600)),
                ),
              ),
            for (final ComProduct p in list) row(key: Key('com_product_${p.id}'), label: reIso(p.name), on: widget.selected == p.id, value: p.id),
          ],
      ],
    );
  }
}
