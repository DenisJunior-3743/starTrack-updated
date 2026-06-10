// lib/data/models/profile_event_model.dart
//
// MUST StarTrack — Profile Event model.
// One row in profile_events. media_urls / media_types are parallel arrays:
// index N in media_urls is the URL; index N in media_types is 'image'|'video'.

import 'dart:convert';

class ProfileEventModel {
  final String id;
  final String userId;
  final String title;
  final String description;
  final List<String> mediaUrls;
  final List<String> mediaTypes;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int syncStatus;

  const ProfileEventModel({
    required this.id,
    required this.userId,
    required this.title,
    required this.description,
    this.mediaUrls = const [],
    this.mediaTypes = const [],
    required this.createdAt,
    required this.updatedAt,
    this.syncStatus = 0,
  });

  factory ProfileEventModel.fromMap(Map<String, dynamic> map) {
    return ProfileEventModel(
      id: map['id'] as String,
      userId: map['user_id'] as String,
      title: map['title'] as String? ?? '',
      description: map['description'] as String? ?? '',
      mediaUrls: _decodeStringList(map['media_urls']),
      mediaTypes: _decodeStringList(map['media_types']),
      createdAt: DateTime.parse(map['created_at'] as String),
      updatedAt: DateTime.parse(map['updated_at'] as String),
      syncStatus: map['sync_status'] as int? ?? 0,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'user_id': userId,
        'title': title,
        'description': description,
        'media_urls': jsonEncode(mediaUrls),
        'media_types': jsonEncode(mediaTypes),
        'created_at': createdAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
        'sync_status': syncStatus,
      };

  ProfileEventModel copyWith({
    String? id,
    String? userId,
    String? title,
    String? description,
    List<String>? mediaUrls,
    List<String>? mediaTypes,
    DateTime? createdAt,
    DateTime? updatedAt,
    int? syncStatus,
  }) =>
      ProfileEventModel(
        id: id ?? this.id,
        userId: userId ?? this.userId,
        title: title ?? this.title,
        description: description ?? this.description,
        mediaUrls: mediaUrls ?? this.mediaUrls,
        mediaTypes: mediaTypes ?? this.mediaTypes,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        syncStatus: syncStatus ?? this.syncStatus,
      );

  static List<String> _decodeStringList(dynamic raw) {
    if (raw == null) return [];
    try {
      final decoded = jsonDecode(raw as String);
      if (decoded is List) return List<String>.from(decoded);
    } catch (_) {}
    return [];
  }
}
