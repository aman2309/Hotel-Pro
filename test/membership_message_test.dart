import 'package:flutter_test/flutter_test.dart';
import 'package:my_first_app/services/hotel_license_policy.dart';
import 'package:my_first_app/services/license_service.dart';
import 'package:my_first_app/widgets/membership_expired_dialog.dart';

void main() {
  final license = LicenseService.instance;
  const denied =
      'Bad state: [cloud_firestore/permission-denied] PERMISSION_DENIED: '
      'Missing or insufficient permissions.';

  tearDown(() {
    license.cloudView = HotelLicenseView.unreadable;
    license.activated = false;
    license.expiresAt = null;
    license.trialEndsAt = null;
  });

  test('expired membership turns a permission error into a renew message', () {
    license.cloudView = HotelLicenseView.expired;
    license.expiresAt = DateTime.utc(2026, 11, 20);
    final message = friendlySaveError(Exception(denied), 'raw');
    expect(message, contains('membership 20 Nov 2026 ko khatam ho gayi'));
    expect(message, contains('purana data safe'));
  });

  test('ended trial says the free trial is over', () {
    license.cloudView = HotelLicenseView.expired;
    license.trialEndsAt = DateTime.utc(2026, 11, 10);
    expect(
      friendlySaveError(Exception(denied), 'raw'),
      contains('10 din ka free trial 10 Nov 2026 ko khatam'),
    );
  });

  test('other errors keep their own text', () {
    license.cloudView = HotelLicenseView.expired;
    expect(friendlySaveError(Exception('network down'), 'retry'), 'retry');
  });

  test(
    'server refusal while the app thinks it is active gives a neutral hint',
    () {
      license.cloudView = HotelLicenseView.activated;
      expect(
        friendlySaveError(Exception(denied), 'raw'),
        contains('Refresh karein'),
      );
    },
  );
}
