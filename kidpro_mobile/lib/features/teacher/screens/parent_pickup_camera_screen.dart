import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'package:kidpro_mobile/core/constants/app_colors.dart';
import 'package:kidpro_mobile/core/models/pickup_models.dart';
import 'package:kidpro_mobile/core/widgets/auth_network_image.dart';
import 'package:kidpro_mobile/features/teacher/models/teacher_models.dart';
import 'package:kidpro_mobile/features/teacher/providers/teacher_provider.dart';
import 'package:kidpro_mobile/features/teacher/widgets/liveness_scan_view.dart';
import 'package:kidpro_mobile/features/teacher/widgets/pickup_face_check.dart';

/// Màn hình quét mặt người đón trẻ buổi chiều (G5-UC-04, BR-022), theo sơ đồ
/// Afternoon Pickup Attendance & Security Verification:
/// 1. Cô quét mặt người đón → 2. AI xác thực → 3. Đủ điều kiện?
///   - Có: 4. Cô bàn giao → 5. Ghi điểm danh → 6/7. Sau 17:30 tự tính phí muộn → 9. Báo phụ huynh.
///   - Không: 4B. Hệ thống gửi ảnh người đón hợp lệ → 5B. Cô xem ảnh → 6B. Đúng người?
///       - Đúng: về bước 4.
///       - Không: 7B. Gửi cảnh báo → 8B. Cô giữ bé an toàn, gọi xác minh → 9. Báo phụ huynh.
///
/// Phần camera dùng [LivenessScanView] – y hệt màn điểm danh học sinh đến lớp
/// (Tìm mặt → Mở mắt → Chớp mắt + quay đầu theo thử thách → Xác thực).
class ParentPickupCameraScreen extends StatefulWidget {
  final String classId;
  final String className;

  const ParentPickupCameraScreen({
    super.key,
    required this.classId,
    required this.className,
  });

  @override
  State<ParentPickupCameraScreen> createState() => _ParentPickupCameraScreenState();
}

class _ParentPickupCameraScreenState extends State<ParentPickupCameraScreen> {
  final _scanKey = GlobalKey<LivenessScanViewState>();
  int _cameraCount = 0;

  // Ảnh đã chụp của lần nhận diện gần nhất, dùng lại khi cô giáo bấm xác nhận bàn giao
  Uint8List? _lastPhotoBytes;
  bool _confirming = false;

  Timer? _autoResetTimer;
  ParentPickupRecognitionResult? _lastResult;

  // 4B → 6B: ảnh người đón hợp lệ để cô đối chiếu
  List<PickupReviewCandidate> _reviewCandidates = [];
  String? _reviewStudentId;
  String? _reviewStudentName;
  bool _reviewBusy = false;
  // 7B → 8B: đã báo động người lạ
  PickupStrangerAlert? _alert;

  @override
  void dispose() {
    _autoResetTimer?.cancel();
    super.dispose();
  }

  /// Ảnh đã qua kiểm tra người thật → gửi backend nhận diện người đón trong lớp
  Future<void> _onCaptured(LivenessCaptureResult capture) async {
    _lastPhotoBytes = capture.bytes;
    final provider = context.read<TeacherProvider>();

    // Watchdog dài hơn thời gian chờ mạng (45 s) để không reset khi request cũ còn chạy
    _autoResetTimer?.cancel();
    _autoResetTimer = Timer(const Duration(seconds: 50), () {
      if (mounted && _lastResult == null) _resetForNextParent();
    });

    // Chỉ nhận diện; việc bàn giao bé phải do cô giáo bấm xác nhận
    final (result, errorMsg) = await provider.recognizeParentPickup(
      classId: widget.classId,
      photoBytes: capture.bytes,
      autoCheckout: false,
      challengeId: capture.challengeId,
      turnAction: capture.turnAction,
    );
    if (!mounted) return;
    _autoResetTimer?.cancel();

    if (result != null) {
      if (result.matched) {
        HapticFeedback.heavyImpact();
      } else {
        HapticFeedback.vibrate();
      }
      // Không khớp: KHÔNG tự quét lại; chờ cô đối chiếu ảnh (4B → 6B)
      setState(() {
        _lastResult = result;
        _reviewCandidates = result.matched ? [] : result.reviewCandidates;
        _reviewStudentId = null;
        _reviewStudentName = null;
        _alert = null;
      });
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(errorMsg), backgroundColor: AppColors.error, duration: const Duration(seconds: 2)),
      );
      _autoResetTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) _resetForNextParent();
      });
    }
  }

  /// Cô giáo xác nhận bàn giao: gửi lại đúng ảnh đã nhận diện với autoCheckout=true
  /// (backend kiểm tra lại quyền đón trước khi ghi giờ rời lớp).
  Future<void> _confirmHandover() async {
    final bytes = _lastPhotoBytes;
    if (bytes == null) return;
    setState(() => _confirming = true);
    final (result, msg) = await context.read<TeacherProvider>().recognizeParentPickup(
          classId: widget.classId,
          photoBytes: bytes,
          autoCheckout: true,
        );
    if (!mounted) return;
    setState(() {
      _confirming = false;
      if (result != null) _lastResult = result;
    });
    final ok = result != null && result.checkoutSuccess;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok ? 'Đã bàn giao bé ${result.studentName ?? ''} lúc ${result.checkoutTime ?? ''}' : msg),
      backgroundColor: ok ? AppColors.success : AppColors.error,
    ));
  }

  /// 6B (đúng người): cô đã đối chiếu ảnh đăng ký với người thật → 4. bàn giao.
  Future<void> _confirmCandidate(PickupReviewCandidate c) async {
    final reviewId = _lastResult?.reviewId;
    final bytes = _lastPhotoBytes;
    if (reviewId == null || bytes == null || _reviewBusy) return;

    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xác nhận đúng người?'),
        content: Text('Người đang đứng trước mặt đúng là ${c.relationship ?? 'người đón'} ${c.personName} '
            '(như ảnh đã đăng ký) và cô bàn giao bé ${c.studentName}?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Xem lại')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Đúng, bàn giao')),
        ],
      ),
    );
    if (sure != true || !mounted) return;

    setState(() => _reviewBusy = true);
    final (result, msg) = await context.read<TeacherProvider>().confirmPickupReview(
          classId: widget.classId,
          reviewId: reviewId,
          person: c,
          photoBytes: bytes,
        );
    if (!mounted) return;
    setState(() {
      _reviewBusy = false;
      if (result != null) {
        _lastResult = result;
        _reviewCandidates = [];
      }
    });
    final ok = result != null && result.checkoutSuccess;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok ? 'Đã bàn giao bé ${result.studentName ?? ''} lúc ${result.checkoutTime ?? ''}' : msg),
      backgroundColor: ok ? AppColors.success : AppColors.error,
    ));
  }

  /// 5B: cô chọn bé mà người này nói đến đón để xem ảnh người đón đã đăng ký của bé.
  Future<void> _pickStudentForReview() async {
    final provider = context.read<TeacherProvider>();
    final waiting = provider.students
        .where((s) =>
            (s.status == AttendanceStatus.present || s.status == AttendanceStatus.late) &&
            (s.checkOutTime == null || s.checkOutTime!.isEmpty))
        .toList();
    final student = await showModalBottomSheet<TeacherStudent>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => ListView(
        padding: const EdgeInsets.symmetric(vertical: 12),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('Người này đến đón bé nào?', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ),
          if (waiting.isEmpty)
            const Padding(padding: EdgeInsets.all(16), child: Text('Không còn bé nào chờ đón.')),
          ...waiting.map((s) => ListTile(
                leading: const Icon(Icons.child_care_rounded),
                title: Text(s.fullName),
                onTap: () => Navigator.pop(ctx, s),
              )),
        ],
      ),
    );
    if (student == null || !mounted) return;

    setState(() => _reviewBusy = true);
    final (persons, msg) = await provider.loadPickupPersons(student.id);
    if (!mounted) return;
    final withPhoto = (persons ?? [])
        .where((p) => p.faceRegistered && p.facePhotoUrl != null)
        .map((p) => PickupReviewCandidate.fromPerson(p, studentId: student.id, studentName: student.fullName))
        .toList();
    setState(() {
      _reviewBusy = false;
      _reviewStudentId = student.id;
      _reviewStudentName = student.fullName;
      if (persons != null) _reviewCandidates = withPhoto;
    });
    if (persons == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), backgroundColor: AppColors.error));
    }
  }

  /// 6B (không đúng người) → 7B: gửi cảnh báo; 8B: cô giữ bé an toàn và gọi xác minh.
  Future<void> _raiseAlert() async {
    final reviewId = _lastResult?.reviewId;
    if (reviewId == null || _reviewBusy) return;
    final studentIds = _reviewCandidates.map((c) => c.studentId).toSet();
    final studentId = _reviewStudentId ?? (studentIds.length == 1 ? studentIds.first : null);

    setState(() => _reviewBusy = true);
    final (alert, msg) = await context.read<TeacherProvider>().raisePickupStrangerAlert(
          classId: widget.classId,
          reviewId: reviewId,
          studentId: studentId,
          photoBytes: _lastPhotoBytes,
        );
    if (!mounted) return;
    HapticFeedback.heavyImpact();
    setState(() {
      _reviewBusy = false;
      _alert = alert;
    });
    if (alert == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), backgroundColor: AppColors.error));
    }
  }

  static String _vnd(double amount) =>
      amount.round().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '.');

  void _resetForNextParent() {
    _autoResetTimer?.cancel();
    setState(() {
      _reviewCandidates = [];
      _reviewStudentId = null;
      _reviewStudentName = null;
      _reviewBusy = false;
      _alert = null;
      _lastResult = null;
      _lastPhotoBytes = null;
      _confirming = false;
    });
    _scanKey.currentState?.reset();
  }

  @override
  Widget build(BuildContext context) {
    final tProv = context.watch<TeacherProvider>();
    final waitingStudents = tProv.students
        .where((s) =>
            (s.status == AttendanceStatus.present || s.status == AttendanceStatus.late) &&
            (s.checkOutTime == null || s.checkOutTime!.isEmpty))
        .length;
    final result = _lastResult;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Quét mặt phụ huynh đón trẻ', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            Text('Lớp: ${widget.className} • $waitingStudents bé chờ đón',
                style: const TextStyle(fontSize: 12, color: Colors.white70)),
          ],
        ),
        actions: [
          if (_cameraCount > 1)
            IconButton(
              icon: const Icon(Icons.flip_camera_ios, color: Colors.white),
              tooltip: 'Đổi camera trước/sau',
              onPressed: () => _scanKey.currentState?.toggleCamera(),
            ),
        ],
      ),
      body: LivenessScanView(
        key: _scanKey,
        onCaptured: _onCaptured,
        onReset: _resetForNextParent,
        onCameraCountChanged: (n) {
          if (mounted) setState(() => _cameraCount = n);
        },
        resultPanel: result == null ? null : _buildResultCard(result),
        resultColor: result == null ? null : (result.matched ? AppColors.success : AppColors.error),
      ),
    );
  }

  Widget _buildResultCard(ParentPickupRecognitionResult result) {
    final bool isSuccess = result.matched;
    if (!isSuccess) return _buildReviewPanel(result);
    final int percentMatch = result.similarity != null ? (result.similarity! * 100).toInt() : 0;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isSuccess ? const Color(0xFF0F2E1E) : const Color(0xFF2E0F0F),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border.all(
          color: isSuccess ? AppColors.success : AppColors.error,
          width: 1.5,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isSuccess ? AppColors.success.withValues(alpha: 0.2) : AppColors.error.withValues(alpha: 0.2),
                ),
                child: Icon(
                  isSuccess ? Icons.check_circle_rounded : Icons.warning_rounded,
                  color: isSuccess ? AppColors.success : AppColors.error,
                  size: 28,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isSuccess ? 'Xác thực phụ huynh thành công!' : 'Cảnh báo: Không khớp phụ huynh!',
                      style: TextStyle(
                        color: isSuccess ? AppColors.success : AppColors.error,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      result.message,
                      style: const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ],
                ),
              ),
              if (result.similarity != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black45,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.white24),
                  ),
                  child: Text(
                    '$percentMatch%',
                    style: TextStyle(
                      color: isSuccess ? AppColors.success : AppColors.error,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                ),
            ],
          ),

          if (isSuccess) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white10,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  // Ảnh hồ sơ đã đăng ký
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: (result.photoUrl != null && result.photoUrl!.isNotEmpty)
                        ? AuthNetworkImage(
                            url: result.photoUrl!,
                            width: 44,
                            height: 44,
                            fit: BoxFit.cover,
                            placeholder: Container(
                              width: 44,
                              height: 44,
                              color: Colors.white12,
                              child: const Icon(Icons.person_rounded, color: Colors.white, size: 20),
                            ),
                          )
                        : Container(
                            width: 44,
                            height: 44,
                            color: Colors.white12,
                            child: const Icon(Icons.person_rounded, color: Colors.white, size: 20),
                          ),
                  ),
                  // Ảnh chụp probe thực tế lúc đón (đã lưu Cloudinary & AttendancePhoto)
                  if (result.capturedPhotoUrl != null && result.capturedPhotoUrl!.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Stack(
                        children: [
                          AuthNetworkImage(
                            url: result.capturedPhotoUrl!,
                            width: 44,
                            height: 44,
                            fit: BoxFit.cover,
                            placeholder: Container(
                              width: 44,
                              height: 44,
                              color: Colors.white12,
                              child: const Icon(Icons.camera_alt, color: Colors.white, size: 20),
                            ),
                          ),
                          Positioned(
                            bottom: 0,
                            right: 0,
                            left: 0,
                            child: Container(
                              color: Colors.black54,
                              padding: const EdgeInsets.symmetric(vertical: 1),
                              child: const Text('Lúc đón', style: TextStyle(color: Colors.cyanAccent, fontSize: 8), textAlign: TextAlign.center),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${result.relationship ?? "Phụ huynh"}: ${result.personName ?? ""}',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Bé được đón: ${result.studentName ?? ""} (${result.studentCode ?? ""})',
                          style: const TextStyle(color: Colors.lightBlueAccent, fontWeight: FontWeight.w600, fontSize: 13),
                        ),
                        if (result.checkoutTime != null)
                          Text(
                            'Giờ rời lớp: ${result.checkoutTime}',
                            style: const TextStyle(color: Colors.white70, fontSize: 11),
                          ),
                        // 6 → 7: đón sau 17:30, hệ thống tự tính phí đón muộn
                        if ((result.lateFeeAmount ?? 0) > 0)
                          Text(
                            'Đón muộn ${result.lateMinutes ?? 0} phút – phí ${_vnd(result.lateFeeAmount!)}đ',
                            style: const TextStyle(color: Colors.orangeAccent, fontSize: 11, fontWeight: FontWeight.w600),
                          ),
                        // 9. Đã gửi thông báo cho phụ huynh
                        if (result.checkoutSuccess)
                          const Text(
                            'Đã gửi thông báo cho phụ huynh',
                            style: TextStyle(color: Colors.white54, fontSize: 11),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],

          if (isSuccess && !result.checkoutSuccess && !result.alreadyCheckedOut && _lastPhotoBytes != null) ...[
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF7C3AED),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: _confirming ? null : _confirmHandover,
                icon: _confirming
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.how_to_reg_rounded, size: 20),
                label: Text('Xác nhận bàn giao bé ${result.studentName ?? ''}',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
              ),
            ),
          ],
          if (result.alreadyCheckedOut)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: Text('Bé đã được bàn giao trước đó.', style: TextStyle(color: Colors.orangeAccent)),
            ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: isSuccess ? AppColors.success : Colors.white24,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: _resetForNextParent,
              icon: const Icon(Icons.qr_code_scanner_rounded, size: 20),
              label: Text(
                isSuccess ? 'Tiếp tục quét phụ huynh tiếp theo' : 'Thử quét lại',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 4B → 5B → 6B: không nhận diện được, cô đối chiếu ảnh người đón hợp lệ;
  /// 7B → 8B: không đúng người thì báo động, giữ bé và gọi xác minh.
  Widget _buildReviewPanel(ParentPickupRecognitionResult result) {
    final alert = _alert;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.62),
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: const Color(0xFF2E0F0F),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border.all(color: AppColors.error, width: 1.5),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: SafeArea(
            top: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    if (_lastPhotoBytes != null)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.memory(_lastPhotoBytes!, width: 52, height: 64, fit: BoxFit.cover),
                      ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            alert != null ? 'Đã báo động người lạ' : 'Không nhận diện được người đón',
                            style: const TextStyle(color: AppColors.error, fontSize: 16, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            alert != null
                                ? 'KHÔNG bàn giao. Giữ bé an toàn tại lớp và gọi xác minh với bố mẹ.'
                                : result.message,
                            style: const TextStyle(color: Colors.white70, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                if (alert != null) ...[
                  // 8B. Giữ bé an toàn & gọi xác minh (9. phụ huynh đã nhận thông báo)
                  CallParentsCard(title: alert.message, parents: alert.contacts),
                  const SizedBox(height: 12),
                  _outlinedButton(Icons.qr_code_scanner_rounded, 'Quét người đón tiếp theo', _resetForNextParent),
                ] else ...[
                  Text(
                    _reviewStudentName != null
                        ? 'Ảnh người đón đã đăng ký của bé $_reviewStudentName:'
                        : 'Ảnh người đón hợp lệ giống nhất – đối chiếu với người đang đứng trước mặt:',
                    style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  if (_reviewBusy && _reviewCandidates.isEmpty)
                    const Center(child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator(color: Colors.white)))
                  else if (_reviewCandidates.isEmpty)
                    Text(
                      _reviewStudentName != null
                          ? 'Bé $_reviewStudentName chưa có người đón nào đăng ký ảnh nên không thể đối chiếu. '
                              'Không bàn giao: giữ bé và gọi bố mẹ.'
                          : 'Không có ảnh nào gần giống. Hãy chọn bé mà người này nói đến đón để xem ảnh người đón đã đăng ký.',
                      style: const TextStyle(color: Colors.orangeAccent, fontSize: 12.5),
                    )
                  else
                    ..._reviewCandidates.map(_buildCandidateTile),
                  TextButton.icon(
                    onPressed: _reviewBusy ? null : _pickStudentForReview,
                    icon: const Icon(Icons.manage_search_rounded, color: Colors.lightBlueAccent),
                    label: const Text('Chọn bé để xem người đón đã đăng ký',
                        style: TextStyle(color: Colors.lightBlueAccent)),
                  ),
                  const SizedBox(height: 4),
                  SizedBox(
                    height: 46,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.error,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      onPressed: _reviewBusy ? null : _raiseAlert,
                      icon: const Icon(Icons.gpp_bad_rounded, size: 20),
                      label: const Text('Không đúng người – Báo động', style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ),
                  const SizedBox(height: 8),
                  _outlinedButton(Icons.refresh_rounded, 'Quét lại', _reviewBusy ? null : _resetForNextParent),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCandidateTile(PickupReviewCandidate c) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(14)),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: (c.photoUrl != null && c.photoUrl!.isNotEmpty)
                ? AuthNetworkImage(url: c.photoUrl!, width: 64, height: 80, fit: BoxFit.cover)
                : Container(width: 64, height: 80, color: Colors.white12,
                    child: const Icon(Icons.person_rounded, color: Colors.white)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${c.relationship ?? 'Người đón'}: ${c.personName}',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13.5)),
                const SizedBox(height: 2),
                Text('Đón bé: ${c.studentName}',
                    style: const TextStyle(color: Colors.lightBlueAccent, fontSize: 12.5, fontWeight: FontWeight.w600)),
                if (c.percent != null)
                  Text('AI: giống ${c.percent}%', style: const TextStyle(color: Colors.white54, fontSize: 11)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.success,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: _reviewBusy ? null : () => _confirmCandidate(c),
            child: const Text('Đúng\nngười', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  Widget _outlinedButton(IconData icon, String label, VoidCallback? onPressed) {
    return SizedBox(
      height: 44,
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          side: const BorderSide(color: Colors.white38),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        onPressed: onPressed,
        icon: Icon(icon, size: 18),
        label: Text(label),
      ),
    );
  }
}
