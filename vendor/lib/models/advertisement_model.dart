import 'package:cloud_firestore/cloud_firestore.dart';

class AdvertisementModel {
  String? coverImage;
  Timestamp? createdAt;
  String? description;
  Timestamp? endDate;
  String? id;
  bool? paymentStatus;
  String? priority;
  String? profileImage;
  bool? showRating;
  bool? showReview;
  Timestamp? startDate;
  String? status;
  String? title;
  String? type;
  String? vendorId;
  String? video;
  bool? isPaused;
  Timestamp? updatedAt;
  String? canceledNote;
  String? pauseNote;

  /// Client point #113 (spec 3.3): what the website's server wrote once the
  /// advert was paid online ({amount, currency, days, pricePerDay, zoneId,
  /// regionId, method, methodLabel, reference, paidAt}). Read only: never in
  /// [toJson], the app never writes it.
  Map<String, dynamic>? payment;

  AdvertisementModel({
    this.coverImage,
    this.createdAt,
    this.description,
    this.endDate,
    this.id,
    this.paymentStatus,
    this.priority,
    this.profileImage,
    this.showRating,
    this.showReview,
    this.startDate,
    this.status,
    this.title,
    this.type,
    this.vendorId,
    this.video,
    this.isPaused,
    this.updatedAt,
    this.canceledNote,
    this.pauseNote,
    this.payment,
  });

  factory AdvertisementModel.fromJson(Map<String, dynamic> json) {
    return AdvertisementModel(
      coverImage: json['coverImage'],
      createdAt: json['createdAt'],
      description: json['description'],
      endDate: json['endDate'],
      id: json['id'],
      paymentStatus: json['paymentStatus'],
      priority: json['priority'],
      profileImage: json['profileImage'],
      showRating: json['showRating'],
      showReview: json['showReview'],
      startDate: json['startDate'],
      status: json['status'],
      title: json['title'],
      type: json['type'],
      vendorId: json['vendorId'],
      video: json['video'],
      isPaused: json['isPaused'],
      updatedAt: json['updatedAt'],
      canceledNote: json['canceledNote'],
      pauseNote: json['pauseNote'],
      payment: json['payment'] is Map ? Map<String, dynamic>.from(json['payment'] as Map) : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'coverImage': coverImage,
      'createdAt': createdAt,
      'description': description,
      'endDate': endDate,
      'id': id,
      'paymentStatus': paymentStatus,
      'priority': priority,
      'profileImage': profileImage,
      'showRating': showRating,
      'showReview': showReview,
      'startDate': startDate,
      'status': status,
      'title': title,
      'type': type,
      'vendorId': vendorId,
      'video': video,
      'isPaused': isPaused,
      'updatedAt': updatedAt,
      'canceledNote': canceledNote,
      'pauseNote': pauseNote,
    };
  }
}
