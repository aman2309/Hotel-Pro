import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:my_first_app/dialogs/booking_dialog.dart';
import 'package:my_first_app/models/customer.dart';
import 'package:my_first_app/models/room.dart';
import 'package:my_first_app/services/hotel_photo_storage_service.dart';
import 'package:my_first_app/stores/customer_store.dart';
import 'package:my_first_app/theme/app_theme.dart';

void main() {
  tearDown(() {
    HotelPhotoStorageService.instance.debugLookupOverride = null;
    CustomerStore.customers.clear();
  });

  testWidgets(
    'typing a 12-digit number shows the saved photos after a slow download',
    (tester) async {
      tester.view.physicalSize = const Size(420, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final photo = base64Encode(img.encodePng(img.Image(width: 2, height: 2)));
      CustomerStore.customers.add(
        Customer(
          customerId: 'guest_1',
          mobile: '9713312121',
          guestName: 'Ankit',
          idType: 'Aadhaar',
          idNumber: '1234',
        ),
      );
      HotelPhotoStorageService.instance.debugLookupOverride = (mobile) async {
        await Future<void>.delayed(const Duration(seconds: 5));
        return mobile == '9713312121'
            ? SavedGuestLookup(
                guest: CustomerStore.customers.first,
                front: photo,
                back: photo,
              )
            : const SavedGuestLookup();
      };
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => unawaited(
                  showBookingDialog(
                    context,
                    Room(roomNumber: 103, roomType: 'Standard', normalRent: 0),
                  ),
                ),
                child: const Text('Book'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Book'));
      await tester.pumpAndSettle();
      final mobile = find.widgetWithText(TextFormField, 'Mobile Number *');
      // Typed digit by digit, like a person.
      const number = '919713312121';
      for (var i = 1; i <= number.length; i++) {
        await tester.enterText(mobile, number.substring(0, i));
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(find.text('Loading saved photo…'), findsNWidgets(2));
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(find.text('Loading saved photo…'), findsNothing);
      expect(find.byType(Image), findsNWidgets(2));
    },
  );
}
