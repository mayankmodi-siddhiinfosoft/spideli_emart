class BrandsModel {
  String? photo;
  String? sectionId;
  String? id;
  String? title;
  bool? isPublish;

  BrandsModel({this.photo, this.sectionId, this.id, this.title, this.isPublish});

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
  /// section in the admin (`brands/{id}.sectionId`), so Fashion's brands
  /// never show in Electronics (client point 43). A brand that names no
  /// section belongs to none.
  bool isOf(String? section) {
    final String wanted = (section ?? '').trim();
    return wanted.isNotEmpty && (sectionId ?? '').trim() == wanted;
  }

  /// The brands of [section] among [brands], in the same order.
  static List<BrandsModel> ofSection(Iterable<BrandsModel> brands, String? section) => [
        for (final b in brands)
          if (b.isOf(section)) b,
      ];
}
