import 'package:driver/app/chat_screens/chat_screen.dart';
import 'package:driver/constant/collection_name.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/models/inbox_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/widget/chat_unread_badge.dart';
import 'package:driver/widget/firebase_pagination/src/firestore_pagination.dart';
import 'package:driver/widget/firebase_pagination/src/models/view_type.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:driver/widget/account_mark_of.dart';

/// Driver inbox (archetype J): one card per order conversation, with the
/// customer's avatar, the order id, when it was last touched and a live
/// badge with the number of unread messages in that conversation
/// ([ChatUnreadBadge]; opening the chat marks them seen).
class DriverInboxScreen extends StatelessWidget {
  const DriverInboxScreen({super.key});

  /// Null when the account no longer exists; throws when it cannot be read.
  static Future<UserModel?> _person(String id) async {
    final snap = await FireStoreUtils.fireStore.collection(CollectionName.users).doc(id).get();
    return snap.exists ? UserModel.fromJson(snap.data()!) : null;
  }

  @override
  Widget build(BuildContext context) {
    return DsScaffold(
      backgroundColor: context.dsColors.background,
      // appBar: AppBar(
      //   backgroundColor: isDark ? AppThemeData.surfaceDark : AppThemeData.surface,
      //   centerTitle: false,
      //   titleSpacing: 0,
      //   title: Text(
      //     "Driver Inbox".tr,
      //     textAlign: TextAlign.start,
      //     style: TextStyle(
      //       fontFamily: AppThemeData.medium,
      //       fontSize: 16,
      //       color: isDark ? AppThemeData.grey50 : AppThemeData.grey900,
      //     ),
      //   ),
      // ),
      body: DsResponsive(
        child: FirestorePagination(
          query: FireStoreUtils.fireStore
              .collection(CollectionName.chat)
              .where("sender_receiver_id", arrayContains: FireStoreUtils.getCurrentUid())
              .where('chatType', isEqualTo: Constant.userRoleDriver)
              .where('type', isEqualTo: 'orderChat')
              .orderBy('createdAt', descending: true),
          //item builder type is compulsory.
          physics: const BouncingScrollPhysics(),
          itemBuilder: (context, documentSnapshots, index) {
            final data = documentSnapshots[index].data() as Map<String, dynamic>?;
            InboxModel inboxModel = InboxModel.fromJson(data!);
            final String otherId = (inboxModel.receiverId == FireStoreUtils.getCurrentUid() ? inboxModel.senderId : inboxModel.receiverId) ?? '';

            return FutureBuilder<UserModel?>(
                future: _person(otherId),
                builder: (context, snapshot) {
                  // Done without a person (a deleted account): the row still
                  // shows; it used to stay a skeleton for good.
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Padding(
                      padding: EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.xs, DsSpace.lg, DsSpace.xs),
                      child: DsSkeletonList(itemCount: 1, padding: EdgeInsets.zero),
                    );
                  } else {
                    UserModel? customerData = snapshot.data;
                    final bool deleted = customerData == null && !snapshot.hasError;
                    return DsFadeSlideIn(
                      index: index,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.xs, DsSpace.lg, DsSpace.xs),
                        child: _InboxCard(
                          // Client point 17: this printed the literal word
                          // "null" for a customer whose profile is gone.
                          name: customerData?.fullName() ?? (deleted ? "Deleted account".tr : "Customer".tr),
                          personId: otherId,
                          imageUrl: customerData?.profilePictureURL ?? '',
                          time: Constant.timestampToDate(inboxModel.createdAt!),
                          orderLabel: "${"Order".tr} ${Constant.orderId(orderId: inboxModel.orderId.toString())}",
                          orderId: inboxModel.orderId ?? '',
                          onTap: () async {
                            ShowToastDialog.showLoader("Please wait".tr);
                            UserModel? driverData = await FireStoreUtils.getUserProfile(FireStoreUtils.getCurrentUid());

                            ShowToastDialog.closeLoader();

                            // Client point 6: an inbox row whose customer (or
                            // the driver's own profile) could not be read threw
                            // here, so tapping the row did nothing.
                            if (driverData == null || customerData == null) {
                              ShowToastDialog.showToast(deleted ? "This account was deleted".tr : "This conversation could not be opened. Open it again from the order.".tr);
                              return;
                            }

                            Get.to(const ChatScreen(), arguments: {
                              "senderName": driverData.fullName(),
                              "senderId": driverData.id,
                              "senderProfileUrl": driverData.profilePictureURL,
                              "receivedName": customerData.fullName(),
                              "receivedId": customerData.id,
                              "receivedProfileUrl": customerData.profilePictureURL,
                              "orderId": inboxModel.orderId,
                              "token": customerData.fcmToken,
                              "chatType": Constant.userRoleDriver,
                            });
                          },
                        ),
                      ),
                    );
                  }
                });
          },

          shrinkWrap: true,
          onEmpty: DsEmptyState(
            icon: Icons.forum_outlined,
            compact: true,
            title: "No Conversion found".tr,
          ),
          // orderBy is compulsory to enable pagination
          //Change types customerId
          viewType: ViewType.list,
          initialLoader: const DsSkeletonList(),
          // to fetch real-time data
          isLive: true,
        ),
      ),
    );
  }
}

/// One conversation row.
class _InboxCard extends StatelessWidget {
  final String name;

  /// The other person (a customer): the badge after the name (F33).
  final String personId;
  final String imageUrl;
  final String time;
  final String orderLabel;
  final String orderId;
  final VoidCallback onTap;

  const _InboxCard({required this.name, required this.personId, required this.imageUrl, required this.time, required this.orderLabel, required this.orderId, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    return DsCard.outlined(
      onTap: onTap,
      padding: const EdgeInsets.all(DsSpace.md),
      child: Row(
        children: [
          DsAvatar(imageUrl: imageUrl, name: name, size: 48),
          const DsGap(DsSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: RecordName(
                        id: personId,
                        name: name,
                        textAlign: TextAlign.start,
                        style: t.titleSm.w600,
                      ),
                    ),
                    const DsGap(DsSpace.sm),
                    Text(
                      time,
                      textAlign: TextAlign.start,
                      style: t.caption.tabular,
                    ),
                  ],
                ),
                const DsGap(DsSpace.xs),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        orderLabel,
                        textAlign: TextAlign.start,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.bodySm.tabular,
                      ),
                    ),
                    ChatUnreadBadge(orderId: orderId),
                  ],
                ),
              ],
            ),
          ),
          const DsGap(DsSpace.sm),
          Icon(Icons.chevron_right_rounded, color: context.dsColors.textMuted),
        ],
      ),
    );
  }
}
