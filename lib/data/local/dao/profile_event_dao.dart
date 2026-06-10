// lib/data/local/dao/profile_event_dao.dart
//
// MUST StarTrack — Profile Event DAO

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../database_helper.dart';
import '../schema/database_schema.dart';
import '../../models/profile_event_model.dart';

class ProfileEventDao {
  final DatabaseHelper _db;
  final _uuid = const Uuid();

  ProfileEventDao({DatabaseHelper? db}) : _db = db ?? DatabaseHelper.instance;

  Future<Database> get _database => _db.database;

  String generateId() => _uuid.v4();

  Future<ProfileEventModel> insertEvent(ProfileEventModel event) async {
    final db = await _database;
    await db.insert(
      DatabaseSchema.tableProfileEvents,
      event.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return event;
  }

  Future<List<ProfileEventModel>> getEventsForUser(String userId) async {
    final db = await _database;
    final rows = await db.query(
      DatabaseSchema.tableProfileEvents,
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'created_at DESC',
    );
    return rows.map(ProfileEventModel.fromMap).toList();
  }

  Future<void> updateEvent(ProfileEventModel event) async {
    final db = await _database;
    await db.update(
      DatabaseSchema.tableProfileEvents,
      event.toMap(),
      where: 'id = ?',
      whereArgs: [event.id],
    );
  }

  Future<void> deleteEvent(String eventId) async {
    final db = await _database;
    await db.delete(
      DatabaseSchema.tableProfileEvents,
      where: 'id = ?',
      whereArgs: [eventId],
    );
  }
}
