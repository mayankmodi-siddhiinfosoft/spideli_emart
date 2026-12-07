import 'dart:developer';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:vendor/app/chat_screens/chat_screen.dart';
import 'package:vendor/app/chat_screens/widgets/chat_unread_badge.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/constant/show_toast_dialog.dart';
import 'package:vendor/models/inbox_model.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/themes/ds/ds.dart';
import 'package:vendor/utils/account_marks.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/store_chat.dart';
import 'package:vendor/utils/store_chat_session.dart';
import 'package:vendor/widget/firebase_pagination/src/firestore_pagination.dart';
import 'package:vendor/widget/firebase_pagination/src/models/view_type.dart';

class RestaurantInboxScreen extends StatefulWidget {
  const RestaurantInboxScreen({super.key});

  @override
  State<RestaurantInboxScreen> createState() => _RestaurantInboxScreenState();
}

class _RestaurantInboxScreenState extends State<RestaurantInboxScreen> {
  /// The store side of the chats (lib/utils/store_chat.dart): the owner's uid
  /// for the owner AND for the store's employees, so both list, count and
  /// open the same conversations. Read once per screen.
  late final Future<StoreChatIdentity?> _identity = StoreChatSession.resolve();

  @override
  Widget build(BuildContext context) {
    return DsScaffold(
      title: "Restaurant Inbox".tr,
      maxContentWidth: DsLayout.contentMax,
      body: FutureBuilder<StoreChatIdentity?>(
        future: _identity,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const DsSkeletonList(carded: false, itemCount: 8);
          }
          final StoreChatIdentity? store = snapshot.data;
          if (store != null && !store.canChat) {
            return DsEmptyState(icon: Icons.lock_outline_rounded, tone: DsTone.neutral, title: "You don’t have permission to view chats.".tr);
          }
          if (store == null || store.storeId.isEmpty) {
            return DsEmptyState(icon: Icons.forum_outlined, title: "No conversion found".tr);
          }
          return _inbox(store);
        },
      ),
    );
  }

  Widget _inbox(StoreChatIdentity store) {
    return FirestorePagination(
      query: FireStoreUtils.storeOrderInboxQuery(store.inboxMemberId),
      //item builder type is compulsory.
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.symmetric(vertical: DsSpace.sm),
      itemBuilder: (context, documentSnapshots, index) {
        final data = documentSnapshots[index].data() as Map<String, dynamic>?;
        InboxModel inboxModel = InboxModel.fromJson(data!);

        // getUserById, not getUserProfile: getUserProfile also makes the user
        // it reads the session's user (Constant.userModel), so every row
        // drawn here made the store "signed in" as that customer.
        final String otherId = (inboxModel.receiverId == store.storeId ? inboxModel.senderId : inboxModel.receiverId) ?? '';
        return FutureBuilder<UserModel?>(
          future: FireStoreUtils.getUserById(otherId),
          builder: (context, snapshot) {
            // Read with no profile: the account is deleted, the conversation stays.
            if (snapshot.hasError || snapshot.connectionState != ConnectionState.done) {
              return snapshot.hasError ? const SizedBox() : const _InboxRowSkeleton();
            } else {
              UserModel? customer = snapshot.data;
              return DsFadeSlideIn(
                index: index,
                child: _ConversationRow(
                  onTap: () async {
                    ShowToastDialog.showLoader("Please wait".tr);
                    // The store side: the owner's profile (getUserById, so
                    // the session's user is left alone). For an employee
                    // ChatController then writes as the store.
                    UserModel? restaurant = await FireStoreUtils.getUserById(store.storeId);
                    UserModel? customer = snapshot.data;
                    ShowToastDialog.closeLoader();
                    log("receivedId.value :: ${customer?.id}");
                    Get.to(
                      const ChatScreen(),
                      arguments: {
                        "senderName": store.isEmployee ? store.displayName : restaurant?.fullName(),
                        "senderId": store.storeId,
                        "senderProfileUrl": store.isEmployee ? store.photo : restaurant?.profilePictureURL,
                        // Only a real name: with none the chat screen picks the
                        // text from the customer's badge (F33).
                        "receivedName": customer?.fullName().trim() ?? '',
                        "receivedId": customer?.id ?? otherId,
                        "receivedProfileUrl": customer?.profilePictureURL,
                        "orderId": inboxModel.orderId,
                        "token": restaurant?.fcmToken,
                        "chatType": Constant.userRoleVendor,
                      },
                    );
                  },
                  avatar: DsAvatar(imageUrl: customer?.profilePictureURL, name: customer?.fullName(), size: 52),
                  person: customer,
                  personId: otherId,
                  date: Constant.timestampToDate(inboxModel.createdAt!),
                  subtitle: "${"Order".tr} ${Constant.orderId(orderId: inboxModel.orderId.toString())}",
                  subtitleIcon: Icons.receipt_long_outlined,
                  // Messages the store received in this conversation and
                  // has not opened yet (lib/utils/chat_unread.dart).
                  unreadBadge: ChatUnreadBadge(threadId: inboxModel.orderId ?? '', receiverId: store.unreadReceiverId),
                  showDivider: index < documentSnapshots.length - 1,
                ),
              );
            }
          },
        );
      },

      shrinkWrap: true,
      onEmpty: DsEmptyState(icon: Icons.forum_outlined, title: "No conversion found".tr),
      // orderBy is compulsory to enable pagination
      //Change types customerId
      viewType: ViewType.list,
      initialLoader: const DsSkeletonList(carded: false, itemCount: 8),
      bottomLoader: const Padding(
        padding: EdgeInsets.all(DsSpace.lg),
        child: Center(child: DsSpinner()),
      ),
      // to fetch real-time data
      isLive: true,
    );
  }
}

/// Messenger-style conversation row: avatar, name + date, one meta line.
class _ConversationRow extends StatelessWidget {
  final VoidCallback onTap;
  final Widget avatar;
  /// The customer's profile (null: not found or not read).
  final UserModel? person;

  /// The customer's account: the badge after the name (F33).
  final String? personId;
  final String date;
  final String subtitle;
  final IconData subtitleIcon;
  final Widget? unreadBadge;
  final bool showDivider;

  const _ConversationRow({
    required this.onTap,
    required this.avatar,
    required this.person,
    this.personId,
    required this.date,
    required this.subtitle,
    required this.subtitleIcon,
    this.unreadBadge,
    required this.showDivider,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 72),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg),
            child: Row(
              children: [
                avatar,
                const DsGap(DsSpace.md),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: DsSpace.md),
                    decoration: BoxDecoration(
                      border: showDivider ? Border(bottom: BorderSide(color: c.divider)) : null,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              // Green, grey, or black when the account was deleted (F33).
                              // No name: "Deleted account" only when the badge is black.
                              child: RecordName(
                                id: personId,
                                rule: PersonRule.customer,
                                text: (mark) => Text(UserModel.nameOf(person, deleted: mark.isDeleted), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSm.withColor(c.textPrimary)),
                              ),
                            ),
                            const DsGap(DsSpace.sm),
                            Text(date, style: t.caption),
                          ],
                        ),
                        const DsGap(DsSpace.xs),
                        Row(
                          children: [
                            Icon(subtitleIcon, size: 16, color: c.textMuted),
                            const DsGap(DsSpace.xs),
                            Expanded(
                              child: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySm.withColor(c.textSecondary)),
                            ),
                            if (unreadBadge != null) ...[const DsGap(DsSpace.xs), unreadBadge!],
                            Icon(Icons.chevron_right_rounded, size: 20, color: c.textMuted),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _InboxRowSkeleton extends StatelessWidget {
  const _InboxRowSkeleton();

  @override
  Widget build(BuildContext context) {
    return DsShimmer(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg, vertical: DsSpace.md),
        child: Row(
          children: [
            DsSkeleton.circle(size: 52),
            const DsGap(DsSpace.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [DsSkeleton.line(width: 140), const DsGap(DsSpace.sm), DsSkeleton.line(width: 90)]),
            ),
          ],
        ),
      ),
    );
  }
}

// class RestaurantInboxScreen extends StatelessWidget {
//   const RestaurantInboxScreen({super.key});

//   @override
//   Widget build(BuildContext context) {
//     final themeController = Get.find<ThemeController>();
//     final isDark = themeController.isDark.value;
//     return Scaffold(
//       appBar: AppBar(
//         backgroundColor: isDark ? AppThemeData.surfaceDark : AppThemeData.surface,
//         centerTitle: false,
//         titleSpacing: 0,
//         title: Text(
//           "Inbox".tr,
//           textAlign: TextAlign.start,
//           style: TextStyle(fontFamily: AppThemeData.medium, fontSize: 16, color: isDark ? AppThemeData.grey50 : AppThemeData.grey900),
//         ),
//       ),
//       body: FirestorePagination(
//         //item builder type is compulsory.
//         physics: const BouncingScrollPhysics(),
//         itemBuilder: (context, documentSnapshots, index) {
//           final data = documentSnapshots[index].data() as Map<String, dynamic>?;
//           InboxModel inboxModel = InboxModel.fromJson(data!);
//           return InkWell(
//             onTap: () async {
//               ShowToastDialog.showLoader("Please wait".tr);

//               UserModel? customer = await FireStoreUtils.getUserById(inboxModel.customerId.toString());
//               UserModel? restaurantUser = await FireStoreUtils.getUserProfile(inboxModel.restaurantId.toString());
//               VendorModel? vendorModel = await FireStoreUtils.getVendorById(restaurantUser!.vendorID.toString());
//               ShowToastDialog.closeLoader();

//               Get.to(
//                 const ChatScreen(),
//                 arguments: {
//                   "customerName": customer!.fullName(),
//                   "restaurantName": vendorModel!.title,
//                   "orderId": inboxModel.orderId,
//                   "restaurantId": restaurantUser.id,
//                   "customerId": customer.id,
//                   "customerProfileImage": customer.profilePictureURL,
//                   "restaurantProfileImage": vendorModel.photo,
//                   "token": customer.fcmToken,
//                   "chatType": inboxModel.chatType,
//                 },
//               );
//             },
//             child: Padding(
//               padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
//               child: Container(
//                 decoration: ShapeDecoration(
//                   color: isDark ? AppThemeData.grey900 : AppThemeData.grey50,
//                   shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
//                 ),
//                 child: Padding(
//                   padding: const EdgeInsets.all(8.0),
//                   child: Row(
//                     children: [
//                       ClipRRect(
//                         borderRadius: const BorderRadius.all(Radius.circular(10)),
//                         child: NetworkImageWidget(imageUrl: inboxModel.customerProfileImage.toString(), fit: BoxFit.cover, height: Responsive.height(6, context), width: Responsive.width(12, context)),
//                       ),
//                       const SizedBox(width: 10),
//                       Expanded(
//                         child: Column(
//                           crossAxisAlignment: CrossAxisAlignment.start,
//                           children: [
//                             Row(
//                               children: [
//                                 Expanded(
//                                   child: Text(
//                                     "${inboxModel.customerName}",
//                                     textAlign: TextAlign.start,
//                                     style: TextStyle(fontFamily: AppThemeData.semiBold, fontSize: 16, color: isDark ? AppThemeData.grey100 : AppThemeData.grey800),
//                                   ),
//                                 ),
//                                 Text(
//                                   Constant.timestampToDate(inboxModel.createdAt!),
//                                   textAlign: TextAlign.start,
//                                   style: TextStyle(fontFamily: AppThemeData.regular, fontSize: 16, color: isDark ? AppThemeData.grey400 : AppThemeData.grey500),
//                                 ),
//                               ],
//                             ),
//                             const SizedBox(height: 5),
//                             Text(
//                               "${inboxModel.lastMessage}",
//                               textAlign: TextAlign.start,
//                               style: TextStyle(fontFamily: AppThemeData.medium, fontSize: 14, color: isDark ? AppThemeData.grey200 : AppThemeData.grey700),
//                             ),
//                           ],
//                         ),
//                       ),
//                     ],
//                   ),
//                 ),
//               ),
//             ),
//           );
//         },
//         shrinkWrap: true,
//         onEmpty: Constant.showEmptyView(message: "No Conversion found".tr, isDark: isDark),
//         // orderBy is compulsory to enable pagination
//         query: FireStoreUtils.fireStore.collection('chat_store').where("restaurantId", isEqualTo: FireStoreUtils.getCurrentUid()).orderBy('createdAt', descending: true),
//         //Change types customerId
//         initialLoader: Constant.loader(),
//         // to fetch real-time data
//         isLive: true,
//         viewType: ViewType.list,
//       ),
//     );
//   }
// }
