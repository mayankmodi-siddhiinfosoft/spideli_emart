import 'package:spideliprovider/controller/all_workers_controller.dart';
import 'package:spideliprovider/controller/worker_verification_controller.dart';
import 'package:spideliprovider/model/worker_verification.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/ui/add_worker/add_or_update_worker.dart';
import 'package:spideliprovider/ui/dashboard/dashboard_screen.dart';
import 'package:spideliprovider/ui/worker/worker_document_review_screen.dart';
import 'package:spideliprovider/ui/worker/worker_verification_screen.dart';
import 'package:spideliprovider/utils/account_removal.dart';
import 'package:spideliprovider/utils/dark_theme_provider.dart';
import 'package:spideliprovider/utils/account_status.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';

/// Workers directory (archetype G): avatar contact rows with an online status
/// dot, salary badge and a destructive action, in a 1/2/3 column adaptive
/// grid. This screen is a drawer tab of [DashBoardScreen], and it already had
/// its own Scaffold, so it keeps exactly one (as a [DsScaffold] without a bar).
class AllWorkersScreen extends StatelessWidget {
  const AllWorkersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    // Subscribes the page to theme changes.
    Provider.of<DarkThemeProvider>(context);
    return GetX<AllWorkersController>(
        init: AllWorkersController(),
        builder: (controller) {
          final l = context.dsLayout;
          return DsScaffold(
            maxContentWidth: DsLayout.wideMax,
            body: DsAsync(
              isLoading: false,
              isEmpty: controller.user.isEmpty,
              empty: DsEmptyState(
                icon: Icons.groups_outlined,
                title: 'Worker not available.'.tr,
                message: 'Add your team members so you can assign them to bookings.'.tr,
              ),
              // Each worker's overall verification status, computed live from
              // their required documents (never from isDocumentVerify alone).
              builder: (_) => GetX<WorkerVerificationController>(
                init: WorkerVerificationController(),
                global: false,
                builder: (verification) => Column(
                  children: [
                    // Worker verification: the provider reviews its workers'
                    // documents (approve / reject) from here.
                    Padding(
                      padding: EdgeInsets.fromLTRB(l.gutter, DsSpace.md, l.gutter, 0),
                      child: DsCard.outlined(
                        padding: EdgeInsets.zero,
                        onTap: () => Get.to(() => const WorkerVerificationScreen())!.then((_) => controller.getData()),
                        child: DsListTile(
                          title: 'Worker verification'.tr,
                          subtitle: verification.isLoading.value || verification.loadFailed.value
                              ? 'Review and approve your workers\' documents'.tr
                              : [WorkerOverallStatus.pending, WorkerOverallStatus.actionRequired, WorkerOverallStatus.verified]
                                  .map((s) => '${s.label}: ${verification.countOf(s)}')
                                  .join(' · '),
                          leadingIcon: Icons.verified_user_outlined,
                          leadingTone: DsTone.brand,
                          showChevron: true,
                        ),
                      ),
                    ),
                    Expanded(
                      child: GridView.builder(
                        padding: EdgeInsets.fromLTRB(l.gutter, DsSpace.md, l.gutter, DsSpace.huge + DsSpace.xxl),
                        gridDelegate: DsLayout.gridDelegate(maxItemWidth: 420, mainAxisExtent: 136),
                        itemCount: controller.user.length,
                        itemBuilder: (context, index) {
                          return DsFadeSlideIn(
                            index: index,
                            child: buildCategoryItem(controller.user[index], context, controller, verification),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
            floatingActionButton: FloatingActionButton.extended(
              onPressed: () {
                Get.to(const AddOrUpdateWorkerScreen())!.then((value) {
                  if (value != null) {
                    controller.getData();
                  }
                });
              },
              icon: const Icon(Icons.person_add_alt_1_rounded),
              label: Text('Add Worker'.tr),
            ),
          );
        });
  }

  Widget buildCategoryItem(User model, BuildContext context, controller, WorkerVerificationController verification) {
    final c = context.dsColors;
    final t = context.dsText;
    final bool isOnline = model.online == true;
    // F33: a worker whose document is gone (black) is neither edited nor
    // reviewed; only its delete stays, so the provider can tidy up.
    return Obx(() {
      final bool gone = verification.markOf(model).isDeleted;
      return DsCard.outlined(
      padding: const EdgeInsets.all(DsSpace.md),
      semanticLabel: model.fullName(),
      onTap: gone ? null : () async {
        Get.to(const AddOrUpdateWorkerScreen(), arguments: {
          "User": model,
          // Client point 111 / F33: the badge decision shown on this card.
          "mark": verification.markOf(model),
        })!
            .then((value) {
          if (value != null) {
            controller.getData();
          }
        });
      },
      child: Row(
        children: [
          DsAvatar(
            imageUrl: model.profilePictureURL,
            name: model.fullName(),
            size: 54,
            ring: isOnline,
            statusTone: isOnline ? DsTone.success : DsTone.neutral,
          ),
          const DsGap(DsSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Client point 111 / F33: green after a verified worker's
                // name (live flag and the documents status shown on this
                // row), grey otherwise, black once its document is gone.
                Obx(
                  () => AccountName(
                    mark: verification.markOf(model),
                    child: Text(
                      model.firstName + ' ' + model.lastName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.titleSm,
                    ),
                  ),
                ),
                const DsGap(DsSpace.xxs),
                Text(
                  model.email,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.bodySm,
                ),
                const DsGap(DsSpace.sm),
                Row(
                  children: [
                    DsStatusChip(
                      label: model.online == false ? "Offline".tr : "Online".tr,
                      tone: isOnline ? DsTone.success : DsTone.neutral,
                      pulse: isOnline,
                    ),
                    const DsGap(DsSpace.sm),
                    Flexible(
                      child: Text(
                        amountShow(amount: model.salary!),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.labelSm.withColor(c.textSecondary).tabular,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (!gone) Obx(() {
            final WorkerOverallStatus status = verification.stateOf(verification.liveOf(model));
            return DsIconButton(
              icon: status.icon,
              semanticLabel: '${'Documents'.tr}: ${status.label}',
              variant: DsIconButtonVariant.tonal,
              color: c.tone(status.tone).strong,
              size: 36,
              onPressed: () => Get.to(() => WorkerDocumentReviewScreen(workerId: model.id))!.then((_) => controller.getData()),
            );
          }),
          if (!gone) const DsGap(DsSpace.xs),
          DsIconButton(
            icon: Icons.delete_outline_rounded,
            semanticLabel: 'Delete'.tr,
            variant: DsIconButtonVariant.tonal,
            color: c.dangerStrong,
            size: 36,
            onPressed: () {
              _deleteWorker(model, controller);
            },
          ),
        ],
      ),
    );
    });
  }

  /// Spec F30: the website deletes the worker's sign-in and profile. The list
  /// refreshes in place.
  Future<void> _deleteWorker(User model, AllWorkersController controller) {
    final String name = model.fullName().trim().isNotEmpty ? model.fullName().trim() : model.email;
    return AccountRemovalFlow.staff(
      uuid: model.id,
      title: 'Delete worker',
      question: 'Are you sure you want to delete the worker {0}? They will no longer be able to sign in.'.tr.replaceAll('{0}', name),
      done: () async => controller.getData(),
    );
  }
}
