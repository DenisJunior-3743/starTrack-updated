import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../database_helper.dart';
import '../schema/database_schema.dart';

class StudentRankSnapshotDao {
  final DatabaseHelper _db;
  final _uuid = const Uuid();

  StudentRankSnapshotDao({DatabaseHelper? db})
      : _db = db ?? DatabaseHelper.instance;

  Future<void> upsertSnapshot({
    required String userId,
    required DateTime day,
    required int points,
    required double score,
    int? rank,
    String timeRange = 'sprint',
    Map<String, double> breakdown = const {},
  }) async {
    final safeUserId = userId.trim();
    if (safeUserId.isEmpty) return;

    final db = await _db.database;
    final dayKey = _dayKey(day);
    await db.insert(
      DatabaseSchema.tableStudentRankSnapshots,
      {
        'id': _uuid.v4(),
        'user_id': safeUserId,
        'day': dayKey,
        'points': points,
        'score': score,
        'rank': rank,
        'time_range': timeRange,
        'breakdown': jsonEncode(breakdown),
        'calculated_at': DateTime.now().toIso8601String(),
        'sync_status': 0,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, dynamic>>> getSnapshots({
    required String userId,
    required DateTime start,
    required DateTime end,
    String timeRange = 'sprint',
  }) async {
    final safeUserId = userId.trim();
    if (safeUserId.isEmpty) return const [];

    final db = await _db.database;
    final rows = await db.query(
      DatabaseSchema.tableStudentRankSnapshots,
      columns: [
        'day',
        'points',
        'score',
        'rank',
        'time_range',
        'breakdown',
        'calculated_at',
      ],
      where: 'user_id = ? AND time_range = ? AND day >= ? AND day <= ?',
      whereArgs: [safeUserId, timeRange, _dayKey(start), _dayKey(end)],
      orderBy: 'day ASC',
    );

    return rows.map((row) {
      return {
        'day': row['day']?.toString() ?? '',
        'points': row['points'] as int? ?? 0,
        'score': (row['score'] as num?)?.toDouble() ?? 0.0,
        'rank': row['rank'] as int?,
        'timeRange': row['time_range']?.toString() ?? timeRange,
        'breakdown': _decodeBreakdown(row['breakdown']?.toString()),
        'calculatedAt': row['calculated_at']?.toString() ?? '',
      };
    }).toList(growable: false);
  }

  String _dayKey(DateTime day) {
    return '${day.year.toString().padLeft(4, '0')}-'
        '${day.month.toString().padLeft(2, '0')}-'
        '${day.day.toString().padLeft(2, '0')}';
  }

  Map<String, double> _decodeBreakdown(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw) as Map;
      return decoded.map(
        (key, value) => MapEntry(
          key.toString(),
          (value as num?)?.toDouble() ?? 0.0,
        ),
      );
    } catch (_) {
      return const {};
    }
  }
}
