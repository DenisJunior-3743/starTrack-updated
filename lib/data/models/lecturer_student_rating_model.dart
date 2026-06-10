import 'package:equatable/equatable.dart';

class LecturerStudentRatingModel extends Equatable {
  final String id;
  final String lecturerId;
  final String studentId;
  final int stars;
  final String? note;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int syncStatus;

  const LecturerStudentRatingModel({
    required this.id,
    required this.lecturerId,
    required this.studentId,
    required this.stars,
    this.note,
    required this.createdAt,
    required this.updatedAt,
    this.syncStatus = 0,
  });

  factory LecturerStudentRatingModel.fromMap(Map<String, dynamic> map) {
    return LecturerStudentRatingModel(
      id: map['id'] as String,
      lecturerId: map['lecturer_id'] as String,
      studentId: map['student_id'] as String,
      stars: map['stars'] as int? ?? 0,
      note: map['note'] as String?,
      createdAt: DateTime.parse(map['created_at'] as String),
      updatedAt: DateTime.parse(map['updated_at'] as String),
      syncStatus: map['sync_status'] as int? ?? 0,
    );
  }

  factory LecturerStudentRatingModel.fromJson(Map<String, dynamic> json) {
    return LecturerStudentRatingModel(
      id: json['id'] as String,
      lecturerId:
          json['lecturerId'] as String? ?? json['lecturer_id'] as String? ?? '',
      studentId:
          json['studentId'] as String? ?? json['student_id'] as String? ?? '',
      stars: json['stars'] as int? ?? 0,
      note: json['note'] as String?,
      createdAt: DateTime.tryParse(json['createdAt'] as String? ??
              json['created_at'] as String? ??
              '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse(json['updatedAt'] as String? ??
              json['updated_at'] as String? ??
              '') ??
          DateTime.now(),
      syncStatus: json['sync_status'] as int? ?? 1,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'lecturer_id': lecturerId,
        'student_id': studentId,
        'stars': stars,
        'note': note,
        'created_at': createdAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
        'sync_status': syncStatus,
      };

  Map<String, dynamic> toJson() => {
        'id': id,
        'lecturerId': lecturerId,
        'lecturer_id': lecturerId,
        'studentId': studentId,
        'student_id': studentId,
        'stars': stars,
        'note': note,
        'createdAt': createdAt.toIso8601String(),
        'created_at': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
      };

  @override
  List<Object?> get props => [
        id,
        lecturerId,
        studentId,
        stars,
        note,
        createdAt,
        updatedAt,
        syncStatus,
      ];
}
