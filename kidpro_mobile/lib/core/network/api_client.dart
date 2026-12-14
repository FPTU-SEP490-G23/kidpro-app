import 'package:dio/dio.dart';
import 'package:kidpro_mobile/core/storage/secure_storage_helper.dart';
import 'package:kidpro_mobile/core/constants/api_endpoints.dart';
import 'package:kidpro_mobile/core/network/api_error.dart';

/// Dio HTTP client configured for KidPro backend.
class ApiClient {
  static ApiClient? _instance;
  late final Dio dio;

  /// Ưu tiên `--dart-define=BASE_URL=...` (compile-time flag),
  /// mặc định trỏ về server http://52.62.16.130:8080.
  static const _envBaseUrl = String.fromEnvironment('BASE_URL');
  static String get defaultHostUrl => _envBaseUrl.isNotEmpty
      ? _envBaseUrl
      : 'http://52.62.16.130:8080';

  String get baseUrl => dio.options.baseUrl;
  String get currentBaseUrl => dio.options.baseUrl;

  ApiClient._() {
    dio = Dio(BaseOptions(
      baseUrl: defaultHostUrl,
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 15),
      headers: {'Content-Type': 'application/json'},
    ));
    // NFR-16: map network/HTTP errors to Vietnamese before any other handler sees them
    installVietnameseDioErrors();
    dio.interceptors.add(VietnameseErrorInterceptor());
    dio.interceptors.add(AuthInterceptor(dio));
    _loadSavedBaseUrl();
  }

  Future<void> init() async => _loadSavedBaseUrl();

  Future<void> _loadSavedBaseUrl() async {
    dio.options.baseUrl = defaultHostUrl;
  }

  Future<void> updateBaseUrl(String newUrl) async {
    String formatted = newUrl.trim();
    if (!formatted.startsWith('http://') && !formatted.startsWith('https://')) {
      formatted = 'http://$formatted';
    }
    if (formatted.endsWith('/')) {
      formatted = formatted.substring(0, formatted.length - 1);
    }
    dio.options.baseUrl = formatted;
    await SecureStorageHelper.saveCustomBaseUrl(formatted);
  }

  factory ApiClient() => _instance ??= ApiClient._();
}

/// Injects JWT Bearer token into every request.
/// On 401, attempts to refresh the token once before failing.
class AuthInterceptor extends Interceptor {
  /// Gọi khi phiên đăng nhập hết hạn (token bị xóa) để UI quay về màn đăng nhập.
  static void Function()? onSessionExpired;

  final Dio _dio;
  bool _isRefreshing = false;

  AuthInterceptor(this._dio);

  @override
  void onRequest(
      RequestOptions options, RequestInterceptorHandler handler) async {
    // Skip auth header for public endpoints
    final publicPaths = [
      ApiEndpoints.login,
      ApiEndpoints.googleLogin,
      ApiEndpoints.register,
      ApiEndpoints.refreshToken,
    ];
    if (!publicPaths.contains(options.path)) {
      final token = await SecureStorageHelper.getAccessToken();
      if (token != null) {
        options.headers['Authorization'] = 'Bearer $token';
      }
    }
    handler.next(options);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) async {
    if (err.response?.statusCode == 401 && !_isRefreshing) {
      _isRefreshing = true;
      try {
        final refreshToken = await SecureStorageHelper.getRefreshToken();
        if (refreshToken == null) {
          await SecureStorageHelper.clearAll();
          onSessionExpired?.call();
          return handler.reject(err);
        }

        final response = await Dio(BaseOptions(
          baseUrl: _dio.options.baseUrl,
        )).post(ApiEndpoints.refreshToken, data: {
          'refreshToken': refreshToken,
        });

        final newToken = response.data['token'] as String;
        await SecureStorageHelper.saveAccessToken(newToken);

        // Retry the original request with new token
        final opts = err.requestOptions;
        opts.headers['Authorization'] = 'Bearer $newToken';
        final retryResponse = await _dio.fetch(opts);
        return handler.resolve(retryResponse);
      } on DioException {
        // Refresh failed — force logout
        await SecureStorageHelper.clearAll();
        onSessionExpired?.call();
        return handler.reject(err);
      } finally {
        _isRefreshing = false;
      }
    }
    handler.next(err);
  }
}
