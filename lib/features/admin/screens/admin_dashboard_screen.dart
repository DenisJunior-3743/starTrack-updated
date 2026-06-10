import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_dimensions.dart';
import '../../../core/di/injection_container.dart';
import '../../../core/router/route_names.dart';
import '../../../core/theme/theme_cubit.dart';
import '../../../data/local/dao/activity_log_dao.dart';
import '../../../data/local/dao/group_dao.dart';
import '../../../data/local/dao/notification_dao.dart';
import '../../../data/local/dao/post_dao.dart';
import '../../../data/local/dao/sync_queue_dao.dart';
import '../../../data/local/dao/user_dao.dart';
import '../../../data/models/group_model.dart';
import '../../../data/models/post_model.dart';
import '../../../data/models/user_model.dart';
import '../../../data/remote/firestore_service.dart';
import '../../../data/remote/sync_service.dart';
import '../../../data/local/dao/recommendation_log_dao.dart';
import '../../../core/constants/app_enums.dart';
import '../../auth/bloc/auth_cubit.dart';
import '../bloc/course_management_cubit.dart' hide unawaited;
import '../bloc/faculty_management_cubit.dart' hide unawaited;
import 'course_management_screen.dart';
import 'faculty_management_screen.dart';
import 'resource_monitoring_screen.dart';
import 'sync_queue_details_screen.dart';
import 'user_behavior_analytics_detailed_screen.dart';
import 'moderation_analytics_screen.dart';
import 'sync_consistency_screen.dart';
import 'chatbot_analytics_screen.dart';

enum _Risk { high, medium, low }

enum _Violation { inappropriate, suspicious, spam, other }

String _titleCaseWords(String value) {
  final parts = value
      .split(RegExp(r'\s+'))
      .where((part) => part.trim().isNotEmpty)
      .toList(growable: false);
  if (parts.isEmpty) return '';
  return parts
      .map((part) =>
          '${part[0].toUpperCase()}${part.substring(1).toLowerCase()}')
      .join(' ');
}

String _bestUserLabel({String? displayName, String? email, String? userId}) {
  final cleanDisplay = displayName?.trim() ?? '';
  if (cleanDisplay.isNotEmpty) return cleanDisplay;

  final emailLocal = (email ?? '').split('@').first.trim();
  if (emailLocal.isNotEmpty) {
    final normalized = emailLocal.replaceAll(RegExp(r'[_\-.]+'), ' ');
    final title = _titleCaseWords(normalized);
    if (title.isNotEmpty) return title;
    return emailLocal;
  }

  final rawId = userId?.trim() ?? '';
  if (rawId.isEmpty) return 'Unknown user';
  if (rawId.contains('-') || rawId.contains('_')) {
    final normalized = rawId.replaceAll(RegExp(r'[_\-.]+'), ' ');
    final title = _titleCaseWords(normalized);
    if (title.isNotEmpty) return title;
  }
  return rawId.length > 8 ? '${rawId.substring(0, 8)}…' : rawId;
}

String _taskBucketFromRecRow(Map<String, dynamic> row) {
  final algorithm = (row['algorithm'] as String? ?? '').trim().toLowerCase();
  final itemType = (row['item_type'] as String? ?? '').trim().toLowerCase();

  if (algorithm == 'applicant') return 'opportunities';
  if (algorithm == 'collaborator') return 'streaming';
  if (itemType == 'user') return 'members';
  return 'projects';
}

String _taskBucketLabel(String bucket) {
  switch (bucket) {
    case 'opportunities':
      return 'Opportunities';
    case 'streaming':
      return 'Streaming';
    case 'members':
      return 'Members';
    case 'projects':
    default:
      return 'Projects';
  }
}

class _FlaggedItem {
  final String postId;
  final String authorId;
  final String title;
  final String reportedBy;
  final int reportsCount;
  final _Risk risk;
  final _Violation violation;
  final bool isArchived;
  final bool isDeletionRequest;
  bool isSelected = false;

  _FlaggedItem({
    required this.postId,
    required this.authorId,
    required this.title,
    required this.reportedBy,
    required this.reportsCount,
    required this.risk,
    required this.violation,
    required this.isArchived,
    this.isDeletionRequest = false,
  });
}

class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key});

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  final _postDao = sl<PostDao>();
  final _activityLogDao = sl<ActivityLogDao>();
  final _userDao = sl<UserDao>();
  final _syncQueueDao = sl<SyncQueueDao>();
  final _syncService = sl<SyncService>();
  final _firestoreService = sl<FirestoreService>();
  final _notifDao = sl<NotificationDao>();
  late final FacultyManagementCubit _facultyManagementCubit;
  late final CourseManagementCubit _courseManagementCubit;
  bool _isSidebarVisible = true;
  StreamSubscription<List<UserModel>>? _usersSub;
  StreamSubscription<void>? _notifCountSub;
  bool _remoteRefreshInFlight = false;

  int _selectedTab = 0;
  bool _loading = true;
  int _pendingReviews = 0;
  int _flaggedPosts = 0;
  int _reportedUsers = 0;
  int _totalPosts = 0;
  int _totalUsers = 0;
  int _syncPending = 0;
  int _syncDeadLetters = 0;
  int _weeklyReports = 0;
  int _weeklyActiveUsers = 0;
  int _advertImpressions = 0;
  int _advertOpens = 0;
  int _advertUniqueViewers = 0;
  String? _advertTopFaculty;
  double _advertCtr = 0;
  int _unreadNotifCount = 0;
  List<PostModel> _pendingQueue = const [];
  List<UserModel> _allUsers = const [];
  List<UserModel> _filteredUsers = const [];
  String _userSearchQuery = '';
  final Map<String, Future<UserModel>> _userProfileHydrationFutures = {};
  final List<_FlaggedItem> _items = [];
  final Set<String> _optimisticDeletedUserIds = <String>{};
  final Set<String> _optimisticDeletedPostIds = <String>{};

  @override
  void initState() {
    super.initState();
    _facultyManagementCubit = FacultyManagementCubit();
    _courseManagementCubit = CourseManagementCubit();
    _reloadDashboard();
    unawaited(_refreshRemoteThenReload());
    _subscribeToUsersStream();
    _subscribeToNotificationCount();
  }

  /// Listens to the notification DAO change stream and refreshes the unread
  /// badge count whenever a notification is inserted or marked read.
  void _subscribeToNotificationCount() {
    final uid = sl<AuthCubit>().currentUser?.id;
    if (uid == null || uid.isEmpty) return;
    _unreadNotifCount = 0;
    // Initial load
    _notifDao.getUnreadCount(uid).then((count) {
      if (mounted) setState(() => _unreadNotifCount = count);
    });
    _notifCountSub = _notifDao.changes.listen((_) async {
      if (!mounted) return;
      final count = await _notifDao.getUnreadCount(uid);
      if (mounted) setState(() => _unreadNotifCount = count);
    });
  }

  /// Listens to the Firestore users collection so the admin user list updates
  /// the moment a new user registers or an existing profile changes — no
  /// manual refresh needed.
  void _subscribeToUsersStream() {
    _usersSub = _firestoreService.watchAllUsers(limit: 500).listen(
      (remoteUsers) {
        debugPrint('[AdminDashboard][UserSync] stream event: '
            'remoteUsers=${remoteUsers.length}');
        if (mounted) {
          setState(() {
            _allUsers = remoteUsers
                .where((user) => !_optimisticDeletedUserIds.contains(user.id))
                .toList(growable: false);
            _totalUsers = _allUsers.length;
            _applyUserFilter(_userSearchQuery);
          });
        }
        unawaited(_upsertRemoteUsersInBackground(remoteUsers));
      },
      onError: (Object error) {
        debugPrint('[AdminDashboard] users stream error: $error');
        Future<void>.microtask(() async {
          final localUsers = await _userDao.getAllUsers(pageSize: 500);
          final localCount = await _userDao.getUserCount();
          debugPrint(
              '[AdminDashboard][UserSync] stream fallback to local cache: '
              'getUserCount()=$localCount '
              'getAllUsers(pageSize:500).length=${localUsers.length}');
          if (!mounted) return;
          setState(() {
            _allUsers = localUsers
                .where((user) => !_optimisticDeletedUserIds.contains(user.id))
                .toList(growable: false);
            _totalUsers = math.max(
              0,
              localCount - _optimisticDeletedUserIds.length,
            );
            _applyUserFilter(_userSearchQuery);
          });
        });
      },
    );
  }

  @override
  void dispose() {
    _usersSub?.cancel();
    _notifCountSub?.cancel();
    _facultyManagementCubit.close();
    _courseManagementCubit.close();
    super.dispose();
  }

  List<_FlaggedItem> get _selected =>
      _items.where((i) => i.isSelected).toList();

  Future<void> _refreshRemoteThenReload() async {
    if (_remoteRefreshInFlight) return;
    _remoteRefreshInFlight = true;
    try {
      await _syncService.processPendingSync();
      await _syncService.syncRemoteToLocal(
        postLimit: 250,
        forceIncludePendingForAdmin: true,
        suppressNotificationAlerts: true,
      );
      if (mounted) {
        await _reloadDashboard(showBlockingLoader: false);
      }
    } catch (error) {
      debugPrint('[AdminDashboard] background remote refresh failed: $error');
    } finally {
      _remoteRefreshInFlight = false;
    }
  }

  Future<void> _upsertRemoteUsersInBackground(
      List<UserModel> remoteUsers) async {
    var failed = 0;
    for (final user in remoteUsers) {
      try {
        await _userDao.insertUser(user);
      } catch (_) {
        failed++;
      }
    }
    if (failed > 0) {
      debugPrint(
        '[AdminDashboard][UserSync] background upsert failed for $failed user(s)',
      );
    }
  }

  Future<void> _openAdminNotifications() async {
    final uid = sl<AuthCubit>().currentUser?.id;
    if (uid != null && uid.isNotEmpty) {
      final unread = (await _notifDao.getNotifications(userId: uid))
          .where((notification) => !notification.isRead)
          .toList(growable: false);
      if (unread.isNotEmpty) {
        await _notifDao.markAllRead(uid);
        for (final notification in unread) {
          await _syncQueueDao.enqueue(
            operation: 'update',
            entity: 'notifications',
            entityId: notification.id,
            payload: {
              'notification_id': notification.id,
              'is_read': true,
            },
          );
        }
        unawaited(_syncService.processPendingSync());
        if (mounted) {
          setState(() => _unreadNotifCount = 0);
        }
      }
    }
    if (!mounted) return;
    context.push(RouteNames.adminNotifications);
  }

  Future<void> _reloadDashboard({bool showBlockingLoader = true}) async {
    if (showBlockingLoader) {
      setState(() => _loading = true);
    }
    try {
      final results = await Future.wait<dynamic>([
        _userDao.getUserCount(),
        _userDao.getAllUsers(pageSize: 500),
        _postDao.getPostStats(),
        _postDao.getPendingModerationPosts(limit: 250),
        _activityLogDao.getReportedPostSummaries(limit: 80),
        _syncQueueDao.getPendingCount(),
        _syncQueueDao.getDeadLetterCount(),
        _activityLogDao.getActionCountForDays(action: 'report_post', days: 7),
        _activityLogDao.getActiveUserCountSince(days: 7),
        _activityLogDao.getAdvertAnalyticsSummary(days: 30),
        sl<FirestoreService>().getPendingPostDeletionRequests(limit: 80),
      ]);

      final localCountAfterSync = results[0] as int;
      final allUsers = (results[1] as List<UserModel>)
          .where((user) => !_optimisticDeletedUserIds.contains(user.id))
          .toList(growable: false);
      debugPrint(
        '[AdminDashboard][UserSync] _reloadDashboard: getUserCount()=$localCountAfterSync getAllUsers(pageSize:500).length=${allUsers.length}',
      );
      if (localCountAfterSync != allUsers.length) {
        debugPrint(
          '[AdminDashboard][UserSync] pageSize cap hit or query mismatch: count=$localCountAfterSync but list=${allUsers.length}',
        );
      }

      final postStats = results[2] as Map<String, int>;
      final pendingPosts = (results[3] as List<PostModel>)
          .where((post) => !_optimisticDeletedPostIds.contains(post.id))
          .toList(growable: false);
      final flaggedRows = results[4] as List<Map<String, dynamic>>;
      final syncPending = results[5] as int;
      final syncDeadLetters = results[6] as int;
      final weeklyReports = results[7] as int;
      final weeklyActiveUsers = results[8] as int;
      final advertAnalytics = results[9] as Map<String, dynamic>;
      final deletionRequests = results[10] as List<Map<String, dynamic>>;

      final flaggedItems = flaggedRows
          .map((row) {
            final risk = switch (row['risk']) {
              'high' => _Risk.high,
              'medium' => _Risk.medium,
              _ => _Risk.low,
            };
            final reason =
                (row['topReason']?.toString().toLowerCase() ?? 'other');
            final violation = reason.contains('inappropriate')
                ? _Violation.inappropriate
                : reason.contains('suspicious') || reason.contains('fake')
                    ? _Violation.suspicious
                    : reason.contains('spam')
                        ? _Violation.spam
                        : _Violation.other;
            return _FlaggedItem(
              postId: row['postId']?.toString() ?? '',
              authorId: row['authorId']?.toString() ?? '',
              title: row['postTitle']?.toString() ?? 'Untitled post',
              reportedBy: row['latestReporterId']?.toString() ?? 'unknown',
              reportsCount: row['reportsCount'] as int? ?? 0,
              risk: risk,
              violation: violation,
              isArchived: row['isArchived'] as bool? ?? false,
            );
          })
          .where((item) => item.postId.isNotEmpty)
          .where((item) => !_optimisticDeletedPostIds.contains(item.postId))
          .toList();

      final deletionItems = deletionRequests
          .map(
            (row) => _FlaggedItem(
              postId: row['post_id']?.toString() ?? '',
              authorId: row['author_id']?.toString() ?? '',
              title: row['post_title']?.toString() ?? 'Untitled post',
              reportedBy:
                  row['requester_name']?.toString().trim().isNotEmpty == true
                      ? row['requester_name'].toString()
                      : row['requester_id']?.toString() ??
                          row['reporter_id']?.toString() ??
                          'author',
              reportsCount: 1,
              risk: _Risk.high,
              violation: _Violation.other,
              isArchived: true,
              isDeletionRequest: true,
            ),
          )
          .where((item) => item.postId.isNotEmpty)
          .where((item) => !_optimisticDeletedPostIds.contains(item.postId))
          .toList(growable: false);

      final flaggedByPostId = <String, _FlaggedItem>{
        for (final item in flaggedItems) item.postId: item,
      };
      for (final item in deletionItems.reversed) {
        flaggedByPostId[item.postId] = item;
      }
      final combinedFlaggedItems = flaggedByPostId.values.toList();

      final reportedUsers = combinedFlaggedItems
          .map((item) => item.authorId)
          .where((id) => id.isNotEmpty)
          .toSet()
          .length;

      if (!mounted) return;
      setState(() {
        _pendingQueue = pendingPosts;
        _items
          ..clear()
          ..addAll(combinedFlaggedItems);
        _pendingReviews = pendingPosts.length;
        _flaggedPosts = combinedFlaggedItems.length;
        _reportedUsers = reportedUsers;
        _totalPosts = postStats['total'] ?? 0;
        _totalUsers = allUsers.length;
        _allUsers = allUsers;
        _applyUserFilter(_userSearchQuery);
        _syncPending = syncPending;
        _syncDeadLetters = syncDeadLetters;
        _weeklyReports = weeklyReports;
        _weeklyActiveUsers = weeklyActiveUsers;
        _advertImpressions = advertAnalytics['impressions'] as int? ?? 0;
        _advertOpens = advertAnalytics['opens'] as int? ?? 0;
        _advertUniqueViewers = advertAnalytics['uniqueViewers'] as int? ?? 0;
        _advertCtr = (advertAnalytics['ctr'] as num?)?.toDouble() ?? 0;
        _advertTopFaculty = advertAnalytics['topFaculty'] as String?;
      });
    } finally {
      if (mounted && showBlockingLoader) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _logoutAdmin() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Log out admin?'),
        content: const Text('You will be returned to the login screen.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            child: const Text('Log out'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    await sl<AuthCubit>().logout();
    if (!mounted) return;
    context.go(RouteNames.login);
  }

  void _toggleSelect(String id) {
    setState(() {
      final item = _items.firstWhere((i) => i.postId == id);
      item.isSelected = !item.isSelected;
    });
  }

  void _filterUsers(String query) {
    setState(() {
      _applyUserFilter(query);
    });
  }

  void _removeUserFromVisibleLists(String userId) {
    if (userId.trim().isEmpty || !mounted) return;
    setState(() {
      _optimisticDeletedUserIds.add(userId);
      _allUsers = _allUsers.where((user) => user.id != userId).toList();
      _totalUsers = math.max(0, _totalUsers - 1);
      _applyUserFilter(_userSearchQuery);
    });
  }

  void _removePostFromVisibleLists(String postId) {
    if (postId.trim().isEmpty || !mounted) return;
    setState(() {
      _optimisticDeletedPostIds.add(postId);
      final removedFlagged = _items.any((item) => item.postId == postId);
      final removedPending = _pendingQueue.any((post) => post.id == postId);
      _items.removeWhere((item) => item.postId == postId);
      _pendingQueue = _pendingQueue.where((post) => post.id != postId).toList();
      if (removedFlagged) {
        _flaggedPosts = math.max(0, _flaggedPosts - 1);
      }
      if (removedPending) {
        _pendingReviews = math.max(0, _pendingReviews - 1);
      }
      if (removedFlagged || removedPending) {
        _totalPosts = math.max(0, _totalPosts - 1);
      }
      _reportedUsers = _items
          .map((item) => item.authorId)
          .where((id) => id.isNotEmpty)
          .toSet()
          .length;
    });
  }

  void _applyUserFilter(String query) {
    _userSearchQuery = query.toLowerCase();
    if (_userSearchQuery.isEmpty) {
      _filteredUsers = _allUsers;
      return;
    }

    _filteredUsers = _allUsers.where((user) {
      final displayName = _bestUserLabel(
        displayName: user.displayName,
        email: user.email,
        userId: user.id,
      ).toLowerCase();
      final email = user.email.toLowerCase();
      return displayName.contains(_userSearchQuery) ||
          email.contains(_userSearchQuery) ||
          user.id.toLowerCase().contains(_userSearchQuery);
    }).toList();
  }

  Future<UserModel> _hydrateUserProfile(UserModel user) {
    final cached = _userProfileHydrationFutures[user.id];
    if (cached != null) {
      return cached;
    }

    if (user.profile != null) {
      final done = Future<UserModel>.value(user);
      _userProfileHydrationFutures[user.id] = done;
      return done;
    }

    final future = _userDao.getProfileByUserId(user.id).then((profile) {
      if (profile == null) return user;
      return user.copyWith(profile: profile);
    });

    _userProfileHydrationFutures[user.id] = future;
    return future;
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

  Future<void> _suspendUserById(
    String userId, {
    String source = 'admin_dashboard',
  }) async {
    if (userId.isEmpty) return;
    await _userDao.suspendUser(userId);
    await _activityLogDao.logAction(
      userId: userId,
      action: 'admin_suspended_user',
      entityType: 'users',
      entityId: userId,
      metadata: {'source': source},
    );
    await _enqueueUserUpdate(userId);
    _userProfileHydrationFutures.remove(userId);
  }

  Future<void> _banUserById(
    String userId, {
    String source = 'admin_dashboard',
  }) async {
    if (userId.isEmpty) return;
    await _userDao.banUser(userId);
    await _activityLogDao.logAction(
      userId: userId,
      action: 'admin_banned_user',
      entityType: 'users',
      entityId: userId,
      metadata: {'source': source},
    );
    await _enqueueUserUpdate(userId);
    _userProfileHydrationFutures.remove(userId);
  }

  Future<void> _deleteUser(UserModel user) async {
    final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Delete user?'),
            content: Text(
              'Delete ${user.displayName ?? user.email}? Their account will be hidden from admin lists, but audit history is preserved.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style:
                    FilledButton.styleFrom(backgroundColor: AppColors.danger),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Delete'),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed) return;

    _removeUserFromVisibleLists(user.id);
    _userProfileHydrationFutures.remove(user.id);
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
        await _activityLogDao.logAction(
          userId: user.id,
          action: 'admin_deleted_user',
          entityType: 'users',
          entityId: user.id,
          metadata: {'source': 'admin_dashboard'},
        );
        await _syncService.processPendingSync();
      } catch (error) {
        debugPrint('[AdminDashboard] background user delete failed: $error');
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Delete sync failed: $error')),
        );
        await _reloadDashboard(showBlockingLoader: false);
      }
    }());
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
                style:
                    FilledButton.styleFrom(backgroundColor: AppColors.danger),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Delete permanently'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<bool> _deleteProjectPermanently(PostModel post) async {
    final confirmed = await _confirmProjectDelete(post.title);
    if (!confirmed) return false;

    _removePostFromVisibleLists(post.id);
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
      await _firestoreService.deletePostCascade(postId);
      unawaited(_syncService.processPendingSync());
    } catch (error) {
      debugPrint('[AdminDashboard] background post cascade delete failed: '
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
    final title = _bestUserLabel(
      displayName: user.displayName,
      email: user.email,
      userId: user.id,
    );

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
                              '$title projects',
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
                            return Center(
                              child: Text(
                                'No projects found for this user.',
                                style: GoogleFonts.plusJakartaSans(
                                  color: AppColors.textSecondary(context),
                                ),
                              ),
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
                                  borderRadius: BorderRadius.circular(
                                    AppDimensions.radiusMd,
                                  ),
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
                                  '${project.moderationStatus.name} · ${project.createdAt.toLocal()}',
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
                                        await _deleteProjectPermanently(
                                            project);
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

  Future<void> _approveSelected() async {
    final count = _selected.length;
    if (count == 0) return;
    for (final item in _selected) {
      await _postDao.updateModerationStatus(
        postId: item.postId,
        status: ModerationStatus.approved,
      );
      final updated = await _postDao.getPostById(item.postId);
      if (updated != null) {
        await _syncQueueDao.enqueue(
          operation: 'update',
          entity: 'posts',
          entityId: updated.id,
          payload: updated
              .copyWith(
                moderationStatus: ModerationStatus.approved,
                updatedAt: DateTime.now(),
              )
              .toMap(),
        );
      }
    }
    await _syncService.processPendingSync();
    await _reloadDashboard();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Approved $count post${count == 1 ? '' : 's'}')),
    );
  }

  Future<void> _rejectSelected() async {
    final count = _selected.length;
    if (count == 0) return;
    for (final item in _selected) {
      await _postDao.updateModerationStatus(
        postId: item.postId,
        status: ModerationStatus.rejected,
      );
      final updated = await _postDao.getPostById(item.postId);
      if (updated != null) {
        await _syncQueueDao.enqueue(
          operation: 'update',
          entity: 'posts',
          entityId: updated.id,
          payload: updated
              .copyWith(
                moderationStatus: ModerationStatus.rejected,
                updatedAt: DateTime.now(),
              )
              .toMap(),
        );
      }
    }
    await _syncService.processPendingSync();
    await _reloadDashboard();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Rejected $count post${count == 1 ? '' : 's'}')),
    );
  }

  Future<void> _approvePendingPost(PostModel post) async {
    await _postDao.updateModerationStatus(
      postId: post.id,
      status: ModerationStatus.approved,
    );
    final updated = await _postDao.getPostById(post.id);
    if (updated != null) {
      await _syncQueueDao.enqueue(
        operation: 'update',
        entity: 'posts',
        entityId: updated.id,
        payload: updated
            .copyWith(
              moderationStatus: ModerationStatus.approved,
              updatedAt: DateTime.now(),
            )
            .toMap(),
      );
    }
    await _syncService.processPendingSync();
    await _reloadDashboard();
  }

  Future<void> _rejectPendingPost(PostModel post) async {
    await _postDao.updateModerationStatus(
      postId: post.id,
      status: ModerationStatus.rejected,
    );
    final updated = await _postDao.getPostById(post.id);
    if (updated != null) {
      await _syncQueueDao.enqueue(
        operation: 'update',
        entity: 'posts',
        entityId: updated.id,
        payload: updated
            .copyWith(
              moderationStatus: ModerationStatus.rejected,
              updatedAt: DateTime.now(),
            )
            .toMap(),
      );
    }
    await _syncService.processPendingSync();
    await _reloadDashboard();
  }

  Future<void> _archiveFlaggedPost(_FlaggedItem item) async {
    await _postDao.archivePost(item.postId);
    final updated = await _postDao.getPostById(item.postId);
    if (updated != null) {
      await _syncQueueDao.enqueue(
        operation: 'update',
        entity: 'posts',
        entityId: updated.id,
        payload: updated
            .copyWith(
              isArchived: true,
              updatedAt: DateTime.now(),
            )
            .toMap(),
      );
    }
    await _syncService.processPendingSync();
    await _reloadDashboard();
  }

  Future<void> _deleteFlaggedPostCascade(_FlaggedItem item) async {
    final post = await _postDao.getPostById(item.postId);
    if (post != null) {
      await _deleteProjectPermanently(post);
      return;
    }

    final confirmed = await _confirmProjectDelete(item.title);
    if (!confirmed) return;
    _removePostFromVisibleLists(item.postId);
    await _postDao.deletePost(item.postId);
    await _syncQueueDao.enqueue(
      operation: 'delete',
      entity: 'posts',
      entityId: item.postId,
      payload: {'id': item.postId},
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Project removed. Server cleanup is running.'),
      ),
    );
    unawaited(_deletePostCascadeInBackground(item.postId));
  }

  Future<void> _suspendAuthor(_FlaggedItem item) async {
    await _suspendUserById(item.authorId, source: 'admin_dashboard_flags');
    await _reloadDashboard();
    if (!mounted || item.authorId.isEmpty) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Suspended user ${item.authorId}')),
    );
  }

  Future<void> _banAuthor(_FlaggedItem item) async {
    await _banUserById(item.authorId, source: 'admin_dashboard_flags');
    await _reloadDashboard();
    if (!mounted || item.authorId.isEmpty) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Banned user ${item.authorId}')),
    );
  }

  Future<void> _banSelectedAuthors() async {
    final authorIds = _selected
        .map((item) => item.authorId)
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList(growable: false);
    if (authorIds.isEmpty) return;

    for (final authorId in authorIds) {
      await _banUserById(authorId, source: 'admin_dashboard_bulk_flags');
    }

    await _reloadDashboard();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
            'Banned ${authorIds.length} user${authorIds.length == 1 ? '' : 's'}'),
      ),
    );
  }

  Future<void> _warnAuthor(_FlaggedItem item) async {
    if (item.authorId.isEmpty) return;
    await _activityLogDao.logAction(
      userId: item.authorId,
      action: 'admin_warning_issued',
      entityType: 'posts',
      entityId: item.postId,
      metadata: {
        'reason': item.violation.name,
        'risk': item.risk.name,
      },
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Warning issued to ${item.authorId}')),
    );
  }

  void _openChatWithAuthor(PostModel post) {
    if (post.authorId.isEmpty) return;
    context.push(
      RouteNames.chatDetail.replaceFirst(':threadId', post.authorId),
      extra: {
        'peerName': post.authorName ?? 'Student',
        'peerPhotoUrl': post.authorPhotoUrl,
        'isPeerLecturer': false,
      },
    );
  }

  Widget _summaryCardsWrap(List<_SummaryCard> cards) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: cards
          .map((card) => SizedBox(width: 220, child: card))
          .toList(growable: false),
    );
  }

  void _setSelectedTab(int index) {
    setState(() {
      _selectedTab = index;
    });
    final scaffold = Scaffold.maybeOf(context);
    if (scaffold?.isDrawerOpen ?? false) {
      Navigator.of(context).pop();
    }
  }

  Widget _buildSidebar() {
    final surface = AppColors.adaptive(
      context,
      light: Colors.white,
      dark: const Color(0xFF111827),
    );
    final selectedBg = AppColors.adaptive(
      context,
      light: AppColors.primaryTint10,
      dark: AppColors.primary.withValues(alpha: 0.22),
    );
    final sectionText = AppColors.textSecondary(context);
    final normalText = AppColors.textPrimary(context);

    Widget navTile({
      required int tab,
      required IconData icon,
      required String title,
      int? count,
    }) {
      final selected = _selectedTab == tab;
      return ListTile(
        dense: true,
        tileColor: selected ? selectedBg : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
        ),
        leading:
            Icon(icon, size: 20, color: selected ? AppColors.primary : null),
        title: Text(
          title,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 13,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
            color: selected ? AppColors.primary : normalText,
          ),
        ),
        trailing: count != null
            ? Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: selected
                      ? AppColors.primary.withValues(alpha: 0.14)
                      : AppColors.adaptive(
                          context,
                          light: AppColors.backgroundLight,
                          dark: AppColors.surfaceDark2,
                        ),
                  borderRadius: BorderRadius.circular(AppDimensions.radiusFull),
                ),
                child: Text(
                  '$count',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: selected
                        ? AppColors.primary
                        : AppColors.textSecondary(context),
                  ),
                ),
              )
            : null,
        selected: selected,
        selectedColor: AppColors.primary,
        onTap: () => _setSelectedTab(tab),
      );
    }

    return Material(
      color: surface,
      child: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 10, 4, 12),
              child: Row(
                children: [
                  const Icon(Icons.shield_outlined, color: AppColors.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Admin Console',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: normalText,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            ExpansionTile(
              tilePadding: const EdgeInsets.symmetric(horizontal: 4),
              childrenPadding: const EdgeInsets.only(left: 8),
              iconColor: sectionText,
              collapsedIconColor: sectionText,
              leading: const Icon(Icons.gavel_rounded),
              title: Text(
                'Moderation',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: sectionText,
                ),
              ),
              initiallyExpanded:
                  _selectedTab == 0 || _selectedTab == 1 || _selectedTab == 16,
              children: [
                navTile(
                  tab: 0,
                  icon: Icons.dashboard_outlined,
                  title: 'Overview',
                  count: _flaggedPosts,
                ),
                navTile(
                  tab: 1,
                  icon: Icons.playlist_add_check_outlined,
                  title: 'Review Queue',
                  count: _pendingReviews,
                ),
                navTile(
                  tab: 16,
                  icon: Icons.auto_awesome_rounded,
                  title: 'AI Project Review',
                  count: _pendingQueue
                      .where((post) => (post.aiReviewStatus ?? '').isNotEmpty)
                      .length,
                ),
              ],
            ),
            ExpansionTile(
              tilePadding: const EdgeInsets.symmetric(horizontal: 4),
              childrenPadding: const EdgeInsets.only(left: 8),
              iconColor: sectionText,
              collapsedIconColor: sectionText,
              leading: const Icon(Icons.groups_rounded),
              title: Text(
                'Users & Academics',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: sectionText,
                ),
              ),
              initiallyExpanded:
                  _selectedTab == 2 || _selectedTab == 3 || _selectedTab == 4,
              children: [
                navTile(
                  tab: 2,
                  icon: Icons.group_outlined,
                  title: 'Users',
                  count: _totalUsers,
                ),
                navTile(
                  tab: 3,
                  icon: Icons.school_outlined,
                  title: 'Faculties',
                ),
                navTile(
                  tab: 4,
                  icon: Icons.book_outlined,
                  title: 'Courses',
                ),
              ],
            ),
            ExpansionTile(
              tilePadding: const EdgeInsets.symmetric(horizontal: 4),
              childrenPadding: const EdgeInsets.only(left: 8),
              iconColor: sectionText,
              collapsedIconColor: sectionText,
              leading: const Icon(Icons.insights_rounded),
              title: Text(
                'Insights',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: sectionText,
                ),
              ),
              initiallyExpanded: _selectedTab == 5 ||
                  _selectedTab == 6 ||
                  _selectedTab == 13 ||
                  _selectedTab == 14 ||
                  _selectedTab == 15,
              children: [
                navTile(
                  tab: 5,
                  icon: Icons.auto_graph_outlined,
                  title: 'AI Recommendations',
                ),
                ListTile(
                  dense: true,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
                  ),
                  leading: Icon(Icons.hub_rounded, size: 20, color: normalText),
                  title: Text(
                    'Recommendation Web Lab',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: normalText,
                    ),
                  ),
                  onTap: () {
                    final scaffold = Scaffold.maybeOf(context);
                    if (scaffold?.isDrawerOpen ?? false) {
                      Navigator.of(context).pop();
                    }
                    context.push(RouteNames.adminRecommendationLab);
                  },
                ),
                navTile(
                  tab: 6,
                  icon: Icons.history_outlined,
                  title: 'System Logs',
                  count: _syncPending,
                ),
                navTile(
                  tab: 13,
                  icon: Icons.feedback_outlined,
                  title: 'App Feedback',
                ),
                navTile(
                  tab: 14,
                  icon: Icons.groups_rounded,
                  title: 'Groups',
                ),
                navTile(
                  tab: 15,
                  icon: Icons.query_stats_rounded,
                  title: 'Chatbot Accuracy',
                ),
              ],
            ),
            ExpansionTile(
              tilePadding: const EdgeInsets.symmetric(horizontal: 4),
              childrenPadding: const EdgeInsets.only(left: 8),
              iconColor: sectionText,
              collapsedIconColor: sectionText,
              leading: const Icon(Icons.monitor_heart_rounded),
              title: Text(
                'Monitoring',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: sectionText,
                ),
              ),
              initiallyExpanded: _selectedTab == 8 ||
                  _selectedTab == 9 ||
                  _selectedTab == 10 ||
                  _selectedTab == 11 ||
                  _selectedTab == 12,
              children: [
                navTile(
                  tab: 8,
                  icon: Icons.memory_rounded,
                  title: 'Resources',
                ),
                navTile(
                  tab: 9,
                  icon: Icons.cloud_sync_rounded,
                  title: 'Sync Queue',
                  count: _syncDeadLetters,
                ),
                navTile(
                  tab: 10,
                  icon: Icons.people_outline_rounded,
                  title: 'User Behavior',
                ),
                navTile(
                  tab: 11,
                  icon: Icons.assessment_rounded,
                  title: 'Moderation Stats',
                  count: _flaggedPosts,
                ),
                navTile(
                  tab: 12,
                  icon: Icons.verified_rounded,
                  title: 'Sync Consistency',
                ),
              ],
            ),
            ExpansionTile(
              tilePadding: const EdgeInsets.symmetric(horizontal: 4),
              childrenPadding: const EdgeInsets.only(left: 8),
              iconColor: sectionText,
              collapsedIconColor: sectionText,
              leading: const Icon(Icons.tune_rounded),
              title: Text(
                'System',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: sectionText,
                ),
              ),
              initiallyExpanded: _selectedTab == 7,
              children: [
                navTile(
                  tab: 7,
                  icon: Icons.settings_outlined,
                  title: 'Settings',
                ),
              ],
            ),
            const SizedBox(height: 10),
            const Divider(height: 1),
            const SizedBox(height: 6),
            ListTile(
              dense: true,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
              ),
              leading: Icon(
                Icons.home_outlined,
                size: 20,
                color: normalText,
              ),
              title: Text(
                'Home Feed',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: normalText,
                ),
              ),
              onTap: () => context.go(RouteNames.home),
            ),
            ListTile(
              dense: true,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
              ),
              leading: const Icon(
                Icons.logout_rounded,
                size: 20,
                color: AppColors.danger,
              ),
              title: Text(
                'Log Out',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.danger,
                ),
              ),
              onTap: _logoutAdmin,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTabBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_selectedTab == 1) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(0, 0, 0, 24),
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              'Pending Moderation Queue',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppColors.textSecondaryLight,
              ),
            ),
          ),
          if (_pendingQueue.isEmpty)
            const ListTile(
              leading: Icon(Icons.check_circle_outline_rounded),
              title: Text('No pending posts. Great job!'),
            ),
          ..._pendingQueue.map((post) => ListTile(
                title: Text(post.title),
                subtitle: Text(
                  [
                    'By ${post.authorName ?? post.authorId}',
                    if ((post.aiDecision ?? '').isNotEmpty)
                      'AI: ${post.aiDecision!.replaceAll('_', ' ')} (${(((post.aiConfidence ?? 0) * 100).round())}%)',
                  ].join(' • '),
                ),
                trailing: Wrap(
                  spacing: 6,
                  children: [
                    IconButton(
                      tooltip: 'View content',
                      onPressed: () async {
                        final changed = await context.push<bool>(
                          RouteNames.adminPostReview
                              .replaceFirst(':postId', post.id),
                        );
                        if (changed == true) {
                          await _reloadDashboard();
                        }
                      },
                      icon: const Icon(Icons.visibility_rounded),
                    ),
                    IconButton(
                      tooltip: 'Chat author',
                      onPressed: () => _openChatWithAuthor(post),
                      icon: const Icon(Icons.chat_bubble_outline_rounded),
                    ),
                    IconButton(
                      tooltip: 'Approve',
                      onPressed: () => _approvePendingPost(post),
                      icon: const Icon(Icons.check_circle_rounded,
                          color: AppColors.success),
                    ),
                    IconButton(
                      tooltip: 'Reject',
                      onPressed: () => _rejectPendingPost(post),
                      icon: const Icon(Icons.cancel_rounded,
                          color: AppColors.danger),
                    ),
                  ],
                ),
              )),
        ],
      );
    }

    if (_selectedTab == 16) {
      final reviewed = _pendingQueue
          .where((post) => (post.aiReviewStatus ?? '').isNotEmpty)
          .toList(growable: false);
      final needsHuman =
          reviewed.where((post) => post.aiDecision == 'needs_human').length;
      final approvalSuggestions =
          reviewed.where((post) => post.aiDecision == 'approve').length;

      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Text(
            'AI Project Review',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppColors.textSecondaryLight,
            ),
          ),
          const SizedBox(height: 10),
          _summaryCardsWrap([
            _SummaryCard(
              icon: Icons.auto_awesome_rounded,
              iconColor: AppColors.primary,
              value: reviewed.length.toString(),
              label: 'AI Reviewed',
            ),
            _SummaryCard(
              icon: Icons.person_search_rounded,
              iconColor: AppColors.warning,
              value: needsHuman.toString(),
              label: 'Needs Human',
            ),
            _SummaryCard(
              icon: Icons.check_circle_outline_rounded,
              iconColor: AppColors.success,
              value: approvalSuggestions.toString(),
              label: 'Suggested Approval',
            ),
          ]),
          const SizedBox(height: 18),
          if (reviewed.isEmpty)
            const ListTile(
              leading: Icon(Icons.hourglass_empty_rounded),
              title: Text('No AI-reviewed pending projects yet.'),
            ),
          ...reviewed.map((post) {
            final confidence = ((post.aiConfidence ?? 0) * 100).round();
            final decision =
                (post.aiDecision ?? 'needs_human').replaceAll('_', ' ');
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: const Icon(Icons.auto_awesome_rounded),
                title: Text(post.title),
                subtitle: Text(
                  [
                    '${decision.toUpperCase()} • $confidence% confidence',
                    if ((post.aiFinalTake ?? '').trim().isNotEmpty)
                      post.aiFinalTake!.trim(),
                  ].join('\n'),
                ),
                isThreeLine: (post.aiFinalTake ?? '').trim().isNotEmpty,
                trailing: IconButton(
                  tooltip: 'Open review',
                  icon: const Icon(Icons.open_in_new_rounded),
                  onPressed: () async {
                    final changed = await context.push<bool>(
                      RouteNames.adminPostReview
                          .replaceFirst(':postId', post.id),
                    );
                    if (changed == true) {
                      await _reloadDashboard();
                    }
                  },
                ),
              ),
            );
          }),
        ],
      );
    }

    if (_selectedTab == 2) {
      final currentUserId = sl<AuthCubit>().currentUser?.id;
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          // Search bar
          TextField(
            onChanged: _filterUsers,
            decoration: InputDecoration(
              hintText: 'Search users by name, email, or ID...',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _userSearchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => _filterUsers(''),
                    )
                  : null,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Users Management${_filteredUsers.length != _allUsers.length ? ' (${_filteredUsers.length} results)' : ' (${_allUsers.length} total)'}',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppColors.textSecondaryLight,
            ),
          ),
          const SizedBox(height: 8),
          if (_filteredUsers.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  _userSearchQuery.isNotEmpty
                      ? 'No users match your search'
                      : 'No users found',
                  style: GoogleFonts.plusJakartaSans(fontSize: 12),
                ),
              ),
            ),
          ..._filteredUsers.map(
            (user) {
              final isSelf = user.id == currentUserId;
              return FutureBuilder<UserModel>(
                future: _hydrateUserProfile(user),
                builder: (context, snapshot) {
                  final hydratedUser = snapshot.data ?? user;
                  final profile = hydratedUser.profile;
                  final displayName = _bestUserLabel(
                    displayName: hydratedUser.displayName,
                    email: hydratedUser.email,
                    userId: hydratedUser.id,
                  );
                  final initials = displayName.isNotEmpty
                      ? displayName[0].toUpperCase()
                      : '?';
                  final hasPhoto =
                      (hydratedUser.photoUrl ?? '').trim().isNotEmpty;
                  final faculty = (profile?.faculty ?? '').trim();
                  final programme = (profile?.programName ?? '').trim();
                  final department = (profile?.department ?? '').trim();
                  final academicLabel = hydratedUser.isLecturer
                      ? (department.isNotEmpty
                          ? department
                          : (faculty.isNotEmpty ? faculty : 'No department'))
                      : [faculty, programme]
                          .where((part) => part.isNotEmpty)
                          .join(' • ');
                  final yearLabel = profile?.yearOfStudy == null
                      ? ''
                      : 'Year ${profile!.yearOfStudy}';

                  return Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: ListTile(
                      onTap: () {
                        context.push(
                          RouteNames.profile.replaceFirst(
                            ':userId',
                            Uri.encodeComponent(hydratedUser.id),
                          ),
                        );
                      },
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      leading: CircleAvatar(
                        radius: 22,
                        backgroundColor: AppColors.primaryTint10,
                        backgroundImage: hasPhoto
                            ? NetworkImage(hydratedUser.photoUrl!)
                            : null,
                        child: hasPhoto
                            ? null
                            : Text(
                                initials,
                                style: GoogleFonts.plusJakartaSans(
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.primary,
                                ),
                              ),
                      ),
                      title: Text(
                        displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              hydratedUser.email,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 11,
                                color: AppColors.textSecondaryLight,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              academicLabel.isNotEmpty
                                  ? academicLabel
                                  : 'No academic profile data',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 11,
                                color: AppColors.textSecondaryLight,
                              ),
                            ),
                            if (yearLabel.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                yearLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 11,
                                  color: AppColors.textSecondaryLight,
                                ),
                              ),
                            ],
                            const SizedBox(height: 4),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: AppColors.primaryTint10,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    hydratedUser.role.label,
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.primary,
                                    ),
                                  ),
                                ),
                                if (hydratedUser.isSuspended)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: AppColors.warning
                                          .withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      'Suspended',
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.warning,
                                      ),
                                    ),
                                  ),
                                if (hydratedUser.isBanned)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: AppColors.danger
                                          .withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      'Banned',
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.danger,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      trailing: PopupMenuButton<String>(
                        tooltip: 'User actions',
                        icon: const Icon(Icons.more_vert_rounded),
                        onSelected: (value) async {
                          switch (value) {
                            case 'projects':
                              await _showUserProjects(hydratedUser);
                              break;
                            case 'edit':
                              await context.push(
                                '${RouteNames.editProfile}?userId=${Uri.encodeComponent(hydratedUser.id)}',
                              );
                              break;
                            case 'suspend':
                              await _suspendUserById(
                                hydratedUser.id,
                                source: 'admin_dashboard_users',
                              );
                              break;
                            case 'ban':
                              await _banUserById(
                                hydratedUser.id,
                                source: 'admin_dashboard_users',
                              );
                              break;
                            case 'delete':
                              await _deleteUser(hydratedUser);
                              break;
                          }
                          _userProfileHydrationFutures.remove(hydratedUser.id);
                          if (value != 'projects' && value != 'delete') {
                            await _reloadDashboard();
                          }
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem<String>(
                            value: 'projects',
                            child: Text('View projects'),
                          ),
                          const PopupMenuItem<String>(
                            value: 'edit',
                            child: Text('Edit'),
                          ),
                          PopupMenuItem<String>(
                            value: 'suspend',
                            enabled: !isSelf,
                            child: const Text('Suspend'),
                          ),
                          PopupMenuItem<String>(
                            value: 'ban',
                            enabled: !isSelf,
                            child: const Text('Ban'),
                          ),
                          PopupMenuItem<String>(
                            value: 'delete',
                            enabled: !isSelf,
                            child: const Text('Delete'),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ],
      );
    }

    if (_selectedTab == 3) {
      return BlocProvider.value(
        value: _facultyManagementCubit,
        child: const FacultyManagementScreen(embedded: true),
      );
    }

    if (_selectedTab == 4) {
      return BlocProvider.value(
        value: _courseManagementCubit,
        child: const CourseManagementScreen(embedded: true),
      );
    }

    if (_selectedTab == 5) {
      return const _AdminRecommendationsTab();
    }

    if (_selectedTab == 6) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          Text(
            'System Monitoring',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppColors.textSecondaryLight,
            ),
          ),
          const SizedBox(height: 12),
          _summaryCardsWrap([
            _SummaryCard(
              icon: Icons.sync_rounded,
              iconColor: AppColors.primary,
              value: _syncPending.toString(),
              label: 'Sync Queue',
            ),
            _SummaryCard(
              icon: Icons.warning_amber_rounded,
              iconColor: AppColors.warning,
              value: _syncDeadLetters.toString(),
              label: 'Sync Failures',
            ),
            _SummaryCard(
              icon: Icons.query_stats_rounded,
              iconColor: AppColors.success,
              value: _weeklyActiveUsers.toString(),
              label: 'Active Users (7d)',
            ),
            _SummaryCard(
              icon: Icons.campaign_rounded,
              iconColor: AppColors.mustGold,
              value: _advertImpressions.toString(),
              label: 'Ad Impressions (30d)',
            ),
          ]),
          const SizedBox(height: 10),
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Weekly Reports Filed'),
            trailing: Text('$_weeklyReports'),
          ),
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Total Posts'),
            trailing: Text('$_totalPosts'),
          ),
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Total Users'),
            trailing: Text('$_totalUsers'),
          ),
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Advert Opens (30d)'),
            trailing: Text('$_advertOpens'),
          ),
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Advert CTR (30d)'),
            trailing: Text('${(_advertCtr * 100).toStringAsFixed(1)}%'),
          ),
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Advert Unique Viewers (30d)'),
            trailing: Text('$_advertUniqueViewers'),
          ),
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Top Advert Target Faculty'),
            trailing: Text(_advertTopFaculty ?? '-'),
          ),
        ],
      );
    }

    if (_selectedTab == 7) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _AdminSettingsCard(
            title: 'Appearance',
            icon: Icons.palette_outlined,
            child: BlocBuilder<ThemeCubit, ThemeMode>(
              builder: (context, mode) {
                return Column(
                  children: [
                    SwitchListTile.adaptive(
                      value: mode == ThemeMode.dark,
                      secondary: Icon(
                        mode == ThemeMode.dark
                            ? Icons.dark_mode_rounded
                            : Icons.light_mode_rounded,
                      ),
                      title: const Text('Dark theme'),
                      subtitle:
                          const Text('Improve contrast across admin tools'),
                      onChanged: (enabled) {
                        context.read<ThemeCubit>().setMode(
                              enabled ? ThemeMode.dark : ThemeMode.light,
                            );
                      },
                    ),
                    ListTile(
                      leading: Icon(
                        Icons.settings_suggest_outlined,
                        color: mode == ThemeMode.system
                            ? AppColors.primary
                            : AppColors.textSecondary(context),
                      ),
                      title: const Text('Use system theme'),
                      subtitle: const Text('Follow device appearance'),
                      trailing: mode == ThemeMode.system
                          ? const Icon(
                              Icons.check_circle_rounded,
                              color: AppColors.primary,
                            )
                          : null,
                      onTap: () {
                        context.read<ThemeCubit>().setMode(ThemeMode.system);
                      },
                    ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          _AdminSettingsCard(
            title: 'Navigation',
            icon: Icons.navigation_outlined,
            child: ListTile(
              leading: const Icon(Icons.home_outlined),
              title: const Text('Open Home Feed'),
              subtitle: const Text('Return to the shared student project feed'),
              onTap: () => context.go(RouteNames.home),
            ),
          ),
          const SizedBox(height: 12),
          ListTile(
            leading: const Icon(Icons.refresh_rounded),
            title: const Text('Reload dashboard data'),
            onTap: _reloadDashboard,
          ),
        ],
      );
    }

    if (_selectedTab == 13) {
      return const _AdminAppFeedbackTab();
    }

    if (_selectedTab == 14) {
      return const _AdminGroupsTab();
    }

    if (_selectedTab == 15) {
      return const ChatbotAnalyticsScreen();
    }

    if (_selectedTab == 8) {
      return const ResourceMonitoringScreen();
    }

    if (_selectedTab == 9) {
      return const SyncQueueDetailsScreen();
    }

    if (_selectedTab == 10) {
      return const UserBehaviorAnalyticsScreen();
    }

    if (_selectedTab == 11) {
      return const ModerationAnalyticsScreen();
    }

    if (_selectedTab == 12) {
      return const SyncConsistencyScreen();
    }

    return ListView(
      padding: EdgeInsets.only(bottom: _selected.isNotEmpty ? 156 : 24),
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Summary Overview',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSecondaryLight,
                ),
              ),
              const SizedBox(height: 10),
              _summaryCardsWrap([
                _SummaryCard(
                  icon: Icons.pending_actions_rounded,
                  iconColor: AppColors.warning,
                  value: _pendingReviews.toString(),
                  label: 'Pending Reviews',
                  onTap: () => _setSelectedTab(1),
                ),
                _SummaryCard(
                  icon: Icons.flag_rounded,
                  iconColor: AppColors.danger,
                  value: _flaggedPosts.toString(),
                  label: 'Flagged Posts',
                  onTap: () => _setSelectedTab(1),
                ),
                _SummaryCard(
                  icon: Icons.person_off_rounded,
                  iconColor: AppColors.primary,
                  value: _reportedUsers.toString(),
                  label: 'Reported Users',
                  onTap: () => _setSelectedTab(2),
                ),
              ]),
              const SizedBox(height: 18),
              Text(
                'Flagged Content',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSecondaryLight,
                ),
              ),
            ],
          ),
        ),
        ..._items.map(
          (item) => _FlaggedCard(
            item: item,
            onSelect: () => _toggleSelect(item.postId),
            onReview: () => _archiveFlaggedPost(item),
            onDelete: () => _deleteFlaggedPostCascade(item),
            onWarn: () => _warnAuthor(item),
            onSuspend: () => _suspendAuthor(item),
            onBan: () => _banAuthor(item),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasSelected = _selected.isNotEmpty;
    final isWide = MediaQuery.of(context).size.width >= 980;

    return Scaffold(
      backgroundColor: AppColors.background(context),
      drawer: isWide
          ? null
          : Drawer(
              child: _buildSidebar(),
            ),
      appBar: AppBar(
        backgroundColor: AppColors.surface(context),
        foregroundColor: AppColors.textPrimary(context),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        // ── Hamburger (left) ─────────────────────────────────────────────
        leading: isWide
            ? IconButton(
                tooltip: _isSidebarVisible ? 'Hide sidebar' : 'Show sidebar',
                icon: Icon(
                  _isSidebarVisible
                      ? Icons.menu_open_rounded
                      : Icons.menu_rounded,
                  color: AppColors.primary,
                ),
                onPressed: () =>
                    setState(() => _isSidebarVisible = !_isSidebarVisible),
              )
            : Builder(
                builder: (ctx) => IconButton(
                  icon: const Icon(Icons.menu_rounded),
                  onPressed: () => Scaffold.of(ctx).openDrawer(),
                ),
              ),
        title: Text(
          'Moderation Dashboard',
          style: GoogleFonts.plusJakartaSans(
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary(context),
          ),
        ),
        actions: [
          // ── Bell ────────────────────────────────────────────────────────
          Stack(
            alignment: Alignment.center,
            children: [
              IconButton(
                tooltip: 'Notifications',
                icon: const Icon(Icons.notifications_outlined),
                onPressed: () => unawaited(_openAdminNotifications()),
              ),
              if (_unreadNotifCount > 0)
                Positioned(
                  top: 8,
                  right: 6,
                  child: IgnorePointer(
                    child: Container(
                      constraints:
                          const BoxConstraints(minWidth: 16, minHeight: 16),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      decoration: BoxDecoration(
                        color: AppColors.danger,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        _unreadNotifCount > 99 ? '99+' : '$_unreadNotifCount',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 4),
          // ── Refresh ──────────────────────────────────────────────────────
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _reloadDashboard,
          ),
          const SizedBox(width: 10),
        ],
      ),
      body: Row(
        children: [
          if (isWide && _isSidebarVisible)
            SizedBox(
              width: 280,
              child: _buildSidebar(),
            ),
          Expanded(
            child: ColoredBox(
              color: AppColors.background(context),
              child: _buildTabBody(),
            ),
          ),
        ],
      ),
      bottomSheet: hasSelected && _selectedTab == 0
          ? SafeArea(
              top: false,
              minimum: const EdgeInsets.only(bottom: 12),
              child: _BulkActionBar(
                count: _selected.length,
                onApprove: () => _approveSelected(),
                onReject: () => _rejectSelected(),
                onBan: () => _banSelectedAuthors(),
                onDeselect: () {
                  setState(() {
                    for (final item in _items) {
                      item.isSelected = false;
                    }
                  });
                },
              ),
            )
          : null,
    );
  }
}

class _AdminSettingsCard extends StatelessWidget {
  const _AdminSettingsCard({
    required this.title,
    required this.icon,
    required this.child,
  });

  final String title;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface(context),
        borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
        border: Border.all(color: AppColors.border(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Row(
              children: [
                Icon(icon, size: 20, color: AppColors.primary),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary(context),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          child,
        ],
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String value;
  final String label;
  final VoidCallback? onTap;

  const _SummaryCard({
    required this.icon,
    required this.iconColor,
    required this.value,
    required this.label,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tappable = onTap != null;

    return MouseRegion(
      cursor: tappable ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
          child: Ink(
            decoration: BoxDecoration(
              color: Theme.of(context).cardColor,
              borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
              border: Border.all(
                color: tappable
                    ? iconColor.withValues(alpha: 0.30)
                    : AppColors.borderLight,
              ),
              boxShadow: tappable && !isDark
                  ? [
                      BoxShadow(
                        color: iconColor.withValues(alpha: 0.08),
                        blurRadius: 10,
                        offset: const Offset(0, 3),
                      ),
                    ]
                  : null,
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(7),
                        decoration: BoxDecoration(
                          color: iconColor.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(icon, color: iconColor, size: 18),
                      ),
                      const Spacer(),
                      if (tappable)
                        Icon(
                          Icons.arrow_forward_ios_rounded,
                          size: 11,
                          color: iconColor.withValues(alpha: 0.55),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    value,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: isDark
                          ? AppColors.textPrimaryDark
                          : AppColors.textPrimaryLight,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 11,
                      color: isDark
                          ? AppColors.textSecondaryDark
                          : AppColors.textSecondaryLight,
                    ),
                  ),
                  if (tappable) ...[
                    const SizedBox(height: 8),
                    Text(
                      'View all →',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: iconColor,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FlaggedCard extends StatelessWidget {
  final _FlaggedItem item;
  final VoidCallback onSelect;
  final VoidCallback onReview;
  final VoidCallback onDelete;
  final VoidCallback onWarn;
  final VoidCallback onSuspend;
  final VoidCallback onBan;

  const _FlaggedCard({
    required this.item,
    required this.onSelect,
    required this.onReview,
    required this.onDelete,
    required this.onWarn,
    required this.onSuspend,
    required this.onBan,
  });

  @override
  Widget build(BuildContext context) {
    final (riskLabel, riskBg, riskFg) = switch (item.risk) {
      _Risk.high => (
          'High Risk',
          const Color(0xFFFEF3C7),
          const Color(0xFFB45309)
        ),
      _Risk.medium => (
          'Medium',
          AppColors.surfaceLight,
          AppColors.textSecondaryLight
        ),
      _Risk.low => (
          'Low',
          AppColors.surfaceLight,
          AppColors.textSecondaryLight
        ),
    };

    final sourceLabel = item.isDeletionRequest ? 'Requested by' : 'Reported by';
    final countLabel = item.isDeletionRequest
        ? 'Author asked admin to permanently delete this project'
        : '${item.reportsCount} report${item.reportsCount == 1 ? '' : 's'}';

    final (violIcon, violLabel) = switch (item.violation) {
      _Violation.inappropriate => (
          Icons.warning_rounded,
          'Inappropriate Content'
        ),
      _Violation.suspicious => (
          Icons.error_outline_rounded,
          'Suspicious Activity'
        ),
      _Violation.spam => (Icons.block_rounded, 'Spam / Repeated Post'),
      _Violation.other => (Icons.help_outline_rounded, 'Other'),
    };

    return GestureDetector(
      onLongPress: onSelect,
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: item.isSelected
              ? AppColors.primaryTint10
              : Theme.of(context).cardColor,
          borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
          border: Border.all(
            color: item.isSelected ? AppColors.primary : AppColors.borderLight,
            width: item.isSelected ? 1.5 : 0.8,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '$sourceLabel: ${item.reportedBy}',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 11,
                          color: AppColors.textSecondaryLight,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        countLabel,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 11,
                          color: AppColors.warning,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: riskBg,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      riskLabel,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        color: riskFg,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      violIcon,
                      size: 16,
                      color: AppColors.textSecondaryLight,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        violLabel,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          color: AppColors.textSecondaryLight,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    TextButton(onPressed: onReview, child: const Text('Hide')),
                    TextButton(
                      onPressed: onDelete,
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.danger,
                      ),
                      child: const Text('Delete'),
                    ),
                    TextButton(onPressed: onWarn, child: const Text('Warn')),
                    TextButton(
                      onPressed: onSuspend,
                      child: const Text('Suspend'),
                    ),
                    TextButton(
                      onPressed: onBan,
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.danger,
                      ),
                      child: const Text('Ban'),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _BulkActionBar extends StatelessWidget {
  final int count;
  final VoidCallback onApprove;
  final VoidCallback onReject;
  final VoidCallback onBan;
  final VoidCallback onDeselect;

  const _BulkActionBar({
    required this.count,
    required this.onApprove,
    required this.onReject,
    required this.onBan,
    required this.onDeselect,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
        border: Border.all(color: AppColors.borderLight),
      ),
      child: Row(
        children: [
          Text(
            '$count selected',
            style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700),
          ),
          const Spacer(),
          TextButton(onPressed: onDeselect, child: const Text('Clear')),
          FilledButton(onPressed: onApprove, child: const Text('Approve')),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: onReject,
            style: FilledButton.styleFrom(backgroundColor: AppColors.warning),
            child: const Text('Reject'),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: onBan,
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            child: const Text('Ban'),
          ),
        ],
      ),
    );
  }
}

class _AdminAppFeedbackTab extends StatefulWidget {
  const _AdminAppFeedbackTab();

  @override
  State<_AdminAppFeedbackTab> createState() => _AdminAppFeedbackTabState();
}

class _AdminAppFeedbackTabState extends State<_AdminAppFeedbackTab> {
  late Future<_AdminFeedbackSummary> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_AdminFeedbackSummary> _load() async {
    final firestore = sl<FirestoreService>();
    final rows = await firestore.getRecentAppFeedback(limit: 120);

    final counts = <int, int>{1: 0, 2: 0, 3: 0, 4: 0, 5: 0};
    final comments = <Map<String, dynamic>>[];
    double sum = 0;
    var total = 0;

    for (final row in rows) {
      final stars = (row['stars'] as num?)?.toInt() ?? 0;
      if (stars < 1 || stars > 5) continue;

      total += 1;
      sum += stars;
      counts[stars] = (counts[stars] ?? 0) + 1;

      final comment = row['comment']?.toString().trim() ?? '';
      if (comment.isNotEmpty) {
        comments.add(row);
      }
    }

    return _AdminFeedbackSummary(
      average: total == 0 ? 0 : sum / total,
      total: total,
      counts: counts,
      comments: comments.take(60).toList(growable: false),
    );
  }

  String _nameForRow(Map<String, dynamic> row) {
    final userName = row['user_name']?.toString().trim() ?? '';
    if (userName.isNotEmpty) return userName;
    final email = row['user_email']?.toString().trim() ?? '';
    final local = email.split('@').first.trim();
    if (local.isNotEmpty) {
      return _titleCaseWords(local.replaceAll(RegExp(r'[_\-.]+'), ' '));
    }
    final userId = row['user_id']?.toString().trim() ?? '';
    if (userId.isEmpty) return 'Member';
    return userId.length > 8 ? '${userId.substring(0, 8)}…' : userId;
  }

  String _ago(Map<String, dynamic> row) {
    final raw = row['created_at']?.toString() ?? '';
    final at = DateTime.tryParse(raw)?.toLocal();
    if (at == null) return 'recent';
    final diff = DateTime.now().difference(at);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return '${at.day}/${at.month}/${at.year}';
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_AdminFeedbackSummary>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text('Failed to load app feedback: ${snap.error}'),
            ),
          );
        }

        final data = snap.data ?? const _AdminFeedbackSummary.empty();
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
          children: [
            Row(
              children: [
                Expanded(
                  child: _SummaryCard(
                    icon: Icons.star_rounded,
                    iconColor: AppColors.warning,
                    value: data.average.toStringAsFixed(2),
                    label: 'Avg App Rating',
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _SummaryCard(
                    icon: Icons.rate_review_rounded,
                    iconColor: AppColors.primary,
                    value: data.total.toString(),
                    label: 'Total Responses',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context).cardColor,
                borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
                border: Border.all(color: AppColors.borderLight),
              ),
              child: Column(
                children: [
                  for (var star = 5; star >= 1; star--)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 28,
                            child: Text(
                              '$star★',
                              style: GoogleFonts.plusJakartaSans(fontSize: 11),
                            ),
                          ),
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(999),
                              child: LinearProgressIndicator(
                                value: data.total == 0
                                    ? 0
                                    : (data.counts[star] ?? 0) / data.total,
                                minHeight: 7,
                                backgroundColor: AppColors.borderLight,
                                color: AppColors.primary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${data.counts[star] ?? 0}',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 11,
                              color: AppColors.textSecondaryLight,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  'Member Comments',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondaryLight,
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Refresh',
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  onPressed: () => setState(() => _future = _load()),
                ),
              ],
            ),
            if (data.comments.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    'No comments yet. Ratings are being collected.',
                    style: GoogleFonts.plusJakartaSans(fontSize: 12),
                  ),
                ),
              ),
            ...data.comments.map((row) {
              final stars = (row['stars'] as num?)?.toInt() ?? 0;
              final comment = row['comment']?.toString().trim() ?? '';
              final userRole = row['user_role']?.toString().trim() ?? 'member';
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).cardColor,
                  borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
                  border: Border.all(color: AppColors.borderLight),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _nameForRow(row),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _ago(row),
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 10,
                            color: AppColors.textSecondaryLight,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppColors.warning.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '$stars★',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: AppColors.warning,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppColors.primaryTint10,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            userRole,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (comment.isNotEmpty) ...[
                      const SizedBox(height: 7),
                      Text(
                        comment,
                        style: GoogleFonts.plusJakartaSans(fontSize: 12),
                      ),
                    ],
                  ],
                ),
              );
            }),
          ],
        );
      },
    );
  }
}

class _AdminFeedbackSummary {
  final double average;
  final int total;
  final Map<int, int> counts;
  final List<Map<String, dynamic>> comments;

  const _AdminFeedbackSummary({
    required this.average,
    required this.total,
    required this.counts,
    required this.comments,
  });

  const _AdminFeedbackSummary.empty()
      : average = 0,
        total = 0,
        counts = const {1: 0, 2: 0, 3: 0, 4: 0, 5: 0},
        comments = const [];
}

class _AdminGroupsTab extends StatefulWidget {
  const _AdminGroupsTab();

  @override
  State<_AdminGroupsTab> createState() => _AdminGroupsTabState();
}

class _AdminGroupsTabState extends State<_AdminGroupsTab> {
  late Future<List<GroupModel>> _future;
  final _groupDao = sl<GroupDao>();
  final _postDao = sl<PostDao>();
  final _syncQueue = sl<SyncQueueDao>();
  final _syncService = sl<SyncService>();

  @override
  void initState() {
    super.initState();
    _future = _groupDao.getAllGroups(includeDissolved: true, limit: 240);
  }

  Future<void> _refresh() async {
    setState(() {
      _future = _groupDao.getAllGroups(includeDissolved: true, limit: 240);
    });
  }

  Future<void> _dissolve(GroupModel group) async {
    await _groupDao.dissolveGroup(group.id);
    await _syncQueue.enqueue(
      operation: 'dissolve',
      entity: 'groups',
      entityId: group.id,
      payload: {'group_id': group.id},
    );
    await _syncService.processPendingSync();
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<GroupModel>>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError) {
          return Center(child: Text('Failed to load groups: ${snap.error}'));
        }

        final groups = snap.data ?? const <GroupModel>[];
        final active = groups.where((group) => !group.isDissolved).toList();
        final dissolved = groups.where((group) => group.isDissolved).toList();

        return FutureBuilder<List<PostModel>>(
          future: _postDao.getRecentGroupProjects(limit: 200),
          builder: (context, postsSnap) {
            final groupPosts = postsSnap.data ?? const <PostModel>[];
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _SummaryCard(
                        icon: Icons.groups_rounded,
                        iconColor: AppColors.primary,
                        value: active.length.toString(),
                        label: 'Active Groups',
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _SummaryCard(
                        icon: Icons.folder_copy_rounded,
                        iconColor: AppColors.success,
                        value: groupPosts.length.toString(),
                        label: 'Group Projects',
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _SummaryCard(
                        icon: Icons.archive_rounded,
                        iconColor: AppColors.warning,
                        value: dissolved.length.toString(),
                        label: 'Dissolved',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text(
                      'Groups Registry',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textSecondaryLight,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: _refresh,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                    ),
                  ],
                ),
                if (groups.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        'No groups created yet.',
                        style: GoogleFonts.plusJakartaSans(fontSize: 12),
                      ),
                    ),
                  ),
                ...groups.map(
                  (group) => Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      title: Text(
                        group.name,
                        style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      subtitle: Text(
                        '${group.memberCount} members • ${group.visiblePostCount} posts',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 11,
                          color: AppColors.textSecondaryLight,
                        ),
                      ),
                      trailing: group.isDissolved
                          ? Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color:
                                    AppColors.warning.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                'Dissolved',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.warning,
                                ),
                              ),
                            )
                          : TextButton.icon(
                              onPressed: () => _dissolve(group),
                              icon: const Icon(Icons.block_rounded, size: 16),
                              label: const Text('Dissolve'),
                            ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

// ── AI Recommendations tab ────────────────────────────────────────────────────

class _AdminRecommendationsTab extends StatefulWidget {
  const _AdminRecommendationsTab();

  @override
  State<_AdminRecommendationsTab> createState() =>
      _AdminRecommendationsTabState();
}

class _AdminRecommendationsTabState extends State<_AdminRecommendationsTab> {
  late Future<_RecSummary> _future;
  String? _filterAlgo;
  String? _filterTask;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_RecSummary> _load() async {
    final dao = sl<RecommendationLogDao>();
    final userDao = sl<UserDao>();
    final stats = await dao.getAlgorithmSummary();
    final total = await dao.getTotalCount();
    final unique = await dao.getDistinctUserIds();
    final recent = await dao.getRecentLogs(pageSize: 400);
    final topVolumes = await dao.getTopUsersByLogCount(limit: 8);
    final userNames = <String, String>{};

    for (final row in recent) {
      final userId = row['user_id'] as String?;
      if (userId == null || userId.isEmpty || userNames.containsKey(userId)) {
        continue;
      }
      final user = await userDao.getUserById(userId);
      final displayName = _bestUserLabel(
        displayName: user?.displayName,
        email: user?.email,
        userId: userId,
      );
      userNames[userId] = displayName;
    }

    for (final volume in topVolumes) {
      final userId = volume.userId;
      if (userNames.containsKey(userId)) continue;
      final user = await userDao.getUserById(userId);
      final displayName = _bestUserLabel(
        displayName: user?.displayName,
        email: user?.email,
        userId: userId,
      );
      userNames[userId] = displayName;
    }

    final taskBreakdown = _buildTaskBreakdown(recent);
    final memberComparisons = _buildMemberComparisons(recent);
    final reasonWeights = _buildReasonWeights(recent);
    final avgLogsPerUser =
        unique.isEmpty ? 0.0 : (total.toDouble() / unique.length);

    return _RecSummary(
      stats: stats,
      total: total,
      uniqueUsers: unique.length,
      recent: recent,
      userNames: userNames,
      topVolumes: topVolumes,
      taskBreakdown: taskBreakdown,
      memberComparisons: memberComparisons,
      reasonWeights: reasonWeights,
      avgLogsPerUser: avgLogsPerUser,
      projectedLogsFor100Members: (avgLogsPerUser * 100).round(),
    );
  }

  List<_TaskAlgorithmMetric> _buildTaskBreakdown(
    List<Map<String, dynamic>> rows,
  ) {
    final buckets = <String, _TaskAlgorithmAccumulator>{};
    for (final row in rows) {
      final task = _taskBucketFromRecRow(row);
      final algorithm = (row['algorithm'] as String? ?? 'unknown').trim();
      final key = '$task|$algorithm';
      final score = (row['score'] as num?)?.toDouble() ?? 0.0;
      final interacted = (row['was_interacted'] as int? ?? 0) == 1;

      final item = buckets.putIfAbsent(key, () {
        return _TaskAlgorithmAccumulator(task: task, algorithm: algorithm);
      });
      item.shown += 1;
      item.scoreTotal += score;
      if (interacted) item.interacted += 1;
    }

    final metrics = buckets.values
        .map(
          (item) => _TaskAlgorithmMetric(
            task: item.task,
            algorithm: item.algorithm,
            shown: item.shown,
            interacted: item.interacted,
            avgScore: item.shown == 0 ? 0 : item.scoreTotal / item.shown,
          ),
        )
        .toList();

    metrics.sort((a, b) {
      final taskCompare = a.task.compareTo(b.task);
      if (taskCompare != 0) return taskCompare;
      return b.shown.compareTo(a.shown);
    });
    return metrics;
  }

  List<_MemberTaskDecision> _buildMemberComparisons(
    List<Map<String, dynamic>> rows,
  ) {
    final local = <String, _AlgoAccumulator>{};
    final hybrid = <String, _AlgoAccumulator>{};

    for (final row in rows) {
      final algo = (row['algorithm'] as String? ?? '').trim().toLowerCase();
      if (algo != 'local' && algo != 'hybrid') continue;

      final userId = (row['user_id'] as String? ?? '').trim();
      if (userId.isEmpty) continue;
      final task = _taskBucketFromRecRow(row);
      final key = '$userId|$task';

      final score = (row['score'] as num?)?.toDouble() ?? 0.0;
      final interacted = (row['was_interacted'] as int? ?? 0) == 1;
      final target = algo == 'local' ? local : hybrid;

      final bucket = target.putIfAbsent(key, _AlgoAccumulator.new);
      bucket.count += 1;
      bucket.scoreTotal += score;
      if (interacted) bucket.interacted += 1;
    }

    final allKeys = <String>{...local.keys, ...hybrid.keys};
    final decisions = <_MemberTaskDecision>[];

    for (final key in allKeys) {
      final parts = key.split('|');
      if (parts.length != 2) continue;
      final userId = parts.first;
      final task = parts.last;

      final localItem = local[key] ?? _AlgoAccumulator();
      final hybridItem = hybrid[key] ?? _AlgoAccumulator();
      if (localItem.count == 0 && hybridItem.count == 0) continue;

      final localAvg =
          localItem.count == 0 ? 0.0 : localItem.scoreTotal / localItem.count;
      final hybridAvg = hybridItem.count == 0
          ? 0.0
          : hybridItem.scoreTotal / hybridItem.count;
      final chosen =
          _chooseAlgorithm(localItem, hybridItem, localAvg, hybridAvg);

      decisions.add(
        _MemberTaskDecision(
          userId: userId,
          task: task,
          localCount: localItem.count,
          hybridCount: hybridItem.count,
          localAvgScore: localAvg,
          hybridAvgScore: hybridAvg,
          selectedAlgorithm: chosen,
          scoreGap: (hybridAvg - localAvg).abs(),
        ),
      );
    }

    decisions.sort((a, b) {
      final usesCompare = b.totalLogs.compareTo(a.totalLogs);
      if (usesCompare != 0) return usesCompare;
      return b.scoreGap.compareTo(a.scoreGap);
    });
    return decisions;
  }

  String _chooseAlgorithm(
    _AlgoAccumulator local,
    _AlgoAccumulator hybrid,
    double localAvg,
    double hybridAvg,
  ) {
    if (hybrid.count == 0 && local.count > 0) return 'local';
    if (local.count == 0 && hybrid.count > 0) return 'hybrid';

    final localInteraction =
        local.count == 0 ? 0.0 : local.interacted / local.count;
    final hybridInteraction =
        hybrid.count == 0 ? 0.0 : hybrid.interacted / hybrid.count;
    final localComposite = localAvg + (localInteraction * 0.10);
    final hybridComposite = hybridAvg + (hybridInteraction * 0.10);
    return hybridComposite >= localComposite ? 'hybrid' : 'local';
  }

  List<_ReasonWeightMetric> _buildReasonWeights(
    List<Map<String, dynamic>> rows,
  ) {
    final acc = <String, _ReasonAccumulator>{};
    final totalsByTask = <String, int>{};

    for (final row in rows) {
      final algorithm =
          (row['algorithm'] as String? ?? '').trim().toLowerCase();
      if (algorithm != 'local' && algorithm != 'hybrid') continue;

      final task = _taskBucketFromRecRow(row);
      final score = (row['score'] as num?)?.toDouble() ?? 0.0;
      final interacted = (row['was_interacted'] as int? ?? 0) == 1;
      final reasons = _parseReasons(row['reasons']);
      if (reasons.isEmpty) continue;

      for (final reason in reasons) {
        final reasonKey = reason.trim();
        if (reasonKey.isEmpty) continue;
        final key = '$task|$reasonKey';
        final item = acc.putIfAbsent(
          key,
          () => _ReasonAccumulator(task: task, reason: reasonKey),
        );
        item.count += 1;
        item.scoreTotal += score;
        if (interacted) item.interacted += 1;
        totalsByTask[task] = (totalsByTask[task] ?? 0) + 1;
      }
    }

    final metrics = acc.values.map((item) {
      final taskTotal = totalsByTask[item.task] ?? 1;
      final frequencyShare = item.count / taskTotal;
      final avgScore = item.count == 0 ? 0.0 : item.scoreTotal / item.count;
      final interactionRate =
          item.count == 0 ? 0.0 : item.interacted / item.count;
      final weight = (frequencyShare * 0.60) +
          (avgScore * 0.30) +
          (interactionRate * 0.10);

      return _ReasonWeightMetric(
        task: item.task,
        reason: item.reason,
        count: item.count,
        avgScore: avgScore,
        interactionRate: interactionRate,
        weight: weight,
      );
    }).toList();

    metrics.sort((a, b) => b.weight.compareTo(a.weight));
    return metrics.take(12).toList();
  }

  List<String> _parseReasons(dynamic raw) {
    if (raw == null) return const [];
    if (raw is List) {
      return raw
          .map((e) => e.toString())
          .where((e) => e.trim().isNotEmpty)
          .toList();
    }
    final text = raw.toString().trim();
    if (text.isEmpty) return const [];
    try {
      final decoded = jsonDecode(text);
      if (decoded is List) {
        return decoded
            .map((e) => e.toString())
            .where((e) => e.trim().isNotEmpty)
            .toList();
      }
    } catch (_) {
      // Ignore malformed JSON and fall back to comma split.
    }
    return text
        .replaceAll('[', '')
        .replaceAll(']', '')
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_RecSummary>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const SizedBox(
            height: 300,
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (snap.hasError) {
          return Padding(
            padding: const EdgeInsets.all(32),
            child: Center(child: Text(snap.error.toString())),
          );
        }
        final data = snap.data!;
        return ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            // ── Header metrics row ──────────────────────────────────────────
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(
                'Recommendation Analytics',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSecondaryLight,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: _SummaryCard(
                      icon: Icons.auto_graph_rounded,
                      iconColor: AppColors.primary,
                      value: data.total.toString(),
                      label: 'Total Logged',
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _SummaryCard(
                      icon: Icons.people_alt_rounded,
                      iconColor: AppColors.success,
                      value: data.uniqueUsers.toString(),
                      label: 'Unique Users',
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _SummaryCard(
                      icon: Icons.touch_app_rounded,
                      iconColor: AppColors.warning,
                      value: data.stats.isEmpty
                          ? '–'
                          : '${(data.stats.map((s) => s.interactionRate).reduce((a, b) => a + b) / data.stats.length * 100).round()}%',
                      label: 'Avg Interaction',
                    ),
                  ),
                ],
              ),
            ),

            // ── Per-algorithm bars ──────────────────────────────────────────
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(
                'Algorithms',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSecondaryLight,
                ),
              ),
            ),
            ...data.stats.map((s) => _AlgoStatCard(stat: s)),

            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: Text(
                'Scale Watch',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSecondaryLight,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: _SummaryCard(
                      icon: Icons.analytics_rounded,
                      iconColor: AppColors.primary,
                      value: data.avgLogsPerUser.toStringAsFixed(1),
                      label: 'Avg logs/member',
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _SummaryCard(
                      icon: Icons.groups_rounded,
                      iconColor: AppColors.roleLecturer,
                      value: data.projectedLogsFor100Members.toString(),
                      label: 'Projected @100 members',
                    ),
                  ),
                ],
              ),
            ),
            if (data.topVolumes.isNotEmpty)
              Container(
                margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).cardColor,
                  borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
                  border: Border.all(color: AppColors.borderLight),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'High-volume members',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    ...data.topVolumes.take(5).map((item) {
                      final label = data.userNames[item.userId] ?? item.userId;
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style:
                                    GoogleFonts.plusJakartaSans(fontSize: 11),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color:
                                    AppColors.warning.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '${item.total} logs',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.warning,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                ),
              ),

            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Text(
                'AI vs Local by Member and Task',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSecondaryLight,
                ),
              ),
            ),
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  _RecentFilterChip(
                    label: 'All tasks',
                    selected: _filterTask == null,
                    onTap: () => setState(() => _filterTask = null),
                  ),
                  for (final task in [
                    'projects',
                    'opportunities',
                    'streaming',
                    'members'
                  ])
                    _RecentFilterChip(
                      label: _taskBucketLabel(task),
                      selected: _filterTask == task,
                      onTap: () => setState(() => _filterTask = task),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            ...data.memberComparisons
                .where(
                    (item) => _filterTask == null || item.task == _filterTask)
                .take(30)
                .map(
                  (item) => _MemberAlgoComparisonCard(
                    item: item,
                    userName: data.userNames[item.userId],
                  ),
                ),

            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Text(
                'Signal Weights (Transparent Formula)',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSecondaryLight,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'weight = 0.60 × frequencyShare + 0.30 × averageScore + 0.10 × interactionRate',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 10,
                  color: AppColors.textSecondaryLight,
                ),
              ),
            ),
            ...data.reasonWeights.map((item) => _ReasonWeightCard(item: item)),

            // ── Filter & recent log table ───────────────────────────────────
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Row(
                children: [
                  Text(
                    'Recent Logs',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textSecondaryLight,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    tooltip: 'Refresh',
                    onPressed: () => setState(() => _future = _load()),
                  ),
                ],
              ),
            ),

            // Algorithm filter chips
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  _RecentFilterChip(
                    label: 'All',
                    selected: _filterAlgo == null,
                    onTap: () => setState(() => _filterAlgo = null),
                  ),
                  for (final algo in [
                    'local',
                    'hybrid',
                    'applicant',
                    'collaborator'
                  ])
                    _RecentFilterChip(
                      label: algo,
                      selected: _filterAlgo == algo,
                      onTap: () => setState(() => _filterAlgo = algo),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),

            // Table header
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                children: [
                  Expanded(flex: 3, child: _TableHeader('User')),
                  Expanded(flex: 2, child: _TableHeader('Task')),
                  Expanded(flex: 2, child: _TableHeader('Algorithm')),
                  Expanded(flex: 2, child: _TableHeader('Score')),
                  Expanded(flex: 1, child: _TableHeader('✓')),
                ],
              ),
            ),
            const Divider(height: 1),

            ...data.recent
                .where((r) {
                  if (_filterAlgo == null) return true;
                  return (r['algorithm'] as String?) == _filterAlgo;
                })
                .take(80)
                .map(
                  (r) => _RecentLogRow(
                    row: r,
                    userName: data.userNames[r['user_id'] as String? ?? ''],
                  ),
                ),

            const SizedBox(height: 32),
          ],
        );
      },
    );
  }
}

class _RecSummary {
  final List<AlgorithmStats> stats;
  final int total;
  final int uniqueUsers;
  final List<Map<String, dynamic>> recent;
  final Map<String, String> userNames;
  final List<UserLogVolume> topVolumes;
  final List<_TaskAlgorithmMetric> taskBreakdown;
  final List<_MemberTaskDecision> memberComparisons;
  final List<_ReasonWeightMetric> reasonWeights;
  final double? _avgLogsPerUser;
  final int? _projectedLogsFor100Members;

  double get avgLogsPerUser => _avgLogsPerUser ?? 0.0;
  int get projectedLogsFor100Members => _projectedLogsFor100Members ?? 0;

  const _RecSummary({
    required this.stats,
    required this.total,
    required this.uniqueUsers,
    required this.recent,
    required this.userNames,
    required this.topVolumes,
    required this.taskBreakdown,
    required this.memberComparisons,
    required this.reasonWeights,
    double? avgLogsPerUser,
    int? projectedLogsFor100Members,
  })  : _avgLogsPerUser = avgLogsPerUser,
        _projectedLogsFor100Members = projectedLogsFor100Members;
}

class _TaskAlgorithmMetric {
  final String task;
  final String algorithm;
  final int shown;
  final int interacted;
  final double avgScore;

  const _TaskAlgorithmMetric({
    required this.task,
    required this.algorithm,
    required this.shown,
    required this.interacted,
    required this.avgScore,
  });
}

class _TaskAlgorithmAccumulator {
  final String task;
  final String algorithm;
  int shown = 0;
  int interacted = 0;
  double scoreTotal = 0;

  _TaskAlgorithmAccumulator({
    required this.task,
    required this.algorithm,
  });
}

class _AlgoAccumulator {
  int count = 0;
  int interacted = 0;
  double scoreTotal = 0;
}

class _MemberTaskDecision {
  final String userId;
  final String task;
  final int localCount;
  final int hybridCount;
  final double localAvgScore;
  final double hybridAvgScore;
  final String selectedAlgorithm;
  final double scoreGap;

  const _MemberTaskDecision({
    required this.userId,
    required this.task,
    required this.localCount,
    required this.hybridCount,
    required this.localAvgScore,
    required this.hybridAvgScore,
    required this.selectedAlgorithm,
    required this.scoreGap,
  });

  int get totalLogs => localCount + hybridCount;
}

class _ReasonAccumulator {
  final String task;
  final String reason;
  int count = 0;
  int interacted = 0;
  double scoreTotal = 0;

  _ReasonAccumulator({required this.task, required this.reason});
}

class _ReasonWeightMetric {
  final String task;
  final String reason;
  final int count;
  final double avgScore;
  final double interactionRate;
  final double weight;

  const _ReasonWeightMetric({
    required this.task,
    required this.reason,
    required this.count,
    required this.avgScore,
    required this.interactionRate,
    required this.weight,
  });
}

class _AlgoStatCard extends StatelessWidget {
  final AlgorithmStats stat;

  const _AlgoStatCard({required this.stat});

  Color get _color => switch (stat.algorithm) {
        'hybrid' => AppColors.primary,
        'local' => AppColors.success,
        'applicant' => AppColors.roleLecturer,
        _ => AppColors.warning,
      };

  @override
  Widget build(BuildContext context) {
    final rate = stat.interactionRate;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
        border: Border.all(color: AppColors.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: _color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  stat.algorithm,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: _color,
                  ),
                ),
              ),
              const Spacer(),
              Flexible(
                child: Text(
                  '${stat.total} shown · ${stat.interacted} clicked',
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    color: AppColors.textSecondaryLight,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${(rate * 100).toStringAsFixed(1)}%',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: _color,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: rate,
              backgroundColor: _color.withValues(alpha: 0.12),
              color: _color,
              minHeight: 6,
            ),
          ),
        ],
      ),
    );
  }
}

class _MemberAlgoComparisonCard extends StatelessWidget {
  final _MemberTaskDecision item;
  final String? userName;

  const _MemberAlgoComparisonCard({required this.item, this.userName});

  @override
  Widget build(BuildContext context) {
    final userLabel =
        _bestUserLabel(displayName: userName, userId: item.userId);
    final pickedColor = item.selectedAlgorithm == 'hybrid'
        ? AppColors.primary
        : AppColors.success;

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
        border: Border.all(color: AppColors.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  userLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: pickedColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  'Pick: ${item.selectedAlgorithm}',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: pickedColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Task: ${_taskBucketLabel(item.task)} · Logs: ${item.totalLogs}',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 10,
              color: AppColors.textSecondaryLight,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Local ${item.localCount} · ${(item.localAvgScore * 100).toStringAsFixed(1)}%',
                  style: GoogleFonts.plusJakartaSans(fontSize: 11),
                ),
              ),
              Expanded(
                child: Text(
                  'Hybrid ${item.hybridCount} · ${(item.hybridAvgScore * 100).toStringAsFixed(1)}%',
                  style: GoogleFonts.plusJakartaSans(fontSize: 11),
                  textAlign: TextAlign.right,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ReasonWeightCard extends StatelessWidget {
  final _ReasonWeightMetric item;

  const _ReasonWeightCard({required this.item});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
        border: Border.all(color: AppColors.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  item.reason,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                (item.weight * 100).toStringAsFixed(1),
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${_taskBucketLabel(item.task)} · freq ${item.count} · avg ${(item.avgScore * 100).toStringAsFixed(1)}% · interact ${(item.interactionRate * 100).toStringAsFixed(1)}%',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 10,
              color: AppColors.textSecondaryLight,
            ),
          ),
        ],
      ),
    );
  }
}

class _RecentFilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _RecentFilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(right: 6),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.primary
              : AppColors.primary.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected
                ? AppColors.primary
                : AppColors.primary.withValues(alpha: 0.2),
          ),
        ),
        child: Text(
          label,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : AppColors.primary,
          ),
        ),
      ),
    );
  }
}

class _TableHeader extends StatelessWidget {
  final String text;
  const _TableHeader(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: GoogleFonts.plusJakartaSans(
        fontSize: 10,
        fontWeight: FontWeight.w700,
        color: AppColors.textSecondaryLight,
      ),
    );
  }
}

class _RecentLogRow extends StatelessWidget {
  final Map<String, dynamic> row;
  final String? userName;

  const _RecentLogRow({required this.row, this.userName});

  @override
  Widget build(BuildContext context) {
    final rawUserId = row['user_id'] as String? ?? '';
    final userLabel = _bestUserLabel(
      displayName: userName,
      userId: rawUserId,
    );
    final task = _taskBucketFromRecRow(row);
    final algo = row['algorithm'] as String? ?? '?';
    final score = (row['score'] as num?)?.toDouble() ?? 0.0;
    final interacted = (row['was_interacted'] as int? ?? 0) == 1;

    final algoColor = switch (algo) {
      'hybrid' => AppColors.primary,
      'local' => AppColors.success,
      'applicant' => AppColors.roleLecturer,
      _ => AppColors.warning,
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
      decoration: const BoxDecoration(
        border: Border(
            bottom: BorderSide(color: AppColors.borderLight, width: 0.5)),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Text(
              userLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11,
                color: AppColors.textSecondaryLight,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              _taskBucketLabel(task),
              style: GoogleFonts.plusJakartaSans(
                fontSize: 10,
                color: AppColors.textSecondaryLight,
              ),
            ),
          ),
          Expanded(
            flex: 2,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: algoColor.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                algo,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: algoColor,
                ),
              ),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              '${(score * 100).round()}%',
              style: GoogleFonts.plusJakartaSans(fontSize: 11),
            ),
          ),
          Expanded(
            flex: 1,
            child: Icon(
              interacted
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked,
              size: 14,
              color: interacted ? AppColors.success : AppColors.borderLight,
            ),
          ),
        ],
      ),
    );
  }
}
