import 'package:customer/constant/constant.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/utils/service_hours.dart';
import 'package:get/get.dart';
import '../models/favorite_ondemand_service_model.dart';
import '../models/provider_serivce_model.dart';
import '../models/rating_model.dart';
import '../service/fire_store_utils.dart';

class OnDemandDetailsController extends GetxController {
  late ProviderServiceModel provider;

  final Rxn<UserModel> userModel = Rxn<UserModel>();
  final RxString subCategoryTitle = ''.obs;
  final RxString categoryTitle = ''.obs;
  final RxList<RatingModel> ratingService = <RatingModel>[].obs;
  final RxList<FavouriteOndemandServiceModel> lstFav = <FavouriteOndemandServiceModel>[].obs;
  final RxBool isLoading = true.obs;
  final RxBool isOpen = false.obs;
  final RxString tabString = "About".obs;

  @override
  void onInit() {
    super.onInit();
    provider = Get.arguments['providerModel'];
    timeCheck();
    getData();
  }


  Future<void> getData() async {
    await getReviewList();
    await getAuthor(); //fetch and set provider author here
    if (Constant.userModel != null) {
      lstFav.value = await FireStoreUtils.getFavouritesServiceList(FireStoreUtils.getCurrentUid());
    }
    isLoading.value = false;
  }

  Future<void> getReviewList() async {
    await FireStoreUtils.getCategoryById(provider.categoryId.toString()).then((value) {
      if (value != null) {
        categoryTitle.value = value.title.toString();
      }
    });

    await FireStoreUtils.getSubCategoryById(provider.subCategoryId.toString()).then((value) {
      if (value != null) {
        subCategoryTitle.value = value.title.toString();
      }
    });

    await FireStoreUtils.getReviewByProviderServiceId(provider.id.toString()).then((value) {
      ratingService.value = value;
    });

    if (Constant.userModel != null) {
      await FireStoreUtils.getFavouritesServiceList(FireStoreUtils.getCurrentUid()).then((value) {
        lstFav.value = value;
      });
    }
  }

  Future<void> getAuthor() async {
    final authorId = provider.author?.toString();
    if (authorId != null && authorId.isNotEmpty) {
      final user = await FireStoreUtils.getUserProfile(authorId);
      if (user != null) {
        userModel.value = user;
      }
    }
  }

  /// The rule the service lists show too. It used to parse the hours here,
  /// and hours it could not read threw - before [getData] ran.
  void timeCheck() {
    isOpen.value = ServiceHours.isOpenAt(provider, DateTime.now());
  }

  void changeTab(String tab) {
    tabString.value = tab;
  }
}


