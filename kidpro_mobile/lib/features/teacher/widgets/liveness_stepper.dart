import 'package:flutter/material.dart';
import 'package:kidpro_mobile/core/constants/app_colors.dart';

/// 4 bước kiểm tra người thật dùng chung cho các màn quét mặt
/// (giống màn điểm danh học sinh): Tìm mặt → Mở mắt → Chớp mắt → Xác thực.
enum LivenessStage {
  searchingFace, // Bước 1: Đang tìm khuôn mặt
  faceDetected, // Bước 2: Đã thấy mặt, chờ mở mắt / đưa lại gần
  waitingBlink, // Bước 3: Mắt đã mở, đợi chớp mắt
  eyesClosed, // Bước 3b: Đang ghi nhận nhịp nhắm mắt
  waitingTurn, // Bước 3c: Thử thách quay đầu ngẫu nhiên từ server (OPT-004)
  passed, // Bước 4: Xác thực người thật hoàn tất
}

/// Màu viền khung camera theo từng bước (giống màn điểm danh học sinh).
Color livenessBorderColor(LivenessStage stage) {
  switch (stage) {
    case LivenessStage.searchingFace:
      return Colors.white38;
    case LivenessStage.faceDetected:
      return Colors.cyanAccent;
    case LivenessStage.waitingBlink:
      return Colors.lightBlueAccent;
    case LivenessStage.eyesClosed:
      return Colors.amberAccent;
    case LivenessStage.waitingTurn:
      return Colors.purpleAccent;
    case LivenessStage.passed:
      return Colors.cyanAccent;
  }
}

/// Thanh 4 bước hiển thị trạng thái quét mặt, kèm tỷ lệ mở mắt trái/phải.
class LivenessStepper extends StatelessWidget {
  final LivenessStage stage;
  final double? leftEyeOpen;
  final double? rightEyeOpen;
  final bool showEyeChips;

  const LivenessStepper({
    super.key,
    required this.stage,
    this.leftEyeOpen,
    this.rightEyeOpen,
    this.showEyeChips = true,
  });

  @override
  Widget build(BuildContext context) {
    final step1Done = stage != LivenessStage.searchingFace;
    final step2Done = stage == LivenessStage.waitingBlink ||
        stage == LivenessStage.eyesClosed ||
        stage == LivenessStage.waitingTurn ||
        stage == LivenessStage.passed;
    final step3Done = stage == LivenessStage.passed;
    final step4Done = stage == LivenessStage.passed;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xEE111827),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white24),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(child: _StepItem(1, 'Tìm mặt', step1Done, stage == LivenessStage.searchingFace)),
              const _StepArrow(),
              Expanded(child: _StepItem(2, 'Mở mắt', step2Done, stage == LivenessStage.faceDetected)),
              const _StepArrow(),
              Expanded(
                child: _StepItem(
                    3,
                    stage == LivenessStage.waitingTurn ? 'Quay đầu' : 'Chớp mắt',
                    step3Done,
                    stage == LivenessStage.waitingBlink ||
                        stage == LivenessStage.eyesClosed ||
                        stage == LivenessStage.waitingTurn),
              ),
              const _StepArrow(),
              Expanded(child: _StepItem(4, 'Xác thực', step4Done, stage == LivenessStage.passed)),
            ],
          ),
          if (showEyeChips && leftEyeOpen != null && rightEyeOpen != null) ...[
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _EyeProbChip('Mắt Trái', leftEyeOpen!),
                const SizedBox(width: 10),
                _EyeProbChip('Mắt Phải', rightEyeOpen!),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _StepItem extends StatelessWidget {
  final int number;
  final String title;
  final bool isDone;
  final bool isActive;

  const _StepItem(this.number, this.title, this.isDone, this.isActive);

  @override
  Widget build(BuildContext context) {
    Color color = Colors.white38;
    if (isDone) {
      color = AppColors.success;
    } else if (isActive) {
      color = Colors.lightBlueAccent;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: isDone
                ? AppColors.success
                : (isActive ? Colors.lightBlueAccent.withValues(alpha: 0.25) : Colors.white10),
            border: Border.all(color: color, width: isActive ? 2 : 1),
          ),
          child: Center(
            child: isDone
                ? const Icon(Icons.check, size: 16, color: Colors.white)
                : Text('$number', style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 12)),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          title,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: color,
            fontSize: 11,
            fontWeight: isActive || isDone ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ],
    );
  }
}

class _StepArrow extends StatelessWidget {
  const _StepArrow();

  @override
  Widget build(BuildContext context) =>
      const Icon(Icons.arrow_forward_ios, size: 12, color: Colors.white24);
}

class _EyeProbChip extends StatelessWidget {
  final String label;
  final double prob;

  const _EyeProbChip(this.label, this.prob);

  @override
  Widget build(BuildContext context) {
    final isOpen = prob > 0.55;
    final color = isOpen ? Colors.greenAccent : Colors.orangeAccent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black45,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(isOpen ? Icons.remove_red_eye : Icons.remove_red_eye_outlined, size: 13, color: color),
          const SizedBox(width: 4),
          Text(
            '$label: ${(prob * 100).toInt()}%',
            style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }
}
