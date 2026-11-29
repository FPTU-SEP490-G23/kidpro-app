/// Người được phép đón trẻ và kết quả quét mặt khi trả trẻ (BR-022).
/// Dùng chung cho app phụ huynh (đăng ký ảnh) và app giáo viên (quét mặt).
class PickupPerson {
  final String personType; // PARENT | GUARDIAN
  final String? parentId;
  final int? guardianId;
  final String fullName;
  final String? relationship;
  final String? phoneNumber;
  /// Luôn true: mọi người đón (kể cả bố mẹ) đều phải quét mặt trước khi bàn giao.
  final bool faceRequired;
  /// Bố / mẹ / người giám hộ chính: người cô gọi xác minh khi không bàn giao được.
  final bool parentContact;
  final bool faceRegistered;
  final String? facePhotoUrl;

  const PickupPerson({
    required this.personType,
    this.parentId,
    this.guardianId,
    required this.fullName,
    this.relationship,
    this.phoneNumber,
    this.faceRequired = true,
    this.parentContact = false,
    this.faceRegistered = false,
    this.facePhotoUrl,
  });

  bool get isGuardian => personType == 'GUARDIAN';

  /// Khóa duy nhất để phân biệt người đón trong danh sách.
  String get key => isGuardian ? 'G$guardianId' : 'P$parentId';

  factory PickupPerson.fromJson(Map<String, dynamic> json) => PickupPerson(
        personType: json['personType'] as String? ?? 'PARENT',
        parentId: json['parentId']?.toString(),
        guardianId: (json['guardianId'] as num?)?.toInt(),
        fullName: json['fullName'] as String? ?? '',
        relationship: json['relationship'] as String?,
        phoneNumber: json['phoneNumber'] as String?,
        faceRequired: json['faceRequired'] as bool? ?? true,
        parentContact: json['parentContact'] as bool? ?? (json['personType'] == 'PARENT'),
        faceRegistered: json['faceRegistered'] as bool? ?? false,
        facePhotoUrl: json['facePhotoUrl'] as String?,
      );
}

/// Bước 4B: ảnh người đón hợp lệ (đã đăng ký) gửi cho cô đối chiếu khi AI không nhận diện được.
class PickupReviewCandidate {
  final String personType; // PARENT | GUARDIAN
  final int? guardianId;
  final String personName;
  final String? relationship;
  final String? phoneNumber;
  final String? photoUrl;
  final String studentId;
  final String studentName;
  final String? studentCode;
  final double? similarity;

  const PickupReviewCandidate({
    required this.personType,
    this.guardianId,
    required this.personName,
    this.relationship,
    this.phoneNumber,
    this.photoUrl,
    required this.studentId,
    required this.studentName,
    this.studentCode,
    this.similarity,
  });

  String get key => '$studentId-${personType == 'GUARDIAN' ? 'G$guardianId' : 'P'}';
  int? get percent => similarity == null ? null : (similarity! * 100).round();

  factory PickupReviewCandidate.fromJson(Map<String, dynamic> json) => PickupReviewCandidate(
        personType: json['personType'] as String? ?? 'PARENT',
        guardianId: (json['guardianId'] as num?)?.toInt(),
        personName: json['personName'] as String? ?? '',
        relationship: json['relationship'] as String?,
        phoneNumber: json['phoneNumber'] as String?,
        photoUrl: json['photoUrl'] as String?,
        studentId: (json['studentId'] ?? '').toString(),
        studentName: json['studentName'] as String? ?? '',
        studentCode: json['studentCode'] as String?,
        similarity: (json['similarity'] as num?)?.toDouble(),
      );

  /// Người đón của một bé do cô tự chọn (chỉ người có ảnh đăng ký mới đối chiếu được).
  factory PickupReviewCandidate.fromPerson(PickupPerson p, {required String studentId, required String studentName}) =>
      PickupReviewCandidate(
        personType: p.personType,
        guardianId: p.guardianId,
        personName: p.fullName,
        relationship: p.relationship,
        phoneNumber: p.phoneNumber,
        photoUrl: p.facePhotoUrl,
        studentId: studentId,
        studentName: studentName,
      );
}

/// Bước 7B → 8B: đã gửi cảnh báo người lạ; cô giữ bé an toàn và gọi xác minh bố mẹ.
class PickupStrangerAlert {
  final String? studentName;
  final bool parentNotified;
  final String message;
  final List<({String name, String? phone})> contacts;

  const PickupStrangerAlert({
    this.studentName,
    required this.parentNotified,
    required this.message,
    required this.contacts,
  });

  factory PickupStrangerAlert.fromJson(Map<String, dynamic> json) => PickupStrangerAlert(
        studentName: json['studentName'] as String?,
        parentNotified: json['parentNotified'] as bool? ?? false,
        message: json['message'] as String? ?? '',
        contacts: (json['contacts'] as List? ?? [])
            .map((e) => e as Map<String, dynamic>)
            .map((c) => (
                  name: '${c['relationship'] ?? 'Phụ huynh'} ${c['name'] ?? ''}'.trim(),
                  phone: c['phoneNumber'] as String?,
                ))
            .toList(),
      );
}

class PickupFaceVerification {
  final String verificationId;
  final String personName;
  final bool hasReference;
  final bool matched;
  final double? similarity;
  final double? threshold;
  final String? referencePhotoUrl;
  final String message;

  const PickupFaceVerification({
    required this.verificationId,
    required this.personName,
    required this.hasReference,
    required this.matched,
    this.similarity,
    this.threshold,
    this.referencePhotoUrl,
    required this.message,
  });

  int? get percent => similarity == null ? null : (similarity! * 100).round();

  factory PickupFaceVerification.fromJson(Map<String, dynamic> json) => PickupFaceVerification(
        verificationId: json['verificationId'] as String,
        personName: json['personName'] as String? ?? '',
        hasReference: json['hasReference'] as bool? ?? false,
        matched: json['matched'] as bool? ?? false,
        similarity: (json['similarity'] as num?)?.toDouble(),
        threshold: (json['threshold'] as num?)?.toDouble(),
        referencePhotoUrl: json['referencePhotoUrl'] as String?,
        message: json['message'] as String? ?? '',
      );
}
