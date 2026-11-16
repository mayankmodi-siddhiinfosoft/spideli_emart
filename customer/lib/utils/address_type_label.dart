import 'package:get/get.dart';

/// What the customer reads for a saved address's type. The type itself stays in
/// English in the data ('Home', 'Work', 'Hotel', 'other'). "Home" has its own key
/// here because the word alone means the app's home screen in other languages.
String addressTypeLabel(String? type) {
  switch ((type ?? '').trim().toLowerCase()) {
    case 'home':
      return 'Home address'.tr;
    case 'work':
      return 'Work'.tr;
    case 'hotel':
      return 'Hotel'.tr;
    case 'other':
      return 'Other'.tr;
    default:
      return (type ?? '').trim();
  }
}
