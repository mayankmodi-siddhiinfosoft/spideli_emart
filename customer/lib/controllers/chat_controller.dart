import 'dart:async';
import 'dart:developer';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:customer/models/order_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/multi_vendor_service/verified_names.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/chat_scroll.dart';
import 'package:customer/utils/store_chat_push.dart';
import 'package:image_picker/image_picker.dart';
import '../models/conversation_model.dart';
import '../models/inbox_model.dart';
import '../service/fire_store_utils.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:uuid/uuid.dart';
import '../service/push_message.dart';
import '../service/send_notification.dart';

class ChatController extends GetxController {
  Rx<TextEditingController> messageController = TextEditingController().obs;

  Rx<ScrollController> scrollController = ScrollController().obs;

  @override
  void onInit() {
    // TODO: implement onInit

    getArgument();
    super.onInit();
  }

  RxBool isLoading = true.obs;
  RxString orderId = "".obs;
  RxString senderId = "".obs;
  RxString senderName = "".obs;
  RxString senderProfileUrl = "".obs;
  RxString receivedId = "".obs;
  RxString receivedName = "".obs;
  RxString receivedProfileUrl = "".obs;
  RxString token = "".obs;
  RxString chatType = "".obs;
  UserModel? receiverUser;

  /// The other side's badge in the header (client point 111, F33: green,
  /// grey, black for a deleted account), by [chatType] ([ChatVerified]). A
  /// `receivedMark` passed by the screen that opened the chat (from its own
  /// read) is used as is; otherwise (or when it is none) it is looked up
  /// once the receiver is known. Deleted: no new message can be written.
  final Rx<AccountMark> receivedMark = AccountMark.none.obs;

  /// The store's `vendors` id when the screen that opened the chat passed
  /// one (`vendorId`); otherwise it is looked up when the first message is
  /// sent ([_storeVendorId]).
  String vendorIdArgument = '';
  String? _resolvedVendorId;

  /// The Firestore document that holds this thread (`chat/<id>/thread`).
  ///
  /// An order chat is keyed by the order id, and an inbox row written without
  /// an `orderId` field left this empty. `collection.doc('')` throws
  /// ArgumentError, so that empty id used to blow up both the seen-listener and
  /// the screen's own paginated query — the chat came up blank. [hasThread]
  /// lets the callers show the empty view instead.
  String get threadId => orderId.value.trim();

  bool get hasThread => threadId.isNotEmpty;

  Future<void> getArgument() async {
    try {
      await _readArgument();
    } catch (e, s) {
      // Nothing here is worth a blank screen: the thread itself still loads
      // from the arguments we did manage to read.
      log("chat getArgument failed: $e");
      log(s.toString());
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> _readArgument() async {
    dynamic argumentData = Get.arguments;
    if (argumentData != null) {
      orderId.value = argumentData['orderId'] ?? '';
      senderId.value = argumentData['senderId'] ?? '';
      senderName.value = argumentData['senderName'] ?? '';
      senderProfileUrl.value = argumentData['senderProfileUrl'] ?? "";
      receivedId.value = argumentData['receivedId'] ?? '';
      receivedName.value = argumentData['receivedName'] ?? '';
      receivedProfileUrl.value = argumentData['receivedProfileUrl'] ?? "";
      token.value = argumentData['token'] ?? '';
      chatType.value = argumentData['chatType'] ?? "";
      vendorIdArgument = (argumentData['vendorId'] ?? argumentData['vendorID'] ?? '').toString();
      final Object? passedMark = argumentData['receivedMark'];
      if (passedMark is AccountMark) receivedMark.value = passedMark;
      receiverUser = await FireStoreUtils.getUserForChat(receivedId.value);
      if (receivedMark.value == AccountMark.none) unawaited(_loadReceivedMark());
    }
    log("senderId :: ${senderId.value} :: receivedId :: ${receivedId.value}");

    setSeen();
  }

  /// [receivedMark] by the chat's type: a store chat uses the store this
  /// chat is about ([_storeVendorId], found once and reused by the first
  /// message's push).
  Future<void> _loadReceivedMark() async {
    try {
      final String? storeId = ChatVerified.peerOf(chatType.value) == ChatPeer.store ? await _storeVendorId() : null;
      final AccountMark mark = await ChatVerified.mark(chatType: chatType.value, receivedId: receivedId.value, storeId: storeId, receiver: receiverUser);
      if (!isClosed) receivedMark.value = mark;
    } catch (e) {
      log("chat receivedMark failed (${e.runtimeType})");
    }
  }

  Future<void> setSeen() async {
    // Left before the receiver lookup finished: onClose already ran, so a
    // listener started now would never be stopped.
    if (isClosed) return;
    // Only the messages of the peer this chat is with: the store and driver
    // (provider and worker) chats of one order share the thread.
    FireStoreUtils.setSeenChatForOrder(orderId: threadId, senderId: receivedId.value);
  }

  @override
  void onClose() {
    FireStoreUtils.stopSeenForOrderListener();
    super.onClose();
  }

  Future<void> sendMessage(String message, Url? url, String videoThumbnail, String messageType, ChatController controller) async {
    // Without a thread id there is no document to write to; say so instead of
    // throwing out of the send handler.
    if (!hasThread) {
      ShowToastDialog.showToast("Something went wrong, please try again.".tr);
      return;
    }
    // The other side's account was deleted (F33): nobody would read it.
    if (receivedMark.value.isDeleted) {
      ShowToastDialog.showToast("This account was deleted".tr);
      return;
    }
    List<String> senderReceiverId = [controller.senderId.value, controller.receivedId.value];
    InboxModel inboxModel = InboxModel(
      chatType: controller.chatType.value,
      senderReceiverId: senderReceiverId,
      lastSenderId: senderId.value,
      senderId: senderId.value,
      receiverId: receivedId.value,
      createdAt: Timestamp.now(),
      orderId: orderId.value,
      lastMessage: messageController.value.text,
      lastMessageType: messageType,
      type: 'orderChat',
    );

    await FireStoreUtils.addInbox(inboxModel);

    ConversationModel conversationModel = ConversationModel(
      id: const Uuid().v4(),
      message: message,
      senderId: FireStoreUtils.getCurrentUid(),
      receiverId: receivedId.value,
      createdAt: Timestamp.now(),
      url: url,
      orderId: orderId.value,
      messageType: messageType,
      videoThumbnail: videoThumbnail,
      seen: false,
    );

    if (url != null) {
      if (url.mime.contains('image')) {
        conversationModel.message = "sent a message".tr;
      } else if (url.mime.contains('video')) {
        conversationModel.message = "Sent a video".tr;
      } else if (url.mime.contains('audio')) {
        conversationModel.message = "Sent a audio".tr;
      }
    }

    await FireStoreUtils.addChat(conversationModel);
    scrollChatToLatest(scrollController.value);
    await notifyReceiver(conversationModel, inboxModel);
  }

  /// Push the message to whoever is on the other side of the thread (bug #3).
  ///
  /// This ran on every send already but never arrived:
  ///
  /// * the token came from `getUserForChat`, which only reads the
  ///   `providersWorkers` collection — a store or a driver lives in `users`,
  ///   so the lookup returned null and FCM was called with an empty token.
  ///   The screens already hand us the recipient's real token in the
  ///   arguments, so that is used first and the lookup is only a fallback;
  /// * the title was the **recipient's** own name, so a delivered
  ///   notification would have read as if they had written it themselves.
  ///
  /// Missing token (the other side never registered one, or an admin thread
  /// with no device) is not an error for the sender: the message is already
  /// saved, so this returns quietly.
  ///
  /// The token read when the chat opened (`receiverUser`, now found in
  /// `users` too) is preferred over the one the previous screen passed in,
  /// which may have been loaded long before and gone stale since.
  Future<void> notifyReceiver(ConversationModel conversationModel, InboxModel inboxModel) async {
    final String freshToken = (receiverUser?.fcmToken ?? '').trim();
    final String fcmToken = PushPayload.isUsableToken(freshToken) ? freshToken : token.value.trim();
    final String message = conversationModel.message.toString();
    // Same payload shape as the app's other notifications: `type` and
    // `chatType` are what the receiving apps route on (`senderName` lets the
    // provider / worker open the thread itself). SendNotification turns every
    // value into a string and picks the receiving app's channel.
    final Map<String, dynamic> payload = {
      'type': inboxModel.type ?? 'orderChat',
      'chatType': inboxModel.chatType ?? '',
      'orderId': orderId.value,
      'senderId': conversationModel.senderId ?? '',
      'senderName': senderName.value,
    };
    final PushRecipient? recipient = PushChannels.recipientForChatType(chatType.value);
    // The store's employees with the Chat permission (topic push), next to
    // and independent of the owner's token push below; never awaited, and it
    // never throws, so it cannot hold up or fail the send.
    final bool hasOwnerToken = PushPayload.isUsableToken(fcmToken);
    unawaited(_notifyStoreEmployees(message, payload, recipient, hasOwnerToken: hasOwnerToken));
    if (!hasOwnerToken) {
      log("chat push skipped: no fcm token for ${receivedId.value}");
      return;
    }
    await SendNotification.sendChatFcmMessage(senderName.value, message, fcmToken, payload, recipient: recipient);
  }

  /// A message to a STORE also goes to the topic `store_chat_<vendorID>`,
  /// which the store app subscribes for each employee whose role allows Chat
  /// (never the owner, who has the token push: no duplicate). Skipped when
  /// the store's id is unknown, and on the server push path, which takes no
  /// topics from app accounts (`.claude/PUSH-CHANNELS.md`, "Store chat
  /// topic").
  Future<void> _notifyStoreEmployees(String message, Map<String, dynamic> payload, PushRecipient? recipient, {required bool hasOwnerToken}) async {
    try {
      if (!StoreChatPushPlan.isStoreChat(chatType.value)) return;
      final StoreChatPushPlan plan = StoreChatPushPlan.of(
        chatType: chatType.value,
        vendorId: await _storeVendorId(),
        hasOwnerToken: hasOwnerToken,
        serverPush: SendNotification.useServerPush,
      );
      final String? topic = plan.topic;
      if (topic == null) {
        log("store chat topic push skipped: ${plan.topicSkip.name}");
        return;
      }
      await SendNotification.sendChatFcmMessageToTopic(senderName.value, message, topic, payload, recipient: recipient);
    } catch (e) {
      log("store chat topic push failed (${e.runtimeType})");
    }
  }

  /// The store's `vendors` id: the chat argument, else the order's store
  /// (the thread id is the order id), else the owner's profile. Found once
  /// per chat; '' when none is known.
  Future<String> _storeVendorId() async {
    final String? known = _resolvedVendorId;
    if (known != null) return known;
    String orderVendorId = '';
    if (vendorIdArgument.trim().isEmpty && hasThread) {
      final OrderModel? order = await FireStoreUtils.getOrderByOrderId(threadId).timeout(const Duration(seconds: 8), onTimeout: () => null);
      orderVendorId = ((order?.vendorID ?? '').trim().isNotEmpty ? order?.vendorID : order?.vendor?.id) ?? '';
    }
    final String id = StoreChatTopic.vendorIdFrom(argument: vendorIdArgument, orderVendorId: orderVendorId, receiverVendorId: receiverUser?.vendorID);
    if (id.isNotEmpty) _resolvedVendorId = id;
    return id;
  }

  final ImagePicker imagePicker = ImagePicker();

  // Future pickFile({required ImageSource source}) async {
  //   try {
  //     XFile? image = await imagePicker.pickImage(source: source);
  //     if (image == null) return;
  //     Url url = await FireStoreUtils.uploadChatImageToFireStorage(File(image.path), Get.context!);
  //     sendMessage('', url, '', 'image');
  //     Get.back();
  //   } on PlatformException catch (e) {
  //     ShowToastDialog.showToast("${"failed_to_pick".tr} : \n $e");
  //   }
  // }
}
