import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';

/// NFR-16: central mapping from network/HTTP errors to Vietnamese messages
/// so raw Dio texts ("The connection errored: ...") never reach the UI.
const kNoNetworkMessage =
    'Không có kết nối mạng. Vui lòng kiểm tra Wi-Fi hoặc dữ liệu di động rồi thử lại.';
const kTimeoutMessage = 'Máy chủ phản hồi quá lâu, vui lòng thử lại.';
const kServerBusyMessage = 'Hệ thống đang bận, vui lòng thử lại sau ít phút.';
const kGenericErrorMessage = 'Đã xảy ra lỗi, vui lòng thử lại.';

/// Returns a user-facing Vietnamese message for any error object.
/// Prefers the backend `message` field ({status, error, message}) for HTTP errors.
String apiErrorMessage(Object? e, [String fallback = kGenericErrorMessage]) {
  if (e is DioException) return _dioMessage(e, fallback);
  if (e is SocketException || e is HttpException || e is HandshakeException) {
    return kNoNetworkMessage;
  }
  if (e is TimeoutException) return kTimeoutMessage;
  if (e == null) return fallback;
  final text = e.toString();
  // Raw Dio/socket texts may have been wrapped into Exception('...$e')
  if (_looksLikeNetworkText(text)) return kNoNetworkMessage;
  if (e is Exception && text.startsWith('Exception: ')) {
    final inner = text.substring('Exception: '.length).trim();
    return inner.isEmpty ? fallback : inner;
  }
  return fallback;
}

bool _looksLikeNetworkText(String text) {
  final t = text.toLowerCase();
  return t.contains('connection errored') ||
      t.contains('connection failed') ||
      t.contains('socketexception') ||
      t.contains('failed host lookup') ||
      t.contains('network is unreachable') ||
      t.contains('connection refused');
}

String _dioMessage(DioException e, String fallback) {
  switch (e.type) {
    case DioExceptionType.connectionError:
      return kNoNetworkMessage;
    case DioExceptionType.connectionTimeout:
    case DioExceptionType.sendTimeout:
    case DioExceptionType.receiveTimeout:
    case DioExceptionType.transformTimeout:
      return kTimeoutMessage;
    case DioExceptionType.cancel:
      return 'Yêu cầu đã bị hủy.';
    case DioExceptionType.badCertificate:
      return 'Kết nối tới máy chủ không an toàn, vui lòng thử lại sau.';
    case DioExceptionType.badResponse:
      return _httpMessage(e.response, fallback);
    case DioExceptionType.unknown:
      final err = e.error;
      if (err is SocketException ||
          err is HttpException ||
          err is HandshakeException) {
        return kNoNetworkMessage;
      }
      if (err is TimeoutException) return kTimeoutMessage;
      if (e.response != null) return _httpMessage(e.response, fallback);
      return fallback;
  }
}

String _httpMessage(Response? res, String fallback) {
  final data = res?.data;
  if (data is Map) {
    final msg = data['message']?.toString().trim();
    if (msg != null && msg.isNotEmpty) return msg;
  }
  final code = res?.statusCode ?? 0;
  if (code == 503) return kServerBusyMessage;
  if (code == 401) return 'Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại.';
  if (code == 403) return 'Bạn không có quyền thực hiện thao tác này.';
  if (code == 404) return 'Không tìm thấy dữ liệu yêu cầu.';
  if (code == 429) return 'Bạn thao tác quá nhanh, vui lòng thử lại sau giây lát.';
  if (code >= 500) return 'Máy chủ đang gặp sự cố, vui lòng thử lại sau.';
  return fallback;
}

/// Rewrites DioException.message into Vietnamese so code that reads
/// `e.message` or interpolates `$e` also shows a friendly text.
class VietnameseErrorInterceptor extends Interceptor {
  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    handler.next(err.copyWith(message: apiErrorMessage(err)));
  }
}

/// Makes `DioException.toString()` return the mapped Vietnamese message.
void installVietnameseDioErrors() {
  DioException.readableStringBuilder = (e) => apiErrorMessage(e);
}
