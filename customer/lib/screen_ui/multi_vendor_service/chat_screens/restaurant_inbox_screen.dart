import 'package:customer/utils/deleted_account.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/models/inbox_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/multi_vendor_service/chat_screens/widgets/chat_widgets.dart';
import 'package:customer/screen_ui/multi_vendor_service/verified_names.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/widget/firebase_pagination/src/firestore_pagination.dart';
import 'package:customer/widget/firebase_pagination/src/models/view_type.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../service/fire_store_utils.dart';
import '../../../themes/show_toast_dialog.dart';
import 'chat_screen.dart';
import 'package:customer/utils/section_words.dart';

/// Archetype **J — inbox**. Same rows as the driver inbox, with a store
/// avatar and its own empty copy.
class RestaurantInboxScreen extends StatelessWidget {
  const RestaurantInboxScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DsScaffold(
      title: SectionWords.pick("Restaurant Inbox", "Store Inbox"),
      maxContentWidth: DsLayout.contentMax,
      body: FirestorePagination(
        query: FireStoreUtils.orderInboxQuery(uid: FireStoreUtils.getCurrentUid(), chatType: Constant.userRoleVendor),
        //item builder type is compulsory.
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(vertical: DsSpace.sm),
        itemBuilder: (context, documentSnapshots, index) {
          final data = documentSnapshots[index].data() as Map<String, dynamic>?;
          InboxModel inboxModel = InboxModel.fromJson(data!);

          // The other party: the thread is shared with the order's other chat,
          // so the badge counts only this peer's messages.
          final String peerId = inboxModel.receiverId == FireStoreUtils.getCurrentUid() ? (inboxModel.senderId ?? '') : (inboxModel.receiverId ?? '');
          return FutureBuilder<UserModel?>(
            future: FireStoreUtils.personOf(peerId),
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const _InboxRowSkeleton();
              } else {
                // No profile: the account no longer exists (spec F30), its messages
                // stay. Not read (offline, refused): unknown, the chat finds it.
                UserModel? restaurant = snapshot.data;
                final String peerName = restaurant?.fullName() ?? (snapshot.hasError ? '-' : DeletedAccount.label);
                // The store's badge (F33): the owner's selected store, else the
                // owner; black when the store or its owner is gone.
                final Future<AccountMark> peerMark = ChatVerified.mark(chatType: Constant.userRoleVendor, receivedId: peerId, storeId: restaurant?.vendorID);
                return DsFadeSlideIn(
                  index: index,
                  child: ChatInboxRow(
                    // The thread the chat screen opens and marks seen (ChatController.threadId).
                    threadId: inboxModel.orderId,
                    peerId: peerId,
                    name: peerName,
                    // The store rule: the owner's selected store, else the owner.
                    markFuture: peerMark,
                    imageUrl: restaurant?.profilePictureURL,
                    time: Constant.timestampToDate(inboxModel.createdAt!),
                    subtitle: "${"Order".tr} ${Constant.orderId(orderId: inboxModel.orderId.toString())}",
                    onTap: () async {
                      ShowToastDialog.showLoader("Please wait".tr);
                      UserModel? customer = await FireStoreUtils.getUserProfile(FireStoreUtils.getCurrentUid());

                      ShowToastDialog.closeLoader();

                      Get.to(
                        const ChatScreen(),
                        arguments: {
                          "senderName": customer?.fullName() ?? Constant.userModel?.fullName(),
                          "senderId": customer?.id ?? FireStoreUtils.getCurrentUid(),
                          "senderProfileUrl": customer?.profilePictureURL,
                          "receivedName": peerName,
                          "receivedId": restaurant?.id ?? peerId,
                          "receivedProfileUrl": restaurant?.profilePictureURL,
                          "orderId": inboxModel.orderId,
                          "token": restaurant?.fcmToken,
                          "chatType": Constant.userRoleVendor,
                          "receivedMark": await peerMark,
                        },
                      );
                    },
                  ),
                );
              }
            },
          );
        },

        shrinkWrap: true,
        onEmpty: DsEmptyState(icon: Icons.storefront_outlined, title: "No Conversion found".tr, message: "Messages with stores appear here.".tr),
        // orderBy is compulsory to enable pagination
        //Change types customerId
        viewType: ViewType.list,
        initialLoader: const DsSkeletonList(itemCount: 5),
        // to fetch real-time data
        isLive: true,
      ),
    );
  }
}

/// Placeholder while a conversation's profile is being resolved.
class _InboxRowSkeleton extends StatelessWidget {
  const _InboxRowSkeleton();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg, vertical: DsSpace.xs),
      child: DsShimmer(
        child: Row(
          children: [
            DsSkeleton.circle(size: 48),
            const DsGap(DsSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: double.infinity, child: DsSkeleton.line(height: 14)),
                  const DsGap(DsSpace.sm),
                  DsSkeleton.line(width: 140),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
