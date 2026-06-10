// lib/features/feed/screens/author_portfolio_screen.dart
//
// MUST StarTrack — Author Portfolio Screen
//
// Read-only view of another user's profile and all their projects.
// Accessed from the feed's "View Details" action on any post.
//
// Layout:
//   • Profile header: avatar, display name, role badge, faculty/program,
//     bio, skills chips, stats row (posts, followers, following, collabs),
//     Follow & Message buttons.
//   • Projects list: each project as a tappable card showing thumbnail,
//     title, description, skills, and engagement stats.
//   • Tapping a project card opens the existing ProjectDetailScreen.

import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:timeago/timeago.dart' as timeago;
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';
import 'package:video_player/video_player.dart';
import 'dart:async';
import 'dart:io';

import '../../../core/constants/app_colors.dart';
import '../../../core/di/injection_container.dart';
import '../../../core/router/route_guards.dart';
import '../../../core/router/route_names.dart';
import '../../../core/utils/media_path_utils.dart';
import '../../../data/local/dao/activity_log_dao.dart';
import '../../../data/local/dao/post_dao.dart';
import '../../../data/local/dao/sync_queue_dao.dart';
import '../../../data/local/dao/user_dao.dart';
import '../../../data/local/database_helper.dart';
import '../../../data/local/schema/database_schema.dart';
import '../../../data/models/post_model.dart';
import '../../../data/models/user_model.dart';
import '../../../data/remote/firestore_service.dart';
import '../../../features/auth/bloc/auth_cubit.dart';
import '../../../features/shared/screens/offline_video_player_screen.dart';

String _displaySkillOrTag(String value) => value.replaceAll('_', ' ');

class AuthorPortfolioScreen extends StatefulWidget {
  final String authorId;
  const AuthorPortfolioScreen({super.key, required this.authorId});

  @override
  State<AuthorPortfolioScreen> createState() => _AuthorPortfolioScreenState();
}

class _AuthorPortfolioScreenState extends State<AuthorPortfolioScreen> {
  UserModel? _user;
  List<PostModel> _posts = const [];
  int _postCount = 0;
  int _followersCount = 0;
  int _followingCount = 0;
  int _collabsCount = 0;
  bool _loading = true;
  String? _error;

  bool _isFollowing = false;
  bool _followLoading = false;

  final _userDao = UserDao();
  final _postDao = PostDao();
  final _syncQueue = SyncQueueDao();
  final _uuid = const Uuid();

  String? get _currentUserId =>
      sl<AuthCubit>().currentUser?.id ?? FirebaseAuth.instance.currentUser?.uid;

  String get _currentUserName =>
      sl<AuthCubit>().currentUser?.displayName ??
      sl<AuthCubit>().currentUser?.email ??
      'Someone';

  // ── Lifecycle ──────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      // 1. Load fresher user data first, fallback to local cache when offline.
      UserModel? user = await sl<FirestoreService>().getUser(widget.authorId);
      user ??= await _userDao.getUserById(widget.authorId);

      // 2. Load their posts
      final posts = await _postDao.getPostsByAuthor(
        widget.authorId,
        pageSize: 100,
      );

      // 2.5 Compute reliable counters from local tables.
      final localStats = await _loadLocalStats();
      final profile = user?.profile;
      final postCount = _bestCount(
        preferred: profile?.totalPosts,
        fallbacks: [localStats.posts, posts.length],
      );
      final followersCount = _bestCount(
        preferred: profile?.totalFollowers,
        fallbacks: [localStats.followers],
      );
      final followingCount = _bestCount(
        preferred: profile?.totalFollowing,
        fallbacks: [localStats.following],
      );
      final collabsCount = _bestCount(
        preferred: profile?.totalCollabs,
        fallbacks: [localStats.collabs],
      );

      // 3. Check follow status
      bool isFollowing = false;
      final uid = _currentUserId;
      if (uid != null && user != null) {
        final db = await DatabaseHelper.instance.database;
        final rows = await db.query(
          DatabaseSchema.tableFollows,
          columns: ['id'],
          where: 'follower_id = ? AND followee_id = ?',
          whereArgs: [uid, widget.authorId],
          limit: 1,
        );
        isFollowing = rows.isNotEmpty;
      }

      if (mounted) {
        setState(() {
          _user = user;
          _posts = posts;
          _postCount = postCount;
          _followersCount = followersCount;
          _followingCount = followingCount;
          _collabsCount = collabsCount;
          _isFollowing = isFollowing;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Failed to load profile. Please try again.';
          _loading = false;
        });
      }
    }
  }

  Future<_LocalPortfolioStats> _loadLocalStats() async {
    final db = await DatabaseHelper.instance.database;

    final postsRes = await db.rawQuery(
      'SELECT COUNT(*) AS count FROM ${DatabaseSchema.tablePosts} WHERE author_id = ?',
      [widget.authorId],
    );
    final followersRes = await db.rawQuery(
      'SELECT COUNT(*) AS count FROM ${DatabaseSchema.tableFollows} WHERE followee_id = ?',
      [widget.authorId],
    );
    final followingRes = await db.rawQuery(
      'SELECT COUNT(*) AS count FROM ${DatabaseSchema.tableFollows} WHERE follower_id = ?',
      [widget.authorId],
    );
    final collabsRes = await db.rawQuery(
      '''
      SELECT COUNT(*) AS count
      FROM ${DatabaseSchema.tableCollabRequests}
      WHERE (sender_id = ? OR receiver_id = ?)
        AND LOWER(COALESCE(status, '')) IN ('accepted', 'completed')
      ''',
      [widget.authorId, widget.authorId],
    );

    return _LocalPortfolioStats(
      posts: _readCount(postsRes),
      followers: _readCount(followersRes),
      following: _readCount(followingRes),
      collabs: _readCount(collabsRes),
    );
  }

  int _bestCount({int? preferred, required List<int> fallbacks}) {
    var best = preferred ?? 0;
    for (final value in fallbacks) {
      if (value > best) best = value;
    }
    return best;
  }

  int _readCount(List<Map<String, Object?>> rows) {
    if (rows.isEmpty) return 0;
    final value = rows.first['count'];
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '0') ?? 0;
  }

  // ── Follow / Unfollow ──────────────────────────────────────────────────────

  Future<void> _toggleFollow() async {
    final uid = _currentUserId;
    if (uid == null || _followLoading || uid == widget.authorId) return;

    setState(() => _followLoading = true);
    try {
      final db = await DatabaseHelper.instance.database;
      final existing = await db.query(
        DatabaseSchema.tableFollows,
        columns: ['id'],
        where: 'follower_id = ? AND followee_id = ?',
        whereArgs: [uid, widget.authorId],
        limit: 1,
      );

      if (existing.isEmpty) {
        await db.insert(DatabaseSchema.tableFollows, {
          'id': _uuid.v4(),
          'follower_id': uid,
          'followee_id': widget.authorId,
          'created_at': DateTime.now().millisecondsSinceEpoch.toString(),
          'sync_status': 0,
        });
        await _syncQueue.enqueue(
          operation: 'create',
          entity: 'follows',
          entityId: '${uid}_${widget.authorId}',
          payload: {
            'follower_id': uid,
            'following_id': widget.authorId,
            'follower_name': _currentUserName,
          },
        );
        await sl<ActivityLogDao>().logAction(
          userId: uid,
          action: 'follow_user',
          entityType: DatabaseSchema.tableUsers,
          entityId: widget.authorId,
        );
        if (mounted) {
          setState(() {
            _isFollowing = true;
            _followersCount += 1;
          });
        }
      } else {
        await db.delete(
          DatabaseSchema.tableFollows,
          where: 'follower_id = ? AND followee_id = ?',
          whereArgs: [uid, widget.authorId],
        );
        await _syncQueue.enqueue(
          operation: 'delete',
          entity: 'follows',
          entityId: '${uid}_${widget.authorId}',
          payload: {'follower_id': uid, 'following_id': widget.authorId},
        );
        if (mounted) {
          setState(() {
            _isFollowing = false;
            _followersCount = (_followersCount - 1).clamp(0, 1 << 30).toInt();
          });
        }
      }
    } finally {
      if (mounted) setState(() => _followLoading = false);
    }
  }

  // ── Post media navigation ──────────────────────────────────────────────────

  void _openPost(BuildContext context, PostModel post) {
    final mediaUrl = post.mediaUrls.isNotEmpty
        ? post.mediaUrls.first
        : post.youtubeUrl?.trim();
    if (mediaUrl == null) return;

    final isVideo = _isPortfolioVideoUrl(mediaUrl);

    if (isVideo) {
      if (_isExternalPortfolioWebVideo(mediaUrl)) {
        final uri = Uri.tryParse(mediaUrl);
        if (uri != null) {
          unawaited(launchUrl(uri, mode: LaunchMode.externalApplication));
        }
        return;
      }
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => OfflineVideoPlayerScreen(
            source: mediaUrl,
            title: post.title,
          ),
        ),
      );
    } else {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => _FullscreenImageView(
            url: mediaUrl,
            title: post.title,
          ),
        ),
      );
    }
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        flexibleSpace: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? [
                      const Color(0xFF0B1222).withValues(alpha: 0.94),
                      const Color(0xFF061845).withValues(alpha: 0.94),
                    ]
                  : [
                      const Color(0xFFEEF4FF).withValues(alpha: 0.97),
                      const Color(0xFFE0EAFF).withValues(alpha: 0.97),
                    ],
            ),
            border: Border(
              bottom: BorderSide(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.06)
                    : AppColors.primary.withValues(alpha: 0.10),
              ),
            ),
          ),
        ),
        leading: IconButton(
          icon: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : AppColors.primary.withValues(alpha: 0.09),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              Icons.arrow_back_ios_new_rounded,
              size: 17,
              color: isDark ? Colors.white : AppColors.primary,
            ),
          ),
          onPressed: () => context.pop(),
        ),
        title: Text(
          'Portfolio',
          style: GoogleFonts.spaceGrotesk(
            fontWeight: FontWeight.w700,
            fontSize: 18,
            letterSpacing: -0.3,
            color:
                isDark ? AppColors.textPrimaryDark : AppColors.textPrimaryLight,
          ),
        ),
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: isDark
                ? const [Color(0xFF0B1222), Color(0xFF111D36)]
                : const [Color(0xFFF8FBFF), Color(0xFFECF3FF)],
          ),
        ),
        child: Stack(
          children: [
            const Positioned(
              top: -80,
              right: -70,
              child: _GlowBlob(size: 220, color: Color(0x332563EB)),
            ),
            const Positioned(
              bottom: -90,
              left: -85,
              child: _GlowBlob(size: 260, color: Color(0x221152D4)),
            ),
            _loading
                ? _buildSkeleton()
                : _error != null
                    ? _buildError()
                    : RefreshIndicator(
                        onRefresh: _load,
                        color: AppColors.primary,
                        child: CustomScrollView(
                          slivers: [
                            SliverToBoxAdapter(
                              child: SizedBox(
                                height: MediaQuery.of(context).padding.top +
                                    kToolbarHeight +
                                    8,
                              ),
                            ),
                            SliverToBoxAdapter(
                                child: _buildProfileHeader(context, isDark)),
                            const SliverToBoxAdapter(
                                child: SizedBox(height: 8)),
                            _buildProjectsHeader(context),
                            _posts.isEmpty
                                ? SliverToBoxAdapter(
                                    child: _buildEmptyProjects(context))
                                : SliverList(
                                    delegate: SliverChildBuilderDelegate(
                                      (ctx, i) => _ProjectCard(
                                        post: _posts[i],
                                        onTap: () =>
                                            _openPost(context, _posts[i]),
                                      ),
                                      childCount: _posts.length,
                                    ),
                                  ),
                            const SliverToBoxAdapter(
                                child: SizedBox(height: 96)),
                          ],
                        ),
                      ),
          ],
        ),
      ),
    );
  }

  // ── Profile Header ─────────────────────────────────────────────────────────

  Widget _buildProfileHeader(BuildContext context, bool isDark) {
    final user = _user!;
    final profile = user.profile;
    final isOwnProfile = _currentUserId == user.id;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
      child: Column(
        children: [
          // ── Gradient hero card ───────────────────────────────────────────
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: isDark
                    ? [const Color(0xFF0D1B3E), const Color(0xFF1A3366)]
                    : [const Color(0xFF1152D4), const Color(0xFF3B82F6)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF1152D4)
                      .withValues(alpha: isDark ? 0.5 : 0.38),
                  blurRadius: 28,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              children: [
                const SizedBox(height: 28),
                // Avatar with layered glow ring
                Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      width: 110,
                      height: 110,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          colors: [
                            Colors.white.withValues(alpha: 0.55),
                            Colors.white.withValues(alpha: 0.15),
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                      ),
                    ),
                    Container(
                      width: 102,
                      height: 102,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white,
                      ),
                      child: ClipOval(
                          child: _Avatar(photoUrl: user.photoUrl, radius: 51)),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                // Name
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text(
                    user.displayName ?? 'Unknown User',
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                      letterSpacing: -0.4,
                    ),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(height: 8),
                _RoleBadge(role: user.role),
                if (profile?.programName != null ||
                    profile?.faculty != null) ...[
                  const SizedBox(height: 7),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(
                      [
                        if (profile?.programName != null) profile!.programName!,
                        if (profile?.faculty != null) profile!.faculty!,
                      ].join(' • '),
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        color: Colors.white.withValues(alpha: 0.80),
                        height: 1.4,
                      ),
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                if (profile?.yearOfStudy != null &&
                    user.role == UserRole.student) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Year ${profile!.yearOfStudy}',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12,
                      color: Colors.white.withValues(alpha: 0.65),
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                // Stats row inside card
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 16),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(14),
                    border:
                        Border.all(color: Colors.white.withValues(alpha: 0.20)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _HeroStat(label: 'Posts', value: _postCount),
                      _HeroStatDivider(),
                      _HeroStat(label: 'Followers', value: _followersCount),
                      _HeroStatDivider(),
                      _HeroStat(label: 'Following', value: _followingCount),
                      _HeroStatDivider(),
                      _HeroStat(label: 'Collabs', value: _collabsCount),
                    ],
                  ),
                ),
                // Action buttons
                if (!isOwnProfile) ...[
                  const SizedBox(height: 14),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                    child: Row(
                      children: [
                        Expanded(
                          child: _FollowButton(
                            isFollowing: _isFollowing,
                            loading: _followLoading,
                            onTap: _toggleFollow,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => context.push(
                              RouteNames.chatDetail
                                  .replaceFirst(':threadId', widget.authorId),
                              extra: {
                                'peerName': user.displayName ?? '',
                                'peerPhotoUrl': user.photoUrl,
                                'isPeerLecturer':
                                    user.role == UserRole.lecturer,
                              },
                            ),
                            icon: const Icon(Icons.chat_bubble_outline_rounded,
                                size: 16),
                            label: Text(
                              'Message',
                              style: GoogleFonts.plusJakartaSans(
                                  fontWeight: FontWeight.w700),
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.55)),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12)),
                              padding: const EdgeInsets.symmetric(vertical: 11),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ] else
                  const SizedBox(height: 20),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // ── Bio card ────────────────────────────────────────────────────
          if (profile?.bio != null && profile!.bio!.isNotEmpty) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.06)
                    : Colors.white.withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : const Color(0xFFE2E8F0),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.format_quote_rounded,
                          size: 16, color: AppColors.primary),
                      const SizedBox(width: 6),
                      Text(
                        'About',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    profile.bio!,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13.5,
                      color: isDark ? Colors.white70 : const Color(0xFF374151),
                      height: 1.55,
                    ),
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],

          // ── Skills card ─────────────────────────────────────────────────
          if (profile != null && profile.skills.isNotEmpty) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.06)
                    : Colors.white.withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : const Color(0xFFE2E8F0),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.bolt_rounded,
                          size: 16, color: AppColors.primary),
                      const SizedBox(width: 6),
                      Text(
                        'Skills',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: profile.skills
                        .take(12)
                        .map((s) => _SkillChip(label: _displaySkillOrTag(s)))
                        .toList(),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],
        ],
      ),
    );
  }

  // ── Projects section header ────────────────────────────────────────────────

  SliverToBoxAdapter _buildProjectsHeader(BuildContext context) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
        child: Row(
          children: [
            Text(
              'Projects',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppColors.primary,
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.primaryTint10,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                '$_postCount',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Empty state ────────────────────────────────────────────────────────────

  Widget _buildEmptyProjects(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 48),
        child: Column(
          children: [
            const Icon(Icons.folder_open_rounded,
                size: 56, color: AppColors.borderLight),
            const SizedBox(height: 12),
            Text(
              'No projects yet',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary(context),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'This user hasn\'t posted any projects.',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 13,
                color: AppColors.textSecondary(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Skeleton loader ────────────────────────────────────────────────────────

  Widget _buildSkeleton() {
    return const Center(
      child: CircularProgressIndicator(color: AppColors.primary),
    );
  }

  // ── Error state ────────────────────────────────────────────────────────────

  Widget _buildError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline_rounded,
                size: 48, color: AppColors.danger),
            const SizedBox(height: 12),
            Text(
              _error ?? 'Something went wrong.',
              textAlign: TextAlign.center,
              style: GoogleFonts.plusJakartaSans(
                color: AppColors.textPrimary(context),
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () {
                setState(() {
                  _loading = true;
                  _error = null;
                });
                _load();
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.mustGreen,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
              child: Text('Retry',
                  style: GoogleFonts.plusJakartaSans(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }
}

class _LocalPortfolioStats {
  final int posts;
  final int followers;
  final int following;
  final int collabs;

  const _LocalPortfolioStats({
    required this.posts,
    required this.followers,
    required this.following,
    required this.collabs,
  });
}

class _HeroStat extends StatelessWidget {
  final String label;
  final int value;
  const _HeroStat({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _fmt(value),
          style: GoogleFonts.spaceGrotesk(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 11,
            color: Colors.white.withValues(alpha: 0.72),
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  String _fmt(int n) {
    if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
    if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}K';
    return '$n';
  }
}

class _HeroStatDivider extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Container(
        width: 1,
        height: 28,
        color: Colors.white.withValues(alpha: 0.22),
      );
}

// ── Project Card ──────────────────────────────────────────────────────────────

class _ProjectCard extends StatelessWidget {
  final PostModel post;
  final VoidCallback onTap;
  const _ProjectCard({required this.post, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final thumbUrl = post.mediaUrls.isNotEmpty
        ? post.mediaUrls.first
        : post.youtubeUrl?.trim();
    final isOpportunity = post.type == 'opportunity';
    final isVideo = thumbUrl != null && _isPortfolioVideoUrl(thumbUrl);

    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        decoration: BoxDecoration(
          color: isDark
              ? Colors.white.withValues(alpha: 0.06)
              : Colors.white.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : const Color(0xFFE2E8F0),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.20 : 0.06),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Media header ───────────────────────────────────────────────
            if (thumbUrl != null)
              Stack(
                children: [
                  ClipRRect(
                    borderRadius:
                        const BorderRadius.vertical(top: Radius.circular(16)),
                    child: _buildThumbnail(thumbUrl, isVideo: isVideo),
                  ),
                  // Gradient scrim top + bottom
                  Positioned.fill(
                    child: ClipRRect(
                      borderRadius:
                          const BorderRadius.vertical(top: Radius.circular(16)),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.black.withValues(alpha: 0.22),
                              Colors.transparent,
                              Colors.black.withValues(alpha: 0.42),
                            ],
                            stops: const [0.0, 0.4, 1.0],
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Badge + time overlaid on image
                  Positioned(
                    top: 10,
                    left: 10,
                    right: 10,
                    child: Row(
                      children: [
                        _TypeBadge(
                            isOpportunity: isOpportunity,
                            category: post.category),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.access_time_rounded,
                                  size: 11, color: Colors.white70),
                              const SizedBox(width: 3),
                              Text(
                                timeago.format(post.createdAt,
                                    locale: 'en_short'),
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 11,
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (isVideo)
                    Positioned.fill(
                      child: Center(
                        child: Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.55),
                            shape: BoxShape.circle,
                            border: Border.all(
                                color: Colors.white.withValues(alpha: 0.7),
                                width: 1.5),
                          ),
                          child: const Icon(Icons.play_arrow_rounded,
                              color: Colors.white, size: 30),
                        ),
                      ),
                    ),
                ],
              )
            else
              // No media — compact gradient header
              ClipRRect(
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(16)),
                child: Container(
                  height: 70,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: isOpportunity
                          ? [const Color(0xFF16A34A), const Color(0xFF4ADE80)]
                          : [const Color(0xFF1152D4), const Color(0xFF60A5FA)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _TypeBadge(
                            isOpportunity: isOpportunity,
                            category: post.category),
                        const Spacer(),
                        Text(
                          timeago.format(post.createdAt, locale: 'en_short'),
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 11,
                            color: Colors.white.withValues(alpha: 0.80),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

            // ── Content ────────────────────────────────────────────────────
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    post.title,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary(context),
                      height: 1.3,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (post.description != null &&
                      post.description!.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      post.description!,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13,
                        color: AppColors.textSecondary(context),
                        height: 1.45,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  if (post.skillsUsed.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 5,
                      runSpacing: 4,
                      children: post.skillsUsed
                          .take(5)
                          .map((s) => _SkillChip(
                              label: _displaySkillOrTag(s), small: true))
                          .toList(),
                    ),
                  ],
                  const SizedBox(height: 12),
                  // Stats tray
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.05)
                          : const Color(0xFFF4F7FF),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.06)
                            : const Color(0xFFE8EEFF),
                      ),
                    ),
                    child: _StatsRow(post: post),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildThumbnail(String url, {required bool isVideo}) {
    if (isVideo) {
      return _PortfolioVideoThumbnail(source: url);
    }

    if (isLocalMediaPath(url)) {
      return SizedBox(
        height: 180,
        width: double.infinity,
        child: Image.file(
          File(_portfolioFilePath(url)),
          height: 180,
          width: double.infinity,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _thumbPlaceholder(),
        ),
      );
    }

    return CachedNetworkImage(
      imageUrl: url,
      height: 180,
      width: double.infinity,
      fit: BoxFit.cover,
      placeholder: (_, __) => _thumbPlaceholder(),
      errorWidget: (_, __, ___) => _thumbPlaceholder(),
    );
  }

  Widget _thumbPlaceholder() => Container(
        height: 180,
        width: double.infinity,
        color: AppColors.primaryTint10,
        child:
            const Icon(Icons.image_rounded, size: 40, color: AppColors.primary),
      );
}

class _PortfolioVideoThumbnail extends StatefulWidget {
  const _PortfolioVideoThumbnail({required this.source});

  final String source;

  @override
  State<_PortfolioVideoThumbnail> createState() =>
      _PortfolioVideoThumbnailState();
}

class _PortfolioVideoThumbnailState extends State<_PortfolioVideoThumbnail> {
  VideoPlayerController? _controller;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void didUpdateWidget(covariant _PortfolioVideoThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) {
      _controller?.dispose();
      _controller = null;
      _loading = true;
      _prepare();
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _prepare() async {
    if (_isExternalPortfolioWebVideo(widget.source)) {
      if (mounted) setState(() => _loading = false);
      return;
    }

    try {
      final source = widget.source;
      final controller = isLocalMediaPath(source)
          ? VideoPlayerController.file(File(_portfolioFilePath(source)))
          : VideoPlayerController.networkUrl(Uri.parse(source));
      await controller.initialize();
      await controller.setVolume(0);
      await controller.seekTo(Duration.zero);
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final webPoster = _webVideoPosterUrl(widget.source);
    final hasPoster = webPoster != null && webPoster.isNotEmpty;

    return SizedBox(
      height: 180,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (controller != null && controller.value.isInitialized)
            FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(
                width: controller.value.size.width,
                height: controller.value.size.height,
                child: VideoPlayer(controller),
              ),
            )
          else if (hasPoster)
            Image.network(
              webPoster,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) =>
                  _videoPosterFallback(loading: _loading),
            )
          else
            _videoPosterFallback(loading: _loading),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.05),
                  Colors.black.withValues(alpha: 0.10),
                  Colors.black.withValues(alpha: 0.46),
                ],
              ),
            ),
          ),
          Center(
            child: Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.56),
                shape: BoxShape.circle,
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.75),
                  width: 1.5,
                ),
              ),
              child: const Icon(
                Icons.play_arrow_rounded,
                color: Colors.white,
                size: 34,
              ),
            ),
          ),
          Positioned(
            right: 12,
            bottom: 12,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.58),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.movie_rounded,
                      size: 13, color: Colors.white),
                  const SizedBox(width: 5),
                  Text(
                    'Video',
                    style: GoogleFonts.plusJakartaSans(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _videoPosterFallback({required bool loading}) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFF0F172A), Color(0xFF1D4ED8)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(
        child: loading
            ? const CircularProgressIndicator(color: Colors.white)
            : Icon(
                Icons.video_library_rounded,
                size: 44,
                color: Colors.white.withValues(alpha: 0.82),
              ),
      ),
    );
  }
}

// ── Stats Row ─────────────────────────────────────────────────────────────────

class _StatsRow extends StatelessWidget {
  final PostModel post;
  const _StatsRow({required this.post});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _StatItem(
            icon: Icons.favorite_rounded,
            value: post.likeCount,
            color: AppColors.danger),
        const SizedBox(width: 14),
        _StatItem(
            icon: Icons.chat_bubble_rounded,
            value: post.commentCount,
            color: AppColors.primary),
        const SizedBox(width: 14),
        _StatItem(
            icon: Icons.visibility_rounded,
            value: post.viewCount,
            color: AppColors.textSecondary(context)),
        const SizedBox(width: 14),
        _StatItem(
            icon: Icons.share_rounded,
            value: post.shareCount,
            color: AppColors.textSecondary(context)),
        if (post.type == 'opportunity') ...[
          const SizedBox(width: 14),
          _StatItem(
              icon: Icons.group_add_rounded,
              value: post.joinCount,
              color: AppColors.mustGreen),
        ],
      ],
    );
  }
}

class _StatItem extends StatelessWidget {
  final IconData icon;
  final int value;
  final Color color;
  const _StatItem(
      {required this.icon, required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 3),
        Text(
          _fmt(value),
          style: GoogleFonts.plusJakartaSans(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: AppColors.textSecondary(context),
          ),
        ),
      ],
    );
  }

  String _fmt(int n) {
    if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
    if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}K';
    return '$n';
  }
}

// ── Smaller shared widgets ────────────────────────────────────────────────────

class _Avatar extends StatelessWidget {
  final String? photoUrl;
  final double radius;
  const _Avatar({this.photoUrl, required this.radius});

  @override
  Widget build(BuildContext context) {
    if (photoUrl != null && photoUrl!.isNotEmpty) {
      final imageProvider = isLocalMediaPath(photoUrl!)
          ? FileImage(File(photoUrl!)) as ImageProvider<Object>
          : CachedNetworkImageProvider(photoUrl!);
      return CircleAvatar(
        radius: radius,
        backgroundColor: AppColors.primaryTint10,
        backgroundImage: imageProvider,
      );
    }
    return CircleAvatar(
      radius: radius,
      backgroundColor: AppColors.primaryTint10,
      child: Icon(Icons.person_rounded,
          size: radius * 1.1, color: AppColors.primary),
    );
  }
}

class _RoleBadge extends StatelessWidget {
  final UserRole role;
  const _RoleBadge({required this.role});

  @override
  Widget build(BuildContext context) {
    final (label, fg, bg) = switch (role) {
      UserRole.lecturer => (
          'Lecturer',
          AppColors.roleLecturer,
          AppColors.roleLecturerBg
        ),
      UserRole.admin => ('Admin', AppColors.roleAdmin, AppColors.roleAdminBg),
      UserRole.superAdmin => (
          'Super Admin',
          AppColors.roleSuperAdmin,
          AppColors.roleSuperAdminBg
        ),
      _ => ('Student', AppColors.roleStudent, AppColors.roleStudentBg),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}

class _SkillChip extends StatelessWidget {
  final String label;
  final bool small;
  const _SkillChip({required this.label, this.small = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
          horizontal: small ? 7 : 9, vertical: small ? 2 : 4),
      decoration: BoxDecoration(
        color: AppColors.primaryTint10,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.primaryTint20),
      ),
      child: Text(
        label,
        style: GoogleFonts.plusJakartaSans(
          fontSize: small ? 11 : 12,
          fontWeight: FontWeight.w600,
          color: AppColors.primary,
        ),
      ),
    );
  }
}

class _TypeBadge extends StatelessWidget {
  final bool isOpportunity;
  final String? category;
  const _TypeBadge({required this.isOpportunity, this.category});

  @override
  Widget build(BuildContext context) {
    final label = isOpportunity
        ? 'Opportunity'
        : (category?.isNotEmpty == true
            ? _displaySkillOrTag(category!)
            : 'Project');
    final color = isOpportunity ? AppColors.mustGreen : AppColors.primary;
    final bg =
        isOpportunity ? AppColors.mustGreenLight : AppColors.primaryTint10;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _FollowButton extends StatelessWidget {
  final bool isFollowing;
  final bool loading;
  final VoidCallback onTap;
  const _FollowButton(
      {required this.isFollowing, required this.loading, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ElevatedButton.icon(
      onPressed: loading ? null : onTap,
      icon: loading
          ? const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                  strokeWidth: 2, color: Colors.white),
            )
          : Icon(
              isFollowing
                  ? Icons.person_remove_rounded
                  : Icons.person_add_rounded,
              size: 16,
            ),
      label: Text(
        isFollowing ? 'Following' : 'Follow',
        style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700),
      ),
      style: ElevatedButton.styleFrom(
        backgroundColor:
            isFollowing ? Colors.white.withValues(alpha: 0.15) : Colors.white,
        foregroundColor: isFollowing ? Colors.white : AppColors.primary,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: isFollowing
              ? BorderSide(color: Colors.white.withValues(alpha: 0.45))
              : BorderSide.none,
        ),
        padding: const EdgeInsets.symmetric(vertical: 11),
      ),
    );
  }
}

// ── Fullscreen image viewer ───────────────────────────────────────────────────
class _FullscreenImageView extends StatelessWidget {
  final String url;
  final String? title;

  const _FullscreenImageView({required this.url, this.title});

  @override
  Widget build(BuildContext context) {
    final image = isLocalMediaPath(url)
        ? Image.file(
            File(_portfolioFilePath(url)),
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => const Icon(
              Icons.broken_image_outlined,
              color: Colors.white54,
              size: 64,
            ),
          )
        : Image.network(
            url,
            fit: BoxFit.contain,
            loadingBuilder: (_, child, progress) => progress == null
                ? child
                : const Center(
                    child: CircularProgressIndicator(color: Colors.white)),
            errorBuilder: (_, __, ___) => const Icon(
              Icons.broken_image_outlined,
              color: Colors.white54,
              size: 64,
            ),
          );

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
        title: title != null && title!.isNotEmpty
            ? Text(
                title!,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              )
            : null,
      ),
      body: Center(
        child: InteractiveViewer(
          minScale: 0.5,
          maxScale: 4.0,
          child: image,
        ),
      ),
    );
  }
}

// ── Glow Blob ────────────────────────────────────────────────────────────────
String _portfolioFilePath(String source) {
  return source.startsWith('file://') ? Uri.parse(source).toFilePath() : source;
}

bool _isPortfolioVideoUrl(String url) {
  return isVideoMediaPath(url) || _isExternalPortfolioWebVideo(url);
}

bool _isExternalPortfolioWebVideo(String url) {
  final lower = url.toLowerCase();
  return lower.contains('youtube.com') ||
      lower.contains('youtu.be') ||
      lower.contains('vimeo.com');
}

String? _webVideoPosterUrl(String url) {
  final youtubeId = _youtubeVideoId(url);
  if (youtubeId != null && youtubeId.isNotEmpty) {
    return 'https://img.youtube.com/vi/$youtubeId/hqdefault.jpg';
  }
  return null;
}

String? _youtubeVideoId(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return null;

  final host = uri.host.toLowerCase();
  if (host.contains('youtu.be')) {
    final id = uri.pathSegments.isNotEmpty ? uri.pathSegments.first : '';
    return id.isEmpty ? null : id;
  }
  if (host.contains('youtube.com')) {
    final byQuery = uri.queryParameters['v'];
    if (byQuery != null && byQuery.isNotEmpty) return byQuery;
    final segments = uri.pathSegments;
    final embedIndex = segments.indexOf('embed');
    if (embedIndex >= 0 && embedIndex + 1 < segments.length) {
      return segments[embedIndex + 1];
    }
    final shortsIndex = segments.indexOf('shorts');
    if (shortsIndex >= 0 && shortsIndex + 1 < segments.length) {
      return segments[shortsIndex + 1];
    }
  }
  return null;
}

class _GlowBlob extends StatelessWidget {
  final double size;
  final Color color;

  const _GlowBlob({required this.size, required this.color});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: color,
              blurRadius: 80,
              spreadRadius: 25,
            ),
          ],
        ),
      ),
    );
  }
}
