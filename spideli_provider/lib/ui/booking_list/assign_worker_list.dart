import 'dart:async';

import 'package:spideliprovider/services/provider_verification_gate.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/constant/show_toast_dialog.dart';
import 'package:spideliprovider/controller/assign_worker_controller.dart';
import 'package:spideliprovider/model/onprovider_order_model.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/model/worker_verification.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/booking_notifier.dart';
import 'package:spideliprovider/services/booking_push.dart';
import 'package:spideliprovider/services/worker_verification_service.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/utils/booking_response.dart';
import 'package:spideliprovider/utils/booking_settlement.dart';
import 'package:spideliprovider/utils/dark_theme_provider.dart';
import 'package:spideliprovider/utils/transaction_guard.dart';
import 'package:spideliprovider/utils/account_marks.dart';
import 'package:spideliprovider/utils/account_status.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';

class AssignWorkerList extends StatelessWidget {
  const AssignWorkerList({super.key});

  @override
  Widget build(BuildContext context) {
    // Keeps this widget subscribed to dark-mode changes; colors come from the DS.
    Provider.of<DarkThemeProvider>(context);
    return GetBuilder<AssignWorkerController>(
        init: AssignWorkerController(),
        builder: (controller) {
          final c = context.dsColors;
          final t = context.dsText;
          final l = context.dsLayout;

          return DsScaffold(
            title: "Worker List".tr,
            subtitle: controller.user.isEmpty ? null : '${controller.user.length} ${'online'.tr}',
            maxContentWidth: DsLayout.contentMax,
            body: controller.isLoading.value
                ? const DsSkeletonList(itemCount: 4)
                : controller.user.isEmpty
                ? DsEmptyState(
                    icon: Icons.groups_outlined,
                    title: "No online worker available".tr,
                    message: 'Workers appear here as soon as they come online.'.tr,
                  )
                : ListView.builder(
                    itemCount: controller.user.length + (controller.hiddenUnverified > 0 ? 1 : 0),
                    padding: EdgeInsets.fromLTRB(l.gutter, DsSpace.lg, l.gutter, DsSpace.xxxl),
                    itemBuilder: (context, index) {
                      if (controller.hiddenUnverified > 0) {
                        if (index == 0) {
                          return Padding(
                            padding: const EdgeInsets.only(bottom: DsSpace.md),
                            child: DsInlineAlert(
                              tone: DsTone.warning,
                              message: "Online workers whose documents are not approved cannot be assigned. Review them in Worker verification.".tr,
                            ),
                          );
                        }
                        index -= 1;
                      }
                      User worker = controller.user[index];
                      final bool selected = controller.selectedWorkerRadioTile.value == worker.id;
                      // Every required document uploaded and approved (or
                      // verification off); anyone else is greyed out with the
                      // reason and cannot be selected.
                      final bool assignable = controller.canAssign(worker);
                      final WorkerAssignmentRefusal? refusal = controller.refusalOf(worker);

                      return DsFadeSlideIn(
                        index: index,
                        child: Semantics(
                          inMutuallyExclusiveGroup: true,
                          selected: selected,
                          enabled: assignable,
                          child: DsCard.outlined(
                          margin: const EdgeInsets.only(bottom: DsSpace.md),
                          padding: const EdgeInsets.all(DsSpace.md),
                          borderColor: selected ? c.brand : null,
                          color: selected ? c.brandSoft : null,
                          semanticLabel: assignable || refusal == null
                              ? worker.fullName().toString()
                              : '${worker.fullName()}, ${WorkerVerificationRules.assignmentRefusalLabel(refusal).tr}',
                          onTap: () {
                            if (!assignable) {
                              ShowToastDialog.showToast(WorkerVerificationRules.assignmentRefusalMessage(refusal ?? WorkerAssignmentRefusal.unknown).tr);
                              return;
                            }
                            controller.selectedWorkerRadioTile.value = worker.id;
                            controller.fcmToken.value = worker.fcmToken.toString();
                            controller.update();
                          },
                          child: Opacity(
                          opacity: assignable ? 1 : 0.5,
                          child: Row(
                            children: [
                              DsAvatar(
                                imageUrl: worker.profilePictureURL != "" ? worker.profilePictureURL.toString() : placeholderImage,
                                name: worker.fullName().toString(),
                                size: 52,
                                ring: selected,
                                statusTone: DsTone.success,
                              ),
                              const DsGap(DsSpace.md),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    // Client point 111 / F33: green after a
                                    // verified worker's name, grey otherwise.
                                    AccountName(
                                      mark: controller.markOf(worker),
                                      child: Text(
                                        worker.fullName().toString(),
                                        style: t.titleSm,
                                      ),
                                    ),
                                    const DsGap(DsSpace.xs),
                                    Wrap(
                                      spacing: DsSpace.sm,
                                      runSpacing: DsSpace.xs,
                                      children: [
                                        DsStatusChip(label: "Online".tr, tone: DsTone.success, pulse: true),
                                        if (!assignable)
                                          DsStatusChip(
                                            label: WorkerVerificationRules.assignmentRefusalLabel(refusal ?? WorkerAssignmentRefusal.unknown).tr,
                                            tone: refusal == WorkerAssignmentRefusal.pendingReview ? DsTone.warning : DsTone.danger,
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const DsGap(DsSpace.sm),
                              Icon(
                                !assignable
                                    ? Icons.block_rounded
                                    : selected
                                        ? Icons.radio_button_checked_rounded
                                        : Icons.radio_button_unchecked_rounded,
                                color: selected ? c.brand : c.iconDefault,
                                size: 24,
                              ),
                            ],
                          ),
                          ),
                          ),
                        ),
                      );
                    }),
            bottomBar: DsStickyBar(
              child: DsButton.primary(
                label: 'Assign'.tr,
                icon: Icons.person_add_alt_1_rounded,
                expand: true,
                loading: controller.assigning,
                onPressed: () async {
                  if (controller.assigning) return;
                  if (controller.selectedWorkerRadioTile.value.isEmpty) {
                    ShowToastDialog.showToast('Please select worker.'.tr);
                    return;
                  }
                  controller.assigning = true;
                  controller.update();
                  try {
                    if (await ProviderVerificationGate.blocks()) return;
                    // F33: a worker deleted meanwhile is never assigned.
                    if (await AccountMarks.refuseDeleted(controller.selectedWorkerRadioTile.value, collection: AccountStatus.workers)) {
                      controller.selectedWorkerRadioTile.value = '';
                      controller.fcmToken.value = '';
                      unawaited(controller.getData());
                      return;
                    }
                    await _assign(controller);
                  } finally {
                    controller.assigning = false;
                    if (!controller.isClosed) controller.update();
                  }
                },
              ),
            ),
          );
        });
  }

  Future<void> _assign(AssignWorkerController controller) async {
    final int mark = TransactionGuard.mark();
    final OnProviderOrderModel order = controller.onProviderOrder.value;
    final String previousWorkerId = order.workerId ?? '';
    final String newWorkerId = controller.selectedWorkerRadioTile.value.toString();
    final User? selected = controller.user.firstWhereOrNull((w) => w.id == newWorkerId);
    final String token = controller.fcmToken.value;

    Future<void> assigned() async {
      // Also the model the list handed over.
      order.workerId = newWorkerId;
      order.status = ORDER_STATUS_ASSIGNED;
      // The new worker (worker_assigned), the previous one on a reassignment
      // (worker_unassigned) and the customer (worker_assigned_customer); nothing
      // when the same worker was picked again. Never blocks the assignment.
      unawaited(BookingNotifier.notify(
        ProviderBookingAction.assignWorker,
        order,
        previousWorkerId: previousWorkerId,
        workerToken: token,
      ));
      // Manual assignment log (spec 10), append-only.
      if (previousWorkerId != newWorkerId) {
        await TransactionGuard.after(() => FireStoreUtils.logWorkerAssignment(
              orderId: order.id,
              workerId: newWorkerId,
              workerName: selected?.fullName().trim() ?? '',
              previousWorkerId: previousWorkerId,
            ));
      }
    }

    ShowToastDialog.showLoader('Please wait...');
    Object? failure;
    try {
      // Assignment and reassignment: the worker's documents are validated again
      // at this moment, inside the write's transaction (live documents_verify
      // record + required types read from the server, never the flag alone).
      await TransactionGuard.requireOnline();
      final types = await WorkerVerificationService.requiredTypesFromServer();
      await TransactionGuard.run<void>(
        () async {
          final WorkerAssignmentRefusal? refusal = await WorkerVerificationService.assignWorker(orderId: order.id, workerId: newWorkerId, assignedStatus: ORDER_STATUS_ASSIGNED, types: types);
          if (refusal != null) throw _AssignmentRefused(refusal);
        },
        scope: 'worker:${order.id}:$newWorkerId',
        id: order.id,
        label: 'Booking',
        // The same worker picked again proves nothing by itself.
        checks: [
          previousWorkerId == newWorkerId
              ? GuardCheck('$PROVIDER_ORDER/${order.id}', field: 'status', values: const [ORDER_STATUS_ASSIGNED, ORDER_STATUS_ONGOING])
              : GuardCheck('$PROVIDER_ORDER/${order.id}', field: 'workerId', values: [newWorkerId]),
        ],
        precheck: false,
        onLate: assigned,
      );
      await assigned();
    } catch (e) {
      failure = e;
    } finally {
      ShowToastDialog.closeLoader();
    }
    if (failure is BookingClosedException) {
      ShowToastDialog.showToast(bookingClosedMessage(failure.status).tr);
    } else if (failure is _AssignmentRefused) {
      ShowToastDialog.showToast(WorkerVerificationRules.assignmentRefusalMessage(failure.refusal).tr);
      await controller.getData();
    } else if (failure != null) {
      TransactionGuard.show(failure, refused: 'Could not assign the worker. Check your connection and try again.');
    } else if (!TransactionGuard.leftSince(mark)) {
      Get.back();
    }
  }
}

/// The worker may not be given the booking: nothing was written.
class _AssignmentRefused implements Exception {
  const _AssignmentRefused(this.refusal);

  final WorkerAssignmentRefusal refusal;
}
