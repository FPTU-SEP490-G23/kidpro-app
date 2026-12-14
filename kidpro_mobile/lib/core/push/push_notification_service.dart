import 'dart:async';

import 'package:dio/dio.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:kidpro_mobile/core/constants/api_endpoints.dart';
import 'package:kidpro_mobile/core/network/api_client.dart';

/// Used to show foreground push messages as a SnackBar from anywhere.
final GlobalKey<ScaffoldMessengerState> rootScaffoldMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

/// NFR-20: Firebase Cloud Messaging integration.
///
/// Every step is guarded: when google-services.json (or the FIREBASE_* dart-defines)
/// is missing, Firebase init fails, a log line is written and push is simply skipped.
class PushNotificationService {
  PushNotificationService._();
  static final PushNotificationService instance = PushNotificationService._();

  // Optional config via --dart-define, used instead of google-services.json.
  static const _apiKey = String.fromEnvironment('FIREBASE_API_KEY');
  static const _appId = String.fromEnvironment('FIREBASE_APP_ID');
  static const _senderId = String.fromEnvironment('FIREBASE_SENDER_ID');
  static const _projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');

  bool _available = false;
  String? _registeredToken;
  StreamSubscription<String>? _refreshSub;
  StreamSubscription<RemoteMessage>? _foregroundSub;

  bool get isAvailable => _available;

  Future<void>? _initFuture;

  /// Call once at start-up (after the first frame). Never throws; repeated calls share
  /// the same initialisation.
  Future<void> init() => _initFuture ??= _doInit();

  Future<void> _doInit() async {
    if (kIsWeb) return;
    try {
      if (Firebase.apps.isEmpty) {
        if (_apiKey.isNotEmpty &&
            _appId.isNotEmpty &&
            _senderId.isNotEmpty &&
            _projectId.isNotEmpty) {
          await Firebase.initializeApp(
            options: const FirebaseOptions(
              apiKey: _apiKey,
              appId: _appId,
              messagingSenderId: _senderId,
              projectId: _projectId,
            ),
          );
        } else {
          await Firebase.initializeApp();
        }
      }
      _available = true;
      _foregroundSub = FirebaseMessaging.onMessage.listen(_showForeground);
    } catch (e) {
      _available = false;
      debugPrint(
          '[Push] Firebase chưa được cấu hình (thiếu google-services.json?) - bỏ qua push: $e');
    }
  }

  /// Requests permission, gets the FCM token and sends it to the backend.
  /// Call after a successful login / auto-login. Never throws.
  Future<void> registerForCurrentUser() async {
    await init(); // NFR-35: init now runs after the first frame - wait for it here
    if (!_available) return;
    try {
      final messaging = FirebaseMessaging.instance;
      // Android 13+ / iOS runtime permission
      final settings = await messaging.requestPermission(
          alert: true, badge: true, sound: true);
      if (settings.authorizationStatus == AuthorizationStatus.denied) {
        debugPrint('[Push] Người dùng từ chối quyền thông báo');
        return;
      }
      final token = await messaging.getToken();
      if (token != null && token.isNotEmpty) await _sendToken(token);
      _refreshSub ??= messaging.onTokenRefresh.listen((t) => _sendToken(t));
    } catch (e) {
      debugPrint('[Push] Không đăng ký được FCM token: $e');
    }
  }

  /// Removes this device's token from the backend. Call BEFORE clearing the session.
  Future<void> unregister() async {
    final token = _registeredToken;
    await _refreshSub?.cancel();
    _refreshSub = null;
    _registeredToken = null;
    if (!_available || token == null) return;
    try {
      await ApiClient().dio.delete(
            ApiEndpoints.notificationsFcmToken,
            data: {'token': token},
          );
    } catch (e) {
      debugPrint('[Push] Không gỡ được FCM token: $e');
    }
  }

  Future<void> _sendToken(String token) async {
    try {
      await ApiClient().dio.post(
        ApiEndpoints.notificationsFcmToken,
        data: {'token': token, 'platform': defaultTargetPlatform.name},
      );
      _registeredToken = token;
    } on DioException catch (e) {
      debugPrint('[Push] Gửi FCM token lên máy chủ thất bại: ${e.response?.statusCode} $e');
    }
  }

  void _showForeground(RemoteMessage message) {
    final title = message.notification?.title ?? message.data['title']?.toString();
    final body = message.notification?.body ?? message.data['body']?.toString();
    if ((title == null || title.isEmpty) && (body == null || body.isEmpty)) return;
    rootScaffoldMessengerKey.currentState?.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 5),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (title != null && title.isNotEmpty)
              Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
            if (body != null && body.isNotEmpty)
              Text(body, maxLines: 3, overflow: TextOverflow.ellipsis),
          ],
        ),
      ),
    );
  }

  Future<void> dispose() async {
    await _refreshSub?.cancel();
    await _foregroundSub?.cancel();
  }
}
