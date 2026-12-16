import 'dart:async';

import 'package:customer/constant/constant.dart';
import 'package:customer/models/onprovider_order_model.dart';
import 'package:customer/service/on_demand_notifier.dart';
import 'package:customer/service/task_job_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/task_job_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../multi_vendor_service/chat_screens/full_screen_image_viewer.dart';
import 'task_job_section.dart';

/// One task of a job, live: what it is, its files, what it costs and its
/// comments. The customer sees its progress and comments; they approve nothing.
/// They pay on the booking, every task that can be paid at once.
class TaskDetailScreen extends StatefulWidget {
  const TaskDetailScreen({super.key, required this.bookingId, required this.taskId});

  final String bookingId;
  final String taskId;

  @override
  State<TaskDetailScreen> createState() => _TaskDetailScreenState();
}

class _TaskDetailScreenState extends State<TaskDetailScreen> {
  final TextEditingController _comment = TextEditingController();
  bool _sending = false;
  String? _taskWorkerId;

  /// The task's title as last shown, for the comment push.
  String _taskTitle = '';

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _send(OnProviderOrderModel? order) async {
    final String text = _comment.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await TaskJobService.addComment(bookingId: widget.bookingId, taskId: widget.taskId, text: text);
      _comment.clear();
      if (order != null) unawaited(OnDemandNotifier.taskComment(order, taskWorkerId: _taskWorkerId, taskTitle: _taskTitle));
    } catch (e) {
      ShowToastDialog.showToast("Something went wrong. Please try again.".tr);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.dsLayout;
    return DsScaffold(
      appBar: DsAppBar(title: "Task".tr),
      maxContentWidth: DsLayout.contentMax,
      body: StreamBuilder<Map<String, dynamic>?>(
        stream: TaskJobService.bookingStream(widget.bookingId),
        builder: (context, bookingSnapshot) {
          final Map<String, dynamic>? data = bookingSnapshot.data;
          final OnProviderOrderModel? order = data == null ? null : OnProviderOrderModel.fromJson(data);
          return StreamBuilder<BookingTask?>(
            stream: TaskJobService.taskStream(widget.bookingId, widget.taskId),
            builder: (context, snapshot) {
              if (snapshot.hasError) return DsErrorState(message: "Something went wrong".tr);
              if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) return const DsSkeletonDetail();
              final BookingTask? task = snapshot.data;
              if (task == null) return DsEmptyState(icon: Icons.event_busy_outlined, title: "This task is no longer available.".tr);
              _taskWorkerId = task.workerId;
              _taskTitle = task.title;
              return Column(
                children: [
                  Expanded(
                    child: ListView(
                      padding: EdgeInsets.fromLTRB(l.gutter, DsSpace.lg, l.gutter, DsSpace.xl),
                      children: [
                        _summary(context, order, task),
                        if (task.files.isNotEmpty) ...[
                          DsSectionHeader(title: "Files".tr, icon: Icons.attach_file_rounded),
                          _files(context, task),
                        ],
                        DsSectionHeader(title: "Comments".tr, icon: Icons.chat_bubble_outline_rounded),
                        _comments(context),
                      ],
                    ),
                  ),
                  DsStickyBar(
                    child: Row(
                      children: [
                        Expanded(
                          child: DsTextField(controller: _comment, hint: "Add a comment".tr, minLines: 1, maxLines: 4, textCapitalization: TextCapitalization.sentences),
                        ),
                        const DsGap(DsSpace.sm),
                        DsIconButton(icon: Icons.send_rounded, semanticLabel: "Send".tr, variant: DsIconButtonVariant.filled, onPressed: _sending ? null : () => _send(order)),
                      ],
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget _summary(BuildContext context, OnProviderOrderModel? order, BookingTask task) {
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
              DsBadge(label: Constant.amountShow(amount: task.price.toString(), currency: RegionService.currencyForRecord(order?.regionId)), icon: Icons.payments_outlined, small: true),
              DsBadge(label: (task.paid ? "Paid" : "To pay").tr, tone: task.paid ? DsTone.success : DsTone.warning, small: true),
            ],
          ),
        ],
      ),
    );
  }

  Widget _files(BuildContext context, BookingTask task) {
    return Wrap(
      spacing: DsSpace.sm,
      runSpacing: DsSpace.sm,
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
      ],
    );
  }

  Widget _comments(BuildContext context) {
    final t = context.dsText;
    return StreamBuilder<List<TaskComment>>(
      stream: TaskJobService.commentsStream(widget.bookingId, widget.taskId),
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
