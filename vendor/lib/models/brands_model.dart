class BrandsModel {
  String? photo;
  String? sectionId;
  String? id;
  String? title;
  bool? isPublish;

  BrandsModel(
      {this.photo, this.sectionId, this.id, this.title, this.isPublish});

  BrandsModel.fromJson(Map<String, dynamic> json) {
    photo = json['photo'];
    sectionId = json['sectionId'];
    id = json['id'];
    title = json['title'];
    isPublish = json['is_publish'];
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['photo'] = photo;
    data['sectionId'] = sectionId;
    data['id'] = id;
    data['title'] = title;
    data['is_publish'] = isPublish;
    return data;
  }

  /// Whether this brand is one of [section]'s. A brand is made for one
  /// section in the admin (`brands/{id}.sectionId`), so a store is offered
  /// only the brands of its own section (client point 43: an Electronics
  /// store could give a product a Fashion brand). A brand that names no
  /// section belongs to none.
  bool isOf(String? section) {
    final String wanted = (section ?? '').trim();
    return wanted.isNotEmpty && (sectionId ?? '').trim() == wanted;
  }

  /// The admin shows this brand in the apps (`is_publish`). The customer app
  /// lists only these, so a store is offered only these too: a brand the
  /// admin took down is not given to new products.
  bool get published => isPublish == true;

  /// The brands a product of [section] is offered, in the same order: the
  /// section's own that the admin shows, and [keep] (the brand the product
  /// already has), so opening an older product never takes its brand away
  /// unasked.
  static List<BrandsModel> ofSection(Iterable<BrandsModel> brands, String? section, {String? keep}) => [
        for (final b in brands)
          if ((b.isOf(section) && b.published) || (keep != null && keep.isNotEmpty && b.id == keep)) b,
      ];
}
