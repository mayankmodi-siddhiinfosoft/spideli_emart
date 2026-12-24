import 'dart:developer';

import 'package:spideliprovider/constant/show_toast_dialog.dart';
import 'package:spideliprovider/themes/app_colors.dart';
import 'package:spideliprovider/themes/app_them_data.dart';
import 'package:spideliprovider/themes/responsive.dart';
import 'package:spideliprovider/themes/round_button_fill.dart';
import 'package:spideliprovider/utils/dark_theme_provider.dart';
import 'package:spideliprovider/widgets/place_picker/location_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_google_places_hoc081098/flutter_google_places_hoc081098.dart';
import 'package:flutter_google_places_hoc081098/google_maps_webservice_places.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:get/get.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:provider/provider.dart';

import '../../constant/constants.dart';

final GoogleMapsPlaces _places = GoogleMapsPlaces(apiKey: GOOGLE_API_KEY);

class LocationPickerScreen extends StatelessWidget {
  const LocationPickerScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final themeChange = Provider.of<DarkThemeProvider>(context);
    return GetX<LocationController>(
        init: LocationController(),
        builder: (controller) {
          return Scaffold(
            body: Stack(
              children: [
                controller.selectedLocation.value == null
                    ? const Center(child: CircularProgressIndicator())
                    : GoogleMap(
                        onMapCreated: (controllers) {
                          controller.mapController = controllers;
                        },
                        initialCameraPosition: CameraPosition(
                          target: controller.selectedLocation.value!,
                          zoom: 15,
                        ),
                        onTap: (LatLng tappedPosition) {
                          controller.selectedLocation.value = tappedPosition;
                          controller.getAddressFromLatLng(tappedPosition);
                        },
                        markers: controller.selectedLocation.value == null
                            ? {}
                            : {
                                Marker(
                                  markerId: const MarkerId("selected-location"),
                                  position: controller.selectedLocation.value!,
                                  onTap: () {
                                    controller.getAddressFromLatLng(controller.selectedLocation.value!);
                                  },
                                )
                              },
                        onCameraMove: controller.onMapMoved,
                        onCameraIdle: () {
                          if (controller.selectedLocation.value != null) {
                            controller.getAddressFromLatLng(controller.selectedLocation.value!);
                          }
                        },
                      ),
                Positioned(
                  top: 60,
                  left: 16,
                  right: 16,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      InkWell(
                        onTap: () {
                          Get.back();
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            color: themeChange.getTheme() ? AppThemeData.grey900 : AppThemeData.grey50,
                            borderRadius: BorderRadius.circular(30),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: SvgPicture.asset(
                              "assets/icons/ic_back.svg",
                              colorFilter: ColorFilter.mode(themeChange.getTheme() ? AppThemeData.grey900 : AppThemeData.grey50, BlendMode.srcIn),
                            ),
                          ),
                        ),
                      ),
                      SizedBox(
                        height: 20,
                      ),
                      GestureDetector(
                        onTap: () async {
                          Prediction? p = await PlacesAutocomplete.show(
                            context: context,
                            apiKey: GOOGLE_API_KEY,
                            mode: Mode.overlay,
                            // The package's own hint is English.
                            hint: "Search".tr,
                            language: "en",
                          );
                          if (p == null) return;
                          // Read the location only once Place Details found
                          // one: a non-OK answer has no `result` (parsing it
                          // throws) and a place may have no geometry.
                          LatLng? pos;
                          try {
                            final String placeId = p.placeId ?? '';
                            if (placeId.isNotEmpty) {
                              final detail = await _places.getDetailsByPlaceId(placeId);
                              final location = detail.isOkay ? detail.result.geometry?.location : null;
                              if (location != null) pos = LatLng(location.lat, location.lng);
                            }
                          } catch (e) {
                            log("Place details failed: $e");
                          }
                          if (pos == null) {
                            ShowToastDialog.showToast("Could not read the selected location".tr);
                            return;
                          }
                          controller.selectedLocation.value = pos;
                          controller.mapController?.animateCamera(
                            CameraUpdate.newLatLngZoom(pos, 15),
                          );
                          controller.getAddressFromLatLng(pos);
                        },
                        child: Container(
                          width: Responsive.width(100, context),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(60),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.search),
                              SizedBox(width: 8),
                              Text("Search place...".tr),
                            ],
                          ),
                        ),
                      )
                    ],
                  ),
                ),
                Positioned(
                  bottom: 100,
                  left: 20,
                  right: 20,
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      boxShadow: const [
                        BoxShadow(color: Colors.black26, blurRadius: 5),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Obx(() => Text(
                              controller.address.value.isEmpty ? "Move the map to select a location".tr : controller.address.value,
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: Colors.black),
                            )),
                        const SizedBox(height: 10),
                        RoundedButtonFill(
                          title: "Confirm Location".tr,
                          height: 5.5,
                          color: AppColors.colorPrimary,
                          textColor: AppThemeData.grey50,
                          onPress: () => controller.confirmLocation(),
                        )
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        });
  }
}
