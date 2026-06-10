// ignore_for_file: experimental_member_use

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/di/injection_container.dart';
import '../../../core/router/route_names.dart';
import '../../../data/local/dao/comment_dao.dart';
import '../../../data/local/dao/lecturer_student_rating_dao.dart';
import '../../../data/local/dao/post_dao.dart';
import '../../../data/local/dao/student_rank_snapshot_dao.dart';
import '../../../data/local/dao/user_dao.dart';
import '../../../data/models/post_model.dart';
import '../../../data/models/user_model.dart';
import '../../../data/remote/firestore_service.dart';
import '../../../data/remote/recommender_service.dart';
import '../../auth/bloc/auth_cubit.dart';

class _GlowBlob extends StatelessWidget {
  const _GlowBlob({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: 220,
        height: 220,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(color: color, blurRadius: 80, spreadRadius: 24),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Screen
// ─────────────────────────────────────────────────────────────────────────────

class GlobalStudentRanksScreen extends StatefulWidget {
  final String title;
  final String initialFaculty;
  final String searchHint;
  final String emptyStateText;
  final String monthTabLabel;
  final String semesterTabLabel;
  final String allTimeTabLabel;
  final bool showCurrentFacultyName;

  const GlobalStudentRanksScreen({
    super.key,
    this.title = 'Faculty Leaderboard',
    this.initialFaculty = 'All Faculties',
    this.searchHint = 'Search student',
    this.emptyStateText = 'No students found',
    this.monthTabLabel = 'This Month',
    this.semesterTabLabel = 'This Semester',
    this.allTimeTabLabel = 'All Time',
    this.showCurrentFacultyName = true,
  });

  @override
  State<GlobalStudentRanksScreen> createState() =>
      _GlobalStudentRanksScreenState();
}

enum _LeaderboardTimeRange { sprint, term, allTime }

class _GlobalStudentRanksScreenState extends State<GlobalStudentRanksScreen> {
  static const String _defaultFaculty = 'Faculty of Computing and Informatics';
  static const int _studentLoadLimit = 5000;
  static const int _projectSignalLimit = 800;
  static const int _localProjectSignalLimit = 320;
  static const Duration _signalLoadTimeout = Duration(seconds: 10);
  static const Duration _aiSignalLoadTimeout = Duration(seconds: 45);

  final _firestore = sl<FirestoreService>();
  final _userDao = sl<UserDao>();
  final _postDao = sl<PostDao>();
  final _commentDao = sl<CommentDao>();
  final _lecturerRatingDao = sl<LecturerStudentRatingDao>();
  final _recommenderService = sl<RecommenderService>();
  late final ValueNotifier<int> _ratingVersionNotifier;

  bool _loading = true;
  bool _refreshingSignals = false;
  String? _error;
  List<_RankedUser> _baseUsers = const [];
  List<PostModel> _projectPosts = const [];
  Map<String, int> _followerCountsIndex = const <String, int>{};
  Map<String, double> _commentSentimentByStudent = const <String, double>{};
  Map<String, double> _lecturerRatingByStudent = const <String, double>{};

  _LeaderboardTimeRange _timeRange = _LeaderboardTimeRange.sprint;
  late String _selectedFaculty;
  String _searchQuery = '';

  List<String> _facultyNames = const <String>[];
  int _loadVersion = 0;

  // ── Gamification: points-change detection ──────────────────────────────────
  Map<String, int> _previousPoints = {};
  Map<String, int> _pointsDeltas = {};
  Map<String, Key> _deltaAnimKeys = {};
  late final AudioPlayer _sfxPlayer;
  late final Uint8List _gainToneBytes;
  late final Uint8List _lossToneBytes;
  @override
  void initState() {
    super.initState();
    _selectedFaculty = widget.initialFaculty.trim().isEmpty
        ? 'All Faculties'
        : widget.initialFaculty.trim();
    _ratingVersionNotifier =
        sl<ValueNotifier<int>>(instanceName: 'lecturerRatingVersion');
    _ratingVersionNotifier.addListener(_onRatingVersionChanged);
    _sfxPlayer = AudioPlayer();
    _gainToneBytes = _generateWavTone(880, 0.18);
    _lossToneBytes = _generateWavTone(220, 0.28);
    _loadFacultiesAndUsers();
  }

  @override
  void dispose() {
    _ratingVersionNotifier.removeListener(_onRatingVersionChanged);
    _sfxPlayer.dispose();
    super.dispose();
  }

  // ── Tone synthesis ─────────────────────────────────────────────────────────

  static Uint8List _generateWavTone(double frequency, double duration) {
    const sampleRate = 44100;
    final numSamples = (sampleRate * duration).round();
    final buf = ByteData(44 + numSamples * 2);
    var o = 0;

    // RIFF header
    for (final b in [0x52, 0x49, 0x46, 0x46]) {
      buf.setUint8(o++, b);
    }
    buf.setUint32(o, 36 + numSamples * 2, Endian.little);
    o += 4;
    for (final b in [0x57, 0x41, 0x56, 0x45]) {
      buf.setUint8(o++, b);
    }
    // fmt chunk
    for (final b in [0x66, 0x6D, 0x74, 0x20]) {
      buf.setUint8(o++, b);
    }
    buf.setUint32(o, 16, Endian.little);
    o += 4;
    buf.setUint16(o, 1, Endian.little);
    o += 2; // PCM
    buf.setUint16(o, 1, Endian.little);
    o += 2; // mono
    buf.setUint32(o, sampleRate, Endian.little);
    o += 4;
    buf.setUint32(o, sampleRate * 2, Endian.little);
    o += 4;
    buf.setUint16(o, 2, Endian.little);
    o += 2;
    buf.setUint16(o, 16, Endian.little);
    o += 2;
    // data chunk
    for (final b in [0x64, 0x61, 0x74, 0x61]) {
      buf.setUint8(o++, b);
    }
    buf.setUint32(o, numSamples * 2, Endian.little);
    o += 4;

    const fadeLen = 882; // 20ms fade
    for (var i = 0; i < numSamples; i++) {
      final t = i / sampleRate;
      final env = i < fadeLen
          ? i / fadeLen
          : (numSamples - i) < fadeLen
              ? (numSamples - i) / fadeLen
              : 1.0;
      final sample =
          (math.sin(2 * math.pi * frequency * t) * env * 0.65 * 32767)
              .round()
              .clamp(-32768, 32767);
      buf.setInt16(o, sample, Endian.little);
      o += 2;
    }
    return buf.buffer.asUint8List();
  }

  Future<void> _playTone(Uint8List bytes) async {
    try {
      await _sfxPlayer.setAudioSource(_WavBytesSource(bytes));
      await _sfxPlayer.seek(Duration.zero);
      unawaited(_sfxPlayer.play());
    } catch (_) {}
  }

  // ── Points-change detection & animation trigger ──────────────────────────

  void _detectDeltas() {
    final current = <String, int>{
      for (final row in _baseUsers) row.user.id: _pointsFor(row),
    };

    if (_previousPoints.isEmpty) {
      _previousPoints = current;
      return;
    }

    final newDeltas = <String, int>{};
    bool hasGain = false;

    for (final entry in current.entries) {
      final prev = _previousPoints[entry.key];
      if (prev != null && prev != entry.value) {
        final delta = entry.value - prev;
        newDeltas[entry.key] = delta;
        if (delta > 0) hasGain = true;
      }
    }

    _previousPoints = current;
    if (newDeltas.isEmpty) return;

    // Tactile + audio feedback
    if (hasGain) {
      HapticFeedback.lightImpact();
      unawaited(_playTone(_gainToneBytes));
    } else {
      HapticFeedback.heavyImpact();
      unawaited(_playTone(_lossToneBytes));
    }

    final freshKeys = <String, Key>{
      for (final id in newDeltas.keys) id: UniqueKey(),
    };

    setState(() {
      _pointsDeltas = {..._pointsDeltas, ...newDeltas};
      _deltaAnimKeys = {..._deltaAnimKeys, ...freshKeys};
    });

    // Clear after animation completes
    Future.delayed(const Duration(milliseconds: 2800), () {
      if (!mounted) return;
      setState(() {
        for (final id in newDeltas.keys) {
          _pointsDeltas.remove(id);
        }
      });
    });
  }

  void _onRatingVersionChanged() {
    if (!mounted) return;
    // Defer to a post-frame callback so we never call setState inside a
    // synchronous ValueNotifier notification that fires during a build phase.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _refreshLecturerRatings();
    });
  }

  /// Re-fetches lecturer ratings from the local DAO and re-ranks the current
  /// users without a full network reload. Called whenever a lecturer edits a
  /// student star rating.
  Future<void> _refreshLecturerRatings() async {
    final fresh = await _loadLocalLecturerRatings();
    if (!mounted) return;
    final currentUsers = _baseUsers.map((r) => r.user).toList();
    if (currentUsers.isEmpty) return;
    final reranked = _rankStudents(
      currentUsers,
      projectPosts: _projectPosts,
      followerCounts: _followerCountsIndex,
      commentSentimentByStudent: _commentSentimentByStudent,
      lecturerRatingByStudent: fresh,
    );
    setState(() {
      _lecturerRatingByStudent = fresh;
      _baseUsers = reranked;
    });
  }

  Future<void> _loadFacultiesAndUsers() async {
    await _loadUsers();
  }

  Future<void> _loadFacultyNames(int loadVersion) async {
    final facultyNames = await _safeLoad<List<String>>(
      'faculty names',
      () => _firestore.getActiveFacultyNames(),
      const <String>[],
    );
    if (!mounted || loadVersion != _loadVersion || facultyNames.isEmpty) {
      return;
    }
    setState(() {
      _facultyNames = facultyNames;
    });
  }

  Future<List<UserModel>> _loadLocalStudents() async {
    try {
      final users = await _userDao.getAllUsers(
        role: 'student',
        includeSuspended: false,
        pageSize: _studentLoadLimit,
      );
      return users.where(_isEligibleStudent).toList(growable: false);
    } catch (error) {
      debugPrint('[MobileGlobalRank] local students unavailable: $error');
      return const <UserModel>[];
    }
  }

  Future<List<PostModel>> _loadLocalProjectPosts({required int limit}) async {
    try {
      final posts = await _postDao.getFeedPage(
        pageSize: limit,
        filterType: 'project',
      );
      return _projectSignalPosts(posts);
    } catch (error) {
      debugPrint(
          '[MobileGlobalRank] local project signals unavailable: $error');
      return const <PostModel>[];
    }
  }

  Future<Map<String, double>> _loadLocalLecturerRatings() async {
    try {
      return await _lecturerRatingDao.getAverageRatingScoreByStudent();
    } catch (error) {
      debugPrint(
          '[MobileGlobalRank] local lecturer ratings unavailable: $error');
      return const <String, double>{};
    }
  }

  Map<String, double> _averageRemoteLecturerRatings(
    List<dynamic> ratings,
  ) {
    final sums = <String, double>{};
    final counts = <String, int>{};
    for (final rating in ratings) {
      final studentId = rating.studentId.toString().trim();
      if (studentId.isEmpty) continue;
      sums[studentId] = (sums[studentId] ?? 0) + rating.stars;
      counts[studentId] = (counts[studentId] ?? 0) + 1;
    }
    return {
      for (final entry in sums.entries)
        entry.key: ((entry.value / (counts[entry.key] ?? 1)) / 5.0)
            .clamp(0.0, 1.0)
            .toDouble(),
    };
  }

  Future<T> _safeLoad<T>(
    String label,
    Future<T> Function() loader,
    T fallback, {
    Duration timeout = _signalLoadTimeout,
  }) async {
    try {
      return await loader().timeout(timeout);
    } catch (error) {
      debugPrint('[MobileGlobalRank] $label unavailable: $error');
      return fallback;
    }
  }

  List<UserModel> _mergeEligibleStudents(
    List<UserModel> localUsers,
    List<UserModel> remoteUsers,
  ) {
    final usersById = <String, UserModel>{};
    for (final user in localUsers) {
      if (_isEligibleStudent(user)) {
        usersById[user.id] = user;
      }
    }
    for (final user in remoteUsers) {
      if (_isEligibleStudent(user)) {
        usersById[user.id] = user;
      }
    }
    return usersById.values.toList(growable: false);
  }

  List<PostModel> _projectSignalPosts(List<PostModel> posts) {
    final filtered = posts
        .where((post) => post.type == 'project' && !post.isArchived)
        .toList(growable: false)
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return filtered.length > _projectSignalLimit
        ? filtered.take(_projectSignalLimit).toList(growable: false)
        : filtered;
  }

  List<PostModel> _mergeProjectSignals(
    List<PostModel> localPosts,
    List<PostModel> remotePosts,
  ) {
    final postsById = <String, PostModel>{};
    for (final post in _projectSignalPosts(localPosts)) {
      postsById[post.id] = post;
    }
    for (final post in _projectSignalPosts(remotePosts)) {
      postsById[post.id] = post;
    }
    return _projectSignalPosts(postsById.values.toList(growable: false));
  }

  List<_RankedUser> _rankStudents(
    List<UserModel> users, {
    required List<PostModel> projectPosts,
    required Map<String, int> followerCounts,
    required Map<String, double> commentSentimentByStudent,
    required Map<String, double> lecturerRatingByStudent,
  }) {
    return users
        .map(
          (user) => _RankedUser(
            user: user,
            baseScore: _baseScoreFor(
              user,
              // Pass the full project universe so each student's score is
              // computed from a portfolio context, not a pre-sliced subset.
              projectPosts: projectPosts,
              followerCounts: followerCounts,
              commentSentimentByStudent: commentSentimentByStudent,
              lecturerRatingByStudent: lecturerRatingByStudent,
            ),
          ),
        )
        .toList(growable: false);
  }

  void _publishRanking({
    required int loadVersion,
    required List<_RankedUser> ranked,
    required List<PostModel> projectPosts,
    required Map<String, int> followerCounts,
    required Map<String, double> commentSentimentByStudent,
    required Map<String, double> lecturerRatingByStudent,
    required bool loading,
    required bool refreshingSignals,
  }) {
    if (!mounted || loadVersion != _loadVersion) return;
    setState(() {
      _projectPosts = projectPosts;
      _followerCountsIndex = followerCounts;
      _commentSentimentByStudent = commentSentimentByStudent;
      _lecturerRatingByStudent = lecturerRatingByStudent;
      _baseUsers = ranked;
      _selectedFaculty = _resolveInitialFaculty(ranked);
      _loading = loading;
      _refreshingSignals = refreshingSignals;
      _error = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _detectDeltas();
    });
    _saveCurrentUserRankSnapshot(ranked);
  }

  void _saveCurrentUserRankSnapshot(List<_RankedUser> ranked) {
    final currentUserId = sl<AuthCubit>().currentUser?.id;
    if (currentUserId == null || currentUserId.trim().isEmpty) return;
    _RankedUser? row;
    for (final item in ranked) {
      if (item.user.id == currentUserId) {
        row = item;
        break;
      }
    }
    if (row == null) return;

    final score = _recommenderService.computeGlobalStudentRankScore(
      student: row.user,
      projects: _projectPosts,
      followerCount: _followerCountsIndex[row.user.id] ?? 0,
      aiCommentSentiment: _commentSentimentByStudent[row.user.id],
      lecturerStudentRating: _lecturerRatingByStudent[row.user.id],
    );
    unawaited(
      sl<StudentRankSnapshotDao>().upsertSnapshot(
        userId: row.user.id,
        day: DateTime.now(),
        points: _pointsFor(row),
        score: score.score,
        timeRange: _sharedTimeRange.name,
        breakdown: score.breakdown,
      ),
    );
  }

  void _finishSignalRefresh(int loadVersion) {
    if (!mounted || loadVersion != _loadVersion) return;
    setState(() {
      _loading = false;
      _refreshingSignals = false;
    });
  }

  Future<void> _loadUsers() async {
    final loadVersion = ++_loadVersion;
    final hadRows = _baseUsers.isNotEmpty;
    setState(() {
      _loading = !hadRows;
      _refreshingSignals = hadRows;
      _error = null;
    });

    unawaited(_loadFacultyNames(loadVersion));

    try {
      final localStudentsFuture = _loadLocalStudents();
      final localProjectsFuture =
          _loadLocalProjectPosts(limit: _localProjectSignalLimit);
      final localLecturerRatingsFuture = _loadLocalLecturerRatings();

      final localStudents = await localStudentsFuture;
      final localProjects = await localProjectsFuture;
      final localLecturerRatings = await localLecturerRatingsFuture;
      if (!mounted || loadVersion != _loadVersion) return;

      final showedLocal = localStudents.isNotEmpty;
      if (showedLocal) {
        final ranked = _rankStudents(
          localStudents,
          projectPosts: localProjects,
          followerCounts: _followerCountsIndex,
          commentSentimentByStudent: _commentSentimentByStudent,
          lecturerRatingByStudent: localLecturerRatings,
        );
        debugPrint(
          '[MobileGlobalRank] fast local users=${localStudents.length} projects=${localProjects.length}',
        );
        _publishRanking(
          loadVersion: loadVersion,
          ranked: ranked,
          projectPosts: localProjects,
          followerCounts: _followerCountsIndex,
          commentSentimentByStudent: _commentSentimentByStudent,
          lecturerRatingByStudent: localLecturerRatings,
          loading: false,
          refreshingSignals: true,
        );
      }

      await _loadRemoteRankingSignals(
        loadVersion,
        localStudents: localStudents,
        localProjects: localProjects,
        localLecturerRatings: localLecturerRatings,
        showBlockingLoader: !showedLocal && !hadRows,
      );
    } catch (e) {
      if (!mounted || loadVersion != _loadVersion) return;
      setState(() {
        if (_baseUsers.isEmpty) {
          _error = 'Could not load leaderboard data: $e';
        }
        _loading = false;
        _refreshingSignals = false;
      });
    }
  }

  Future<void> _loadRemoteRankingSignals(
    int loadVersion, {
    required List<UserModel> localStudents,
    required List<PostModel> localProjects,
    required Map<String, double> localLecturerRatings,
    required bool showBlockingLoader,
  }) async {
    if (!mounted || loadVersion != _loadVersion) return;
    setState(() {
      _loading = showBlockingLoader;
      _refreshingSignals = !showBlockingLoader;
    });

    final cachedStudents =
        _baseUsers.map((row) => row.user).toList(growable: false);
    final remoteUsersFuture = _safeLoad<List<UserModel>>(
      'remote users',
      () => _firestore.getAllUsersFromRemote(limit: _studentLoadLimit),
      cachedStudents,
    );
    final remotePostsFuture = _safeLoad<List<PostModel>>(
      'remote project posts',
      () => _firestore.getRecentPosts(limit: _projectSignalLimit),
      _projectPosts,
    );
    final followerCountsFuture = _safeLoad<Map<String, int>>(
      'follower counts',
      () => _firestore.getFollowerCountIndex(limit: _studentLoadLimit),
      _followerCountsIndex,
    );
    final remoteLecturerRatingsFuture = _safeLoad<List<dynamic>>(
      'lecturer student ratings',
      () => _firestore.getLecturerStudentRatings(),
      const <dynamic>[],
    );

    final remoteUsers = await remoteUsersFuture;
    final remotePosts = await remotePostsFuture;
    final followerCounts = await followerCountsFuture;
    final remoteLecturerRatings = await remoteLecturerRatingsFuture;
    if (!mounted || loadVersion != _loadVersion) return;

    final users = _mergeEligibleStudents(localStudents, remoteUsers);
    final projectPosts = _mergeProjectSignals(localProjects, remotePosts);
    final lecturerRatings = {
      ...localLecturerRatings,
      ..._averageRemoteLecturerRatings(remoteLecturerRatings),
    };

    if (users.isEmpty) {
      setState(() {
        _error = 'No eligible student profiles found yet.';
        _loading = false;
        _refreshingSignals = false;
      });
      return;
    }

    final ranked = _rankStudents(
      users,
      projectPosts: projectPosts,
      followerCounts: followerCounts,
      commentSentimentByStudent: _commentSentimentByStudent,
      lecturerRatingByStudent: lecturerRatings,
    );

    debugPrint(
      '[MobileGlobalRank] remote baseline users=${users.length} projects=${projectPosts.length} followers=${followerCounts.length}',
    );
    _publishRanking(
      loadVersion: loadVersion,
      ranked: ranked,
      projectPosts: projectPosts,
      followerCounts: followerCounts,
      commentSentimentByStudent: _commentSentimentByStudent,
      lecturerRatingByStudent: lecturerRatings,
      loading: false,
      refreshingSignals: true,
    );

    unawaited(
      _hydrateCommentSignals(
        loadVersion,
        users: users,
        projectPosts: projectPosts,
        followerCounts: followerCounts,
        lecturerRatingByStudent: lecturerRatings,
      ),
    );
  }

  Future<void> _hydrateCommentSignals(
    int loadVersion, {
    required List<UserModel> users,
    required List<PostModel> projectPosts,
    required Map<String, int> followerCounts,
    required Map<String, double> lecturerRatingByStudent,
  }) async {
    final commentProjects = _commentSignalProjects(projectPosts);
    if (commentProjects.isEmpty) {
      _finishSignalRefresh(loadVersion);
      return;
    }

    final commentSnippets = await _safeLoad<Map<String, List<String>>>(
      'comment snippets',
      () => _loadProjectCommentSnippets(commentProjects),
      const <String, List<String>>{},
    );
    if (!mounted || loadVersion != _loadVersion) return;
    if (commentSnippets.isEmpty) {
      _finishSignalRefresh(loadVersion);
      return;
    }

    final commentSentiment = await _safeLoad<Map<String, double>>(
      'comment quality signals',
      () => _recommenderService.scoreProjectCommentSentimentByStudent(
        students: users,
        projects: commentProjects,
        commentSnippetsByPost: commentSnippets,
      ),
      const <String, double>{},
      timeout: _aiSignalLoadTimeout,
    );
    if (!mounted || loadVersion != _loadVersion) return;

    if (commentSentiment.isEmpty) {
      _finishSignalRefresh(loadVersion);
      return;
    }

    final ranked = _rankStudents(
      users,
      projectPosts: projectPosts,
      followerCounts: followerCounts,
      commentSentimentByStudent: commentSentiment,
      lecturerRatingByStudent: lecturerRatingByStudent,
    );

    debugPrint(
      '[MobileGlobalRank] comment signals posts=${commentProjects.length} commentPosts=${commentSnippets.length} studentScores=${commentSentiment.length}',
    );
    _publishRanking(
      loadVersion: loadVersion,
      ranked: ranked,
      projectPosts: projectPosts,
      followerCounts: followerCounts,
      commentSentimentByStudent: commentSentiment,
      lecturerRatingByStudent: lecturerRatingByStudent,
      loading: false,
      refreshingSignals: false,
    );
  }

  List<PostModel> _commentSignalProjects(List<PostModel> projectPosts) {
    // Use the full project pool for ranking signal refresh so the leaderboard
    // reflects total portfolio context even when comment-bearing posts are few.
    return projectPosts;
  }

  bool _isEligibleStudent(UserModel user) {
    return user.isStudent && user.isActive && user.profile != null;
  }

  String _resolveInitialFaculty(List<_RankedUser> ranked) {
    final options = ranked
        .map((row) => (row.user.profile?.faculty ?? '').trim())
        .where((faculty) => faculty.isNotEmpty)
        .toSet()
        .toList()
      ..sort();

    if (_selectedFaculty.isNotEmpty &&
        (_selectedFaculty == 'All Faculties' ||
            options.contains(_selectedFaculty))) {
      return _selectedFaculty;
    }
    if (options.contains(_defaultFaculty)) {
      return _defaultFaculty;
    }
    if (options.isNotEmpty) {
      return options.first;
    }
    return 'All Faculties';
  }

  double _baseScoreFor(
    UserModel user, {
    List<PostModel>? projectPosts,
    Map<String, int>? followerCounts,
    Map<String, double>? commentSentimentByStudent,
    Map<String, double>? lecturerRatingByStudent,
  }) {
    return _recommenderService
        .computeGlobalStudentRankScore(
          student: user,
          projects: projectPosts ?? _projectPosts,
          followerCount: (followerCounts ?? _followerCountsIndex)[user.id] ?? 0,
          aiCommentSentiment: (commentSentimentByStudent ??
              _commentSentimentByStudent)[user.id],
          lecturerStudentRating:
              (lecturerRatingByStudent ?? _lecturerRatingByStudent)[user.id],
        )
        .score;
  }

  Future<Map<String, List<String>>> _loadProjectCommentSnippets(
    List<PostModel> projectPosts,
  ) async {
    final postIds = projectPosts
        .map((post) => post.id.trim())
        .where((id) => id.isNotEmpty)
        .toList(growable: false);
    if (postIds.isEmpty) return const <String, List<String>>{};

    try {
      final remote = await _firestore.getRecentCommentSnippetsForPosts(
        postIds: postIds,
        perPost: 5,
      );
      if (remote.isNotEmpty) return remote;
    } catch (_) {
      debugPrint(
        '[MobileGlobalRank] remote comment snippets unavailable; falling back to local cache',
      );
    }

    try {
      final local = await _commentDao.getRecentCommentSnippetsForPosts(
        postIds,
        perPostLimit: 5,
      );
      debugPrint(
        '[MobileGlobalRank] local comment fallback postCount=${local.length}',
      );
      return local;
    } catch (error) {
      debugPrint('[MobileGlobalRank] local comment fallback failed: $error');
      return const <String, List<String>>{};
    }
  }

  GlobalStudentRankTimeRange get _sharedTimeRange {
    switch (_timeRange) {
      case _LeaderboardTimeRange.sprint:
        return GlobalStudentRankTimeRange.sprint;
      case _LeaderboardTimeRange.term:
        return GlobalStudentRankTimeRange.term;
      case _LeaderboardTimeRange.allTime:
        return GlobalStudentRankTimeRange.allTime;
    }
  }

  int _pointsFor(_RankedUser row) {
    return _recommenderService.computeGlobalStudentRankPoints(
      score: row.baseScore,
      updatedAt: row.user.updatedAt,
      timeRange: _sharedTimeRange,
    );
  }

  List<String> get _facultyOptions {
    if (_facultyNames.isNotEmpty) {
      return ['All Faculties', ..._facultyNames];
    }
    // fallback: infer from users if facultyNames not loaded
    final faculties = _baseUsers
        .map((u) => (u.user.profile?.faculty ?? '').trim())
        .where((f) => f.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    return ['All Faculties', ...faculties];
  }

  List<_RankedResult> get _ranked {
    final q = _searchQuery.trim().toLowerCase();
    final rankedByFaculty = _rankedByFaculty;
    if (q.isEmpty) return rankedByFaculty;

    return rankedByFaculty.where((row) {
      final name = (row.user.displayName ?? row.user.email).toLowerCase();
      return name.contains(q);
    }).toList(growable: false);
  }

  List<_RankedResult> get _rankedByFaculty {
    final filtered = _baseUsers.where((row) {
      final faculty = (row.user.profile?.faculty ?? '').trim();
      final facultyOk =
          _selectedFaculty == 'All Faculties' || faculty == _selectedFaculty;
      return facultyOk;
    }).map((row) {
      return _RankedResult(
        user: row.user,
        baseScore: row.baseScore,
        points: _pointsFor(row),
        rank: 0,
      );
    }).toList()
      ..sort((a, b) {
        final pointsCompare = b.points.compareTo(a.points);
        if (pointsCompare != 0) return pointsCompare;

        final scoreCompare = b.baseScore.compareTo(a.baseScore);
        if (scoreCompare != 0) return scoreCompare;

        return b.user.updatedAt.compareTo(a.user.updatedAt);
      });

    return List<_RankedResult>.generate(
      filtered.length,
      (index) => _RankedResult(
        user: filtered[index].user,
        baseScore: filtered[index].baseScore,
        points: filtered[index].points,
        rank: index + 1,
      ),
      growable: false,
    );
  }

  void _onCardAction(_CardAction action, UserModel user) {
    switch (action) {
      case _CardAction.viewPortfolio:
        context.push(
          RouteNames.authorPortfolio.replaceFirst(':userId', user.id),
        );
        break;
      case _CardAction.viewProfile:
        context.push(
          RouteNames.profile.replaceFirst(':userId', user.id),
        );
        break;
      case _CardAction.message:
        context.push(
          RouteNames.chatDetail.replaceFirst(':threadId', user.id),
          extra: {
            'peerName': (user.displayName ?? user.email).trim(),
            'peerPhotoUrl': user.photoUrl,
            'isPeerLecturer': false,
          },
        );
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgTop = isDark ? const Color(0xFF061845) : const Color(0xFFF8FBFF);
    final bgBottom = isDark ? const Color(0xFF030D27) : const Color(0xFFECF3FF);
    final fgPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final fgSecondary = isDark ? Colors.white70 : const Color(0xFF64748B);

    final rankedByFaculty = _rankedByFaculty;
    final ranked = _ranked;
    final top3 = ranked.take(3).toList(growable: false);
    final rest = ranked.skip(3).toList(growable: false);

    final currentUserId = sl<AuthCubit>().currentUser?.id;
    _RankedResult? myRow;
    if (currentUserId != null && currentUserId.isNotEmpty) {
      for (var i = 0; i < rankedByFaculty.length; i++) {
        if (rankedByFaculty[i].user.id == currentUserId) {
          myRow = rankedByFaculty[i];
          break;
        }
      }
    }
    myRow ??= rankedByFaculty.isNotEmpty ? rankedByFaculty.first : null;
    final myRank = myRow?.rank ?? 0;

    const myThreshold = 1000;
    final myProgress =
        myRow == null ? 0.0 : (myRow.points / myThreshold).clamp(0.0, 1.0);

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        flexibleSpace: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? [const Color(0xFF0B1222), const Color(0xFF061845)]
                  : [const Color(0xFFEEF4FF), const Color(0xFFE0EAFF)],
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
          onPressed: () => context.go(RouteNames.home),
        ),
        title: Text(
          widget.title,
          style: GoogleFonts.spaceGrotesk(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.3,
            color: fgPrimary,
          ),
        ),
        iconTheme: IconThemeData(color: fgPrimary),
      ),
      body: SafeArea(
        top: false,
        child: Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [bgTop, bgBottom],
                  ),
                ),
              ),
            ),
            const Positioned(
              top: -64,
              right: -58,
              child: _GlowBlob(color: Color(0x332563EB)),
            ),
            const Positioned(
              bottom: 80,
              left: -86,
              child: _GlowBlob(color: Color(0x221152D4)),
            ),
            // ── Main layout: sticky controls + scrollable content ──────
            Column(
              children: [
                _FilterBar(
                  selectedFaculty: _selectedFaculty,
                  facultyOptions: _facultyOptions,
                  timeRange: _timeRange,
                  refreshingSignals: _refreshingSignals,
                  monthLabel: widget.monthTabLabel,
                  semesterLabel: widget.semesterTabLabel,
                  allTimeLabel: widget.allTimeTabLabel,
                  searchHint: widget.searchHint,
                  onFacultyChanged: (v) => setState(() => _selectedFaculty = v),
                  onTimeRangeChanged: (v) => setState(() => _timeRange = v),
                  onSearchChanged: (v) => setState(() => _searchQuery = v),
                ),
                Expanded(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : _error != null
                          ? Center(
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.error_outline_rounded,
                                        color: Colors.white54, size: 48),
                                    const SizedBox(height: 12),
                                    Text(
                                      _error!,
                                      textAlign: TextAlign.center,
                                      style: GoogleFonts.plusJakartaSans(
                                        color: fgSecondary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 16),
                                    FilledButton.icon(
                                      onPressed: _loadUsers,
                                      icon: const Icon(Icons.refresh_rounded),
                                      label: const Text('Retry'),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : RefreshIndicator(
                              onRefresh: _loadUsers,
                              child: ListView(
                                physics: const AlwaysScrollableScrollPhysics(),
                                padding:
                                    const EdgeInsets.fromLTRB(14, 10, 14, 20),
                                children: [
                                  if (ranked.isEmpty)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 56),
                                      child: Center(
                                        child: Text(
                                          widget.emptyStateText,
                                          style: GoogleFonts.plusJakartaSans(
                                            color: fgSecondary,
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    )
                                  else ...[
                                    _TopPodium(
                                      top3: top3,
                                      onAction: _onCardAction,
                                      pointsDeltas: _pointsDeltas,
                                      deltaAnimKeys: _deltaAnimKeys,
                                    ),
                                    const SizedBox(height: 10),
                                    _RanksCard(
                                      entries: rest,
                                      currentUserId: currentUserId,
                                      onAction: _onCardAction,
                                      pointsDeltas: _pointsDeltas,
                                      deltaAnimKeys: _deltaAnimKeys,
                                    ),
                                    const SizedBox(height: 10),
                                    _MyRankCard(
                                      rank: myRank,
                                      title: currentUserId != null &&
                                              myRow != null &&
                                              myRow.user.id == currentUserId
                                          ? 'Your Rank'
                                          : 'Top Rank',
                                      displayName: myRow?.name ?? '—',
                                      photoUrl: myRow?.user.photoUrl,
                                      faculty: myRow?.facultyAcronym ?? '—',
                                      points: myRow?.points ?? 0,
                                      threshold: myThreshold,
                                      progress: myProgress,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sticky filter bar — faculty selector + time range tabs + search
// ─────────────────────────────────────────────────────────────────────────────

class _FilterBar extends StatelessWidget {
  final String selectedFaculty;
  final List<String> facultyOptions;
  final _LeaderboardTimeRange timeRange;
  final bool refreshingSignals;
  final ValueChanged<String> onFacultyChanged;
  final ValueChanged<_LeaderboardTimeRange> onTimeRangeChanged;
  final ValueChanged<String> onSearchChanged;
  final String monthLabel;
  final String semesterLabel;
  final String allTimeLabel;
  final String searchHint;

  const _FilterBar({
    required this.selectedFaculty,
    required this.facultyOptions,
    required this.timeRange,
    required this.refreshingSignals,
    required this.onFacultyChanged,
    required this.onTimeRangeChanged,
    required this.onSearchChanged,
    required this.monthLabel,
    required this.semesterLabel,
    required this.allTimeLabel,
    required this.searchHint,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark
        ? const Color(0xFF061A3F).withValues(alpha: 0.97)
        : Colors.white.withValues(alpha: 0.97);
    final borderColor =
        isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFDDE6F5);
    final pillBg =
        isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFF0F6FF);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);

    return Container(
      decoration: BoxDecoration(
        color: bg,
        border: Border(
          bottom: BorderSide(color: borderColor, width: 0.5),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.05),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // ── Faculty selector ────────────────────────────────────────
          PopupMenuButton<String>(
            offset: const Offset(0, 44),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            color: isDark ? const Color(0xFF0D1A43) : Colors.white,
            tooltip: 'Select faculty',
            onSelected: onFacultyChanged,
            itemBuilder: (ctx) => facultyOptions
                .map(
                  (f) => PopupMenuItem<String>(
                    value: f,
                    child: Text(
                      f,
                      style: GoogleFonts.plusJakartaSans(
                        color: textPrimary,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ),
                )
                .toList(growable: false),
            child: Container(
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: pillBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: borderColor),
              ),
              child: Row(
                children: [
                  const Icon(Icons.domain_rounded,
                      size: 15, color: AppColors.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      selectedFaculty,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(
                        color: textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(Icons.keyboard_arrow_down_rounded,
                      size: 18, color: textSecondary),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          // ── Time range tabs ─────────────────────────────────────────
          _TimeRangeTabs(
            value: timeRange,
            monthLabel: monthLabel,
            semesterLabel: semesterLabel,
            allTimeLabel: allTimeLabel,
            onChanged: onTimeRangeChanged,
          ),
          const SizedBox(height: 8),
          // ── Search field ────────────────────────────────────────────
          SizedBox(
            height: 38,
            child: TextField(
              onChanged: onSearchChanged,
              textAlignVertical: TextAlignVertical.center,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 13,
                color: textPrimary,
              ),
              decoration: InputDecoration(
                hintText: searchHint,
                hintStyle: GoogleFonts.plusJakartaSans(
                  fontSize: 13,
                  color: textSecondary,
                ),
                prefixIcon:
                    Icon(Icons.search_rounded, size: 18, color: textSecondary),
                contentPadding: EdgeInsets.zero,
                filled: true,
                fillColor: pillBg,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: borderColor),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: borderColor),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(
                    color: AppColors.primary.withValues(alpha: 0.45),
                  ),
                ),
              ),
            ),
          ),
          // ── Loading indicator ───────────────────────────────────────
          if (refreshingSignals) ...[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                minHeight: 2,
                backgroundColor: isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : const Color(0xFFE2E8F0),
                valueColor: AlwaysStoppedAnimation<Color>(
                  AppColors.primary.withValues(alpha: 0.85),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Time range tab bar
// ─────────────────────────────────────────────────────────────────────────────

class _TimeRangeTabs extends StatelessWidget {
  final _LeaderboardTimeRange value;
  final String monthLabel;
  final String semesterLabel;
  final String allTimeLabel;
  final ValueChanged<_LeaderboardTimeRange> onChanged;

  const _TimeRangeTabs({
    required this.value,
    required this.monthLabel,
    required this.semesterLabel,
    required this.allTimeLabel,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final shell = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.white.withValues(alpha: 0.85);
    final textColor = isDark ? Colors.white : const Color(0xFF1E293B);
    final labels = {
      _LeaderboardTimeRange.sprint: monthLabel,
      _LeaderboardTimeRange.term: semesterLabel,
      _LeaderboardTimeRange.allTime: allTimeLabel,
    };

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: shell,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: labels.entries.map((entry) {
          final active = value == entry.key;
          return Expanded(
            child: GestureDetector(
              onTap: () => onChanged(entry.key),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOut,
                padding: const EdgeInsets.symmetric(vertical: 7),
                decoration: BoxDecoration(
                  gradient: active
                      ? const LinearGradient(
                          colors: [Color(0xFF3B82F6), Color(0xFF1D4ED8)],
                        )
                      : null,
                  borderRadius: BorderRadius.circular(8),
                  boxShadow: active
                      ? [
                          BoxShadow(
                            color:
                                const Color(0xFF2563EB).withValues(alpha: 0.3),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ]
                      : null,
                ),
                child: Text(
                  entry.value,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: active ? Colors.white : textColor,
                  ),
                ),
              ),
            ),
          );
        }).toList(growable: false),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Top-3 podium
// ─────────────────────────────────────────────────────────────────────────────

class _TopPodium extends StatefulWidget {
  final List<_RankedResult> top3;
  final void Function(_CardAction, UserModel)? onAction;
  final Map<String, int> pointsDeltas;
  final Map<String, Key> deltaAnimKeys;

  const _TopPodium({
    required this.top3,
    this.onAction,
    this.pointsDeltas = const {},
    this.deltaAnimKeys = const {},
  });

  @override
  State<_TopPodium> createState() => _TopPodiumState();
}

class _TopPodiumState extends State<_TopPodium> with TickerProviderStateMixin {
  late final AnimationController _entryCtrl;
  late final AnimationController _glowCtrl;

  late final Animation<double> _bar1Anim;
  late final Animation<double> _bar2Anim;
  late final Animation<double> _bar3Anim;
  late final Animation<double> _avatar1Anim;
  late final Animation<double> _avatar2Anim;
  late final Animation<double> _avatar3Anim;
  late final Animation<double> _number1Anim;
  late final Animation<double> _number2Anim;
  late final Animation<double> _number3Anim;

  @override
  void initState() {
    super.initState();
    _entryCtrl = AnimationController(
      duration: const Duration(milliseconds: 1400),
      vsync: this,
    );
    _glowCtrl = AnimationController(
      duration: const Duration(milliseconds: 1800),
      vsync: this,
    )..repeat(reverse: true);

    _bar2Anim = CurvedAnimation(
      parent: _entryCtrl,
      curve: const Interval(0.00, 0.55, curve: Curves.easeOutCubic),
    );
    _bar1Anim = CurvedAnimation(
      parent: _entryCtrl,
      curve: const Interval(0.10, 0.65, curve: Curves.easeOutCubic),
    );
    _bar3Anim = CurvedAnimation(
      parent: _entryCtrl,
      curve: const Interval(0.05, 0.60, curve: Curves.easeOutCubic),
    );
    _avatar2Anim = CurvedAnimation(
      parent: _entryCtrl,
      curve: const Interval(0.45, 0.85, curve: Curves.elasticOut),
    );
    _avatar1Anim = CurvedAnimation(
      parent: _entryCtrl,
      curve: const Interval(0.55, 0.95, curve: Curves.elasticOut),
    );
    _avatar3Anim = CurvedAnimation(
      parent: _entryCtrl,
      curve: const Interval(0.50, 0.90, curve: Curves.elasticOut),
    );

    // Numbers zoom in sequentially: rank 1 first, then 2, then 3
    _number1Anim = CurvedAnimation(
      parent: _entryCtrl,
      curve: const Interval(0.50, 0.74, curve: Curves.elasticOut),
    );
    _number2Anim = CurvedAnimation(
      parent: _entryCtrl,
      curve: const Interval(0.63, 0.86, curve: Curves.elasticOut),
    );
    _number3Anim = CurvedAnimation(
      parent: _entryCtrl,
      curve: const Interval(0.75, 0.98, curve: Curves.elasticOut),
    );

    _entryCtrl.forward();
  }

  @override
  void dispose() {
    _entryCtrl.dispose();
    _glowCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final first = widget.top3.isNotEmpty ? widget.top3[0] : null;
    final second = widget.top3.length > 1 ? widget.top3[1] : null;
    final third = widget.top3.length > 2 ? widget.top3[2] : null;

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.06)
            : Colors.white.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.emoji_events_rounded,
                    color: Color(0xFFFFD44D), size: 18),
                const SizedBox(width: 6),
                Text(
                  'TOP PERFORMERS',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.5,
                    color: isDark ? Colors.white54 : const Color(0xFF64748B),
                  ),
                ),
                const SizedBox(width: 6),
                const Icon(Icons.emoji_events_rounded,
                    color: Color(0xFFFFD44D), size: 18),
              ],
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: _PodiumMember(
                  entry: second,
                  rank: second?.rank ?? 0,
                  height: 48,
                  topOffset: 18,
                  barAnim: _bar2Anim,
                  avatarAnim: _avatar2Anim,
                  numberAnim: _number2Anim,
                  glowCtrl: _glowCtrl,
                  onAction: widget.onAction,
                  delta: second != null
                      ? (widget.pointsDeltas[second.user.id] ?? 0)
                      : 0,
                  deltaKey: second != null
                      ? widget.deltaAnimKeys[second.user.id]
                      : null,
                ),
              ),
              Expanded(
                child: _PodiumMember(
                  entry: first,
                  rank: first?.rank ?? 0,
                  height: 74,
                  crowned: first?.rank == 1,
                  barAnim: _bar1Anim,
                  avatarAnim: _avatar1Anim,
                  numberAnim: _number1Anim,
                  glowCtrl: _glowCtrl,
                  onAction: widget.onAction,
                  delta: first != null
                      ? (widget.pointsDeltas[first.user.id] ?? 0)
                      : 0,
                  deltaKey: first != null
                      ? widget.deltaAnimKeys[first.user.id]
                      : null,
                ),
              ),
              Expanded(
                child: _PodiumMember(
                  entry: third,
                  rank: third?.rank ?? 0,
                  height: 44,
                  topOffset: 18,
                  barAnim: _bar3Anim,
                  avatarAnim: _avatar3Anim,
                  numberAnim: _number3Anim,
                  glowCtrl: _glowCtrl,
                  onAction: widget.onAction,
                  delta: third != null
                      ? (widget.pointsDeltas[third.user.id] ?? 0)
                      : 0,
                  deltaKey: third != null
                      ? widget.deltaAnimKeys[third.user.id]
                      : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PodiumMember extends StatelessWidget {
  final _RankedResult? entry;
  final int rank;
  final double height;
  final bool crowned;
  final double topOffset;
  final Animation<double> barAnim;
  final Animation<double> avatarAnim;
  final Animation<double> numberAnim;
  final AnimationController glowCtrl;
  final void Function(_CardAction, UserModel)? onAction;
  final int delta;
  final Key? deltaKey;

  const _PodiumMember({
    required this.entry,
    required this.rank,
    required this.height,
    required this.barAnim,
    required this.avatarAnim,
    required this.numberAnim,
    required this.glowCtrl,
    this.crowned = false,
    this.topOffset = 0,
    this.onAction,
    this.delta = 0,
    this.deltaKey,
  });

  static const _kOrbitR = 44.0;
  static const _kCenter = 53.0;

  List<Widget> _sparkles(double progress) {
    const count = 6;
    return List.generate(count, (i) {
      final angle = (i / count) * 2 * math.pi + progress * 2 * math.pi;
      final opacity =
          (0.45 + math.sin(progress * math.pi * 2 + i) * 0.35).clamp(0.0, 1.0);
      return Positioned(
        left: _kCenter + math.cos(angle) * _kOrbitR - 6,
        top: _kCenter + math.sin(angle) * _kOrbitR - 6,
        child: Opacity(
          opacity: opacity,
          child: Icon(
            i.isEven ? Icons.star_rounded : Icons.auto_awesome_rounded,
            size: 9.0 + (i % 3) * 2.0,
            color: const Color(0xFFFFD44D),
          ),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    if (entry == null) return const SizedBox(height: 120);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white70 : const Color(0xFF64748B);

    final podiumGrad = switch (rank) {
      1 => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFFFD700), Color(0xFFC08B22)],
        ),
      2 => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFCDD3DA), Color(0xFF6A748B)],
        ),
      _ => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFBF8754), Color(0xFF8C5A2A)],
        ),
    };

    final hasDelta = delta != 0;
    final isGain = delta > 0;

    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.topCenter,
      children: [
        AnimatedBuilder(
          animation:
              Listenable.merge([barAnim, avatarAnim, numberAnim, glowCtrl]),
          builder: (context, _) {
            final avatarScale = avatarAnim.value.clamp(0.0, 1.25);
            final barProgress = barAnim.value;
            final glow = glowCtrl.value;

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(height: topOffset),
                if (crowned)
                  Transform.scale(
                    scale: 1.0 + glow * 0.18,
                    child: const Padding(
                      padding: EdgeInsets.only(bottom: 2),
                      child: Icon(Icons.workspace_premium_rounded,
                          color: Color(0xFFFFD44D), size: 26),
                    ),
                  ),
                Transform.scale(
                  scale: avatarScale,
                  child: crowned
                      ? SizedBox(
                          width: _kCenter * 2,
                          height: _kCenter * 2,
                          child: Stack(
                            clipBehavior: Clip.none,
                            alignment: Alignment.center,
                            children: [
                              Container(
                                width: 72,
                                height: 72,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  boxShadow: [
                                    BoxShadow(
                                      color: const Color(0xFFFFD44D).withValues(
                                        alpha:
                                            (0.25 + glow * 0.4).clamp(0.0, 1.0),
                                      ),
                                      blurRadius: 18 + glow * 12,
                                      spreadRadius: 4 + glow * 5,
                                    ),
                                  ],
                                ),
                              ),
                              CircleAvatar(
                                radius: 30,
                                backgroundColor: Colors.white,
                                child: CircleAvatar(
                                  radius: 27,
                                  backgroundImage:
                                      entry!.user.photoUrl != null &&
                                              entry!.user.photoUrl!
                                                  .trim()
                                                  .isNotEmpty
                                          ? NetworkImage(
                                              entry!.user.photoUrl!.trim())
                                          : null,
                                  backgroundColor: _avatarColor(entry!.user),
                                  child: (entry!.user.photoUrl != null &&
                                          entry!.user.photoUrl!
                                              .trim()
                                              .isNotEmpty)
                                      ? null
                                      : Text(
                                          entry!.name.characters.first,
                                          style: GoogleFonts.plusJakartaSans(
                                            fontWeight: FontWeight.w800,
                                            color: Colors.white,
                                          ),
                                        ),
                                ),
                              ),
                              ..._sparkles(glow),
                            ],
                          ),
                        )
                      : CircleAvatar(
                          radius: 24,
                          backgroundColor: Colors.white,
                          child: CircleAvatar(
                            radius: 21,
                            backgroundImage: entry!.user.photoUrl != null &&
                                    entry!.user.photoUrl!.trim().isNotEmpty
                                ? NetworkImage(entry!.user.photoUrl!.trim())
                                : null,
                            backgroundColor: _avatarColor(entry!.user),
                            child: (entry!.user.photoUrl != null &&
                                    entry!.user.photoUrl!.trim().isNotEmpty)
                                ? null
                                : Text(
                                    entry!.name.characters.first,
                                    style: GoogleFonts.plusJakartaSans(
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                          ),
                        ),
                ),
                const SizedBox(height: 4),
                Text(
                  entry!.name,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    color: textPrimary,
                    fontSize: crowned ? 14 : 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  entry!.facultyAcronym,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    color: textSecondary,
                    fontSize: 10,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${entry!.points} pts',
                  style: GoogleFonts.plusJakartaSans(
                    color: const Color(0xFF4A85FF),
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (onAction != null)
                  PopupMenuButton<_CardAction>(
                    color: isDark ? const Color(0xFF0D1A43) : Colors.white,
                    tooltip: 'More',
                    padding: EdgeInsets.zero,
                    iconSize: 18,
                    onSelected: (action) => onAction!(action, entry!.user),
                    icon: Icon(Icons.more_horiz_rounded,
                        color: textSecondary, size: 18),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: _CardAction.viewPortfolio,
                        child: Text('View Portfolio',
                            style: GoogleFonts.plusJakartaSans(
                                color: textPrimary,
                                fontWeight: FontWeight.w600)),
                      ),
                      PopupMenuItem(
                        value: _CardAction.viewProfile,
                        child: Text('View Profile',
                            style: GoogleFonts.plusJakartaSans(
                                color: textPrimary,
                                fontWeight: FontWeight.w600)),
                      ),
                      PopupMenuItem(
                        value: _CardAction.message,
                        child: Row(
                          children: [
                            const Icon(Icons.chat_bubble_outline_rounded,
                                size: 16, color: Color(0xFF4A85FF)),
                            const SizedBox(width: 8),
                            Text('Message',
                                style: GoogleFonts.plusJakartaSans(
                                    color: textPrimary,
                                    fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                    ],
                  ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(8)),
                  child: Transform(
                    alignment: Alignment.bottomCenter,
                    transform: Matrix4.diagonal3Values(1, barProgress, 1),
                    child: Container(
                      width: 56,
                      height: height,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        gradient: podiumGrad,
                        borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(8)),
                      ),
                      child: Transform.scale(
                        scale: (numberAnim.value.clamp(0.0, 1.35)) *
                            (1.0 + math.sin(glow * math.pi) * 0.07),
                        child: Transform.translate(
                          offset: Offset(
                            0,
                            math.sin(glow * math.pi + (rank - 1) * 0.9) * 3.5,
                          ),
                          child: Text(
                            '$rank',
                            style: GoogleFonts.spaceGrotesk(
                              color: Colors.white,
                              fontSize: 32,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
        // ── Points-change overlay ─────────────────────────────────────────
        if (hasDelta && deltaKey != null)
          Positioned(
            top: topOffset + (crowned ? 55 : 28),
            child: IgnorePointer(
              child: _FloatingPoints(key: deltaKey, delta: delta),
            ),
          ),
        if (isGain && deltaKey != null)
          Positioned(
            top: topOffset + (crowned ? 45 : 18),
            child: IgnorePointer(
              child: _StarBurst(key: ValueKey('sb_$deltaKey')),
            ),
          ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Ranks 4+ list
// ─────────────────────────────────────────────────────────────────────────────

class _RanksCard extends StatelessWidget {
  final List<_RankedResult> entries;
  final String? currentUserId;
  final void Function(_CardAction, UserModel) onAction;
  final Map<String, int> pointsDeltas;
  final Map<String, Key> deltaAnimKeys;

  const _RanksCard({
    required this.entries,
    required this.currentUserId,
    required this.onAction,
    this.pointsDeltas = const {},
    this.deltaAnimKeys = const {},
  });

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white70 : const Color(0xFF64748B);
    return Container(
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.06)
            : Colors.white.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        children: entries.asMap().entries.map((entry) {
          final index = entry.key;
          final row = entry.value;
          final isMe = currentUserId != null && row.user.id == currentUserId;

          return _GamifiedRow(
            index: index,
            delta: pointsDeltas[row.user.id] ?? 0,
            deltaKey: deltaAnimKeys[row.user.id],
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                border: index == entries.length - 1
                    ? null
                    : Border(
                        bottom: BorderSide(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : const Color(0xFFE2E8F0),
                        ),
                      ),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 26,
                    child: Text(
                      '${row.rank}',
                      style: GoogleFonts.plusJakartaSans(
                        color: textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  CircleAvatar(
                    radius: 16,
                    backgroundImage: row.user.photoUrl != null &&
                            row.user.photoUrl!.trim().isNotEmpty
                        ? NetworkImage(row.user.photoUrl!.trim())
                        : null,
                    backgroundColor: _avatarColor(row.user),
                    child: (row.user.photoUrl != null &&
                            row.user.photoUrl!.trim().isNotEmpty)
                        ? null
                        : Text(
                            row.name.characters.first,
                            style: GoogleFonts.plusJakartaSans(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 12,
                            ),
                          ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                row.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.plusJakartaSans(
                                  color: textPrimary,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            if (isMe)
                              Container(
                                margin: const EdgeInsets.only(left: 6),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color:
                                      AppColors.primary.withValues(alpha: 0.25),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  'YOU',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        Text(
                          row.facultyAcronym,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.plusJakartaSans(
                            color: textSecondary,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    '${row.points} pts',
                    style: GoogleFonts.plusJakartaSans(
                      color: const Color(0xFF4A85FF),
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                  PopupMenuButton<_CardAction>(
                    color: isDark ? const Color(0xFF0D1A43) : Colors.white,
                    tooltip: 'More',
                    onSelected: (action) => onAction(action, row.user),
                    icon: Icon(Icons.more_vert_rounded,
                        color: textSecondary, size: 18),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: _CardAction.viewPortfolio,
                        child: Text(
                          'View Portfolio',
                          style: GoogleFonts.plusJakartaSans(
                              color: textPrimary, fontWeight: FontWeight.w600),
                        ),
                      ),
                      PopupMenuItem(
                        value: _CardAction.viewProfile,
                        child: Text(
                          'View Profile',
                          style: GoogleFonts.plusJakartaSans(
                              color: textPrimary, fontWeight: FontWeight.w600),
                        ),
                      ),
                      PopupMenuItem(
                        value: _CardAction.message,
                        child: Row(
                          children: [
                            const Icon(Icons.chat_bubble_outline_rounded,
                                size: 16, color: Color(0xFF4A85FF)),
                            const SizedBox(width: 8),
                            Text(
                              'Message',
                              style: GoogleFonts.plusJakartaSans(
                                  color: textPrimary,
                                  fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        }).toList(growable: false),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Gamified row: staggered entrance + points-change overlay
// ─────────────────────────────────────────────────────────────────────────────

class _GamifiedRow extends StatefulWidget {
  final Widget child;
  final int index;
  final int delta;
  final Key? deltaKey;

  const _GamifiedRow({
    required this.child,
    required this.index,
    this.delta = 0,
    this.deltaKey,
  });

  @override
  State<_GamifiedRow> createState() => _GamifiedRowState();
}

class _GamifiedRowState extends State<_GamifiedRow> {
  bool _show = false;
  int _displayDelta = 0;
  Key? _animKey;

  @override
  void initState() {
    super.initState();
    Future.delayed(Duration(milliseconds: 300 + widget.index * 60), () {
      if (mounted) setState(() => _show = true);
    });
    if (widget.delta != 0) {
      _displayDelta = widget.delta;
      _animKey = widget.deltaKey ?? UniqueKey();
    }
  }

  @override
  void didUpdateWidget(_GamifiedRow old) {
    super.didUpdateWidget(old);
    if (widget.delta != 0 && widget.deltaKey != old.deltaKey) {
      setState(() {
        _displayDelta = widget.delta;
        _animKey = widget.deltaKey ?? UniqueKey();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasDelta = _displayDelta != 0;
    final isGain = _displayDelta > 0;
    final flashColor = isGain
        ? const Color(0xFF10B981).withValues(alpha: 0.13)
        : const Color(0xFFEF4444).withValues(alpha: 0.11);

    return AnimatedOpacity(
      duration: const Duration(milliseconds: 350),
      opacity: _show ? 1.0 : 0.0,
      child: AnimatedSlide(
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
        offset: _show ? Offset.zero : const Offset(0.12, 0),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            if (hasDelta)
              Positioned.fill(
                child: _FlashHighlight(key: _animKey, color: flashColor),
              ),
            widget.child,
            if (hasDelta)
              Positioned(
                right: 54,
                top: -13,
                child: IgnorePointer(
                  child: _FloatingPoints(key: _animKey, delta: _displayDelta),
                ),
              ),
            if (hasDelta && isGain)
              Positioned(
                right: 36,
                top: -6,
                child: IgnorePointer(
                  child: _StarBurst(
                    key: _animKey != null
                        ? ValueKey('sb_${_animKey.toString()}')
                        : null,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Points pop-up label: floats up and fades out
// ─────────────────────────────────────────────────────────────────────────────

class _FloatingPoints extends StatefulWidget {
  final int delta;
  const _FloatingPoints({super.key, required this.delta});

  @override
  State<_FloatingPoints> createState() => _FloatingPointsState();
}

class _FloatingPointsState extends State<_FloatingPoints>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _slideUp;
  late final Animation<double> _fade;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..forward();
    _slideUp = Tween<double>(begin: 0, end: -52).animate(
      CurvedAnimation(parent: _ctrl, curve: Curves.easeOut),
    );
    _fade = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(
        parent: _ctrl,
        curve: const Interval(0.50, 1.0, curve: Curves.easeIn),
      ),
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isGain = widget.delta > 0;
    final color = isGain ? const Color(0xFF10B981) : const Color(0xFFEF4444);
    final sign = isGain ? '+' : '';

    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, __) => Opacity(
        opacity: _fade.value.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, _slideUp.value),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(999),
              boxShadow: [
                BoxShadow(
                  color: color.withValues(alpha: 0.38),
                  blurRadius: 10,
                  spreadRadius: 1,
                ),
              ],
            ),
            child: Text(
              '$sign${widget.delta} pts',
              style: GoogleFonts.plusJakartaSans(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Star burst: radial particles on gain
// ─────────────────────────────────────────────────────────────────────────────

class _StarBurst extends StatefulWidget {
  const _StarBurst({super.key});

  @override
  State<_StarBurst> createState() => _StarBurstState();
}

class _StarBurstState extends State<_StarBurst>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const count = 8;
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, __) {
        final t = _ctrl.value;
        return SizedBox(
          width: 80,
          height: 80,
          child: Stack(
            clipBehavior: Clip.none,
            children: List.generate(count, (i) {
              final angle = (i / count) * 2 * math.pi;
              final dist = Curves.easeOut.transform(t) * 38.0;
              final opacity = (1.0 - t).clamp(0.0, 1.0);
              final size = 8.0 + (i % 3) * 2.0;
              return Positioned(
                left: 40 + math.cos(angle) * dist - size / 2,
                top: 40 + math.sin(angle) * dist - size / 2,
                child: Opacity(
                  opacity: opacity,
                  child: Icon(
                    i.isEven ? Icons.star_rounded : Icons.auto_awesome_rounded,
                    size: size,
                    color: i.isEven
                        ? const Color(0xFFFFD44D)
                        : const Color(0xFF10B981),
                  ),
                ),
              );
            }),
          ),
        );
      },
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Row flash highlight: briefly tints background then fades
// ─────────────────────────────────────────────────────────────────────────────

class _FlashHighlight extends StatefulWidget {
  final Color color;
  const _FlashHighlight({super.key, required this.color});

  @override
  State<_FlashHighlight> createState() => _FlashHighlightState();
}

class _FlashHighlightState extends State<_FlashHighlight>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, __) {
        final t = _ctrl.value;
        // Peak at 15%, then fade
        final opacity =
            t < 0.15 ? t / 0.15 : (1.0 - (t - 0.15) / 0.85).clamp(0.0, 1.0);
        return ColoredBox(
          color: widget.color.withValues(alpha: opacity),
        );
      },
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// In-memory WAV audio source for just_audio
// ─────────────────────────────────────────────────────────────────────────────

class _WavBytesSource extends StreamAudioSource {
  final Uint8List _bytes;
  _WavBytesSource(this._bytes);

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final s = start ?? 0;
    final e = end ?? _bytes.length;
    return StreamAudioResponse(
      sourceLength: _bytes.length,
      contentLength: e - s,
      offset: s,
      contentType: 'audio/wav',
      stream: Stream.value(_bytes.sublist(s, e)),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// My rank card
// ─────────────────────────────────────────────────────────────────────────────

class _MyRankCard extends StatelessWidget {
  final int rank;
  final String title;
  final String displayName;
  final String? photoUrl;
  final String faculty;
  final int points;
  final int threshold;
  final double progress;

  const _MyRankCard({
    required this.rank,
    required this.title,
    required this.displayName,
    this.photoUrl,
    required this.faculty,
    required this.points,
    required this.threshold,
    required this.progress,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final grad = isDark
        ? const [Color(0xFF2452E8), Color(0xFF16379B)]
        : const [Color(0xFF3B82F6), Color(0xFF2563EB)];
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: grad,
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Text(
                title,
                style: GoogleFonts.plusJakartaSans(
                  color: Colors.white70,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              TweenAnimationBuilder<double>(
                duration: const Duration(milliseconds: 900),
                curve: Curves.easeOutCubic,
                tween: Tween(
                  begin: rank <= 0 ? 0.0 : (rank + 15).toDouble(),
                  end: rank <= 0 ? 0.0 : rank.toDouble(),
                ),
                builder: (context, val, _) => Text(
                  rank <= 0 ? '-' : '#${val.round()}',
                  style: GoogleFonts.plusJakartaSans(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              CircleAvatar(
                radius: 16,
                backgroundImage: photoUrl != null && photoUrl!.trim().isNotEmpty
                    ? NetworkImage(photoUrl!.trim())
                    : null,
                backgroundColor: Colors.white24,
                child: photoUrl != null && photoUrl!.trim().isNotEmpty
                    ? null
                    : const Icon(Icons.person_rounded, color: Colors.white),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      displayName,
                      style: GoogleFonts.plusJakartaSans(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    Text(
                      faculty,
                      style: GoogleFonts.plusJakartaSans(
                        color: Colors.white70,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                '$points pts',
                style: GoogleFonts.plusJakartaSans(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                  fontSize: 20,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TweenAnimationBuilder<double>(
            duration: const Duration(milliseconds: 1200),
            curve: Curves.easeOutCubic,
            tween: Tween(begin: 0.0, end: progress),
            builder: (context, value, _) => Column(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    minHeight: 6,
                    value: value,
                    backgroundColor: Colors.white24,
                    valueColor:
                        const AlwaysStoppedAnimation<Color>(Colors.white),
                  ),
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    '${(value * threshold).round()} / $threshold pts threshold',
                    style: GoogleFonts.plusJakartaSans(
                      color: Colors.white70,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Helpers / data models
// ─────────────────────────────────────────────────────────────────────────────

enum _CardAction { viewPortfolio, viewProfile, message }

class _RankedUser {
  final UserModel user;
  final double baseScore;

  const _RankedUser({required this.user, required this.baseScore});
}

class _RankedResult {
  final UserModel user;
  final double baseScore;
  final int points;
  final int rank;

  const _RankedResult({
    required this.user,
    required this.baseScore,
    required this.points,
    required this.rank,
  });

  String get name {
    final d = (user.displayName ?? '').trim();
    return d.isNotEmpty ? d : user.email;
  }

  String get faculty {
    final f = (user.profile?.faculty ?? '').trim();
    return f.isEmpty ? 'Faculty not set' : f;
  }

  String get facultyAcronym => _facultyAcronym(faculty);
}

Color _avatarColor(UserModel user) {
  final seed =
      (user.displayName ?? user.email).runes.fold<int>(0, (a, b) => a + b);
  const palette = <Color>[
    Color(0xFF2A6CF0),
    Color(0xFF09A66D),
    Color(0xFF7C4DFF),
    Color(0xFFFFB300),
    Color(0xFFEC4899),
    Color(0xFF0EA5E9),
    Color(0xFF10B981),
    Color(0xFFF59E0B),
  ];
  return palette[seed % palette.length];
}

String _facultyAcronym(String facultyName) {
  final normalized = facultyName.trim();
  if (normalized.isEmpty || normalized == 'Faculty not set') {
    return 'N/A';
  }

  const knownAcronyms = <String, String>{
    'Faculty of Computing and Informatics': 'FCI',
    'Faculty of Computing and Informatic': 'FCI',
    'Faculty of Science': 'FOS',
    'Faculty of Engineering': 'FENG',
    'Faculty of Education': 'FED',
    'Faculty of Social Sciences': 'FSS',
    'Faculty of Environmental Sciences': 'FES',
    'Faculty of Business and Management Sciences': 'FBMS',
    'Faculty of Agriculture': 'FOA',
    'Faculty of Law': 'LAW',
    'Faculty of Medicine': 'FOM',
  };

  final direct = knownAcronyms[normalized];
  if (direct != null) {
    return direct;
  }

  final words = normalized
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .where((word) => !{'of', 'and', '&', 'the'}.contains(word.toLowerCase()))
      .toList(growable: false);

  if (words.isEmpty) {
    return normalized.toUpperCase().characters.take(4).toString();
  }

  return words
      .map((word) => word.characters.first.toUpperCase())
      .join()
      .characters
      .take(5)
      .toString();
}
