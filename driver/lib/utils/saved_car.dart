import 'package:driver/models/car_makes.dart';
import 'package:driver/models/car_model.dart';

/// The car make and model saved for a cab or rental section
/// (`users.vehicleDetails[sectionId]`), found again in the admin's lists.
///
/// `carBrand` and `carModel` are copies of the names (the customer app shows
/// them). After the admin renamed a make or a model, the copy matched
/// nothing: the brand was left empty (Save was refused until it was picked
/// again) and the model fell back to the brand's first one, which Save then
/// recorded for the driver. Since 15 Dec 2026 the ids are saved next to the
/// names ([fields]: `carMakeId`, `carModelId`) and decide the match.
///
/// A record saved before has no ids: it is matched by its name, as before.
/// An app version that does not know the ids still saves the names alone,
/// and a save writes field by field, so the ids it does not know stay behind.
/// When the saved name is that of another make or model than the saved id,
/// the name is the newer of the two and decides, as before.
abstract final class SavedCar {
  /// The saved make in [makes]: the one with [id], else the one named
  /// [name]. Null when neither is there.
  static CarMakes? make(Iterable<CarMakes> makes, {String? id, String? name}) => _pick(makes, id, name, (m) => m.id, (m) => m.name);

  /// The saved model in [models]: the one with [id], else the one named
  /// [name]. Null when neither is there.
  static CarModel? model(Iterable<CarModel> models, {String? id, String? name}) => _pick(models, id, name, (m) => m.id, (m) => m.name);

  /// What a save writes for the car of a section: the names, as before, and
  /// their ids ('' when none, which also clears an id saved earlier).
  static Map<String, String> fields(CarMakes? make, CarModel? model) => {
        'carBrand': make?.name ?? '',
        'carMakeId': make?.id ?? '',
        'carModel': model?.name ?? '',
        'carModelId': model?.id ?? '',
      };

  static T? _pick<T>(Iterable<T> items, String? id, String? name, String? Function(T) idOf, String? Function(T) nameOf) {
    final String savedId = id ?? '';
    final String savedName = name ?? '';
    T? byId;
    if (savedId.trim().isNotEmpty) {
      for (final T item in items) {
        if (idOf(item) == savedId) {
          byId = item;
          break;
        }
      }
    }
    // The id and the name agree (or no name was saved).
    if (byId != null && (savedName.isEmpty || nameOf(byId) == savedName)) return byId;
    T? byName;
    if (savedName.isNotEmpty) {
      for (final T item in items) {
        if (nameOf(item) == savedName) {
          byName = item;
          break;
        }
      }
    }
    // No id saved, or another item has the saved name: the name decides, as
    // before. Nothing has it any more (renamed by the admin): the id does.
    return byName ?? byId;
  }
}
