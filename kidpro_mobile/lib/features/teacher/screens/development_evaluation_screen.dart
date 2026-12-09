import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:kidpro_mobile/core/constants/app_colors.dart';
import 'package:kidpro_mobile/core/network/api_client.dart';
import 'package:kidpro_mobile/features/teacher/models/teacher_models.dart';
import 'package:kidpro_mobile/features/teacher/providers/teacher_provider.dart';

/// Kỳ đánh giá chuẩn (dùng chung với Web giáo viên và màn duyệt của BGH).
class _EvaluationPeriod {
  final String code;
  final String label; // vd "Học kỳ I (2026-2027)"
  final String deadlineText;
  final bool locked;
  final bool recommended;

  const _EvaluationPeriod({
    required this.code,
    required this.label,
    required this.deadlineText,
    required this.locked,
    required this.recommended,
  });

  factory _EvaluationPeriod.fromJson(Map<String, dynamic> j) => _EvaluationPeriod(
        code: (j['code'] ?? '').toString(),
        label: (j['label'] ?? '').toString(),
        deadlineText: (j['deadlineText'] ?? '').toString(),
        locked: j['locked'] == true,
        recommended: j['recommended'] == true,
      );
}

class DevelopmentEvaluationScreen extends StatefulWidget {
  const DevelopmentEvaluationScreen({super.key});

  @override
  State<DevelopmentEvaluationScreen> createState() => _DevelopmentEvaluationScreenState();
}

class _DevelopmentEvaluationScreenState extends State<DevelopmentEvaluationScreen> {
  String? _selectedStudentId;

  /// Năm học bắt đầu từ tháng 8/9: 11/2026 -> '2026-2027' (dùng khi chưa tải được danh mục kỳ)
  static String _fallbackSchoolYear() {
    final now = DateTime.now();
    final start = now.month >= 8 ? now.year : now.year - 1;
    return '$start-${start + 1}';
  }

  List<_EvaluationPeriod> _periods = [];
  String? _selectedPeriodLabel;

  // Điểm khởi tạo trung tính; giáo viên tự chấm theo quan sát
  double _physical = 5.0;
  double _cognitive = 5.0;
  double _language = 5.0;
  double _social = 5.0;
  double _aesthetic = 5.0;

  final _commentCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final prov = context.read<TeacherProvider>();
      prov.loadStudents(prov.currentClassId);
      prov.loadDevelopmentEvaluations(prov.currentClassId);
      _loadPeriods(prov.currentClassId);
    });
  }

  Future<void> _loadPeriods(String classId) async {
    List<_EvaluationPeriod> list = [];
    try {
      final res = await ApiClient().dio.get(
        '/api/academic/development-evaluations/periods',
        queryParameters: {if (classId.isNotEmpty) 'classId': classId},
      );
      final data = res.data;
      final raw = data is Map<String, dynamic> ? (data['data'] as List? ?? []) : (data as List? ?? []);
      list = raw
          .map((e) => _EvaluationPeriod.fromJson(Map<String, dynamic>.from(e as Map)))
          .where((p) => p.label.isNotEmpty)
          .toList();
    } catch (_) {
      // Không tải được danh mục: dựng kỳ chuẩn cục bộ (backend vẫn kiểm tra hạn chót khi lưu)
    }
    if (list.isEmpty) {
      final y = _fallbackSchoolYear();
      list = [
        _EvaluationPeriod(code: 'HK1', label: 'Học kỳ I ($y)', deadlineText: '', locked: false, recommended: true),
        _EvaluationPeriod(code: 'HK2', label: 'Học kỳ II ($y)', deadlineText: '', locked: false, recommended: false),
      ];
    }
    if (!mounted) return;
    setState(() {
      _periods = list;
      _selectedPeriodLabel ??=
          (list.firstWhere((p) => p.recommended, orElse: () => list.first)).label;
    });
    _prefillFromSaved();
  }

  _EvaluationPeriod? get _currentPeriod {
    for (final p in _periods) {
      if (p.label == _selectedPeriodLabel) return p;
    }
    return null;
  }

  /// Nạp lại điểm & nhận xét đã lưu của bé cho kỳ đang chọn (nếu có).
  void _prefillFromSaved() {
    final prov = context.read<TeacherProvider>();
    final studentId = _selectedStudentId ?? (prov.students.isNotEmpty ? prov.students.first.id : null);
    if (studentId == null || _selectedPeriodLabel == null) return;
    DevelopmentEvaluationItem? saved;
    for (final e in prov.evaluations) {
      final label = e.periodLabel ?? e.evaluationPeriod;
      if (e.studentId == studentId && label == _selectedPeriodLabel) {
        saved = e;
        break;
      }
    }
    setState(() {
      if (saved != null) {
        _physical = saved.physicalScore.clamp(1.0, 10.0).toDouble();
        _cognitive = saved.cognitiveScore.clamp(1.0, 10.0).toDouble();
        _language = saved.languageScore.clamp(1.0, 10.0).toDouble();
        _social = saved.socialEmotionalScore.clamp(1.0, 10.0).toDouble();
        _aesthetic = saved.aestheticScore.clamp(1.0, 10.0).toDouble();
        _commentCtrl.text = saved.teacherComment;
      } else {
        _physical = _cognitive = _language = _social = _aesthetic = 5.0;
        _commentCtrl.clear();
      }
    });
  }

  @override
  void dispose() {
    _commentCtrl.dispose();
    super.dispose();
  }

  int _countWords(String text) {
    if (text.trim().isEmpty) return 0;
    return text.trim().split(RegExp(r'\s+')).length;
  }

  @override
  Widget build(BuildContext context) {
    final prov = context.watch<TeacherProvider>();
    final students = prov.students;
    final wordCount = _countWords(_commentCtrl.text);
    final isValidWords = wordCount >= 50;
    final period = _currentPeriod;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Đánh Giá Chuẩn Phát Triển 5 Lĩnh Vực'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () async {
              await prov.loadDevelopmentEvaluations(prov.currentClassId);
              await _loadPeriods(prov.currentClassId);
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            color: Colors.purple.shade50,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: Colors.purple.shade200),
            ),
            child: const Padding(
              padding: EdgeInsets.all(12),
              child: Row(
                children: [
                  Icon(Icons.stars, color: Colors.purple),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Quy tắc BR-049: Đánh giá toàn diện 5 lĩnh vực (Thể chất, Nhận thức, Ngôn ngữ, Tình cảm - Xã hội, Thẩm mỹ). Lời nhận xét sư phạm phải đạt tối thiểu 50 từ. Phiếu được Ban Giám hiệu phê duyệt trước khi công bố cho phụ huynh.',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          DropdownButtonFormField<String>(
            value: _selectedStudentId ?? (students.isNotEmpty ? students.first.id : null),
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Học sinh được đánh giá',
              border: OutlineInputBorder(),
              prefixIcon: Icon(Icons.person),
            ),
            items: students
                .map((s) => DropdownMenuItem(
                      value: s.id,
                      child: Text(s.fullName),
                    ))
                .toList(),
            onChanged: (val) {
              setState(() => _selectedStudentId = val);
              _prefillFromSaved();
            },
          ),
          const SizedBox(height: 12),

          DropdownButtonFormField<String>(
            value: _selectedPeriodLabel,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Kỳ đánh giá chuẩn phát triển',
              border: OutlineInputBorder(),
              prefixIcon: Icon(Icons.calendar_today),
            ),
            items: _periods
                .map((p) => DropdownMenuItem<String>(
                      value: p.label,
                      child: Text(p.locked ? '${p.label} – đã khóa sổ' : p.label),
                    ))
                .toList(),
            onChanged: (val) {
              setState(() => _selectedPeriodLabel = val);
              _prefillFromSaved();
            },
          ),
          if (period != null && period.deadlineText.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Hạn chót: ${period.deadlineText}',
              style: TextStyle(fontSize: 12, color: period.locked ? AppColors.error : Colors.grey.shade700),
            ),
          ],
          if (period != null && period.locked) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.red.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.red.shade200),
              ),
              child: const Row(
                children: [
                  Icon(Icons.lock, color: AppColors.error, size: 18),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'MSG-264: Kỳ đánh giá đã khóa sổ. Cần Cán bộ Giáo vụ phê duyệt mở khóa để tiếp tục lưu phiếu.',
                      style: TextStyle(fontSize: 12, color: AppColors.error),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 20),

          Text('Điểm số 5 Lĩnh vực Phát triển (Thang 10):', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),

          _buildDomainSlider('1. Phát triển Thể chất', _physical, (v) => setState(() => _physical = v)),
          _buildDomainSlider('2. Phát triển Nhận thức', _cognitive, (v) => setState(() => _cognitive = v)),
          _buildDomainSlider('3. Phát triển Ngôn ngữ', _language, (v) => setState(() => _language = v)),
          _buildDomainSlider('4. Tình cảm & Kỹ năng Xã hội', _social, (v) => setState(() => _social = v)),
          _buildDomainSlider('5. Phát triển Thẩm mỹ', _aesthetic, (v) => setState(() => _aesthetic = v)),

          const SizedBox(height: 16),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Nhận xét Sư phạm của Giáo viên:', style: TextStyle(fontWeight: FontWeight.bold)),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: isValidWords ? Colors.green.shade50 : Colors.red.shade50,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: isValidWords ? Colors.green : Colors.red),
                ),
                child: Text(
                  '$wordCount / 50 từ (BR-049)',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: isValidWords ? Colors.green.shade800 : Colors.red.shade800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          TextField(
            controller: _commentCtrl,
            maxLines: 4,
            decoration: InputDecoration(
              hintText: 'Nhập nhận xét chi tiết về hành vi, sự tiến bộ và tính cách của bé...',
              border: const OutlineInputBorder(),
              errorText: isValidWords ? null : 'Cần tối thiểu 50 từ theo quy tắc BR-049',
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 24),

          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: isValidWords ? AppColors.primary : Colors.grey,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            icon: const Icon(Icons.check_circle_outline),
            label: const Text('Lưu Phiếu Đánh Giá 5 Lĩnh Vực (MSG-181)'),
            onPressed: () async {
              if (!isValidWords) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('MSG-183: Nhận xét sư phạm chưa đủ độ dài tối thiểu (tối thiểu 50 từ)!'),
                    backgroundColor: Colors.red,
                  ),
                );
                return;
              }

              if (students.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Chưa có danh sách học sinh từ hệ thống!'),
                    backgroundColor: Colors.red,
                  ),
                );
                return;
              }

              if (_selectedPeriodLabel == null) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Vui lòng chọn kỳ đánh giá chuẩn phát triển.'),
                    backgroundColor: Colors.red,
                  ),
                );
                return;
              }

              final studentId = _selectedStudentId ?? students.first.id;
              final studentName = students
                  .firstWhere((s) => s.id == studentId, orElse: () => TeacherStudent(id: studentId, fullName: 'Bé'))
                  .fullName;

              final item = DevelopmentEvaluationItem(
                studentId: studentId,
                studentName: studentName,
                evaluationPeriod: _selectedPeriodLabel!,
                physicalScore: _physical,
                cognitiveScore: _cognitive,
                languageScore: _language,
                socialEmotionalScore: _social,
                aestheticScore: _aesthetic,
                teacherComment: _commentCtrl.text.trim(),
                status: 'SUBMITTED',
              );

              final msg = await prov.submitEvaluation(item);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(msg ?? 'Lưu thành công'),
                    backgroundColor:
                        context.read<TeacherProvider>().lastActionFailed ? AppColors.error : AppColors.success,
                  ),
                );
              }
            },
          ),
          const SizedBox(height: 28),
          Text('Phiếu đánh giá đã lưu của lớp (${prov.evaluations.length})',
              style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          if (prov.evaluations.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Chưa có phiếu đánh giá nào.', style: TextStyle(color: Colors.grey)),
            )
          else
            ...prov.evaluations.map((e) {
              final (label, color) = _statusLabel(e.status);
              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  title: Text(e.studentName, style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text('${e.periodLabel ?? e.evaluationPeriod}\n'
                      'TC ${e.physicalScore} · NT ${e.cognitiveScore} · NN ${e.languageScore} · '
                      'XH ${e.socialEmotionalScore} · TM ${e.aestheticScore}'
                      '${(e.reviewNote ?? '').isNotEmpty ? '\nBGH: ${e.reviewNote}' : ''}'),
                  isThreeLine: true,
                  trailing: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 12)),
                ),
              );
            }),
        ],
      ),
    );
  }

  (String, Color) _statusLabel(String status) {
    switch (status.toUpperCase()) {
      case 'APPROVED':
      case 'PUBLISHED':
        return ('ĐÃ DUYỆT', AppColors.success);
      case 'NEEDS_REVISION':
      case 'REVISION_REQUESTED':
      case 'REJECTED':
        return ('YÊU CẦU SỬA', AppColors.error);
      case 'DRAFT':
        return ('BẢN NHÁP', Colors.grey);
      default:
        return ('CHỜ BGH DUYỆT', AppColors.warning);
    }
  }

  Widget _buildDomainSlider(String title, double value, ValueChanged<double> onChanged) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
            Text('${value.toStringAsFixed(1)} / 10',
                style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.primary)),
          ],
        ),
        Slider(
          value: value,
          min: 1.0,
          max: 10.0,
          divisions: 18,
          label: value.toStringAsFixed(1),
          onChanged: onChanged,
        ),
      ],
    );
  }
}
