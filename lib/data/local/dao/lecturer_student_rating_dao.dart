import 'package:sqflite/sqflite.dart';

import '../../models/lecturer_student_rating_model.dart';
import '../../models/user_model.dart';
import '../database_helper.dart';
import '../schema/database_schema.dart';
import 'sync_queue_dao.dart';
import 'user_dao.dart';

class LecturerRatedStudent {
  final UserModel student;
  final LecturerStudentRatingModel rating;

  const LecturerRatedStudent({
    required this.student,
    required this.rating,
  });
}

class LecturerStudentRatingDao {
  final DatabaseHelper _db;
  final SyncQueueDao? _syncQueue;
  final UserDao? _userDao;

  LecturerStudentRatingDao({
    DatabaseHelper? db,
    SyncQueueDao? syncQueueDao,
    UserDao? userDao,
  })  : _db = db ?? DatabaseHelper.instance,
        _syncQueue = syncQueueDao,
        _userDao = userDao;

  String _ratingId({
    required String lecturerId,
    required String studentId,
  }) =>
      '${lecturerId}_$studentId';

  Future<LecturerStudentRatingModel> upsertRating({
    required String lecturerId,
    required String studentId,
    required int stars,
    String? note,
  }) async {
    final safeStars = stars.clamp(1, 5).toInt();
    final db = await _db.database;
    final id = _ratingId(lecturerId: lecturerId, studentId: studentId);
    final existing = await getRating(
      lecturerId: lecturerId,
      studentId: studentId,
    );
    final now = DateTime.now();
    final rating = LecturerStudentRatingModel(
      id: id,
      lecturerId: lecturerId,
      studentId: studentId,
      stars: safeStars,
      note: note?.trim().isEmpty ?? true ? null : note!.trim(),
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
    );

    await db.insert(
      DatabaseSchema.tableLecturerStudentRatings,
      rating.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    await _syncQueue?.enqueue(
      operation: existing == null ? 'create' : 'update',
      entity: 'lecturer_student_ratings',
      entityId: rating.id,
      payload: rating.toJson(),
    );

    return rating;
  }

  Future<void> upsertRemoteRating(LecturerStudentRatingModel rating) async {
    final db = await _db.database;
    await db.insert(
      DatabaseSchema.tableLecturerStudentRatings,
      rating.toMap()..['sync_status'] = 1,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<LecturerStudentRatingModel?> getRating({
    required String lecturerId,
    required String studentId,
  }) async {
    final db = await _db.database;
    final rows = await db.query(
      DatabaseSchema.tableLecturerStudentRatings,
      where: 'lecturer_id = ? AND student_id = ?',
      whereArgs: [lecturerId, studentId],
      limit: 1,
    );
    return rows.isEmpty ? null : LecturerStudentRatingModel.fromMap(rows.first);
  }

  Future<List<LecturerRatedStudent>> getRatedStudentsForLecturer(
    String lecturerId, {
    String query = '',
    int limit = 200,
  }) async {
    final userDao = _userDao ?? UserDao(db: _db);
    final db = await _db.database;
    final normalized = query.trim().toLowerCase();
    final where = <String>['r.lecturer_id = ?'];
    final args = <Object?>[lecturerId];
    if (normalized.isNotEmpty) {
      where.add(
        '(LOWER(COALESCE(u.display_name, "")) LIKE ? OR LOWER(u.email) LIKE ?)',
      );
      args.add('%$normalized%');
      args.add('%$normalized%');
    }
    args.add(limit);

    final rows = await db.rawQuery(
      '''
      SELECT r.*
      FROM ${DatabaseSchema.tableLecturerStudentRatings} r
      INNER JOIN ${DatabaseSchema.tableUsers} u ON u.id = r.student_id
      WHERE ${where.join(' AND ')}
      ORDER BY r.updated_at DESC
      LIMIT ?
      ''',
      args,
    );

    final rated = <LecturerRatedStudent>[];
    for (final row in rows) {
      final rating = LecturerStudentRatingModel.fromMap(row);
      final student = await userDao.getUserById(rating.studentId);
      if (student == null || !student.isStudent || !student.isActive) {
        continue;
      }
      rated.add(LecturerRatedStudent(student: student, rating: rating));
    }
    return rated;
  }

  Future<Map<String, double>> getAverageRatingScoreByStudent() async {
    final db = await _db.database;
    final rows = await db.rawQuery('''
      SELECT student_id, AVG(stars) AS avg_stars
      FROM ${DatabaseSchema.tableLecturerStudentRatings}
      GROUP BY student_id
    ''');

    return {
      for (final row in rows)
        row['student_id'] as String:
            (((row['avg_stars'] as num?)?.toDouble() ?? 0) / 5.0)
                .clamp(0.0, 1.0)
                .toDouble(),
    };
  }
}
