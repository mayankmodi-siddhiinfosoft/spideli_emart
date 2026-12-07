import 'package:customer/utils/deleted_account.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/models/inbox_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/multi_vendor_service/chat_screens/chat_screen.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/screen_ui/multi_vendor_service/verified_names.dart';
import 'package:customer/widget/firebase_pagination/src/fireStore_pagination.dart';
import 'package:customer/widget/firebase_pagination/src/models/view_type.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../service/fire_store_utils.dart';
import '../../themes/show_toast_dialog.dart';
import 'widgets/inbox_widgets.dart';

class WorkerInboxScreen extends StatelessWidget {
  const WorkerInboxScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DsScaffold(
      title: "Worker Inbox".tr,
      subtitle: "Order conversations".tr,
      body: FirestorePagination(
        query: FireStoreUtils.orderInboxQuery(uid: FireStoreUtils.getCurrentUid(), chatType: Constant.userRoleWorker),
        //item builder type is compulsory.
        physics: const BouncingScrollPhysics(),
        itemBuilder: (context, documentSnapshots, index) {
          final data = documentSnapshots[index].data() as Map<String, dynamic>?;
          InboxModel inboxModel = InboxModel.fromJson(data!);

          // The other party: the thread is shared with the order's other chat,
          // so the badge counts only this peer's messages.
          final String peerId = inboxModel.receiverId == FireStoreUtils.getCurrentUid() ? (inboxModel.senderId ?? '') : (inboxModel.receiverId ?? '');
          return FutureBuilder<UserModel?>(
            future: FireStoreUtils.personOf(peerId, worker: true),
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const InboxRowSkeleton();
              } else {
                // No profile: the account no longer exists (spec F30), its messages
                // stay. Not read (offline, refused): unknown, the chat finds it.
                UserModel? restaurant = snapshot.data;
                final String peerName = restaurant?.fullName() ?? (snapshot.hasError ? '-' : DeletedAccount.label);
                // Its badge (F33): the profile just read decides; none read, the
                // server says whether it is gone (black) or could not be read.
                final Future<AccountMark> peerMark = ChatVerified.mark(chatType: Constant.userRoleWorker, receivedId: peerId, receiver: restaurant);

                return DsFadeSlideIn(
                  index: index,
                  child: InboxRow(
                    // The thread the chat screen opens and marks seen (ChatController.threadId).
                    threadId: inboxModel.orderId,
                    peerId: peerId,
                    name: peerName,
                    markFuture: peerMark,
                    imageUrl: restaurant?.profilePictureURL ?? '',
                    time: Constant.timestampToDate(inboxModel.createdAt!),
                    orderLabel: "${"Order".tr} ${Constant.orderId(orderId: inboxModel.orderId.toString())}",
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
                          "chatType": Constant.userRoleWorker,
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
        onEmpty: DsEmptyState(icon: Icons.forum_outlined, title: "No Conversion found".tr, message: "Messages with the assigned workers will appear here.".tr),
        // orderBy is compulsory to enable pagination
        //Change types customerId
        viewType: ViewType.list,
        initialLoader: const InboxListSkeleton(),
        // to fetch real-time data
        isLive: true,
      ),
    );
  }
}
