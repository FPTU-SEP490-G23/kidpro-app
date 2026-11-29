import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';

import 'package:kidpro_mobile/core/constants/app_colors.dart';
import 'package:kidpro_mobile/features/teacher/providers/teacher_provider.dart';
import 'package:kidpro_mobile/features/teacher/utils/camera_input_image.dart';
import 'package:kidpro_mobile/features/teacher/utils/liveness_direction_mapper.dart';
import 'package:kidpro_mobile/features/teacher/widgets/liveness_stepper.dart';

/// Ảnh chụp sau khi qua kiểm tra người thật, kèm mã thử thách quay đầu đã hoàn thành (nếu có).
class LivenessCaptureResult {
  final Uint8List bytes;
  final bool livenessVerified;
  final String? challengeId;
  final String? turnAction;

  const LivenessCaptureResult(this.bytes, {required this.livenessVerified, this.challengeId, this.turnAction});
}

/// Camera quét mặt có kiểm tra người thật – y hệt màn điểm danh học sinh đến lớp
/// (FaceAttendanceCameraScreen): thanh 4 bước, khung camera đổi màu theo bước, oval định vị,
/// chớp mắt (80–1800 ms) rồi quay đầu theo thử thách ngẫu nhiên từ server, tự chụp và gửi AI.
///
/// Màn cha nhận ảnh qua [onCaptured]; khi có kết quả thì truyền [resultPanel] (hiện đè lên khung camera)
/// và gọi [LivenessScanViewState.reset] để quét người tiếp theo.
class LivenessScanView extends StatefulWidget {
  final Future<void> Function(LivenessCaptureResult capture) onCaptured;

  /// Khác null: dừng quét, giữ ảnh vừa chụp trong khung và hiện bảng kết quả đè lên.
  final Widget? resultPanel;

  /// Màu viền khung khi đang hiện kết quả (xanh: khớp, đỏ: không khớp).
  final Color? resultColor;

  final String manualCaptureLabel;
  final ValueChanged<int>? onCameraCountChanged;

  /// Nút "Quét lại" góc trên: màn cha xóa kết quả của mình rồi gọi [LivenessScanViewState.reset].
  /// Bỏ trống thì chỉ quét lại camera.
  final VoidCallback? onReset;

  const LivenessScanView({
    super.key,
    required this.onCaptured,
    this.onReset,
    this.resultPanel,
    this.resultColor,
    this.manualCaptureLabel = 'Chụp thủ công (Dự phòng)',
    this.onCameraCountChanged,
  });

  @override
  State<LivenessScanView> createState() => LivenessScanViewState();
}

class LivenessScanViewState extends State<LivenessScanView>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  // Camera & ML Kit
  List<CameraDescription> _cameras = [];
  CameraController? _cameraController;
  int _selectedCameraIndex = 0;
  bool _isCameraInitialized = false;
  bool _isCameraError = false;

  late final FaceDetector _faceDetector;
  bool _isDetecting = false;

  // Liveness 4 bước
  LivenessStage _stage = LivenessStage.searchingFace;
  String _statusMessage = 'Vui lòng đưa mặt vào giữa khung camera';
  DateTime? _blinkStartTime;
  double? _leftEyeOpen;
  double? _rightEyeOpen;

  // Thử thách quay đầu ngẫu nhiên từ server (OPT-004)
  String? _challengeId;
  String? _challengeAction;

  late final AnimationController _animCtrl;
  bool _isProcessing = false;
  Uint8List? _capturedImageBytes;

  bool get canToggleCamera => _cameras.length > 1;
  bool get _hasResult => widget.resultPanel != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _animCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1000))
      ..repeat(reverse: true);
    _faceDetector = FaceDetector(
      options: FaceDetectorOptions(
        enableClassification: true,
        performanceMode: FaceDetectorMode.fast,
        minFaceSize: 0.15,
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fetchChallenge();
      _initCameras();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _animCtrl.dispose();
    _stopAndDisposeCamera();
    _faceDetector.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _cameraController;
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      if (controller != null && controller.value.isInitialized) _stopAndDisposeCamera();
    } else if (state == AppLifecycleState.resumed) {
      if ((_cameraController == null || !_cameraController!.value.isInitialized) && _cameras.isNotEmpty && mounted) {
        _setupCameraController(_cameras[_selectedCameraIndex]);
      }
    }
  }

  Future<void> _fetchChallenge() async {
    final challenge = await context.read<TeacherProvider>().fetchLivenessChallenge();
    if (!mounted) return;
    setState(() {
      _challengeId = challenge?.$1;
      _challengeAction = challenge?.$2;
    });
  }

  /// Resize tối đa 1024 px và nén JPEG 80% (giống màn điểm danh học sinh)
  Uint8List _compressImage(Uint8List rawBytes) {
    try {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) return rawBytes;
      img.Image processed = decoded;
      const maxDim = 1024;
      if (decoded.width > maxDim || decoded.height > maxDim) {
        processed = decoded.width >= decoded.height
            ? img.copyResize(decoded, width: maxDim)
            : img.copyResize(decoded, height: maxDim);
      }
      return Uint8List.fromList(img.encodeJpg(processed, quality: 80));
    } catch (e) {
      debugPrint('Lỗi nén ảnh, dùng ảnh gốc: $e');
      return rawBytes;
    }
  }

  Future<void> _stopAndDisposeCamera() async {
    final controller = _cameraController;
    _cameraController = null;
    if (controller == null) return;
    try {
      if (controller.value.isStreamingImages) await controller.stopImageStream();
      await controller.dispose();
    } catch (e) {
      debugPrint('Error disposing camera: $e');
    }
  }

  Future<void> _initCameras() async {
    try {
      _cameras = await availableCameras();
      widget.onCameraCountChanged?.call(_cameras.length);
      if (_cameras.isEmpty) {
        setState(() {
          _isCameraError = true;
          _statusMessage = 'Không tìm thấy camera trên thiết bị.';
        });
        return;
      }
      // Ưu tiên camera sau để giáo viên hướng máy về phía người cần quét
      final back = _cameras.indexWhere((c) => c.lensDirection == CameraLensDirection.back);
      _selectedCameraIndex = back >= 0 ? back : 0;
      await _setupCameraController(_cameras[_selectedCameraIndex]);
    } catch (e) {
      debugPrint('Error getting cameras: $e');
      if (!mounted) return;
      setState(() {
        _isCameraError = true;
        _statusMessage = 'Lỗi camera. Bạn có thể dùng nút chụp thủ công.';
      });
    }
  }

  Future<void> _setupCameraController(CameraDescription camera) async {
    await _stopAndDisposeCamera();
    var controller = CameraController(
      camera,
      ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: Platform.isAndroid ? ImageFormatGroup.nv21 : ImageFormatGroup.bgra8888,
    );
    try {
      await controller.initialize();
    } catch (_) {
      controller = CameraController(camera, ResolutionPreset.medium,
          enableAudio: false, imageFormatGroup: ImageFormatGroup.yuv420);
      await controller.initialize();
    }
    if (!mounted) {
      await controller.dispose();
      return;
    }
    _cameraController = controller;
    setState(() {
      _isCameraInitialized = true;
      _isCameraError = false;
      if (!_hasResult && _capturedImageBytes == null) {
        _stage = LivenessStage.searchingFace;
        _statusMessage = 'Vui lòng nhìn vào giữa khung camera';
      }
    });
    if (!_hasResult && _capturedImageBytes == null) {
      await controller.startImageStream(_processCameraImage);
    }
  }

  /// Đổi giữa camera trước và sau
  Future<void> toggleCamera() async {
    if (_cameras.length <= 1 || _isProcessing) return;
    _selectedCameraIndex = (_selectedCameraIndex + 1) % _cameras.length;
    setState(() {
      _isCameraInitialized = false;
      _stage = LivenessStage.searchingFace;
    });
    await _setupCameraController(_cameras[_selectedCameraIndex]);
  }

  void _processCameraImage(CameraImage image) async {
    final controller = _cameraController;
    if (_isDetecting || _isProcessing || _hasResult || _stage == LivenessStage.passed || controller == null) return;
    _isDetecting = true;
    try {
      final input = inputImageFromCameraImage(image, _cameras[_selectedCameraIndex], controller);
      if (input == null) return;
      final faces = await _faceDetector.processImage(input);
      if (!mounted) return;
      _analyzeLiveness(faces);
    } catch (e) {
      debugPrint('MLKit processImage error: $e');
    } finally {
      _isDetecting = false;
    }
  }

  static String _turnInstruction(String action) {
    switch (action.toUpperCase().trim()) {
      case 'TURN_LEFT':
        return 'Hãy từ từ quay mặt sang BÊN TRÁI nhé 👈';
      case 'TURN_RIGHT':
        return 'Hãy từ từ quay mặt sang BÊN PHẢI nhé 👉';
      default:
        return 'Hãy nhìn thẳng vào camera nhé 😊';
    }
  }

  /// Thuật toán 4 bước kiểm tra người thật – cùng ngưỡng với màn điểm danh học sinh
  void _analyzeLiveness(List<Face> faces) {
    if (faces.isEmpty) {
      if (_stage != LivenessStage.searchingFace) {
        setState(() {
          _stage = LivenessStage.searchingFace;
          _statusMessage = 'Vui lòng đưa mặt vào giữa khung camera';
          _leftEyeOpen = null;
          _rightEyeOpen = null;
        });
      }
      return;
    }

    // Chọn khuôn mặt lớn nhất (người đứng gần camera nhất)
    final face = faces.reduce((curr, next) =>
        (curr.boundingBox.width * curr.boundingBox.height) > (next.boundingBox.width * next.boundingBox.height)
            ? curr
            : next);

    final left = face.leftEyeOpenProbability;
    final right = face.rightEyeOpenProbability;
    setState(() {
      _leftEyeOpen = left;
      _rightEyeOpen = right;
    });

    // Bước quay đầu: khi quay có thể mất xác suất mắt nên xét trước
    if (_stage == LivenessStage.waitingTurn) {
      final isTurned = LivenessDirectionMapper.isTurnDirectionSatisfied(
        action: _challengeAction ?? '',
        headEulerAngleY: face.headEulerAngleY ?? 0.0,
        isFrontCamera: _cameras[_selectedCameraIndex].lensDirection == CameraLensDirection.front,
      );
      if (isTurned) {
        setState(() {
          _stage = LivenessStage.passed;
          _statusMessage = '✅ Đã hoàn thành thử thách! Đang đối chiếu AI...';
        });
        _onLivenessPassed(withChallenge: true);
      }
      return;
    }

    if (left == null || right == null) {
      if (_stage == LivenessStage.searchingFace) {
        setState(() {
          _stage = LivenessStage.faceDetected;
          _statusMessage = 'Đã thấy khuôn mặt, đang định vị mắt...';
        });
      }
      return;
    }

    final avgEye = (left + right) / 2.0;
    final areEyesOpen = avgEye > 0.45 || left > 0.50 || right > 0.50;
    final areEyesClosed = avgEye < 0.35 || left < 0.28 || right < 0.28;

    switch (_stage) {
      case LivenessStage.searchingFace:
      case LivenessStage.faceDetected:
        setState(() {
          if (areEyesOpen) {
            _stage = LivenessStage.waitingBlink;
            _statusMessage = 'Hãy chớp mắt nhẹ một cái nhé! 😉';
          } else {
            _stage = LivenessStage.faceDetected;
            _statusMessage = 'Vui lòng mở to mắt nhìn vào camera';
          }
        });
        break;

      case LivenessStage.waitingBlink:
        if (areEyesClosed) {
          _blinkStartTime = DateTime.now();
          setState(() {
            _stage = LivenessStage.eyesClosed;
            _statusMessage = 'Đang nhận diện nhịp nhắm mắt...';
          });
        }
        break;

      case LivenessStage.eyesClosed:
        if (areEyesOpen) {
          // Đo thời gian chớp mắt tự nhiên (80ms - 1800ms)
          final durationMs =
              _blinkStartTime != null ? DateTime.now().difference(_blinkStartTime!).inMilliseconds : 0;
          if (durationMs >= 80 && durationMs <= 1800) {
            if (_challengeAction != null && _challengeAction!.isNotEmpty) {
              // OPT-004: chuyển sang bước quay đầu theo thử thách ngẫu nhiên từ server
              setState(() {
                _stage = LivenessStage.waitingTurn;
                _statusMessage = _turnInstruction(_challengeAction!);
              });
            } else {
              setState(() {
                _stage = LivenessStage.passed;
                _statusMessage = '✅ Đã xác thực người thật! Đang đối chiếu AI...';
              });
              _onLivenessPassed(withChallenge: false);
            }
          } else {
            setState(() {
              _stage = LivenessStage.waitingBlink;
              _statusMessage = 'Hãy chớp mắt tự nhiên nhé!';
            });
          }
        }
        break;

      case LivenessStage.waitingTurn:
      case LivenessStage.passed:
        break;
    }
  }

  /// Đã qua kiểm tra người thật → tự chụp và giao ảnh cho màn cha gửi AI
  Future<void> _onLivenessPassed({required bool withChallenge}) async {
    HapticFeedback.heavyImpact();
    final controller = _cameraController;
    setState(() => _isProcessing = true);
    try {
      if (controller == null || !controller.value.isInitialized) {
        throw Exception('Camera chưa sẵn sàng hoặc bị ngắt kết nối');
      }
      if (controller.value.isStreamingImages) {
        try {
          await controller.stopImageStream();
        } catch (e) {
          debugPrint('Lỗi dừng camera stream: $e');
        }
      }
      final photo = await controller.takePicture();
      final compressed = _compressImage(await photo.readAsBytes());
      await _deliver(compressed, livenessVerified: true, withChallenge: withChallenge);
    } catch (e) {
      debugPrint('Error on liveness auto capture: $e');
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _statusMessage = 'Lỗi camera khi chụp. Đang thử lại...';
      });
      Timer(const Duration(milliseconds: 1500), () {
        if (mounted) reset();
      });
    }
  }

  /// Chụp thủ công dự phòng (không qua kiểm tra người thật)
  Future<void> _manualCapture() async {
    final controller = _cameraController;
    if (_isProcessing || controller == null || !controller.value.isInitialized) return;
    setState(() {
      _isProcessing = true;
      _stage = LivenessStage.passed;
    });
    try {
      if (controller.value.isStreamingImages) await controller.stopImageStream();
      final photo = await controller.takePicture();
      final compressed = _compressImage(await photo.readAsBytes());
      await _deliver(compressed, livenessVerified: false, withChallenge: false);
    } catch (e) {
      debugPrint('Manual capture error: $e');
      if (mounted) reset();
    }
  }

  Future<void> _deliver(Uint8List bytes, {required bool livenessVerified, required bool withChallenge}) async {
    // Mã thử thách chỉ dùng được một lần: gửi kèm lượt này rồi bỏ
    final capture = LivenessCaptureResult(
      bytes,
      livenessVerified: livenessVerified,
      challengeId: withChallenge ? _challengeId : null,
      turnAction: withChallenge ? _challengeAction : null,
    );
    _challengeId = null;
    _challengeAction = null;
    if (mounted) setState(() => _capturedImageBytes = bytes);
    try {
      await widget.onCaptured(capture);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  /// Quét lại / quét người tiếp theo: xóa ảnh, xin thử thách mới, mở lại luồng camera
  Future<void> reset() async {
    setState(() {
      _capturedImageBytes = null;
      _blinkStartTime = null;
      _leftEyeOpen = null;
      _rightEyeOpen = null;
      _stage = LivenessStage.searchingFace;
      _statusMessage = 'Vui lòng nhìn vào camera';
      _isProcessing = false;
    });
    _fetchChallenge();
    final controller = _cameraController;
    try {
      if (controller != null && controller.value.isInitialized && !controller.value.isStreamingImages) {
        await controller.startImageStream(_processCameraImage);
      }
    } catch (e) {
      debugPrint('Error restarting stream: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    // Viền khung tương tác đổi màu theo 4 bước
    final Color borderColor = _hasResult ? (widget.resultColor ?? Colors.white38) : livenessBorderColor(_stage);
    final bool strongBorder = _stage == LivenessStage.passed || _hasResult;

    return Column(
      children: [
        // 1. THANH 4 BƯỚC TƯƠNG TÁC TRỰC QUAN
        LivenessStepper(
          stage: _stage,
          leftEyeOpen: _hasResult ? null : _leftEyeOpen,
          rightEyeOpen: _hasResult ? null : _rightEyeOpen,
        ),

        // 2. LIVE CAMERA VIEWPORT & KHUNG OVAL TƯƠNG TÁC ĐỔI MÀU
        Expanded(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.grey.shade900,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: borderColor, width: strongBorder ? 3.5 : 2.0),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (_capturedImageBytes != null)
                    Positioned.fill(child: Image.memory(_capturedImageBytes!, fit: BoxFit.cover))
                  else if (_isCameraInitialized && _cameraController != null)
                    SizedBox.expand(
                      child: FittedBox(
                        fit: BoxFit.cover,
                        child: SizedBox(
                          width: _cameraController!.value.previewSize?.height ?? 720,
                          height: _cameraController!.value.previewSize?.width ?? 1280,
                          child: CameraPreview(_cameraController!),
                        ),
                      ),
                    )
                  else
                    Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(_isCameraError ? Icons.videocam_off : Icons.camera_front,
                            color: Colors.white54, size: 54),
                        const SizedBox(height: 12),
                        Text(_statusMessage,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white70, fontSize: 13)),
                      ],
                    ),

                  // Khung oval định vị khuôn mặt (chỉ hiện khi chưa có kết quả)
                  if (!_hasResult)
                    Container(
                      width: 220,
                      height: 280,
                      decoration: BoxDecoration(
                        border: Border.all(color: borderColor.withValues(alpha: 0.9), width: 3.0),
                        borderRadius: BorderRadius.circular(110),
                      ),
                    ),

                  // Hiệu ứng vạch quét khi đang xử lý
                  if (_isProcessing)
                    AnimatedBuilder(
                      animation: _animCtrl,
                      builder: (context, child) => Positioned(
                        top: 80 + (_animCtrl.value * 250),
                        child: Container(
                          width: 240,
                          height: 3,
                          decoration: BoxDecoration(
                            color: AppColors.primary,
                            boxShadow: [
                              BoxShadow(
                                color: AppColors.primary.withValues(alpha: 0.9),
                                blurRadius: 10,
                                spreadRadius: 2,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                  // Nhãn hướng dẫn trạng thái
                  if (!_hasResult)
                    Positioned(
                      top: 14,
                      left: 14,
                      right: 14,
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                          decoration: BoxDecoration(
                            color: Colors.black87,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: borderColor.withValues(alpha: 0.7)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _stage == LivenessStage.passed
                                    ? Icons.verified
                                    : (_stage == LivenessStage.eyesClosed ? Icons.remove_red_eye_outlined : Icons.face),
                                color: borderColor,
                                size: 16,
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  _statusMessage,
                                  style: TextStyle(color: borderColor, fontSize: 12, fontWeight: FontWeight.bold),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                  // Bảng kết quả đè lên khung camera (giống màn điểm danh học sinh)
                  if (widget.resultPanel != null)
                    Positioned(
                      top: 56,
                      left: 12,
                      right: 12,
                      bottom: 12,
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: SingleChildScrollView(
                            physics: const BouncingScrollPhysics(),
                            child: widget.resultPanel,
                          ),
                        ),
                      ),
                    ),

                  // Nút quét lại nhanh ở góc phải trên (chống kẹt)
                  if (_stage == LivenessStage.passed || _isProcessing || _hasResult)
                    Positioned(
                      top: 14,
                      right: 14,
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: widget.onReset ?? reset,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.7),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: Colors.white38),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.refresh, color: Colors.white, size: 16),
                                SizedBox(width: 4),
                                Text('Quét lại',
                                    style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),

        // 3. NÚT CHỤP THỦ CÔNG DỰ PHÒNG Ở DƯỚI CÙNG
        if (!_hasResult)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
            child: SafeArea(
              top: false,
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: _isProcessing ? null : _manualCapture,
                  icon: _isProcessing
                      ? const SizedBox(
                          width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.camera_alt),
                  label: Text(
                    _isProcessing ? 'Đang phân tích...' : widget.manualCaptureLabel,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
