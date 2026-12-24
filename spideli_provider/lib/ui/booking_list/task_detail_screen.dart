import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/model/onprovider_order_model.dart';
import 'package:spideliprovider/services/booking_notifier.dart';
import 'package:spideliprovider/services/booking_push.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/region_service.dart';
import 'package:spideliprovider/services/task_job_service.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/ui/booking_list/task_file_picker.dart';
import 'package:spideliprovider/ui/booking_list/task_form_screen.dart';
import 'package:spideliprovider/ui/booking_list/task_job_section.dart';
import 'package:spideliprovider/ui/chat_screen/full_screen_image_viewer.dart';
import 'package:spideliprovider/utils/task_job_rules.dart';
import 'package:spideliprovider/utils/transaction_guard.dart';
import 'package:url_launcher/url_launcher.dart';

/// One task of a job, live: what it is, its files and comments. The provider
/// edits or removes it until it is done or paid, marks it in progress or done
/// while the job is on, adds files and comments.
class TaskDetailScreen extends StatefulWidget {
  const TaskDetailScreen({super.key, required this.order, required this.taskId});

  final OnProviderOrderModel order;
  final String taskId;

  @override
  State<TaskDetailScreen> createState() => _TaskDetailScreenState();
}

class _TaskDetailScreenState extends State<TaskDetailScreen> {
  final TextEditingController _comment = TextEditingController();
  bool _busy = false;
  String _taskWorkerId = '';

  /// The task's title as last shown, for the comment push.
  String _taskTitle = '';

  OnProviderOrderModel get _order => widget.order;

  String get _uid => FireStoreUtils.getCurrentUid();

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  /// Runs [action] once at a time; a failure is said, never a half state.
  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      TransactionGuard.show(e, refused: "Something went wrong. Please try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm({required String title, required String message, required String action, required IconData icon, bool destructive = false}) async {
    final bool? sure = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => DsDialog(
        title: title,
        message: message,
        icon: icon,
        destructive: destructive,
        primaryLabel: action,
        onPrimary: () => Navigator.pop(dialogContext, true),
        secondaryLabel: "Cancel".tr,
        onSecondary: () => Navigator.pop(dialogContext, false),
      ),
    );
    return sure == true;
  }

  /// In progress, then (client point 71) the customer is told: the provider
  /// who started it is not.
  Future<void> _start(BookingTask task) => _run(() async {
        void started() => unawaited(BookingNotifier.notifyTask(BookingEvent.taskStarted, _order, taskTitle: task.title, taskPrice: task.price));

        await TaskJobService.setStatus(bookingId: _order.id, taskId: widget.taskId, status: BookingTask.inProgress, by: _uid, onLate: started);
        started();
      });

  Future<void> _finish(BookingTask task) async {
    if (!await _confirm(title: "Mark this task as done?".tr, message: "The customer sees it straight away, and it cannot be undone.".tr, action: "Mark as done".tr, icon: Icons.task_alt_rounded)) return;
    await _run(() async {
      void done() {
        unawaited(BookingNotifier.notifyTask(BookingEvent.taskDone, _order, taskTitle: task.title, taskPrice: task.price));
        if (TaskJob.isPerTask(_order.stored) && !task.paid) unawaited(BookingNotifier.notifyTask(BookingEvent.taskPaymentDue, _order, taskTitle: task.title, taskPrice: task.price));
      }

      await TaskJobService.setStatus(bookingId: _order.id, taskId: widget.taskId, status: BookingTask.done, by: _uid, onLate: done);
      done();
    });
  }

  Future<void> _remove() async {
    if (!await _confirm(title: "Remove this task?".tr, message: "Its comments are removed with it.".tr, action: "Remove".tr, icon: Icons.delete_outline_rounded, destructive: true)) return;
    await _run(() async {
      final int mark = TransactionGuard.mark();
      await TaskJobService.removeTask(_order.id, widget.taskId);
      if (mounted && !TransactionGuard.leftSince(mark)) Get.back();
    });
  }

  Future<void> _sendComment() async {
    final String text = _comment.text.trim();
    if (text.isEmpty) return;
    await _run(() async {
      await TaskJobService.addComment(bookingId: _order.id, taskId: widget.taskId, userId: _uid, text: text);
      _comment.clear();
      unawaited(BookingNotifier.notifyTask(BookingEvent.taskComment, _order, taskWorkerId: _taskWorkerId, taskTitle: _taskTitle));
    });
  }

  Future<void> _addFile() async {
    final PickedTaskFile? picked = await pickTaskFile(context);
    if (picked == null) return;
    await _run(() async {
      final TaskFile uploaded = await TaskJobService.uploadFile(bookingId: _order.id, taskId: widget.taskId, file: picked.file, name: picked.name);
      await TaskJobService.addFiles(bookingId: _order.id, taskId: widget.taskId, files: [uploaded]);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.dsLayout;
    return DsScaffold(
      title: "Task".tr,
      maxContentWidth: DsLayout.contentMax,
      body: StreamBuilder<BookingTask?>(
        stream: TaskJobService.taskStream(_order.id, widget.taskId),
        builder: (context, snapshot) {
          if (snapshot.hasError) return DsErrorState(message: "Something went wrong".tr);
          if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) return const DsSkeletonDetail();
          final BookingTask? task = snapshot.data;
          if (task == null) return DsEmptyState(icon: Icons.event_busy_outlined, title: "This task is no longer available.".tr);
          _taskWorkerId = task.workerId ?? '';
          _taskTitle = task.title;
          return Column(
            children: [
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(l.gutter, DsSpace.lg, l.gutter, DsSpace.xl),
                  children: [
                    _summary(context, task),
                    ..._actions(context, task),
                    DsSectionHeader(title: "Files".tr, icon: Icons.attach_file_rounded),
                    _files(context, task),
                    DsSectionHeader(title: "Comments".tr, icon: Icons.chat_bubble_outline_rounded),
                    _comments(context),
                  ],
                ),
              ),
              DsStickyBar(
                child: Row(
                  children: [
                    Expanded(child: DsTextField(controller: _comment, hint: "Add a comment".tr, minLines: 1, maxLines: 4, textCapitalization: TextCapitalization.sentences)),
                    const DsGap(DsSpace.sm),
                    DsIconButton(icon: Icons.send_rounded, semanticLabel: "Send".tr, variant: DsIconButtonVariant.filled, onPressed: _busy ? null : _sendComment),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _summary(BuildContext context, BookingTask task) {
    final t = context.dsText;
    return DsCard.outlined(
      padding: const EdgeInsets.all(DsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Text(task.title, style: t.titleSm)),
              const DsGap(DsSpace.sm),
              TaskStatusBadge(task: task),
            ],
          ),
          if (task.description.isNotEmpty) ...[const DsGap(DsSpace.sm), Text(task.description, style: t.body)],
          const DsGap(DsSpace.md),
          Wrap(
            spacing: DsSpace.sm,
            runSpacing: DsSpace.xs,
            children: [
              if (task.date != null) DsBadge(label: DateFormat('dd MMM yyyy').format(task.date!.toDate()), icon: Icons.event_outlined, small: true),
              DsBadge(label: amountShow(amount: task.price.toString(), currency: RegionService.currencyForBooking(_order.regionId)), icon: Icons.payments_outlined, small: true),
              DsBadge(label: (task.paid ? "Paid" : "To pay").tr, tone: task.paid ? DsTone.success : DsTone.warning, small: true),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _actions(BuildContext context, BookingTask task) {
    final bool working = TaskJob.canChangeTasks(_order.stored) && !task.isDone;
    return [
      if (working) ...[
        const DsGap(DsSpace.md),
        Row(
          children: [
            if (!task.isInProgress) ...[
              Expanded(child: DsButton.secondary(label: "Start task".tr, icon: Icons.play_arrow_rounded, expand: true, onPressed: _busy ? null : () => _start(task))),
              const DsGap(DsSpace.md),
            ],
            Expanded(child: DsButton.primary(label: "Mark as done".tr, icon: Icons.task_alt_rounded, expand: true, onPressed: _busy ? null : () => _finish(task))),
          ],
        ),
      ],
      if (task.canEdit && TaskJob.canChangeTasks(_order.stored)) ...[
        const DsGap(DsSpace.md),
        Row(
          children: [
            Expanded(child: DsButton.tonal(label: "Edit".tr, icon: Icons.edit_outlined, expand: true, onPressed: () => Get.to(() => TaskFormScreen(order: _order, task: task)))),
            const DsGap(DsSpace.md),
            Expanded(child: DsButton.dangerTonal(label: "Remove".tr, icon: Icons.delete_outline_rounded, expand: true, onPressed: _busy ? null : _remove)),
          ],
        ),
      ],
    ];
  }

  Widget _files(BuildContext context, BookingTask task) {
    return Wrap(
      spacing: DsSpace.sm,
      runSpacing: DsSpace.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final TaskFile file in task.files)
          file.isImage
              ? Semantics(
                  button: true,
                  label: file.name,
                  child: InkWell(
                    borderRadius: DsRadius.brMd,
                    onTap: () => Get.to(() => FullScreenImageViewer(imageUrl: file.url)),
                    child: DsImage(url: file.url, height: 88, width: 88, radius: DsRadius.md),
                  ),
                )
              : DsButton.secondary(
                  label: file.name.isEmpty ? "Document".tr : file.name,
                  icon: Icons.description_outlined,
                  size: DsButtonSize.sm,
                  onPressed: () => launchUrl(Uri.parse(file.url), mode: LaunchMode.externalApplication),
                ),
        if (TaskJob.canChangeTasks(_order.stored) && task.files.length < TaskJob.maxFilesPerTask) DsButton.tonal(label: "Add file".tr, icon: Icons.add_rounded, size: DsButtonSize.sm, onPressed: _busy ? null : _addFile),
      ],
    );
  }

  Widget _comments(BuildContext context) {
    final t = context.dsText;
    return StreamBuilder<List<TaskComment>>(
      stream: TaskJobService.commentsStream(_order.id, widget.taskId),
      builder: (context, snapshot) {
        if (snapshot.hasError) return DsErrorState(message: "Something went wrong".tr);
        if (!snapshot.hasData) return const DsSkeletonList(itemCount: 2, leading: false, trailing: false);
        if (snapshot.data!.isEmpty) return DsEmptyState(icon: Icons.chat_bubble_outline_rounded, title: "No comments yet".tr, compact: true);
        return Column(
          children: [
            for (final TaskComment comment in snapshot.data!)
              DsCard.outlined(
                margin: const EdgeInsets.only(bottom: DsSpace.sm),
                padding: const EdgeInsets.all(DsSpace.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text(comment.roleLabel.tr, style: t.labelSm)),
                        if (comment.createdAt != null) Text(DateFormat('dd MMM, hh:mm a').format(comment.createdAt!.toDate()), style: t.caption),
                      ],
                    ),
                    const DsGap(DsSpace.xs),
                    Text(comment.text, style: t.body),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}
