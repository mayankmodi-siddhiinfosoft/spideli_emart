import 'package:customer/utils/web_file_picker.dart';
import 'package:flutter_test/flutter_test.dart';

/// A website page's file input in the app's web view (Android): the
/// extensions the phone's chooser offers for the input's `accept`.
void main() {
  test('the rent proof: photos and PDF', () {
    expect(webFileExtensions(const ['image/jpeg,image/png,image/webp,application/pdf']), ['jpg', 'jpeg', 'png', 'webp', 'pdf']);
    expect(webFileExtensions(const ['image/*', '.pdf']), ['jpg', 'jpeg', 'png', 'webp', 'pdf']);
    expect(webFileExtensions(const ['.JPG', ' .png ']), ['jpg', 'png']);
  });

  test('no accept, or one the chooser cannot narrow to: any file', () {
    expect(webFileExtensions(const []), isEmpty);
    expect(webFileExtensions(const ['']), isEmpty);
    expect(webFileExtensions(const ['image/*', 'video/*']), isEmpty);
  });
}
