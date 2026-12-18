import 'package:flutter/material.dart';

import '../screens/license_screen.dart';
import '../services/hotel_license_policy.dart';
import '../services/license_service.dart';

/// Short message for a save that the server refused because the trial or
/// membership is not active. Data stays readable; only changes are blocked.
String membershipBlockedMessage() {
  final license = LicenseService.instance;
  final DateTime? endedAt = license.expiresAt ?? license.trialEndsAt;
  final String when = endedAt == null
      ? ''
      : ' ${formatLicenseDate(endedAt.toLocal())} ko';
  if (license.activated || license.expiresAt != null) {
    return 'Aapki membership$when khatam ho gayi hai. Booking, checkout ya '
        'koi bhi badlav save karne ke liye membership renew karein. '
        'Aapka purana data safe hai.';
  }
  if (license.cloudView == HotelLicenseView.missing) {
    return 'Is hotel ki membership nahi mili. Booking save karne ke liye '
        'license key daalein ya support se sampark karein. '
        'Aapka purana data safe hai.';
  }
  return 'Aapka free trial$when khatam ho gaya hai. Booking, '
      'checkout ya koi bhi badlav save karne ke liye membership lein. '
      'Aapka purana data safe hai.';
}

/// True for a Firestore/sync error caused by the security rules refusing a
/// write (expired trial or membership, or a hotel disabled by the admin).
bool isMembershipBlockedError(Object error) {
  final String text = error.toString().toLowerCase();
  return text.contains('permission-denied') ||
      text.contains('permission_denied') ||
      text.contains('missing or insufficient permissions');
}

/// User-facing text for a failed save: the membership message when the rules
/// refused it, otherwise [fallback].
String friendlySaveError(Object error, String fallback) {
  if (!isMembershipBlockedError(error)) return fallback;
  if (!LicenseService.instance.canEditHotel) return membershipBlockedMessage();
  return 'Ye badlav save nahi hua. Membership ya hotel access active nahi '
      'hai. Refresh karein, ya admin se sampark karein.';
}

/// Shows the membership dialog and returns false when changes are blocked.
/// Call before opening any flow that saves (booking, checkout, room edits).
Future<bool> ensureMembershipActive(
  BuildContext context, {
  Future<void> Function()? onActivated,
}) async {
  final license = LicenseService.instance;
  // Only block on a known state; if the license could not be read (offline),
  // let the save run and let the server decide.
  final bool blocked =
      license.expired || license.cloudView == HotelLicenseView.missing;
  if (!blocked) return true;
  await showMembershipExpiredDialog(context, onActivated: onActivated);
  return false;
}

Future<void> showMembershipExpiredDialog(
  BuildContext context, {
  Future<void> Function()? onActivated,
}) async {
  final license = LicenseService.instance;
  final bool paid = license.activated || license.expiresAt != null;
  final bool renew =
      await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          icon: const Icon(Icons.lock_clock_rounded, size: 36),
          title: Text(
            paid ? 'Membership khatam ho gayi' : 'Free trial khatam ho gaya',
          ),
          content: Text(membershipBlockedMessage()),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Baad mein'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(dialogContext, true),
              icon: const Icon(Icons.key_rounded),
              label: Text(paid ? 'Renew karein' : 'License key daalein'),
            ),
          ],
        ),
      ) ??
      false;
  if (!renew || !context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => LicenseScreen(locked: true, onActivated: onActivated),
    ),
  );
}
