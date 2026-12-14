/// NFR-43: Vietnamese mobile/landline number rule shared by the app forms
/// (same rule as the web: 10 digits, starting with 0).
final RegExp vnPhoneRegExp = RegExp(r'^0\d{9}$');

const String vnPhoneRuleMessage =
    'Số điện thoại phải gồm 10 chữ số, bắt đầu bằng 0 (ví dụ: 0912345678)';

/// Returns null when [value] is a valid Vietnamese phone number, otherwise a message
/// that explains the rule. Spaces are ignored.
String? validateVnPhone(String? value, {bool required = true}) {
  final v = (value ?? '').replaceAll(RegExp(r'\s'), '');
  if (v.isEmpty) {
    return required ? 'Vui lòng nhập số điện thoại (10 chữ số, bắt đầu bằng 0)' : null;
  }
  if (!RegExp(r'^\d+$').hasMatch(v)) {
    return 'Số điện thoại chỉ được chứa chữ số. $vnPhoneRuleMessage';
  }
  if (!vnPhoneRegExp.hasMatch(v)) {
    return '$vnPhoneRuleMessage. Bạn đã nhập ${v.length} chữ số.';
  }
  return null;
}
