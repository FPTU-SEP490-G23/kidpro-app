import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:kidpro_mobile/features/teacher/widgets/liveness_scan_view.dart';

/// Kết quả quét mặt: ảnh để gửi AI so khớp, việc người đón đã qua kiểm tra người thật hay chưa,
/// và mã thử thách quay đầu đã hoàn thành (gửi lên server kiểm tra, giống điểm danh học sinh).
class PickupFaceScanResult {
  final Uint8List bytes;
  final bool livenessVerified;
  final String? challengeId;
  final String? turnAction;

  const PickupFaceScanResult(this.bytes,
      {required this.livenessVerified, this.challengeId, this.turnAction});
}

/// Quét mặt trực tiếp người đến đón trẻ (BR-022) – y hệt màn điểm danh học sinh đến lớp:
/// Tìm mặt → Mở mắt → Chớp mắt (+ quay đầu theo thử thách) → Xác thực, tự chụp rồi trả ảnh về.
class PickupFaceScanScreen extends StatefulWidget {
  final String personName;

  const PickupFaceScanScreen({super.key, required this.personName});

  @override
  State<PickupFaceScanScreen> createState() => _PickupFaceScanScreenState();
}

class _PickupFaceScanScreenState extends State<PickupFaceScanScreen> {
  final _scanKey = GlobalKey<LivenessScanViewState>();
  int _cameraCount = 0;

  Future<void> _onCaptured(LivenessCaptureResult capture) async {
    if (!mounted) return;
    Navigator.of(context).pop(PickupFaceScanResult(
      capture.bytes,
      livenessVerified: capture.livenessVerified,
      challengeId: capture.challengeId,
      turnAction: capture.turnAction,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('AI Live Face & Blink Detection', style: TextStyle(fontSize: 16)),
            Text('Người đón: ${widget.personName}',
                style: const TextStyle(fontSize: 12, color: Colors.white70),
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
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
        onCameraCountChanged: (n) {
          if (mounted) setState(() => _cameraCount = n);
        },
      ),
    );
  }
}
