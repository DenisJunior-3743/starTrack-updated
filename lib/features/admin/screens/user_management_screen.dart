import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/di/injection_container.dart';
import '../../../core/router/route_names.dart';
import '../../../data/local/dao/activity_log_dao.dart';
import '../../../data/local/dao/post_dao.dart';
import '../../../data/local/dao/sync_queue_dao.dart';
import '../../../data/local/dao/user_dao.dart';
import '../../../data/models/post_model.dart';
import '../../../data/models/user_model.dart';
import '../../../data/remote/firestore_service.dart';
import '../../../data/remote/sync_service.dart';
import '../../auth/bloc/auth_cubit.dart';

class UserManagementScreen extends StatefulWidget {
  const UserManagementScreen({super.key});

  @override
  State<UserManagementScreen> createState() => _UserManagementScreenState();
}

class _UserManagementScreenState extends State<UserManagementScreen> {
  final _userDao = sl<UserDao>();
  final _activityDao = sl<ActivityLogDao>();
  final _firestore = sl<FirestoreService>();
  final _postDao = sl<PostDao>();
  final _syncQueueDao = sl<SyncQueueDao>();
  final _syncService = sl<SyncService>();
  bool _loading = true;
  String _roleFilter = 'all';
  bool _suspendedOnly = false;
  List<UserModel> _users = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final users = await _userDao.getAllUsers(
        role: _roleFilter == 'all' ? null : _roleFilter,
        includeSuspended: true,
        pageSize: 250,
      );
      if (!mounted) return;
      setState(() {
        _users =
            _suspendedOnly ? users.where((u) => u.isSuspended).toList() : users;
      });
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _suspend(UserModel user) async {
    await _userDao.suspendUser(user.id);
    await _activityDao.logAction(
      userId: user.id,
      action: 'admin_suspended_user',
      entityType: 'users',
      entityId: user.id,
      metadata: {'source': 'user_management_screen'},
    );
    await _enqueueUserUpdate(user.id);
    await _load();
  }

  Future<void> _ban(UserModel user) async {
    await _userDao.banUser(user.id);
    await _activityDao.logAction(
      userId: user.id,
      action: 'admin_banned_user',
      entityType: 'users',
      entityId: user.id,
      metadata: {'source': 'user_management_screen'},
    );
    await _enqueueUserUpdate(user.id);
    await _load();
  }

  void _removeUserFromVisibleList(String userId) {
    if (userId.trim().isEmpty || !mounted) return;
    setState(() {
      _users = _users.where((user) => user.id != userId).toList();
    });
  }

  Future<void> _delete(UserModel user) async {
    _removeUserFromVisibleList(user.id);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('User removed. Syncing in background.')),
      );
    }

    unawaited(() async {
      try {
        await _syncQueueDao.enqueue(
          operation: 'delete',
          entity: 'users',
          entityId: user.id,
          payload: {'id': user.id},
        );
        await _userDao.deleteUser(user.id);
        await _activityDao.logAction(
          userId: user.id,
          action: 'admin_deleted_user',
          entityType: 'users',
          entityId: user.id,
          metadata: {'source': 'user_management_screen'},
        );
        await _syncService.processPendingSync();
      } catch (error) {
        debugPrint('[UserManagement] background user delete failed: $error');
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Delete sync failed: $error')),
        );
        await _load();
      }
    }());
  }

  Future<void> _enqueueUserUpdate(String userId) async {
    final updated = await _userDao.getUserById(userId);
    if (updated == null) return;
    await _syncQueueDao.enqueue(
      operation: 'update',
      entity: 'users',
      entityId: userId,
      payload: updated.toMap(),
    );
    await _syncService.processPendingSync();
  }

  Future<List<PostModel>> _loadUserProjects(String userId) async {
    final posts = await _postDao.getPostsByAuthor(
      userId,
      pageSize: 100,
      includeArchived: true,
    );
    return posts
        .where((post) => post.type.trim().toLowerCase() == 'project')
        .toList(growable: false);
  }

  Future<bool> _confirmProjectDelete(String title) async {
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Permanently delete project?'),
            content: Text(
              'This will delete "$title" and related comments, views, ratings, applications, requests, reports, and analytics records from Firestore.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                style:
                    FilledButton.styleFrom(backgroundColor: AppColors.danger),
                child: const Text('Delete permanently'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<bool> _deleteProject(PostModel post) async {
    final confirmed = await _confirmProjectDelete(post.title);
    if (!confirmed) return false;

    await _postDao.deletePost(post.id);
    await _syncQueueDao.enqueue(
      operation: 'delete',
      entity: 'posts',
      entityId: post.id,
      payload: {'id': post.id},
    );
    if (!mounted) return true;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Project removed. Server cleanup is running.'),
      ),
    );
    unawaited(_deletePostCascadeInBackground(post.id));
    return true;
  }

  Future<void> _deletePostCascadeInBackground(String postId) async {
    try {
      await _firestore.deletePostCascade(postId);
      unawaited(_syncService.processPendingSync());
    } catch (error) {
      debugPrint('[UserManagement] background post cascade delete failed: '
          '$postId $error');
      unawaited(_syncService.processPendingSync());
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Post removed locally. Remote cleanup will continue through sync.',
          ),
        ),
      );
    }
  }

  Future<void> _showUserProjects(UserModel user) async {
    var projectsFuture = _loadUserProjects(user.id);
    final displayName = user.displayName ?? user.email;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return SafeArea(
              child: SizedBox(
                height: MediaQuery.of(context).size.height * 0.78,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '$displayName projects',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Close',
                            onPressed: () => Navigator.of(sheetContext).pop(),
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: FutureBuilder<List<PostModel>>(
                        future: projectsFuture,
                        builder: (context, snapshot) {
                          if (snapshot.connectionState ==
                              ConnectionState.waiting) {
                            return const Center(
                              child: CircularProgressIndicator(),
                            );
                          }
                          final projects = snapshot.data ?? const <PostModel>[];
                          if (projects.isEmpty) {
                            return const Center(
                              child: Text('No projects found for this user.'),
                            );
                          }
                          return ListView.separated(
                            padding: const EdgeInsets.all(12),
                            itemCount: projects.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 8),
                            itemBuilder: (context, index) {
                              final project = projects[index];
                              return ListTile(
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  side: BorderSide(
                                    color: AppColors.border(context),
                                  ),
                                ),
                                title: Text(
                                  project.title,
                                  style: GoogleFonts.plusJakartaSans(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                subtitle: Text(
                                  project.moderationStatus.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: IconButton(
                                  tooltip: 'Delete project',
                                  icon:
                                      const Icon(Icons.delete_outline_rounded),
                                  color: AppColors.danger,
                                  onPressed: () async {
                                    final deleted =
                                        await _deleteProject(project);
                                    if (!deleted || !context.mounted) return;
                                    setSheetState(() {
                                      projectsFuture =
                                          _loadUserProjects(user.id);
                                    });
                                  },
                                ),
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _confirmDelete(UserModel user) async {
    final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Delete User'),
            content: Text(
                'Delete ${user.displayName ?? user.email}? This cannot be undone.'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Cancel')),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                style:
                    FilledButton.styleFrom(backgroundColor: AppColors.danger),
                child: const Text('Delete'),
              ),
            ],
          ),
        ) ??
        false;
    if (!ok) return;
    await _delete(user);
  }

  @override
  Widget build(BuildContext context) {
    final currentUserId = sl<AuthCubit>().currentUser?.id;
    return Scaffold(
      appBar: AppBar(
        title: const Text('User Management'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _roleFilter,
                    decoration: const InputDecoration(
                      labelText: 'Role',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'all', child: Text('All roles')),
                      DropdownMenuItem(
                          value: 'student', child: Text('Student')),
                      DropdownMenuItem(
                          value: 'lecturer', child: Text('Lecturer')),
                      DropdownMenuItem(value: 'admin', child: Text('Admin')),
                      DropdownMenuItem(
                          value: 'super_admin', child: Text('Super Admin')),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() => _roleFilter = value);
                      _load();
                    },
                  ),
                ),
                const SizedBox(width: 10),
                FilterChip(
                  label: const Text('Suspended only'),
                  selected: _suspendedOnly,
                  onSelected: (v) {
                    setState(() => _suspendedOnly = v);
                    _load();
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                    itemCount: _users.length,
                    itemBuilder: (context, index) {
                      final user = _users[index];
                      final isSelf = user.id == currentUserId;
                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: AppColors.primaryTint10,
                            child: Text(
                              (user.displayName ?? user.email)[0].toUpperCase(),
                              style: GoogleFonts.plusJakartaSans(
                                color: AppColors.primary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          title: Text(
                            user.displayName ?? user.email,
                            style: GoogleFonts.plusJakartaSans(
                                fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            '${user.email}\nrole: ${user.role.name}'
                            '${user.isSuspended ? ' · suspended' : ''}'
                            '${user.isBanned ? ' · banned' : ''}',
                            style: GoogleFonts.plusJakartaSans(fontSize: 12),
                          ),
                          isThreeLine: true,
                          subtitleTextStyle:
                              GoogleFonts.plusJakartaSans(fontSize: 12),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              StreamBuilder<UserDevicePresenceSummary>(
                                stream:
                                    _firestore.watchUserDevicePresence(user.id),
                                builder: (context, snapshot) {
                                  final summary = snapshot.data;
                                  final total = summary?.totalDevices ?? 0;
                                  final active = summary?.activeDevices ?? 0;
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: Text(
                                      'Devices $active/$total',
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: active > 0
                                            ? AppColors.success
                                            : AppColors.textSecondaryLight,
                                      ),
                                    ),
                                  );
                                },
                              ),
                              PopupMenuButton<String>(
                                enabled: !isSelf,
                                onSelected: (value) async {
                                  if (value == 'edit_profile') {
                                    await context.push(
                                      '${RouteNames.editProfile}?userId=${Uri.encodeComponent(user.id)}',
                                    );
                                    if (!context.mounted) return;
                                    await _load();
                                  } else if (value == 'projects') {
                                    await _showUserProjects(user);
                                  } else if (value == 'suspend') {
                                    await _suspend(user);
                                  } else if (value == 'ban') {
                                    await _ban(user);
                                  } else if (value == 'delete') {
                                    await _confirmDelete(user);
                                  }
                                },
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                      value: 'projects',
                                      child: Text('View projects')),
                                  PopupMenuItem(
                                      value: 'edit_profile',
                                      child: Text('Edit profile')),
                                  PopupMenuItem(
                                      value: 'suspend', child: Text('Suspend')),
                                  PopupMenuItem(
                                      value: 'ban', child: Text('Ban')),
                                  PopupMenuItem(
                                      value: 'delete', child: Text('Delete')),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
