import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/lang/app_ar.dart';
import 'package:vendor/lang/app_fr.dart';

/// Client point #113, checked on the emulator on 23 Dec 2026: in French the
/// adverts list's tabs read "All / Pending / Approved / Running / Paused /
/// Expired / Cancelled" and the new-advert form's type buttons read "Store
/// Promotion" / "Video Promotion". DsTabBar and the form's _TypeOption show
/// their label as given, so the screens must pass it through .tr; the type's
/// stored value stays the English name.
void main() {
  final String list = File('lib/app/add_advertisement_screen/advertisement_list_screen.dart').readAsStringSync();
  final String form = File('lib/app/add_advertisement_screen/add_advertisement_screen.dart').readAsStringSync();
  final String controller = File('lib/controller/add_advertisement_controller.dart').readAsStringSync();
  final RegExp literal = RegExp(r'''(["'])((?:\\.|(?!\1).)+)\1(\s*\.tr\b)?''');

  test('every tab label of the adverts list is translated', () {
    final Match? tabs = RegExp(r'DsTabBar\(.*?tabs:\s*(const\s*)?\[([^\]]*)\]', dotAll: true).firstMatch(list);
    expect(tabs, isNotNull, reason: 'the adverts list has a DsTabBar with tabs: [...]');
    final List<Match> labels = literal.allMatches(tabs![2]!).toList();
    expect(labels.map((m) => m[2]), ['All', 'Pending', 'Approved', 'Running', 'Paused', 'Expired', 'Cancelled']);
    final List<String> bare = [for (final Match m in labels) if (m[3] == null) m[2]!];
    expect(bare, isEmpty, reason: 'shown in English: $bare');
  });

  test('the advert type buttons show the translated name', () {
    final Match? label = RegExp(r'_TypeOption\(\s*(?://[^\n]*\n\s*)*label:\s*([^,]+),').firstMatch(form);
    expect(label, isNotNull, reason: 'the form builds _TypeOption(label: ...)');
    expect(label![1]!.trim(), endsWith('.tr'));
  });

  test('the tab and type texts have their French and Arabic', () {
    final Match types = RegExp(r'advertisementType\s*=\s*\[([^\]]*)\]').firstMatch(controller)!;
    final List<String> keys = [
      'All', 'Pending', 'Approved', 'Running', 'Paused', 'Expired', 'Cancelled',
      for (final Match m in literal.allMatches(types[1]!)) m[2]!,
    ];
    expect(keys, containsAll(<String>['Store Promotion', 'Video Promotion']));
    for (final MapEntry<String, Map<String, String>> lang in {'French': trFR, 'Arabic': lnAr}.entries) {
      final List<String> missing = keys.where((k) => !lang.value.containsKey(k)).toList();
      expect(missing, isEmpty, reason: '${lang.key} lacks $missing');
    }
  });
}
