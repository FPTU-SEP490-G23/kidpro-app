import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:kidpro_mobile/core/constants/app_colors.dart';
import 'package:kidpro_mobile/features/teacher/models/teacher_models.dart';
import 'package:kidpro_mobile/features/teacher/providers/teacher_provider.dart';

/// UC-68: Giáo viên soạn & nộp kế hoạch giáo dục tuần.
/// Tuần là tuần năm học (cùng hệ số với thời khóa biểu); chỉ nộp được khi TKB tuần đã được BGH ban hành.
class LessonPlanScreen extends StatefulWidget {
  const LessonPlanScreen({super.key});

  @override
  State<LessonPlanScreen> createState() => _LessonPlanScreenState();
}

class _LessonPlanScreenState extends State<LessonPlanScreen> {
  static const _dayKeys = ['MONDAY', 'TUESDAY', 'WEDNESDAY', 'THURSDAY', 'FRIDAY'];
  static const _dayLabels = ['Thứ 2', 'Thứ 3', 'Thứ 4', 'Thứ 5', 'Thứ 6'];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _reload());
  }

  Future<void> _reload({int? weekNumber}) async {
    final prov = context.read<TeacherProvider>();
    final week = weekNumber ?? prov.lessonWeekContext?.weekNumber;
    await Future.wait([
      prov.loadLessonPlans(prov.currentClassId),
      prov.loadLessonWeekContext(prov.currentClassId, weekNumber: week),
    ]);
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: error ? AppColors.error : AppColors.success),
    );
  }

  // ─────────────────────────────────────────────── Form soạn giáo án

  Future<void> _openEditor(LessonPlanWeekContext ctx) async {
    final result = await showModalBottomSheet<_EditorResult>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _LessonPlanEditorSheet(ctx: ctx),
    );
    if (result != null && result.message.isNotEmpty) _toast(result.message);
  }


  // ─────────────────────────────────────────────── Giao diện

  @override
  Widget build(BuildContext context) {
    final prov = context.watch<TeacherProvider>();
    final ctx = prov.lessonWeekContext;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Kế hoạch Giáo dục Tuần'),
        actions: [IconButton(icon: const Icon(Icons.refresh), onPressed: () => _reload())],
      ),
      body: RefreshIndicator(
        onRefresh: () => _reload(),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (prov.lessonWeekLoading && ctx == null)
              const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
            else if (ctx == null)
              _errorCard(prov.lessonWeekError ?? 'Không tải được thông tin tuần học.')
            else ...[
              _weekHeader(ctx, prov.lessonWeekLoading),
              const SizedBox(height: 12),
              _timetableCard(ctx),
              const SizedBox(height: 12),
              _currentPlanCard(ctx),
            ],
            const SizedBox(height: 20),
            const Text('Giáo án đã soạn', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            const SizedBox(height: 8),
            if (prov.lessonPlans.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('Chưa có kế hoạch tuần nào.', style: TextStyle(color: Colors.grey)),
              )
            else
              ...prov.lessonPlans.map(_historyTile),
          ],
        ),
      ),
    );
  }

  Widget _weekHeader(LessonPlanWeekContext ctx, bool loading) {
    final fmt = DateFormat('HH:mm EEEE dd/MM', 'vi');
    final deadlineText = ctx.deadlineAt != null ? fmt.format(ctx.deadlineAt!) : '--';
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
        child: Column(
          children: [
            Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left),
                  onPressed: loading || ctx.weekNumber <= 1 ? null : () => _reload(weekNumber: ctx.weekNumber - 1),
                ),
                Expanded(
                  child: Column(
                    children: [
                      Text('Tuần ${ctx.weekNumber}${ctx.weekNumber == ctx.currentWeekNumber ? ' (tuần này)' : ''}',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
                      Text(ctx.weekRange, style: const TextStyle(fontSize: 13, color: Colors.blueGrey)),
                      if (ctx.academicYear != null)
                        Text('Năm học ${ctx.academicYear}', style: const TextStyle(fontSize: 11, color: Colors.grey)),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right),
                  onPressed: loading || ctx.weekNumber >= ctx.maxWeekNumber
                      ? null
                      : () => _reload(weekNumber: ctx.weekNumber + 1),
                ),
              ],
            ),
            const Divider(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Icon(ctx.locked ? Icons.lock : Icons.schedule,
                      size: 18, color: ctx.pastDeadline ? AppColors.error : Colors.blueGrey),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      ctx.locked
                          ? 'Lịch tuần đã khóa (07:00 Thứ Hai)'
                          : 'Hạn nộp: $deadlineText${ctx.pastDeadline ? ' – đã quá hạn, nộp sẽ bị gắn cờ muộn' : ''}',
                      style: TextStyle(fontSize: 12, color: ctx.pastDeadline ? AppColors.error : Colors.black87),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _timetableCard(LessonPlanWeekContext ctx) {
    final color = ctx.timetablePublished ? Colors.green : Colors.orange;
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.calendar_view_week, color: AppColors.primary),
                const SizedBox(width: 8),
                const Expanded(child: Text('Thời khóa biểu tuần', style: TextStyle(fontWeight: FontWeight.bold))),
                _chip(ctx.timetableStatusLabel, color),
              ],
            ),
            const SizedBox(height: 10),
            if (!ctx.timetablePublished)
              Text(
                'Thời khóa biểu tuần này chưa được ban hành nên chưa thể nộp giáo án. '
                'Bạn vẫn có thể lưu nháp trước.',
                style: TextStyle(fontSize: 12, color: Colors.orange.shade900),
              )
            else if (ctx.timetableItems.isEmpty)
              const Text('Thời khóa biểu chưa có tiết nào.', style: TextStyle(fontSize: 12, color: Colors.grey))
            else
              for (var i = 0; i < 5; i++) _timetableDay(ctx, i),
          ],
        ),
      ),
    );
  }

  Widget _timetableDay(LessonPlanWeekContext ctx, int dayIndex) {
    final slots = ctx.timetableItems.where((s) => s.dayOfWeek == _dayKeys[dayIndex]).toList();
    if (slots.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_dayLabels[dayIndex], style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          for (final s in slots)
            Padding(
              padding: const EdgeInsets.only(left: 8, top: 2),
              child: Text('${s.startTime}–${s.endTime}  ${s.activityName}', style: const TextStyle(fontSize: 12)),
            ),
        ],
      ),
    );
  }

  Widget _currentPlanCard(LessonPlanWeekContext ctx) {
    final plan = ctx.existingPlan;
    final canEdit = !ctx.locked && (plan == null || plan.editable);
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.menu_book, color: AppColors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Giáo án Tuần ${ctx.weekNumber}', style: const TextStyle(fontWeight: FontWeight.bold)),
                ),
                if (plan != null) _statusChip(plan),
              ],
            ),
            const SizedBox(height: 8),
            if (plan == null)
              const Text('Chưa soạn giáo án cho tuần này.', style: TextStyle(fontSize: 13, color: Colors.grey))
            else ...[
              Text(plan.title, style: const TextStyle(fontWeight: FontWeight.w600)),
              if (plan.submittedAt != null)
                Text('Nộp lúc ${DateFormat('HH:mm dd/MM/yyyy').format(plan.submittedAt!)}',
                    style: const TextStyle(fontSize: 12, color: Colors.grey)),
              if (plan.submittedLate)
                const Text('Nộp sau hạn 17:00 Thứ Sáu – đã gắn cờ nộp muộn',
                    style: TextStyle(fontSize: 12, color: AppColors.error, fontWeight: FontWeight.w600)),
              if ((plan.reviewComment ?? '').isNotEmpty) ...[
                const SizedBox(height: 8),
                _commentBox('Ý kiến BGH${plan.reviewerName != null ? ' (${plan.reviewerName})' : ''}', plan.reviewComment!),
              ],
            ],
            if (canEdit) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
                  onPressed: () => _openEditor(ctx),
                  icon: Icon(plan == null ? Icons.add : Icons.edit),
                  label: Text(plan == null
                      ? 'Soạn giáo án tuần ${ctx.weekNumber}'
                      : (plan.isRevision ? 'Sửa & nộp lại' : 'Tiếp tục soạn')),
                ),
              ),
            ] else if (ctx.blockingReason != null && plan == null) ...[
              const SizedBox(height: 8),
              Text(ctx.blockingReason!, style: const TextStyle(fontSize: 12, color: AppColors.error)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _historyTile(WeeklyLessonPlan p) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: ListTile(
        onTap: () => _reload(weekNumber: p.weekNumber),
        title: Text(p.title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
        subtitle: Text('Tuần ${p.weekNumber}${p.weekRange != null ? ' · ${p.weekRange}' : ''}',
            style: const TextStyle(fontSize: 12)),
        trailing: _statusChip(p),
      ),
    );
  }

  Widget _statusChip(WeeklyLessonPlan p) {
    final color = p.isApproved
        ? Colors.green
        : p.isRevision
            ? Colors.red
            : p.isDraft
                ? Colors.grey
                : Colors.amber;
    final label = p.isApproved
        ? 'BGH đã duyệt'
        : p.isRevision
            ? 'Cần chỉnh sửa'
            : p.isDraft
                ? 'Bản nháp'
                : 'Chờ BGH duyệt';
    return _chip(label, color);
  }

  Widget _chip(String label, MaterialColor color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: color.shade50,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: color),
        ),
        child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: color.shade800)),
      );

  Widget _commentBox(String label, String text) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(color: Colors.grey.shade100, borderRadius: BorderRadius.circular(6)),
        child: Text('$label: $text', style: const TextStyle(fontSize: 12, fontStyle: FontStyle.italic)),
      );

  Widget _errorCard(String msg) => Card(
        color: Colors.red.shade50,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Text(msg, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.error)),
              const SizedBox(height: 8),
              TextButton(onPressed: () => _reload(), child: const Text('Thử lại')),
            ],
          ),
        ),
      );
}

class _EditorResult {
  final String message;
  const _EditorResult(this.message);
}

/// Form soạn giáo án trong bottom sheet. Tự giữ và tự hủy các TextEditingController
/// khi sheet thực sự bị gỡ khỏi cây widget (sau hiệu ứng đóng), tránh lỗi `_dependents.isEmpty`.
class _LessonPlanEditorSheet extends StatefulWidget {
  final LessonPlanWeekContext ctx;
  const _LessonPlanEditorSheet({required this.ctx});

  @override
  State<_LessonPlanEditorSheet> createState() => _LessonPlanEditorSheetState();
}

class _LessonPlanEditorSheetState extends State<_LessonPlanEditorSheet> {
  static const _dayKeys = ['MONDAY', 'TUESDAY', 'WEDNESDAY', 'THURSDAY', 'FRIDAY'];
  static const _dayLabels = ['Thứ 2', 'Thứ 3', 'Thứ 4', 'Thứ 5', 'Thứ 6'];

  late final TextEditingController _titleCtrl;
  late final TextEditingController _objectivesCtrl;
  late final TextEditingController _materialsCtrl;
  late final List<TextEditingController> _dayCtrls;
  bool _busy = false;

  LessonPlanWeekContext get ctx => widget.ctx;

  @override
  void initState() {
    super.initState();
    final plan = ctx.existingPlan;
    _titleCtrl = TextEditingController(text: plan?.title ?? '');
    _objectivesCtrl = TextEditingController(text: plan?.objectives ?? '');
    _materialsCtrl = TextEditingController(text: plan?.materials ?? '');
    final days = plan?.dayActivities ?? List.filled(5, '');
    _dayCtrls = List.generate(5, (i) => TextEditingController(text: days[i]));
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _objectivesCtrl.dispose();
    _materialsCtrl.dispose();
    for (final c in _dayCtrls) {
      c.dispose();
    }
    super.dispose();
  }

  String? _timetableHint(String day) {
    final slots = ctx.timetableItems.where((s) => s.dayOfWeek == day).toList();
    if (slots.isEmpty) return null;
    return 'TKB: ${slots.map((s) => s.activityName).join(', ')}';
  }

  void _showError(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), backgroundColor: AppColors.error));
  }

  Future<void> _save({required bool draft}) async {
    final title = _titleCtrl.text.trim();
    final objectives = _objectivesCtrl.text.trim();
    final days = _dayCtrls.map((c) => c.text.trim()).toList();
    if (!draft) {
      final missing = [for (var i = 0; i < 5; i++) if (days[i].isEmpty) _dayLabels[i]];
      if (title.isEmpty || objectives.isEmpty || missing.isNotEmpty) {
        _showError('MSG-190: Kế hoạch giáo án thiếu mục tiêu bài học hoặc hoạt động chính.'
            '${title.isEmpty ? ' Thiếu chủ đề tuần.' : ''}'
            '${objectives.isEmpty ? ' Thiếu mục tiêu tuần.' : ''}'
            '${missing.isNotEmpty ? ' Thiếu: ${missing.join(', ')}.' : ''}');
        return;
      }
    }
    setState(() => _busy = true);
    final prov = context.read<TeacherProvider>();
    final msg = await prov.submitLessonPlan(
      classId: prov.currentClassId,
      weekNumber: ctx.weekNumber,
      title: title,
      objectives: objectives,
      activities: days,
      materials: _materialsCtrl.text.trim(),
      isDraft: draft,
    );
    if (!mounted) return;
    final failed = prov.lastActionFailed;
    if (failed) {
      setState(() => _busy = false);
      _showError(msg ?? 'Không lưu được giáo án.');
      return;
    }
    Navigator.pop(context, _EditorResult(msg ?? ''));
  }

  @override
  Widget build(BuildContext context) {
    final plan = ctx.existingPlan;
    final canSubmit = ctx.timetablePublished && !ctx.locked;
    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Giáo án Tuần ${ctx.weekNumber} (${ctx.weekRange})',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: Colors.blue.shade50, borderRadius: BorderRadius.circular(8)),
              child: const Text(
                'BR-053: Nộp trước 17:00 Thứ Sáu tuần trước; đủ hoạt động 5 ngày Thứ 2 → Thứ 6. '
                'Lịch tuần khóa lúc 07:00 Thứ Hai.',
                style: TextStyle(fontSize: 12),
              ),
            ),
            if (plan != null && plan.isRevision && (plan.reviewComment ?? '').isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: Colors.grey.shade100, borderRadius: BorderRadius.circular(6)),
                child: Text('Góp ý của BGH: ${plan.reviewComment}',
                    style: const TextStyle(fontSize: 12, fontStyle: FontStyle.italic)),
              ),
            ],
            const SizedBox(height: 14),
            TextField(
              controller: _titleCtrl,
              decoration: const InputDecoration(
                labelText: 'Chủ đề / tiêu đề tuần *',
                hintText: 'VD: Tuần 11 – Phương tiện giao thông',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _objectivesCtrl,
              minLines: 2,
              maxLines: 5,
              decoration: const InputDecoration(
                labelText: 'Mục tiêu giáo dục của tuần *',
                border: OutlineInputBorder(),
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 14),
            const Text('Hoạt động chính theo ngày *', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            for (var i = 0; i < 5; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TextField(
                  controller: _dayCtrls[i],
                  minLines: 1,
                  maxLines: 3,
                  decoration: InputDecoration(
                    labelText: _dayLabels[i],
                    helperText: _timetableHint(_dayKeys[i]),
                    helperMaxLines: 2,
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
            TextField(
              controller: _materialsCtrl,
              minLines: 1,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Đồ dùng, giáo cụ (không bắt buộc)',
                border: OutlineInputBorder(),
              ),
            ),
            if (!canSubmit) ...[
              const SizedBox(height: 8),
              Text(
                ctx.blockingReason ?? 'Chưa thể nộp giáo án cho tuần này.',
                style: const TextStyle(fontSize: 12, color: AppColors.error),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _busy || ctx.locked ? null : () => _save(draft: true),
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
                    child: const Text('Lưu nháp'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed: _busy || !canSubmit ? null : () => _save(draft: false),
                    icon: _busy
                        ? const SizedBox(
                            width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.send),
                    label: const Text('Nộp lên BGH'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
