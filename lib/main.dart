import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:flutter/foundation.dart';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

import 'app_navigator.dart';
import 'theme/app_theme.dart';
import 'firebase_options.dart';
import 'screens/cloud_gate.dart';
import 'screens/splash_screen.dart';
import 'services/license_service.dart';
import 'services/push_notification_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Gallery opens the Android photo picker, which needs no photo permission.
  final picker = ImagePickerPlatform.instance;
  if (picker is ImagePickerAndroid) picker.useAndroidPhotoPicker = true;
  await LicenseService.instance.init();

  var firebaseReady = false;
  if (Platform.isAndroid) {
    try {
      await Firebase.initializeApp(options: DefaultFirebaseOptions.android);
      FirebaseFirestore.instance.settings = const Settings(
        persistenceEnabled: false,
      );
      try {
        await FirebaseAppCheck.instance.activate(
          providerAndroid: kDebugMode
              ? const AndroidDebugProvider()
              : const AndroidPlayIntegrityProvider(),
        );
      } on FirebaseException catch (error) {
        debugPrint('App Check provider initialization failed: ${error.code}');
      }
      firebaseReady = true;
      // Room notifications: foreground banner + background/closed handler.
      await PushNotificationService.instance.start().catchError(
        (Object error) => debugPrint('Push setup failed: $error'),
      );
    } catch (error) {
      debugPrint('Firebase init failed: $error');
    }
  }

  runApp(HotelApp(firebaseReady: firebaseReady));
}

class HotelApp extends StatelessWidget {
  const HotelApp({super.key, required this.firebaseReady});

  final bool firebaseReady;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: appNavigatorKey,
      debugShowCheckedModeBanner: false,
      title: 'Hotel Pro',
      theme: AppTheme.light,
      home: SplashScreen(destination: CloudGate(firebaseReady: firebaseReady)),
    );
  }
}
