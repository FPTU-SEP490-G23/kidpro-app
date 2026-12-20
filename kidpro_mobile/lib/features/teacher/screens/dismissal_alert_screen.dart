import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:kidpro_mobile/core/constants/app_colors.dart';
import 'package:kidpro_mobile/core/models/pickup_models.dart';
import 'package:kidpro_mobile/core/widgets/auth_network_image.dart';
import 'package:kidpro_mobile/features/teacher/models/teacher_models.dart';
import 'package:kidpro_mobile/features/teacher/providers/teacher_provider.dart';
import 'package:kidpro_mobile/features/teacher/screens/parent_pickup_camera_screen.dart';
import 'package:kidpro_mobile/features/teacher/screens/pickup_qr_scanner_screen.dart';
import 'package:kidpro_mobile/features/teacher/widgets/pickup_face_check.dart';
import 'package:kidpro_mobile/features/teacher/widgets/pickup_handover_sheet.dart';

class DismissalAlertScreen extends StatefulWidget {
  const DismissalAlertScreen({super.key});

  @override
  State<DismissalAlertScreen> createState() => _DismissalAlertScreenState();
}

class _DismissalAlertScreenState extends State<DismissalAlertScreen>
    with TickerProviderStateMixin {
  late TabController _tabController;
  late AnimationController _flashController;
  final _noteCtrl = TextEditingController();
  final _otpCtrl = TextEditingController();
  final _lateCareRequestNoteCtrl = TextEditingController();
  late DateTime _selectedLateCareDate;
  bool _submittingLateCareRequest = false;

  // Đón muộn: tự tải lại mỗi phút để phí tạm tính luôn cập nhật (BR-020)
  Timer? _latePickupTimer;

  // Đón hộ (BR-022)
  EmergencyPickupInfo? _pickupInfo;
  String? _pickupCode;
  String? _pickupError;
  bool _pickupBusy = false;
  // Kết quả quét mặt người đón hộ (chỉ khi phụ huynh có gửi ảnh, BR-022)
  PickupFaceVerification? _pickupFace;

  // Cảnh báo vừa báo động từ màn quét mặt: đưa lên đầu và tô nổi bật
  static const _strangerTabIndex = 2;
  String? _highlightAlertId;
  bool _handlingFocus = false;
  final _alertsScrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    _selectedLateCareDate = DateUtils.dateOnly(DateTime.now());
    _tabController = TabController(length: 6, vsync: this);
    _flashController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    )..repeat(reverse: true);

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final prov = context.read<TeacherProvider>();
      prov.loadStrangerAlerts();
      await prov.loadStudents(prov.currentClassId);
      await prov.loadLateCareRequests();
      prov.loadLatePickups();
      await prov.loadLateCareAssignment();
      if (prov.hasLateCareAssignment) {
        prov.loadLateCareStudents();
      }
    });
    _latePickupTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) {
        final provider = context.read<TeacherProvider>();
        provider.loadLatePickups();
        provider.loadLateCareRequests();
        provider.loadLateCareAssignment().then((_) {
          if (mounted && provider.hasLateCareAssignment) {
            provider.loadLateCareStudents();
          }
        });
      }
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    _flashController.dispose();
    _noteCtrl.dispose();
    _latePickupTimer?.cancel();
    _otpCtrl.dispose();
    _lateCareRequestNoteCtrl.dispose();
    _alertsScrollCtrl.dispose();
    super.dispose();
  }

  /// Bấm "Báo động" ở màn quét mặt → mở tab Cảnh báo Người lạ, trỏ tới cảnh báo vừa tạo.
  Future<void> _openFocusedAlert() async {
    final prov = context.read<TeacherProvider>();
    final alertId = prov.focusStrangerAlertId;
    prov.clearFocusStrangerAlert();
    if (alertId == null) {
      _handlingFocus = false;
      return;
    }
    _tabController.animateTo(_strangerTabIndex);
    await prov.loadStrangerAlerts();
    if (!mounted) return;
    _handlingFocus = false;
    final found =
        alertId.isNotEmpty && prov.strangerAlerts.any((a) => a.id == alertId);
    setState(() => _highlightAlertId = found ? alertId : null);
    if (_alertsScrollCtrl.hasClients) _alertsScrollCtrl.jumpTo(0);
    if (!found) {
      _showSnack(
        'Không tìm thấy cảnh báo của lượt quét vừa rồi. Hãy chọn cảnh báo mới nhất trong danh sách.',
        success: false,
      );
    }
  }

  void _showSnack(String message, {required bool success}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: success ? AppColors.success : AppColors.error,
      ),
    );
  }

  // ── Trả trẻ cho phụ huynh / người đón thường xuyên, có quét mặt (G5-UC-04, BR-022) ──
  Future<void> _confirmCheckout(TeacherStudent student) async {
    final message = await showPickupHandoverSheet(context, student);
    if (message != null && mounted) _showSnack(message, success: true);
  }

  // ── Đón hộ: kiểm tra mã QR / OTP (G5-UC-06, BR-022) ──
  Future<void> _scanQr() async {
    final code = await Navigator.of(context, rootNavigator: true).push<String>(
      MaterialPageRoute(builder: (_) => const PickupQrScannerScreen()),
    );
    if (code != null && mounted) await _verifyCode(code);
  }

  Future<void> _verifyCode(String code) async {
    final trimmed = code.trim();
    if (trimmed.isEmpty) {
      setState(() => _pickupError = 'Vui lòng quét mã QR hoặc nhập mã OTP.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _pickupBusy = true;
      _pickupError = null;
      _pickupInfo = null;
      _pickupFace = null;
    });
    final (info, message) = await context
        .read<TeacherProvider>()
        .verifyEmergencyPickup(trimmed);
    if (!mounted) return;
    setState(() {
      _pickupBusy = false;
      _pickupInfo = info;
      _pickupCode = info != null ? trimmed : null;
      _pickupError = info == null ? message : null;
    });
  }

  /// Đón hộ có ảnh: tự gọi khi quét mặt khớp. Không có ảnh: giáo viên bấm "Bàn giao" sau khi đối chiếu CCCD.
  Future<void> _confirmHandover() async {
    final info = _pickupInfo;
    final code = _pickupCode;
    if (info == null || code == null || _pickupBusy) return;

    if (!info.hasPickupPhoto) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Bàn giao trẻ cho người đón hộ'),
          content: Text(
            'Cô đã đối chiếu CCCD của ${info.pickupPersonName} và xác nhận bàn giao bé ${info.studentName}?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Hủy'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Bàn giao'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }

    setState(() => _pickupBusy = true);
    final (success, message) = await context
        .read<TeacherProvider>()
        .confirmEmergencyPickup(
          info,
          code,
          faceVerificationId: info.hasPickupPhoto
              ? _pickupFace?.verificationId
              : null,
        );
    if (!mounted) return;
    setState(() {
      _pickupBusy = false;
      if (success) {
        _resetPickup();
      } else {
        _pickupError = message;
      }
    });
    _showSnack(message, success: success);
  }

  void _resetPickup() {
    _pickupInfo = null;
    _pickupCode = null;
    _pickupError = null;
    _pickupFace = null;
    _otpCtrl.clear();
  }

  String _shortTime(String? time) {
    if (time == null || time.isEmpty) return '--:--';
    return time.length >= 5 ? time.substring(0, 5) : time;
  }

  /// Xử lý cảnh báo người lạ: cô chọn bé mà người này đến đón → hiện tên + số điện thoại
  /// bố mẹ / người đón đã đăng ký để gọi xác minh → ghi chú kết quả (BR-069) → đã xử lý.
  void _showResolveSheet(StrangerAlert alert) {
    _noteCtrl.clear();
    final prov = context.read<TeacherProvider>();
    // Bé đang chờ đón lên trước; lớp chưa điểm danh thì cho chọn cả lớp
    final waiting = prov.students
        .where(
          (s) =>
              (s.status == AttendanceStatus.present ||
                  s.status == AttendanceStatus.late) &&
              (s.checkOutTime == null || s.checkOutTime!.isEmpty),
        )
        .toList();
    final choices =
        (waiting.isNotEmpty ? waiting : List<TeacherStudent>.of(prov.students))
          ..sort((a, b) => a.fullName.compareTo(b.fullName));

    TeacherStudent? selected;
    List<PickupPerson>? persons;
    String? personsError;
    bool loadingPersons = false;
    bool submitting = false;
    String? studentError;
    String? noteError;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setSheet) {
          Future<void> pickStudent(TeacherStudent? s) async {
            if (s == null) return;
            setSheet(() {
              selected = s;
              studentError = null;
              persons = null;
              personsError = null;
              loadingPersons = true;
            });
            final (list, msg) = await prov.loadPickupPersons(s.id);
            if (!sheetCtx.mounted || selected?.id != s.id) return;
            setSheet(() {
              loadingPersons = false;
              persons = list;
              personsError = list == null ? msg : null;
            });
          }

          Future<void> submit() async {
            final note = _noteCtrl.text.trim();
            setSheet(() {
              studentError = selected == null
                  ? 'Vui lòng chọn bé mà người này đến đón.'
                  : null;
              // BR-069: bắt buộc ghi chú kết quả xác minh trước khi đánh dấu đã xử lý
              noteError = note.isEmpty
                  ? 'Vui lòng nhập ghi chú kết quả xác minh người đón trước khi đánh dấu đã xử lý.'
                  : null;
            });
            if (selected == null || note.isEmpty) return;
            if (alert.id.isEmpty) {
              _showSnack(
                'Cảnh báo không có mã, không thể xử lý. Vui lòng tải lại danh sách.',
                success: false,
              );
              return;
            }
            setSheet(() => submitting = true);
            final s = selected!;
            final success = await prov.resolveStrangerAlert(
              alert.id,
              'Bé: ${s.fullName}${s.studentCode != null ? ' (${s.studentCode})' : ''}. $note',
            );
            if (!mounted) return;
            if (sheetCtx.mounted) {
              if (success) {
                Navigator.pop(sheetCtx);
              } else {
                setSheet(() => submitting = false);
              }
            }
            if (success && _highlightAlertId == alert.id)
              setState(() => _highlightAlertId = null);
            _showSnack(
              success
                  ? 'Đã đánh dấu xử lý cảnh báo an toàn'
                  : 'Không thể xử lý cảnh báo. Vui lòng thử lại.',
              success: success,
            );
          }

          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(sheetCtx).viewInsets.bottom,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.verified_user, color: AppColors.strangerAlert),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Xử lý / Xác minh phụ huynh',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Cảnh báo lúc ${DateFormat('HH:mm:ss - dd/MM/yyyy').format(alert.detectedAt)}',
                    style: TextStyle(
                      color: Colors.grey.shade600,
                      fontSize: 12.5,
                    ),
                  ),
                  const SizedBox(height: 16),

                  // 1. Chọn bé
                  const Text(
                    '1. Người này đến đón bé nào?',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  const SizedBox(height: 8),
                  if (choices.isEmpty)
                    const Text(
                      'Lớp chưa có danh sách học sinh. Kéo tải lại tab "Trả trẻ" rồi thử lại.',
                      style: TextStyle(color: AppColors.error, fontSize: 13),
                    )
                  else
                    DropdownButtonFormField<TeacherStudent>(
                      initialValue: selected,
                      isExpanded: true,
                      decoration: InputDecoration(
                        hintText: 'Chọn học sinh được đón',
                        prefixIcon: const Icon(Icons.child_care_rounded),
                        border: const OutlineInputBorder(),
                        errorText: studentError,
                      ),
                      items: choices
                          .map(
                            (s) => DropdownMenuItem(
                              value: s,
                              child: Text(
                                '${s.fullName}${s.studentCode != null ? '  •  ${s.studentCode}' : ''}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: submitting ? null : pickStudent,
                    ),

                  // 2. Phụ huynh / người đón đã đăng ký của bé
                  if (selected != null) ...[
                    const SizedBox(height: 16),
                    Text(
                      '2. Gọi xác minh phụ huynh của bé ${selected!.fullName}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (loadingPersons)
                      const Center(
                        child: Padding(
                          padding: EdgeInsets.all(12),
                          child: CircularProgressIndicator(),
                        ),
                      )
                    else if (personsError != null)
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              personsError!,
                              style: const TextStyle(color: AppColors.error),
                            ),
                          ),
                          TextButton(
                            onPressed: () => pickStudent(selected),
                            child: const Text('Thử lại'),
                          ),
                        ],
                      )
                    else if (persons == null || persons!.isEmpty)
                      const Text(
                        'Bé chưa có phụ huynh / người đón nào trên hệ thống. Liên hệ BGH.',
                        style: TextStyle(color: AppColors.error, fontSize: 13),
                      )
                    else
                      ...persons!.map(_pickupPersonTile),
                  ],

                  // 3. Ghi chú kết quả
                  const SizedBox(height: 16),
                  const Text(
                    '3. Ghi chú kết quả xác minh',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _noteCtrl,
                    maxLines: 2,
                    enabled: !submitting,
                    onChanged: (_) {
                      if (noteError != null) setSheet(() => noteError = null);
                    },
                    decoration: InputDecoration(
                      hintText:
                          'Ví dụ: Đã gọi mẹ, mẹ xác nhận không nhờ ai đón. Giữ bé tại lớp.',
                      border: const OutlineInputBorder(),
                      errorText: noteError,
                      errorMaxLines: 3,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: submitting
                              ? null
                              : () => Navigator.pop(sheetCtx),
                          child: const Text('Hủy'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.primary,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: submitting ? null : submit,
                          icon: submitting
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.check_rounded),
                          label: const Text('Đã xử lý'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _pickupPersonTile(PickupPerson p) {
    final role = p.relationship?.isNotEmpty == true
        ? p.relationship!
        : (p.personType == 'PARENT' ? 'Phụ huynh' : 'Người đón thường xuyên');
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.parentContact
            ? AppColors.primary.withValues(alpha: 0.06)
            : Colors.grey.shade50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: p.parentContact
              ? AppColors.primary.withValues(alpha: 0.35)
              : Colors.grey.shade300,
        ),
      ),
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: AppColors.primary.withValues(alpha: 0.12),
            child: Icon(
              p.personType == 'PARENT'
                  ? Icons.person_rounded
                  : Icons.badge_rounded,
              color: AppColors.primary,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  p.fullName,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14.5,
                  ),
                ),
                Text(
                  role,
                  style: TextStyle(color: Colors.grey.shade700, fontSize: 12.5),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Icon(
                      Icons.phone_rounded,
                      size: 16,
                      color: p.phoneNumber != null
                          ? AppColors.primary
                          : Colors.grey,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: SelectableText(
                        p.phoneNumber?.isNotEmpty == true
                            ? p.phoneNumber!
                            : 'Chưa có số điện thoại',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: p.phoneNumber?.isNotEmpty == true
                              ? Colors.black87
                              : Colors.grey,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final teacherProv = context.watch<TeacherProvider>();
    // Bấm "Báo động" ở màn quét mặt: mở tab Cảnh báo Người lạ tới đúng cảnh báo
    if (teacherProv.focusStrangerAlertId != null && !_handlingFocus) {
      _handlingFocus = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openFocusedAlert();
      });
    }
    // Mới nhất lên trước; cảnh báo vừa báo động luôn ở đầu
    final alerts = List<StrangerAlert>.of(teacherProv.strangerAlerts)
      ..sort((a, b) {
        if (a.id == _highlightAlertId) return -1;
        if (b.id == _highlightAlertId) return 1;
        return b.detectedAt.compareTo(a.detectedAt);
      });
    final students = teacherProv.students;
    final timeFormat = DateFormat('HH:mm:ss - dd/MM/yyyy');

    return Scaffold(
      appBar: AppBar(
        title: const Text('Tan học & Đón trả trẻ'),
        actions: [
          IconButton(
            icon: const Icon(
              Icons.face_retouching_natural_rounded,
              color: Color(0xFFE11D48),
            ),
            tooltip: 'Quét mặt phụ huynh đón trẻ',
            onPressed: () {
              final cId = teacherProv.currentClassId;
              if (cId.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Vui lòng chọn lớp học trước khi quét.'),
                  ),
                );
                return;
              }
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ParentPickupCameraScreen(
                    classId: cId,
                    className: teacherProv.currentClassName.isNotEmpty
                        ? teacherProv.currentClassName
                        : 'Lớp học',
                  ),
                ),
              );
            },
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [
            const Tab(
              icon: Icon(Icons.family_restroom_rounded),
              text: 'Trả trẻ',
            ),
            const Tab(
              icon: Icon(Icons.qr_code_scanner_rounded),
              text: 'Đón hộ',
            ),
            Tab(
              icon: Badge(
                isLabelVisible: alerts.isNotEmpty,
                label: Text('${alerts.length}'),
                child: const Icon(Icons.security),
              ),
              text: 'Cảnh báo Người lạ',
            ),
            const Tab(
              icon: Icon(Icons.timer_outlined),
              text: 'Theo dõi Đón muộn',
            ),
            const Tab(
              icon: Icon(Icons.groups_2_rounded),
              text: 'Nhận trẻ đón muộn',
            ),
            const Tab(
              icon: Icon(Icons.assignment_add),
              text: 'Đăng ký trông muộn',
            ),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildHandoverTab(students),
          _buildEmergencyPickupTab(),

          // ── Tab 3: Cảnh báo người lạ (G5-UC-04) ──
          alerts.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.shield_outlined,
                        size: 72,
                        color: AppColors.success.withOpacity(0.6),
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'Khu vực đón trẻ an toàn',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Không phát hiện người lạ chưa ủy quyền.',
                        style: TextStyle(color: Colors.grey),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  controller: _alertsScrollCtrl,
                  padding: const EdgeInsets.all(16),
                  itemCount: alerts.length,
                  itemBuilder: (context, index) {
                    final alert = alerts[index];
                    final isFocused = alert.id == _highlightAlertId;

                    return AnimatedBuilder(
                      animation: _flashController,
                      builder: (context, child) {
                        final color = Color.lerp(
                          AppColors.strangerAlert,
                          Colors.orange,
                          _flashController.value,
                        )!;

                        return Card(
                          elevation: isFocused ? 8 : 4,
                          color: isFocused ? const Color(0xFFFFF1F2) : null,
                          margin: const EdgeInsets.only(bottom: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                            side: BorderSide(
                              color: color,
                              width: isFocused ? 3.5 : 2,
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (isFocused) ...[
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppColors.strangerAlert,
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    child: const Text(
                                      'Vừa báo động từ màn quét mặt',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                ],
                                Row(
                                  children: [
                                    Icon(Icons.warning, color: color, size: 28),
                                    const SizedBox(width: 8),
                                    Text(
                                      'CẢNH BÁO NGƯỜI LẠ!',
                                      style: TextStyle(
                                        color: color,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 16,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                if (alert.snapshotUrl != null)
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: Image.network(
                                      alert.snapshotUrl!,
                                      height: 160,
                                      width: double.infinity,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, __, ___) => Container(
                                        height: 120,
                                        color: Colors.grey.shade200,
                                        child: const Center(
                                          child: Icon(
                                            Icons.person_off,
                                            size: 48,
                                            color: Colors.grey,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                const SizedBox(height: 12),
                                Text(
                                  'Thời điểm: ${timeFormat.format(alert.detectedAt)}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w500,
                                    fontSize: 13,
                                  ),
                                ),
                                if (alert.confidence != null)
                                  Text(
                                    'Độ khớp cao nhất: ${(alert.confidence! * 100).toStringAsFixed(1)}% (Dưới ngưỡng an toàn)',
                                    style: const TextStyle(
                                      color: Colors.grey,
                                      fontSize: 12,
                                    ),
                                  ),
                                const SizedBox(height: 16),
                                SizedBox(
                                  width: double.infinity,
                                  child: ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: AppColors.strangerAlert,
                                      foregroundColor: Colors.white,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                    ),
                                    onPressed: () => _showResolveSheet(alert),
                                    icon: const Icon(Icons.verified_user),
                                    label: const Text(
                                      'Xử lý / Xác minh phụ huynh',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),

          // ── Tab 4: Đón muộn tự động tính phí (G5-UC-05, BR-020) ──
          _buildLatePickupTab(),
          _buildLateCareTab(),
          _buildLateCareRequestTab(),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: const Color(0xFFE11D48),
        foregroundColor: Colors.white,
        icon: const Icon(Icons.face_retouching_natural_rounded),
        label: const Text(
          'Quét mặt đón trẻ',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        onPressed: () {
          final cId = teacherProv.currentClassId;
          if (cId.isEmpty) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Vui lòng chọn lớp học trước khi quét mặt.'),
              ),
            );
            return;
          }
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => ParentPickupCameraScreen(
                classId: cId,
                className: teacherProv.currentClassName.isNotEmpty
                    ? teacherProv.currentClassName
                    : 'Lớp học',
              ),
            ),
          );
        },
      ),
    );
  }

  // ── Tab 4: Hệ thống tự tính, giáo viên chỉ theo dõi (BR-020) ──
  Widget _buildLatePickupTab() {
    final prov = context.watch<TeacherProvider>();
    final records = prov.latePickups;
    final waiting = records.where((r) => r.isWaiting).toList();
    final pickedUp = records.where((r) => !r.isWaiting).toList();
    final money = NumberFormat.decimalPattern('vi_VN');
    final total = records.fold<double>(0, (sum, r) => sum + r.feeAmount);

    return RefreshIndicator(
      onRefresh: () => prov.loadLatePickups(),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            color: Colors.amber.shade50,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: Colors.amber.shade400),
            ),
            child: const Padding(
              padding: EdgeInsets.all(14),
              child: Row(
                children: [
                  Icon(Icons.info_outline, color: Colors.amber, size: 28),
                  SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Hệ thống tự tính phí đón muộn: bé chưa được trả sau 17:30 tính 30.000đ/giờ '
                      '(giờ chưa trọn tính 1 giờ), chỉ tính đến 19:00 — tối đa 60.000đ. '
                      'Phí chốt khi bấm trả trẻ. Danh sách tự cập nhật mỗi phút.',
                      style: TextStyle(fontSize: 13, height: 1.3),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _lateStat(
                  'Đang chờ đón',
                  '${waiting.length}',
                  AppColors.error,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _lateStat(
                  'Đã trả muộn',
                  '${pickedUp.length}',
                  AppColors.primary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _lateStat(
                  'Tổng phí',
                  '${money.format(total)}đ',
                  Colors.orange.shade800,
                ),
              ),
            ],
          ),
          if (prov.latePickupsError != null) ...[
            const SizedBox(height: 12),
            Text(
              prov.latePickupsError!,
              style: const TextStyle(color: AppColors.error),
            ),
          ],
          const SizedBox(height: 16),
          if (records.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 40),
              child: Column(
                children: [
                  Icon(
                    Icons.check_circle_outline,
                    size: 64,
                    color: AppColors.success.withOpacity(0.6),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Chưa có bé nào bị đón muộn hôm nay',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Sau 17:30, bé chưa được trả sẽ tự hiện ở đây.',
                    style: TextStyle(color: Colors.grey),
                  ),
                ],
              ),
            ),
          if (waiting.isNotEmpty) ...[
            Text(
              'Đang chờ đón (phí còn tăng)',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            ...waiting.map((r) => _latePickupTile(r, money)),
            const SizedBox(height: 12),
          ],
          if (pickedUp.isNotEmpty) ...[
            Text(
              'Đã trả muộn (phí đã chốt)',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            ...pickedUp.map((r) => _latePickupTile(r, money)),
          ],
        ],
      ),
    );
  }

  Widget _lateStat(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      decoration: BoxDecoration(
        color: color.withOpacity(0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          FittedBox(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: color,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(fontSize: 12, color: Colors.black54),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _latePickupTile(LatePickupRecord r, NumberFormat money) {
    final hours = r.lateMinutes ~/ 60;
    final minutes = r.lateMinutes % 60;
    final lateText = hours > 0 ? '$hours giờ $minutes phút' : '$minutes phút';
    final color = r.isWaiting ? AppColors.error : AppColors.primary;
    final subtitle = <String>[
      r.isWaiting
          ? 'Chưa được đón · muộn $lateText'
          : 'Trả lúc ${r.pickupTime} · muộn $lateText',
      if (r.parentName != null)
        'PH: ${r.parentName}${r.parentPhone != null ? ' · ${r.parentPhone}' : ''}',
    ].join('\n');

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: color.withOpacity(0.4)),
      ),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: color.withOpacity(0.12),
          child: Icon(
            r.isWaiting ? Icons.hourglass_top_rounded : Icons.check_rounded,
            color: color,
          ),
        ),
        title: Text(
          r.studentName,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          subtitle,
          style: const TextStyle(fontSize: 12, height: 1.35),
        ),
        isThreeLine: r.parentName != null,
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              '${money.format(r.feeAmount)}đ',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 15,
                color: color,
              ),
            ),
            Text(
              '${r.chargedHours} giờ',
              style: const TextStyle(fontSize: 11, color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLateCareTab() {
    final provider = context.watch<TeacherProvider>();
    if (provider.lateCareAssignmentLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (provider.lateCareAssignmentError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                provider.lateCareAssignmentError!,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () async {
                  final prov = context.read<TeacherProvider>();
                  await prov.loadLateCareAssignment();
                  if (mounted && prov.hasLateCareAssignment) {
                    await prov.loadLateCareStudents();
                  }
                },
                icon: const Icon(Icons.refresh),
                label: const Text('Thử tải lại'),
              ),
            ],
          ),
        ),
      );
    }
    if (!provider.hasLateCareAssignment) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Bạn chưa được phân công trực trông muộn hôm nay. Trang sẽ hiển thị danh sách trẻ khi có phân công.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () =>
                    context.read<TeacherProvider>().loadLateCareAssignment(),
                icon: const Icon(Icons.refresh),
                label: const Text('Kiểm tra lại phân công'),
              ),
            ],
          ),
        ),
      );
    }
    if (provider.lateCareLoading && provider.lateCareStudents.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    final waiting = provider.lateCareStudents
        .where((record) => record.isWaiting)
        .toList();
    return RefreshIndicator(
      onRefresh: () async {
        await provider.loadLateCareAssignment();
        if (provider.hasLateCareAssignment) {
          await provider.loadLateCareStudents();
        }
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          const Card(
            child: Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Danh sách chỉ gồm trẻ đang được đón muộn. Chọn trẻ để quét mặt người đón; người đón khẩn cấp tiếp tục xác minh bằng QR ở tab “Đón hộ”.',
                style: TextStyle(height: 1.35),
              ),
            ),
          ),
          if (provider.lateCareError != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                provider.lateCareError!,
                style: const TextStyle(color: AppColors.error),
              ),
            ),
          if (waiting.isEmpty && provider.lateCareError == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Center(
                child: Text('Hiện chưa có trẻ nào cần nhận trông muộn.'),
              ),
            ),
          ...waiting.map(
            (record) => Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(28),
                  child: record.studentPhotoUrl != null
                      ? AuthNetworkImage(
                          url: record.studentPhotoUrl!,
                          width: 56,
                          height: 56,
                          fit: BoxFit.cover,
                        )
                      : const CircleAvatar(
                          child: Icon(Icons.child_care_rounded),
                        ),
                ),
                title: Text(
                  record.studentName,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Text(
                  [
                    if (record.className != null) record.className!,
                    if (record.parentName != null) 'PH: ${record.parentName}',
                  ].join(' · '),
                ),
                trailing: const Icon(Icons.face_retouching_natural_rounded),
                onTap: () async {
                  final student = TeacherStudent(
                    id: record.studentId,
                    fullName: record.studentName,
                    avatarUrl: record.studentPhotoUrl,
                    studentCode: record.studentCode,
                    status: AttendanceStatus.present,
                  );
                  await _confirmCheckout(student);
                  if (mounted)
                    context.read<TeacherProvider>().loadLateCareStudents();
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLateCareRequestTab() {
    final provider = context.watch<TeacherProvider>();
    final dutyRequests = provider.lateCareRequests
        .where((request) => request.requestType == 'TEACHER_DUTY')
        .toList();

    return RefreshIndicator(
      onRefresh: provider.loadLateCareRequests,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          const Card(
            child: Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Giáo viên chọn ngày muốn trực trông muộn cho bản thân. Đơn sẽ được gửi đến Giáo vụ; khi được duyệt, lịch trực của ngày đó sẽ được cập nhật.',
                style: TextStyle(height: 1.35),
              ),
            ),
          ),
          if (provider.lateCareRequestsError != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                provider.lateCareRequestsError!,
                style: const TextStyle(color: AppColors.error),
              ),
            ),
          if (provider.lateCareRequestsLoading &&
              provider.lateCareRequests.isEmpty)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Center(child: CircularProgressIndicator()),
            ),
          Card(
            margin: const EdgeInsets.only(bottom: 16),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Ngày xin trực',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _submittingLateCareRequest
                        ? null
                        : () async {
                            final today = DateUtils.dateOnly(DateTime.now());
                            final date = await showDatePicker(
                              context: context,
                              initialDate: _selectedLateCareDate,
                              firstDate: today,
                              lastDate: DateTime(2100),
                              helpText: 'Chọn ngày xin trực trông muộn',
                            );
                            if (date != null && mounted) {
                              setState(
                                () => _selectedLateCareDate =
                                    DateUtils.dateOnly(date),
                              );
                            }
                          },
                    icon: const Icon(Icons.calendar_month_rounded),
                    label: Text(
                      DateFormat('dd/MM/yyyy').format(_selectedLateCareDate),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _lateCareRequestNoteCtrl,
                    maxLines: 2,
                    maxLength: 300,
                    decoration: const InputDecoration(
                      labelText: 'Ghi chú (không bắt buộc)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  ElevatedButton.icon(
                    onPressed: _submittingLateCareRequest
                        ? null
                        : () async {
                            final provider = context.read<TeacherProvider>();
                            setState(() => _submittingLateCareRequest = true);
                            final result = await provider.submitLateCareRequest(
                              _selectedLateCareDate,
                              _lateCareRequestNoteCtrl.text,
                            );
                            if (!mounted) return;
                            setState(() {
                              _submittingLateCareRequest = false;
                              if (result.$1) _lateCareRequestNoteCtrl.clear();
                            });
                            _showSnack(result.$2, success: result.$1);
                          },
                    icon: _submittingLateCareRequest
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.send_rounded),
                    label: Text(
                      _submittingLateCareRequest
                          ? 'Đang gửi đơn...'
                          : 'Gửi đơn xin trực ngày này',
                    ),
                  ),
                ],
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(
              'Đơn xin trực đã gửi',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ),
          if (!provider.lateCareRequestsLoading &&
              dutyRequests.isEmpty &&
              provider.lateCareRequestsError == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: Text('Bạn chưa gửi đơn xin trực nào.')),
            ),
          ...dutyRequests.map((request) {
            final status = switch (request.status) {
              'PENDING' => 'Chờ Giáo vụ duyệt',
              'APPROVED' => 'Đã duyệt - đã cập nhật lịch trực',
              'REJECTED' =>
                'Đã từ chối${request.reviewNote != null ? ': ${request.reviewNote}' : ''}',
              _ => request.status,
            };
            final color = request.status == 'APPROVED'
                ? AppColors.success
                : request.status == 'REJECTED'
                ? AppColors.error
                : AppColors.warning;
            return Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: Icon(Icons.event_available_rounded, color: color),
                title: Text('Ngày ${request.requestDate}'),
                subtitle: Text(
                  [
                    status,
                    if (request.note?.isNotEmpty == true) request.note!,
                  ].join('\n'),
                ),
                isThreeLine: request.note?.isNotEmpty == true,
              ),
            );
          }),
        ],
      ),
    );
  }

  // ── Tab 1: Trả trẻ cho bố mẹ đón bình thường (G5-UC-04) ──
  Widget _buildHandoverTab(List<TeacherStudent> students) {
    final present =
        students
            .where(
              (s) =>
                  s.status == AttendanceStatus.present ||
                  s.status == AttendanceStatus.late,
            )
            .toList()
          ..sort((a, b) {
            // Bé chưa về lên trước
            final aOut = a.checkOutTime != null ? 1 : 0;
            final bOut = b.checkOutTime != null ? 1 : 0;
            if (aOut != bOut) return aOut - bOut;
            return a.fullName.compareTo(b.fullName);
          });
    final checkedOut = present.where((s) => s.checkOutTime != null).length;

    if (present.isEmpty) {
      return RefreshIndicator(
        onRefresh: () {
          final prov = context.read<TeacherProvider>();
          return prov.loadStudents(prov.currentClassId);
        },
        child: ListView(
          children: [
            const SizedBox(height: 120),
            Icon(
              context.watch<TeacherProvider>().studentsError != null
                  ? Icons.cloud_off_rounded
                  : Icons.groups_outlined,
              size: 72,
              color: Colors.grey.shade400,
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                context.watch<TeacherProvider>().studentsError ??
                    'Chưa có bé nào được điểm danh có mặt hôm nay',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(height: 6),
            const Center(
              child: Text(
                'Kéo xuống để tải lại. Hãy điểm danh buổi sáng trước khi trả trẻ.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () {
        final prov = context.read<TeacherProvider>();
        return prov.loadStudents(prov.currentClassId);
      },
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: AppColors.primary.withValues(alpha: 0.25),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.family_restroom_rounded,
                  color: AppColors.primary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Đã trả $checkedOut/${present.length} bé',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      color: AppColors.primary,
                    ),
                  ),
                ),
                Text(
                  'Còn ${present.length - checkedOut} bé',
                  style: TextStyle(
                    color: Colors.grey.shade700,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Bố mẹ hoặc người đón thường xuyên: bấm "Trả trẻ" và quét mặt. Người đón hộ có mã QR: dùng tab "Đón hộ".',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
          ),
          const SizedBox(height: 12),
          ...present.map((s) {
            final isOut = s.checkOutTime != null;
            return Card(
              elevation: 0,
              margin: const EdgeInsets.only(bottom: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: Colors.grey.shade200),
              ),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 4,
                ),
                leading: CircleAvatar(
                  backgroundColor: isOut
                      ? Colors.grey.shade200
                      : AppColors.primary.withValues(alpha: 0.12),
                  child: Text(
                    s.fullName.isNotEmpty
                        ? s.fullName.trim().split(' ').last[0]
                        : '?',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: isOut ? Colors.grey : AppColors.primary,
                    ),
                  ),
                ),
                title: Text(
                  s.fullName,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: isOut ? Colors.grey.shade600 : Colors.black87,
                  ),
                ),
                subtitle: Text(
                  'Đến lớp: ${_shortTime(s.checkInTime)}${s.studentCode != null ? '  •  ${s.studentCode}' : ''}',
                  style: const TextStyle(fontSize: 12),
                ),
                trailing: isOut
                    ? Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.success.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          'Đã về ${_shortTime(s.checkOutTime)}',
                          style: const TextStyle(
                            color: AppColors.success,
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                      )
                    : ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        onPressed: () => _confirmCheckout(s),
                        child: const Text('Trả trẻ'),
                      ),
              ),
            );
          }),
        ],
      ),
    );
  }

  // ── Tab 2: Đón hộ bằng mã QR / OTP (G5-UC-06, BR-022) ──
  Widget _buildEmergencyPickupTab() {
    final info = _pickupInfo;
    final timeFmt = DateFormat('HH:mm');

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          color: Colors.blue.shade50,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: Colors.blue.shade200),
          ),
          child: const Padding(
            padding: EdgeInsets.all(14),
            child: Row(
              children: [
                Icon(Icons.info_outline, color: AppColors.info, size: 26),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Quy tắc BR-022: Người đón hộ phải có mã QR hoặc OTP do phụ huynh tạo, hiệu lực tối đa 60 phút. Mỗi mã chỉ dùng được 1 lần.',
                    style: TextStyle(fontSize: 13, height: 1.3),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Quét QR
        SizedBox(
          height: 52,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: _pickupBusy ? null : _scanQr,
            icon: const Icon(Icons.qr_code_scanner_rounded),
            label: const Text(
              'Quét mã QR của người đón',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(child: Divider(color: Colors.grey.shade300)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(
                'hoặc nhập mã OTP',
                style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
              ),
            ),
            Expanded(child: Divider(color: Colors.grey.shade300)),
          ],
        ),
        const SizedBox(height: 12),

        // Nhập OTP
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _otpCtrl,
                keyboardType: TextInputType.number,
                maxLength: 6,
                textInputAction: TextInputAction.done,
                onSubmitted: _pickupBusy ? null : _verifyCode,
                style: const TextStyle(
                  fontSize: 20,
                  letterSpacing: 6,
                  fontWeight: FontWeight.bold,
                ),
                decoration: const InputDecoration(
                  hintText: '••••••',
                  counterText: '',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.pin_outlined),
                ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              height: 56,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.primary,
                  side: const BorderSide(color: AppColors.primary),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                onPressed: _pickupBusy
                    ? null
                    : () => _verifyCode(_otpCtrl.text),
                child: const Text('Kiểm tra'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),

        if (_pickupBusy)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: CircularProgressIndicator(),
            ),
          ),

        // Mã không hợp lệ
        if (!_pickupBusy && _pickupError != null)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFFCA5A5)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.gpp_bad_rounded, color: AppColors.error),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '$_pickupError\n\nKHÔNG bàn giao trẻ. Liên hệ phụ huynh để xác minh.',
                    style: const TextStyle(
                      color: Color(0xFF991B1B),
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),

        // Mã hợp lệ: thông tin để đối chiếu
        if (!_pickupBusy && info != null)
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.success, width: 1.5),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.success.withValues(alpha: 0.12),
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(13),
                    ),
                  ),
                  child: const Row(
                    children: [
                      Icon(
                        Icons.verified_user_rounded,
                        color: AppColors.success,
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Mã đón hộ hợp lệ',
                        style: TextStyle(
                          color: AppColors.success,
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _infoRow(
                        Icons.child_care_rounded,
                        'Bé',
                        '${info.studentName}${info.className != null ? ' (${info.className})' : ''}',
                      ),
                      _infoRow(
                        Icons.badge_rounded,
                        'Người đón',
                        info.pickupPersonName,
                      ),
                      if (info.pickupPersonPhone != null)
                        _infoRow(
                          Icons.phone_rounded,
                          'Số điện thoại',
                          info.pickupPersonPhone!,
                        ),
                      if (info.parentName != null)
                        _infoRow(
                          Icons.person_rounded,
                          'Phụ huynh ủy quyền',
                          info.parentName!,
                        ),
                      if (info.validUntil != null)
                        _infoRow(
                          Icons.timer_outlined,
                          'Hiệu lực đến',
                          timeFmt.format(info.validUntil!),
                        ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.amber.shade50,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          info.hasPickupPhoto
                              ? 'Phụ huynh có gửi ảnh người đón: quét mặt, khớp thì tự động bàn giao.'
                              : 'Phụ huynh không gửi ảnh người đón: đối chiếu CCCD rồi bấm "Bàn giao".',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF92400E),
                          ),
                        ),
                      ),
                      if (info.hasPickupPhoto) ...[
                        const SizedBox(height: 12),
                        PickupFaceCheck(
                          key: ValueKey('emergency_${info.authorizationId}'),
                          studentId: info.studentId,
                          personType: 'EMERGENCY',
                          personName: info.pickupPersonName,
                          authorizationId: info.authorizationId,
                          onResult: (r) {
                            setState(() => _pickupFace = r);
                            // Khuôn mặt khớp: tự động bàn giao
                            if (r != null && r.matched) _confirmHandover();
                          },
                        ),
                        if (_pickupFace != null && !_pickupFace!.matched) ...[
                          const SizedBox(height: 12),
                          CallParentsCard(
                            title:
                                'Khuôn mặt không khớp với ảnh phụ huynh đã gửi.',
                            parents: [
                              if (info.parentName != null)
                                (
                                  name: info.parentName!,
                                  phone: info.parentPhone,
                                ),
                            ],
                          ),
                        ],
                      ],
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => setState(_resetPickup),
                              child: const Text('Hủy'),
                            ),
                          ),
                          if (!info.hasPickupPhoto) ...[
                            const SizedBox(width: 10),
                            Expanded(
                              flex: 2,
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppColors.primary,
                                  foregroundColor: Colors.white,
                                ),
                                onPressed: _pickupBusy
                                    ? null
                                    : _confirmHandover,
                                icon: const Icon(Icons.how_to_reg_rounded),
                                label: const Text('Bàn giao'),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _infoRow(IconData icon, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: Colors.grey.shade600),
          const SizedBox(width: 8),
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}
