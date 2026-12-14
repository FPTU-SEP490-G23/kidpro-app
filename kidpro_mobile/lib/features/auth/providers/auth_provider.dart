import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:kidpro_mobile/core/network/api_error.dart';
import 'package:kidpro_mobile/core/constants/api_endpoints.dart';
import 'package:kidpro_mobile/core/network/api_client.dart';
import 'package:kidpro_mobile/core/push/push_notification_service.dart';
import 'package:kidpro_mobile/core/storage/secure_storage_helper.dart';
import 'package:kidpro_mobile/features/auth/models/auth_models.dart';

enum AuthStatus { unknown, authenticated, unauthenticated }

class AuthProvider extends ChangeNotifier {
  final Dio _dio = ApiClient().dio;

  AuthProvider() {
    // Interceptor xóa token khi phiên hết hạn -> cập nhật trạng thái để router đưa về /login
    AuthInterceptor.onSessionExpired = () {
      if (_status == AuthStatus.authenticated) {
        _user = null;
        _status = AuthStatus.unauthenticated;
        _error = 'Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại.';
        notifyListeners();
      }
    };
  }

  AuthStatus _status = AuthStatus.unauthenticated;
  UserProfile? _user;
  String? _error;
  bool _loading = false;

  AuthStatus get status => _status;
  UserProfile? get user => _user;
  String? get error => _error;
  bool get loading => _loading;
  
  bool get isParent {
    final r = _user?.role.toUpperCase() ?? '';
    return r == 'PARENT' || r == 'PHU_HUYNH' || r == 'ROLE_PARENT';
  }

  bool get isTeacher {
    final r = _user?.role.toUpperCase() ?? '';
    return r == 'TEACHER' || r == 'GIAO_VIEN' || r == 'ROLE_TEACHER';
  }

  /// Try to restore session from stored token.
  ///
  /// NFR-35: does not wait for the network. When the token, role and user id are stored,
  /// the session is restored from secure storage at once (so runApp is not delayed) and
  /// the profile is refreshed from /api/auth/me in the background ([refreshProfile]).
  /// An expired token is still detected there (401 -> back to the login screen).
  Future<void> tryAutoLogin() async {
    final token = await SecureStorageHelper.getAccessToken();
    if (token == null) {
      _status = AuthStatus.unauthenticated;
      _user = null;
      notifyListeners();
      return;
    }
    final savedRole = await SecureStorageHelper.getRole();
    final savedUserId = await SecureStorageHelper.getUserId();
    if (savedRole != null && savedUserId != null) {
      _user = UserProfile(
        id: savedUserId,
        email: await SecureStorageHelper.getEmail() ?? '',
        role: savedRole,
        fullName: await SecureStorageHelper.getFullName(),
        status: 'ACTIVE',
      );
      _status = AuthStatus.authenticated;
      notifyListeners();
      unawaited(refreshProfile());
      return;
    }
    // Old session without stored role / id: the profile is needed to know the role.
    await refreshProfile();
    if (_status != AuthStatus.authenticated) {
      _status = AuthStatus.unauthenticated;
      _user = null;
      await SecureStorageHelper.clearAll();
      notifyListeners();
    }
  }

  bool _refreshingProfile = false;

  /// Reloads the signed-in account from /api/auth/me (also used by "Thử lại").
  /// Never throws; on 401/403 the session is closed.
  Future<void> refreshProfile() async {
    if (_refreshingProfile) return;
    _refreshingProfile = true;
    try {
      final res = await _dio.get(ApiEndpoints.userMe);
      final profile = UserProfile.fromJson(res.data);
      _user = profile;
      _status = AuthStatus.authenticated;
      await SecureStorageHelper.saveRole(profile.role);
      if (profile.id.isNotEmpty) await SecureStorageHelper.saveUserId(profile.id);
      await SecureStorageHelper.saveDisplayInfo(
          fullName: profile.fullName, email: profile.email);
      notifyListeners();
      // NFR-20: register this device for push (no-op when Firebase is not configured)
      unawaited(PushNotificationService.instance.registerForCurrentUser());
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 401 || code == 403) {
        await SecureStorageHelper.clearAll();
        _user = null;
        _status = AuthStatus.unauthenticated;
        notifyListeners();
      }
      // Network / server error: keep the restored session, the screens show their own error.
    } catch (_) {
      // ignore – keep the restored session
    } finally {
      _refreshingProfile = false;
    }
  }

  /// Login with email + password.
  Future<bool> login(String email, String password) async {
    _loading = true;
    _error = null;
    notifyListeners();

    try {
      final res = await _dio.post(
        ApiEndpoints.login,
        data: LoginRequest(email: email, password: password).toJson(),
      );
      final loginResp = LoginResponse.fromJson(res.data);

      await SecureStorageHelper.saveAccessToken(loginResp.token);
      await SecureStorageHelper.saveRole(loginResp.role);
      await SecureStorageHelper.saveUserId(loginResp.userId);
      await SecureStorageHelper.saveDisplayInfo(
          fullName: loginResp.fullName, email: loginResp.email);

      // Lưu trữ user profile từ LoginResponse của backend Spring Boot
      _user = UserProfile(
        id: loginResp.userId,
        email: loginResp.email,
        role: loginResp.role,
        fullName: loginResp.fullName,
        status: 'ACTIVE',
      );

      // Cập nhật thêm nếu endpoint /api/auth/me trả về dữ liệu chi tiết
      try {
        final profileRes = await _dio.get(ApiEndpoints.userMe);
        _user = UserProfile.fromJson(profileRes.data);
        await SecureStorageHelper.saveDisplayInfo(
            fullName: _user?.fullName, email: _user?.email);
      } catch (_) {
        // Giữ _user đã trích xuất từ loginResp
      }

      if (!isParent && !isTeacher) {
        // App mobile chỉ dành cho Giáo viên và Phụ huynh; các vai trò khác dùng web
        final role = _user?.role ?? '';
        await SecureStorageHelper.clearAll();
        _user = null;
        _status = AuthStatus.unauthenticated;
        _loading = false;
        _error = 'Tài khoản vai trò $role vui lòng đăng nhập trên web KidPro.';
        notifyListeners();
        return false;
      }

      _status = AuthStatus.authenticated;
      _loading = false;
      notifyListeners();
      unawaited(PushNotificationService.instance.registerForCurrentUser());
      return true;
    } on DioException catch (e) {
      final statusCode = e.response?.statusCode;
      _loading = false;
      String msg = apiErrorMessage(e, 'Đăng nhập thất bại, vui lòng thử lại.');
      if (statusCode == 401 || statusCode == 400 || statusCode == 403) {
        msg = 'Tài khoản hoặc mật khẩu không chính xác';
        final data = e.response?.data;
        if (data is Map && data['message'] != null) {
          msg = '${data['message']}';
        }
      }
      _error = msg;
      _status = AuthStatus.unauthenticated;
      _user = null;
      notifyListeners();
      return false;
    } catch (e) {
      _loading = false;
      _error = apiErrorMessage(e, 'Đăng nhập thất bại, vui lòng thử lại.');
      _status = AuthStatus.unauthenticated;
      notifyListeners();
      return false;
    }
  }

    /// Gửi yêu cầu quên mật khẩu đến máy chủ
  Future<String> forgotPassword(String email) async {
    try {
      final res = await _dio.post(
        ApiEndpoints.forgotPassword,
        data: {'email': email.trim()},
      );
      if (res.data is Map && res.data['message'] != null) {
        return res.data['message'].toString();
      }
      return 'Mật khẩu ngẫu nhiên mới đã được gửi tới email của bạn. Vui lòng kiểm tra hộp thư.';
    } on DioException catch (e) {
      if (e.response?.data is Map && e.response?.data['message'] != null) {
        throw e.response?.data['message']?.toString() ?? 'Không thể gửi yêu cầu cấp lại mật khẩu.';
      }
      if (e.response == null) throw apiErrorMessage(e);
      throw 'Không thể gửi yêu cầu cấp lại mật khẩu. Vui lòng kiểm tra địa chỉ email.';
    } catch (e) {
      throw apiErrorMessage(e, 'Không thể gửi yêu cầu cấp lại mật khẩu.');
    }
  }

  /// Đổi mật khẩu tài khoản (mọi role: PH, GV, BGH...)
  Future<String?> changePassword({
    required String currentPassword,
    required String newPassword,
    required String confirmPassword,
  }) async {
    try {
      final res = await _dio.post(
        ApiEndpoints.changePassword,
        data: {
          'currentPassword': currentPassword,
          'newPassword': newPassword,
          'confirmPassword': confirmPassword,
        },
      );
      if (res.statusCode == 200 || res.statusCode == 201) {
        return null;
      }
      return res.data is Map ? res.data['message']?.toString() : 'Đổi mật khẩu thất bại.';
    } on DioException catch (e) {
      return apiErrorMessage(e, 'Đổi mật khẩu thất bại.');
    } catch (e) {
      return apiErrorMessage(e, 'Đổi mật khẩu thất bại.');
    }
  }

  Future<void> logout() async {
    // Remove the push token while the access token is still available
    await PushNotificationService.instance.unregister();
    await SecureStorageHelper.clearAll();
    _user = null;
    _status = AuthStatus.unauthenticated;
    notifyListeners();
  }
}
