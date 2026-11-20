import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:spideliworker/controller/verification_controller.dart';
import 'package:spideliworker/lang/app_en.dart';
import 'package:spideliworker/main.dart';
import 'package:spideliworker/model/document_model.dart';
import 'package:spideliworker/model/user.dart';
import 'package:spideliworker/themes/ds/ds.dart';
import 'package:spideliworker/utils/dark_theme_provider.dart';
import 'package:spideliworker/utils/verified_rules.dart';
import 'package:spideliworker/widgets/verified_badge.dart';

/// The green "Verified" badge after the worker's own name on the Profile
/// identity card (client point 111): the provider's approval
/// (`providers_workers.isDocumentVerify`) AND the computed document status
/// both verified, the last read flag alone until the listeners have answered;
/// and the provider's badge in "My Provider".
void main() {
  final List<DocumentModel> types = [DocumentModel(id: 'id1', title: 'ID Card', enable: true)];
  WorkerDocumentModel upload(String status) => WorkerDocumentModel(id: 'w1', type: 'worker', documents: [Documents(documentId: 'id1', frontImage: 'https://x/f.jpg', status: status)]);

  tearDown(() => MyAppState.currentUser = null);

  group('ownVerifiedBadge (pure)', () {
    test('loaded: the live flag and the computed status must both say verified', () {
      for (final WorkerOverallStatus overall in WorkerOverallStatus.values) {
        for (final bool? flag in [true, false, null]) {
          final bool expected = flag == true && overall == WorkerOverallStatus.verified;
          expect(VerificationController.ownVerifiedBadge(loaded: true, liveFlag: flag, overall: overall), expected, reason: '$overall, flag $flag');
          // The last read flag no longer matters once the listeners answered.
          expect(VerificationController.ownVerifiedBadge(loaded: true, liveFlag: flag, overall: overall, userFlag: true), expected, reason: '$overall, flag $flag, user true');
          expect(VerificationController.ownVerifiedBadge(loaded: true, liveFlag: flag, overall: overall, userFlag: false), expected, reason: '$overall, flag $flag, user false');
        }
      }
    });

    test('before the listeners answer: the signed-in worker\'s last read flag alone', () {
      for (final WorkerOverallStatus overall in WorkerOverallStatus.values) {
        for (final bool? live in [true, false, null]) {
          expect(VerificationController.ownVerifiedBadge(loaded: false, liveFlag: live, overall: overall, userFlag: true), isTrue, reason: '$overall, live $live');
          expect(VerificationController.ownVerifiedBadge(loaded: false, liveFlag: live, overall: overall, userFlag: false), isFalse, reason: '$overall, live $live');
          expect(VerificationController.ownVerifiedBadge(loaded: false, liveFlag: live, overall: overall), isFalse, reason: 'no user: $overall, live $live');
        }
      }
    });

    test('the same rule as VerifiedRules.worker once loaded', () {
      for (final WorkerOverallStatus overall in WorkerOverallStatus.values) {
        for (final bool? flag in [true, false, null]) {
          expect(VerificationController.ownVerifiedBadge(loaded: true, liveFlag: flag, overall: overall), VerifiedRules.worker(flag: flag, overall: overall));
        }
      }
    });
  });

  group('showsVerifiedBadge (the controller\'s live state)', () {
    // Built directly (no Get.put), so onInit does not subscribe any listener.
    late VerificationController c;

    setUp(() {
      c = VerificationController();
      MyAppState.currentUser = User(id: 'w1');
    });

    test('while loading, the current user\'s flag decides', () {
      expect(c.isLoading.value, isTrue);
      MyAppState.currentUser!.isDocumentVerify = true;
      expect(c.showsVerifiedBadge, isTrue);
      MyAppState.currentUser!.isDocumentVerify = false;
      expect(c.showsVerifiedBadge, isFalse);
      MyAppState.currentUser!.isDocumentVerify = null;
      expect(c.showsVerifiedBadge, isFalse);
      MyAppState.currentUser = null;
      expect(c.showsVerifiedBadge, isFalse);
    });

    test('while loading, a live flag of true is not enough without the user\'s', () {
      c.isDocumentVerify.value = true;
      MyAppState.currentUser!.isDocumentVerify = false;
      expect(c.showsVerifiedBadge, isFalse);
    });

    test('loaded: every required document approved and the flag true', () {
      MyAppState.currentUser!.isDocumentVerify = true;
      c.verificationRequired.value = true;
      c.documentTypes.assignAll(types);
      c.uploaded.value = upload('approved');
      c.isDocumentVerify.value = true;
      c.isLoading.value = false;
      expect(c.overallStatus, WorkerOverallStatus.verified);
      expect(c.showsVerifiedBadge, isTrue);

      c.isDocumentVerify.value = false;
      expect(c.showsVerifiedBadge, isFalse, reason: 'the provider withdrew its approval');
      c.isDocumentVerify.value = null;
      expect(c.showsVerifiedBadge, isFalse, reason: 'no flag on the worker document');
    });

    test('loaded: the flag true never contradicts a status that is not Verified', () {
      MyAppState.currentUser!.isDocumentVerify = true;
      c.verificationRequired.value = true;
      c.documentTypes.assignAll(types);
      c.isDocumentVerify.value = true;
      c.isLoading.value = false;

      c.uploaded.value = upload('uploaded');
      expect(c.overallStatus, WorkerOverallStatus.pending);
      expect(c.showsVerifiedBadge, isFalse);

      c.uploaded.value = upload('rejected');
      expect(c.overallStatus, WorkerOverallStatus.actionRequired);
      expect(c.showsVerifiedBadge, isFalse);

      c.uploaded.value = null;
      expect(c.overallStatus, WorkerOverallStatus.notSubmitted);
      expect(c.showsVerifiedBadge, isFalse);
    });

    test('loaded with verification switched off: the flag decides', () {
      c.verificationRequired.value = false;
      c.documentTypes.assignAll(types);
      c.isLoading.value = false;
      c.isDocumentVerify.value = true;
      expect(c.overallStatus, WorkerOverallStatus.verified);
      expect(c.showsVerifiedBadge, isTrue);
      c.isDocumentVerify.value = false;
      expect(c.showsVerifiedBadge, isFalse);
    });

    test('loaded with no signed-in worker (empty uid): no badge', () {
      MyAppState.currentUser = null;
      c.isLoading.value = false;
      expect(c.showsVerifiedBadge, isFalse);
    });
  });

  group('on screen', () {
    Widget host(Widget child) => ChangeNotifierProvider(
      create: (_) => DarkThemeProvider(),
      child: GetMaterialApp(
        debugShowCheckedModeBanner: false,
        theme: DsTheme.light(),
        translationsKeys: const {'en_US': enUS},
        locale: const Locale('en', 'US'),
        home: Scaffold(body: Center(child: child)),
      ),
    );

    final Finder badgeIcon = find.byIcon(Icons.verified);

    testWidgets('the own name follows the live state, as the Profile identity card builds it', (tester) async {
      addTearDown(Get.reset);
      final VerificationController c = VerificationController();
      MyAppState.currentUser = User(id: 'w1', firstName: 'Awa', lastName: 'Ndiaye', isDocumentVerify: false);
      await tester.pumpWidget(host(Obx(() {
        final bool verified = c.showsVerifiedBadge;
        return Text.rich(
          TextSpan(children: [TextSpan(text: MyAppState.currentUser!.fullName()), if (verified) VerifiedBadge.span(size: 18)]),
          textAlign: TextAlign.center,
        );
      })));
      expect(badgeIcon, findsNothing);

      // The listeners answer: documents approved, the provider's flag true.
      c.verificationRequired.value = true;
      c.documentTypes.assignAll(types);
      c.uploaded.value = upload('approved');
      c.isDocumentVerify.value = true;
      c.isLoading.value = false;
      await tester.pump();
      expect(badgeIcon, findsOneWidget);
      expect(tester.widget<Icon>(badgeIcon).size, 18);
      expect(tester.widget<Icon>(badgeIcon).color, const Color(0xFF0FBF00));

      // A document is rejected afterwards: the badge goes at once.
      c.uploaded.value = upload('rejected');
      await tester.pump();
      expect(badgeIcon, findsNothing);
    });

    testWidgets('"My Provider": the provider\'s badge from its parsed users document', (tester) async {
      addTearDown(Get.reset);
      Widget providerName(Map<String, dynamic> json) {
        final User provider = User.fromJson(json);
        return VerifiedName(verified: VerifiedRules.documents(provider.isDocumentVerify), child: Text(provider.fullName()));
      }

      await tester.pumpWidget(host(providerName({'id': 'p1', 'firstName': 'Jean', 'lastName': 'Kamga', 'isDocumentVerify': true})));
      expect(badgeIcon, findsOneWidget);
      expect(tester.getRect(badgeIcon).left, greaterThanOrEqualTo(tester.getRect(find.text('Jean Kamga')).right));

      for (final Object? flag in [false, null, 'true']) {
        await tester.pumpWidget(host(providerName({'id': 'p1', 'firstName': 'Jean', 'lastName': 'Kamga', 'isDocumentVerify': flag})));
        expect(badgeIcon, findsNothing, reason: 'flag $flag');
      }
      await tester.pumpWidget(host(providerName({'id': 'p1', 'firstName': 'Jean', 'lastName': 'Kamga'})));
      expect(badgeIcon, findsNothing, reason: 'no flag');
    });
  });
}
