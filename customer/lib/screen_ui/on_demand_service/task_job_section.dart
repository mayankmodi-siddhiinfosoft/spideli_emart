import 'package:customer/constant/constant.dart';
import 'package:customer/models/onprovider_order_model.dart';
import 'package:customer/service/task_job_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/task_job_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

import 'on_demand_payment_screen.dart';
import 'task_detail_screen.dart';

/// The tasks of a job over several days, on the booking: its progress and the
/// list, live. Nothing for an ordinary booking.
class TaskJobSection extends StatelessWidget {
  const TaskJobSection({super.key, required this.order, this.focus = false});

  final OnProviderOrderModel order;

  /// The booking was opened from a push about one of its tasks (client point
  /// 71): the section scrolls into view once.
  final bool focus;

  /// Pays what can be paid now, read afresh: the amount is never the page's.
  Future<void> _pay() async {
    final List<BookingTask> paying;
    try {
      paying = await TaskJobService.payableNow(order.id).timeout(const Duration(seconds: 15));
    } catch (e) {
      ShowToastDialog.showToast("Something went wrong. Please try again.".tr);
      return;
    }
    if (paying.isEmpty) {
      ShowToastDialog.showToast("These tasks have been paid already.".tr);
      return;
    }
    Get.to(
      () => OnDemandPaymentScreen(),
      arguments: {
        'onDemandOrderModel': Rxn<OnProviderOrderModel>(order),
        'totalAmount': TaskJob.priceOf(paying),
        'isExtra': false,
        'payingTaskIds': [for (final BookingTask task in paying) task.id],
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!order.hasTasks) return const SizedBox.shrink();
    return focus ? ScrollIntoViewOnce(key: ValueKey('tasks-${order.id}'), child: _section(context)) : _section(context);
  }

  Widget _section(BuildContext context) {
    final t = context.dsText;
    final int done = order.tasksDone;
    final int count = order.tasksCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DsSectionHeader(title: "Tasks".tr, icon: Icons.checklist_rounded),
        DsCard.outlined(
          padding: const EdgeInsets.all(DsSpace.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DsProgressBar(value: count == 0 ? 0 : done / count, tone: DsTone.success),
              const DsGap(DsSpace.sm),
              Text("@done of @count tasks done".trParams({'done': '$done', 'count': '$count'}), style: t.bodySm),
              const DsGap(DsSpace.xs),
              Text((TaskJob.isPerTask(order.stored) ? "You pay task by task" : "You pay at the end").tr, style: t.caption),
            ],
          ),
        ),
        const DsGap(DsSpace.sm),
        StreamBuilder<List<BookingTask>>(
          stream: TaskJobService.tasksStream(order.id),
          builder: (context, snapshot) {
            if (snapshot.hasError) return DsErrorState(message: "Something went wrong".tr);
            if (!snapshot.hasData) return const DsSkeletonList(itemCount: 2, leading: false, trailing: false);
            final double payable = TaskJob.priceOf(TaskJob.payable(order.stored, snapshot.data!));
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final BookingTask task in snapshot.data!) _TaskTile(order: order, task: task),
                if (payable > 0)
                  Padding(
                    padding: const EdgeInsets.only(bottom: DsSpace.sm),
                    child: DsButton.primary(
                      label: "Pay tasks: @amount".trParams({'amount': Constant.amountShow(amount: payable.toString(), currency: RegionService.currencyForRecord(order.regionId))}),
                      icon: Icons.lock_outline_rounded,
                      size: DsButtonSize.lg,
                      expand: true,
                      onPressed: _pay,
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _TaskTile extends StatelessWidget {
  const _TaskTile({required this.order, required this.task});

  final OnProviderOrderModel order;
  final BookingTask task;

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    final c = context.dsColors;
    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.sm),
      padding: const EdgeInsets.all(DsSpace.md),
      onTap: () => Get.to(() => TaskDetailScreen(bookingId: order.id, taskId: task.id)),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(task.title, style: t.titleSm),
                const DsGap(DsSpace.xs),
                Text(
                  [if (task.date != null) DateFormat('dd MMM yyyy').format(task.date!.toDate()), Constant.amountShow(amount: task.price.toString(), currency: RegionService.currencyForRecord(order.regionId))].join(' · '),
                  style: t.bodySm,
                ),
                const DsGap(DsSpace.sm),
                Wrap(
                  spacing: DsSpace.sm,
                  runSpacing: DsSpace.xs,
                  children: [
                    TaskStatusBadge(task: task),
                    DsBadge(label: (task.paid ? "Paid" : "To pay").tr, tone: task.paid ? DsTone.success : DsTone.warning, small: true),
                    if (task.files.isNotEmpty) DsBadge(label: "${task.files.length}", icon: Icons.attach_file_rounded, small: true),
                  ],
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: c.textMuted),
        ],
      ),
    );
  }
}

/// A task's status, in one word.
class TaskStatusBadge extends StatelessWidget {
  const TaskStatusBadge({super.key, required this.task});

  final BookingTask task;

  @override
  Widget build(BuildContext context) {
    if (task.isDone) return DsBadge(label: "Done".tr, tone: DsTone.success, icon: Icons.check_rounded, small: true);
    if (task.isInProgress) return DsBadge(label: "In progress".tr, tone: DsTone.info, small: true);
    return DsBadge(label: "Pending".tr, small: true);
  }
}

/// Scrolls [child] to the top of the screen once, after the cards above it
/// have their size: a tapped task push opens the booking at its Tasks section.
class ScrollIntoViewOnce extends StatefulWidget {
  const ScrollIntoViewOnce({super.key, required this.child});

  final Widget child;

  /// How long the screen is given to settle (entrance animation, cards).
  static const Duration settle = Duration(milliseconds: 400);

  @override
  State<ScrollIntoViewOnce> createState() => _ScrollIntoViewOnceState();
}

class _ScrollIntoViewOnceState extends State<ScrollIntoViewOnce> {
  @override
  void initState() {
    super.initState();
    Future<void>.delayed(ScrollIntoViewOnce.settle, () {
      if (mounted) Scrollable.ensureVisible(context, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
