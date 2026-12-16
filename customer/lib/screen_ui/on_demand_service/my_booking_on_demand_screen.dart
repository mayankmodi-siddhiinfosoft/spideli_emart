import 'package:customer/widget/cancellation_info_view.dart';
import 'package:customer/screen_ui/multi_vendor_service/verified_names.dart';
import 'package:customer/utils/deleted_account.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/order_history_export.dart';
import 'package:customer/widget/order_history_export_button.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import '../../constant/constant.dart';
import '../../controllers/my_booking_on_demand_controller.dart';
import '../../models/onprovider_order_model.dart';
import '../../models/worker_model.dart';
import '../widgets/order_ui.dart';
import 'on_demand_order_details_screen.dart';

/// Archetype F – booking history. Pill tabs over status-led booking cards
/// with a schedule/worker recap block.
class MyBookingOnDemandScreen extends StatelessWidget {
  const MyBookingOnDemandScreen({super.key, this.showBack = false});

  /// True when opened on its own (a booking push without a usable booking),
  /// not as the dashboard's bookings tab.
  final bool showBack;

  @override
  Widget build(BuildContext context) {
    return GetX<MyBookingOnDemandController>(
      init: MyBookingOnDemandController(),
      builder: (controller) {
        final bool isLoading = controller.isLoading.value;
        final List<String> tabs = controller.tabTitles.toList();
        // Read here, not only in the lazy item builder below, so this builder
        // rebuilds when a booking's worker arrives (it is fetched after the
        // bookings): before, the Worker row never appeared.
        controller.workers.length;

        return DefaultTabController(
          length: controller.tabTitles.length,
          initialIndex: controller.tabTitles.indexOf(controller.selectedTab.value),
          child: DsScaffold(
            appBar: DsAppBar(
              title: "Booking History".tr,
              showBack: showBack,
              actions: [if (Constant.userModel != null) const OrderHistoryExportButton(kind: OrderHistoryKind.onDemand)],
              bottom: DsTabBar(
                // Shown in the app's language; `tabs` stays the keys that pick each
                // tab's bookings (they were shown in English, 15 Dec 2026).
                tabs: [for (final String t in tabs) t.tr],
                onTap: (index) {
                  controller.selectTab(controller.tabTitles[index]);
                },
              ),
            ),
            body:
                isLoading
                    ? const Padding(padding: EdgeInsets.all(DsSpace.lg), child: DsSkeletonList(itemCount: 4, trailing: false))
                    : TabBarView(
                      children:
                          tabs.map((title) {
                            final orders = controller.getOrdersForTab(title);

                            if (orders.isEmpty) {
                              return DsEmptyState(icon: Icons.event_busy_outlined, title: "No bookings found".tr);
                            }

                            return ListView.builder(
                              padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.lg, DsSpace.lg, DsSpace.xxxl),
                              itemCount: orders.length,
                              itemBuilder: (context, index) {
                                OnProviderOrderModel onProviderOrder = orders[index];
                                WorkerModel? worker = controller.getWorker(onProviderOrder.workerId);

                                return DsFadeSlideIn(
                                  index: index,
                                  child: _BookingCard(order: onProviderOrder, worker: worker),
                                );
                              },
                            );
                          }).toList(),
                    ),
          ),
        );
      },
    );
  }
}

/// One booking: status, service, price, OTP and the schedule recap.
class _BookingCard extends StatelessWidget {
  final OnProviderOrderModel order;
  final WorkerModel? worker;

  const _BookingCard({required this.order, required this.worker});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final bool showOtp =
        order.status != Constant.orderCompleted && order.status != Constant.orderCancelled && order.otp != null && order.otp!.isNotEmpty;

    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.lg),
      padding: const EdgeInsets.all(DsSpace.md),
      semanticLabel: order.provider.title.toString(),
      onTap: () {
        Get.to(() => OnDemandOrderDetailsScreen(), arguments: order);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DsImage(url: order.provider.photos.isNotEmpty ? order.provider.photos.first : Constant.placeHolderImage, height: 86, width: 86, radius: DsRadius.md),
              const DsGap(DsSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Service name and status share the first line; the price
                    // closes the row on the right, in tabular figures.
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: Text(order.provider.title.toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm)),
                        const DsGap(DsSpace.sm),
                        DsStatusChip(label: order.status.tr, status: order.status),
                      ],
                    ),
                    const DsGap(DsSpace.xs),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        OrderIdLine(id: order.id, compact: true, copyable: false),
                        const DsGap(DsSpace.sm),
                        Expanded(child: Align(alignment: AlignmentDirectional.centerEnd, child: buildPriceText(context, order))),
                      ],
                    ),
                    // "Cancelled by Customer · <reason>" on cancelled / rejected bookings.
                    CancellationInfoLine(status: order.status, fields: order, fallbackReason: order.reason, padding: const EdgeInsets.only(top: DsSpace.xs)),
                  ],
                ),
              ),
            ],
          ),
          if (showOtp) ...[
            const DsGap(DsSpace.md),
            DsCard.tinted(
              tone: DsTone.info,
              padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.sm),
              child: Row(
                children: [
                  Icon(Icons.pin_rounded, size: 18, color: c.tone(DsTone.info).strong),
                  const DsGap(DsSpace.sm),
                  Text("OTP :".tr, style: t.bodySm),
                  const DsGap(DsSpace.sm),
                  Text("${order.otp}", style: t.titleSm.withColor(c.tone(DsTone.info).strong).tabular),
                ],
              ),
            ),
          ],

          /// Bottom Details (Date, Provider, Worker)
          buildBottomDetails(context, order, worker),
        ],
      ),
    );
  }

  Widget buildPriceText(BuildContext context, OnProviderOrderModel order) {
    final c = context.dsColors;
    final t = context.dsText;
    final hasDiscount = order.provider.disPrice != "" && order.provider.disPrice != "0";
    final price = hasDiscount ? order.provider.disPrice.toString() : order.provider.price.toString();

    return Text(
      order.provider.priceUnit == 'Fixed' ? Constant.amountShow(amount: price, currency: RegionService.currencyForRecord(order.regionId)) : "${Constant.amountShow(amount: price, currency: RegionService.currencyForRecord(order.regionId))}/${'hr'.tr}",
      style: t.titleSm.withColor(c.brandStrong).tabular,
    );
  }

  Widget buildBottomDetails(BuildContext context, OnProviderOrderModel order, WorkerModel? worker) {
    final c = context.dsColors;
    return Container(
      margin: const EdgeInsets.only(top: DsSpace.md),
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.sm),
      decoration: BoxDecoration(color: c.surfaceAlt, borderRadius: DsRadius.brMd),
      child: Column(
        children: [
          detailRow(context, "Date & Time", DateFormat('dd-MMM-yyyy hh:mm a').format(order.scheduleDateTime!.toDate())),
          const DsDivider(spacing: DsSpace.sm),
          detailRow(context, "Provider", order.provider.authorName.toString(),
              valueWidget: BookingPersonValue(name: order.provider.authorName.toString(), markFuture: AccountMarks.documents(order.provider.author))),

          if (order.hasTasks) ...[const DsDivider(spacing: DsSpace.sm), detailRow(context, "Tasks", "@done of @count done".trParams({'done': '${order.tasksDone}', 'count': '${order.tasksCount}'}))],

          if (order.provider.priceUnit == "Hourly") ...[
            if (order.startTime != null) ...[const DsDivider(spacing: DsSpace.sm), detailRow(context, "Start Time", DateFormat('dd-MMM-yyyy hh:mm a').format(order.startTime!.toDate()))],
            if (order.endTime != null) ...[const DsDivider(spacing: DsSpace.sm), detailRow(context, "End Time", DateFormat('dd-MMM-yyyy hh:mm a').format(order.endTime!.toDate()))],
          ],

          if (worker != null) ...[
            const DsDivider(spacing: DsSpace.sm),
            detailRow(context, "Worker", worker.fullName().toString(),
                valueWidget: BookingPersonValue(name: worker.fullName().toString(), mark: AccountMark.flag(worker.isDocumentVerify == true))),
          ] else if ((order.workerId ?? '').trim().isNotEmpty)
            // A worker who is no longer there (F33): the row only once the
            // server says the account was deleted.
            MarkBuilder(
              future: AccountMarks.worker(order.workerId),
              builder: (context, mark) => !mark.isDeleted
                  ? const SizedBox.shrink()
                  : Column(
                      children: [
                        const DsDivider(spacing: DsSpace.sm),
                        detailRow(context, "Worker", DeletedAccount.label, valueWidget: BookingPersonValue(name: DeletedAccount.label, mark: mark)),
                      ],
                    ),
            ),
        ],
      ),
    );
  }

  Widget detailRow(BuildContext context, String label, String value, {Widget? valueWidget}) {
    return OrderMoneyRow(label: label.tr, value: value.tr, valueWidget: valueWidget);
  }
}

/// Client point 111 and F33: a person's name as a booking row's value, drawn
/// as the row draws its value text, followed by its badge: [mark] when known
/// at once (the worker's record), or [markFuture] (the provider's users
/// document, read once from the server and cached; black when gone). The
/// name shrinks, the badge stays. No name kept and the account deleted:
/// "Deleted account".
class BookingPersonValue extends StatelessWidget {
  const BookingPersonValue({super.key, required this.name, this.mark = AccountMark.none, this.markFuture});

  final String name;
  final AccountMark mark;
  final Future<AccountMark>? markFuture;

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    Widget named(AccountMark mark) {
      final String kept = name.trim();
      final String shown = (kept.isEmpty || kept == 'null') && mark.isDeleted ? DeletedAccount.label : name;
      final Widget text = Text(shown, textAlign: TextAlign.end, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodyStrong.tabular.withColor(c.textPrimary));
      return AccountName(mark: mark, size: 14, child: text);
    }

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: OrderUi.valueMaxWidth),
      child: markFuture != null ? MarkBuilder(future: markFuture, builder: (context, mark) => named(mark)) : named(mark),
    );
  }
}
