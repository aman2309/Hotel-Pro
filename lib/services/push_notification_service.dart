import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Closed or background app: Android shows the FCM notification by itself
/// (channel `room_updates`, set in AndroidManifest). Nothing to do here, but
/// the handler must exist so the plugin can wake the app for data.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {}

/// Room booking / status notifications from the `notifyRoomChange` Cloud
/// Function. This device saves its FCM token under
/// `businesses/{businessId}/devices/{sha256(token)}`; the server sends to
/// every device of the hotel and deletes tokens FCM reports as dead. Nothing
/// is stored on the device itself.
class PushNotificationService {
  PushNotificationService._();
  static final PushNotificationService instance = PushNotificationService._();

  static const String channelId = 'room_updates';

  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    channelId,
    'Room updates',
    description: 'Room booked, checked out, closed and other status changes',
    importance: Importance.high,
  );

  final FlutterLocalNotificationsPlugin _local =
      FlutterLocalNotificationsPlugin();
  bool _started = false;
  StreamSubscription<String>? _tokenRefresh;
  StreamSubscription<RemoteMessage>? _foreground;
  String? _businessId;
  String? _token;

  bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Call once after Firebase is initialized (before runApp is fine).
  Future<void> start() async {
    if (!_supported || _started) return;
    _started = true;
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    await _local.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
    );
    await _local
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(_channel);
    // App open: FCM does not draw a banner by itself, so show it locally.
    _foreground = FirebaseMessaging.onMessage.listen(_showForeground);
  }

  Future<void> _showForeground(RemoteMessage message) async {
    final RemoteNotification? n = message.notification;
    if (n == null) return;
    await _local.show(
      id: (message.data['roomId'] ?? message.messageId ?? '').hashCode,
      title: n.title,
      body: n.body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          _channel.id,
          _channel.name,
          channelDescription: _channel.description,
          importance: Importance.high,
          priority: Priority.high,
          icon: '@mipmap/ic_launcher',
        ),
      ),
    );
  }

  /// Saves this phone's token for [businessId] after login.
  Future<void> registerForBusiness(String businessId) async {
    if (!_supported || businessId.isEmpty) return;
    try {
      await start();
      final settings = await FirebaseMessaging.instance.requestPermission();
      if (settings.authorizationStatus == AuthorizationStatus.denied) {
        debugPrint('[PUSH] notifications permission denied');
      }
      final String? token = await FirebaseMessaging.instance.getToken();
      if (token == null) return;
      _businessId = businessId;
      await _saveToken(businessId, token);
      await _tokenRefresh?.cancel();
      _tokenRefresh = FirebaseMessaging.instance.onTokenRefresh.listen((fresh) {
        final String? old = _token;
        unawaited(() async {
          try {
            await _saveToken(businessId, fresh);
            if (old != null && old != fresh) {
              await _deviceRef(businessId, old).delete();
            }
          } catch (_) {}
        }());
      });
    } catch (error) {
      // Notifications are optional; never block login on them.
      debugPrint('[PUSH] register failed: $error');
    }
  }

  /// Stops pushes to this phone. Call before signing out.
  Future<void> unregister() async {
    if (!_supported) return;
    final String? businessId = _businessId;
    final String? token = _token;
    _businessId = null;
    _token = null;
    try {
      await _tokenRefresh?.cancel();
      _tokenRefresh = null;
      if (businessId != null && token != null) {
        await _deviceRef(
          businessId,
          token,
        ).delete().timeout(const Duration(seconds: 5));
      }
      await FirebaseMessaging.instance.deleteToken();
    } catch (error) {
      debugPrint('[PUSH] unregister failed: $error');
    }
  }

  Future<void> _saveToken(String businessId, String token) async {
    final String? uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    await _deviceRef(businessId, token).set(<String, dynamic>{
      'token': token,
      'platform': 'android',
      'ownerUid': uid,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    _token = token;
  }

  DocumentReference<Map<String, dynamic>> _deviceRef(
    String businessId,
    String token,
  ) => FirebaseFirestore.instance
      .collection('businesses')
      .doc(businessId)
      .collection('devices')
      .doc(sha256.convert(utf8.encode(token)).toString());

  @visibleForTesting
  Future<void> dispose() async {
    await _foreground?.cancel();
    await _tokenRefresh?.cancel();
  }
}
