import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:customer/models/provider_serivce_model.dart';

class WorkerModel {
  String? id;
  String? firstName;
  String? lastName;
  String? email;
  String? phoneNumber;
  String? address;
  String? salary;
  Timestamp? createdAt;
  GeoFireData geoFireData;
  double? latitude;
  double? longitude;
  String? providerId;
  bool? active;
  String fcmToken;
  String profilePictureURL;
  bool? online;
  num? reviewsCount;
  num? reviewsSum;

  /// `providers_workers.regionId` (the provider's region).
  String? regionId;

  /// `providers_workers.isDocumentVerify`: the worker's provider approved
  /// every required document (client point 111). null when absent. Read-only:
  /// never written back by [toJson].
  bool? isDocumentVerify;

  WorkerModel({
    this.id = '',
    this.firstName = '',
    this.lastName = '',
    this.email = '',
    this.phoneNumber = '',
    this.address = '',
    this.salary,
    this.createdAt,
    geoFireData,
    this.latitude = 0.1,
    this.longitude = 0.1,
    this.providerId,
    this.active = false,
    this.fcmToken = '',
    this.profilePictureURL = '',
    this.online,
    this.reviewsCount = 0,
    this.reviewsSum = 0,
    this.regionId,
    this.isDocumentVerify,
  }) : geoFireData = geoFireData ?? GeoFireData(geohash: "", geoPoint: const GeoPoint(0.0, 0.0));

  String fullName() {
    return '$firstName $lastName';
  }

  factory WorkerModel.fromJson(Map<String, dynamic> parsedJson) {
    return WorkerModel(
      id: parsedJson['id'] ?? '',
      firstName: parsedJson['firstName'] ?? '',
      lastName: parsedJson['lastName'] ?? '',
      email: parsedJson['email'] ?? '',
      phoneNumber: parsedJson['phoneNumber'] ?? '',
      address: parsedJson['address'] ?? '',
      salary: parsedJson['salary'] ?? '',
      createdAt: parsedJson['createdAt'] ?? Timestamp.now(),
      geoFireData: parsedJson.containsKey('g') ? GeoFireData.fromJson(parsedJson['g']) : GeoFireData(geohash: "", geoPoint: const GeoPoint(0.0, 0.0)),
      latitude: parsedJson['latitude'] ?? 0.1,
      longitude: parsedJson['longitude'] ?? 0.1,
      providerId: parsedJson['providerId'] ?? '',
      active: parsedJson['active'] ?? false,
      fcmToken: parsedJson['fcmToken'] ?? '',
      profilePictureURL: parsedJson['profilePictureURL'] ?? '',
      online: parsedJson['online'] ?? false,
      reviewsCount: parsedJson['reviewsCount'] ?? 0,
      reviewsSum: parsedJson['reviewsSum'] ?? 0,
      regionId: (parsedJson['regionId'] == null || parsedJson['regionId'].toString().isEmpty) ? null : parsedJson['regionId'].toString(),
      isDocumentVerify: parsedJson['isDocumentVerify'] is bool ? parsedJson['isDocumentVerify'] : null,
    );
  }

  Map<String, dynamic> toJson() {
    Map<String, dynamic> json = {
      'id': id,
      'firstName': firstName,
      'lastName': lastName,
      'email': email,
      'phoneNumber': phoneNumber,
      'address': address,
      'salary': salary,
      'createdAt': createdAt,
      "g": geoFireData.toJson(),
      'latitude': latitude,
      'longitude': longitude,
      'providerId': providerId,
      'active': active,
      'fcmToken': fcmToken,
      'profilePictureURL': profilePictureURL,
      'online': online,
      'reviewsCount': reviewsCount,
      'reviewsSum': reviewsSum,
      if (regionId != null) 'regionId': regionId,
    };
    return json;
  }
}
