import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'admin/firebase_admin_options.dart';
import 'admin/admin_app.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'services/license_service.dart';

/// reCAPTCHA v3 site key registered for the web app in Firebase App Check.
/// Firestore and Storage enforce App Check, so web requests need it.
/// The site key is public (it ships in the page anyway).
const String _appCheckSiteKey = String.fromEnvironment('APP_CHECK_SITE_KEY');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Firebase.initializeApp(options: adminFirebaseOptions);
    if (_appCheckSiteKey.isNotEmpty) {
      await FirebaseAppCheck.instance.activate(
        providerWeb: ReCaptchaV3Provider(_appCheckSiteKey),
      );
    } else {
      debugPrint('App Check site key missing: Firestore will refuse requests.');
    }
    // Hotel owners stay signed in across tab/browser restarts until they
    // log out themselves; the super admin site still ends with the tab.
    await FirebaseAuth.instance.setPersistence(
      WebPortal.fromEnvironment() == WebPortal.hotel
          ? Persistence.LOCAL
          : Persistence.SESSION,
    );
    FirebaseFirestore.instance.settings = const Settings(
      persistenceEnabled: false,
    );
    await LicenseService.instance.init();
    runApp(HotelAdminApp(portal: WebPortal.fromEnvironment()));
  } catch (_) {
    runApp(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Text('Could not connect. Check internet and refresh this page.'),
          ),
        ),
      ),
    );
  }
}
