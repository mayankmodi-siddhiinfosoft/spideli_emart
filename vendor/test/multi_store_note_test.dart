// Client point 115 (24 Dec 2026): an order of a purchase from several stores
// shows "Multi-store · n" and a note; an ordinary order shows neither.

import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:vendor/lang/app_ar.dart';
import 'package:vendor/lang/app_en.dart';
import 'package:vendor/lang/app_fr.dart';
import 'package:vendor/models/order_model.dart';
import 'package:vendor/utils/multi_store_note.dart';

void main() {
  test('read from the Customer app\'s fields, never written back', () {
    final OrderModel multi = OrderModel.fromJson({'id': 'o1', 'multiStoreCount': 3, 'multiStoreStoreNames': ['Chez Ama', 'Bole Market', 'Kofi Shop']});
    expect(multi.isMultiStore, isTrue);
    expect(multi.multiStoreCount, 3);
    expect(multi.multiStoreStoreNames, ['Chez Ama', 'Bole Market', 'Kofi Shop']);
    expect(multi.toJson().keys.where((k) => k.startsWith('multiStore')), isEmpty, reason: 'a save of the order keeps them as they are');
    expect(OrderModel.fromJson({'id': 'o2'}).isMultiStore, isFalse);
    expect(OrderModel.fromJson({'id': 'o3', 'multiStoreCount': '2'}).multiStoreCount, 2);
    expect(OrderModel.fromJson({'id': 'o4', 'multiStoreCount': 0}).multiStoreCount, 1);
  });

  test('in English, French and Arabic', () {
    Get.addTranslations({'en_US': enUS, 'fr_FR': trFR, 'ar_AR': lnAr});
    Get.locale = const Locale('en', 'US');
    expect(MultiStoreNote.badge(2), 'Multi-store · 2');
    expect(MultiStoreNote.message(2), startsWith('The customer bought from 2 stores at once'));
    Get.locale = const Locale('fr', 'FR');
    expect(MultiStoreNote.badge(3), 'Multi-boutiques · 3');
    expect(MultiStoreNote.message(3), startsWith('Le client a acheté dans 3 boutiques'));
    Get.locale = const Locale('ar', 'AR');
    expect(MultiStoreNote.badge(2), 'متاجر متعددة · 2');
  });
}
