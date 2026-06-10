// lib/features/feed/bloc/feed_cubit.dart
//
// MUST StarTrack — Feed Cubit
//
// Manages the home feed: pagination, optimistic likes,
// filter state, create-post flow.
//
// Optimistic Like pattern (HCI — Feedback):
//   1. User taps like → likePost() called
//   2. Cubit immediately emits updated post list with toggled
//      like state (UI updates in <16ms — user sees it instantly)
//   3. PostDao.toggleLike() runs async in background (SQLite)
//   4. SyncQueueDao.enqueue() schedules Firestore write
//   5. If step 3/4 fails → rollback to previous state + error snackbar
//
// Pagination (cursor-based):
//   • loadMore() called when ListView reaches bottom
//   • Uses createdAt of last item as cursor
//   • hasMore flag stops unnecessary calls

import 'dart:async';
import 'dart:math';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';
import '../../../data/local/dao/activity_log_dao.dart';
import '../../../core/utils/media_path_utils.dart';
import '../../../data/local/schema/database_schema.dart';
import '../../../data/local/dao/comment_dao.dart';
import '../../../data/local/dao/post_dao.dart';
import '../../../data/local/dao/recommendation_log_dao.dart';
import '../../../data/local/dao/sync_queue_dao.dart';
import '../../../data/local/dao/user_dao.dart';
import '../../../core/router/route_guards.dart';
import '../../../core/utils/video_cache_utils.dart';
import '../../../data/models/post_model.dart';
import '../../../data/models/skill_pattern_model.dart';
import '../../../data/remote/firestore_service.dart';
import '../../../data/remote/recommender_service.dart';
import '../../../data/remote/skill_pattern_service.dart';
import '../../../data/remote/sync_service.dart';
import '../../auth/bloc/auth_cubit.dart';

// ── States ────────────────────────────────────────────────────────────────────

abstract class FeedState extends Equatable {
  const FeedState();
  @override
  List<Object?> get props => [];
}

class FeedInitial extends FeedState {
  const FeedInitial();
}

class FeedLoading extends FeedState {
  const FeedLoading();
}

class FeedLoaded extends FeedState {
  final List<PostModel> posts;
  final bool hasMore;
  final bool isLoadingMore;
  final FeedFilter filter;

  const FeedLoaded({
    required this.posts,
    this.hasMore = true,
    this.isLoadingMore = false,
    this.filter = const FeedFilter(),
  });

  FeedLoaded copyWith({
    List<PostModel>? posts,
    bool? hasMore,
    bool? isLoadingMore,
    FeedFilter? filter,
  }) =>
      FeedLoaded(
        posts: posts ?? this.posts,
        hasMore: hasMore ?? this.hasMore,
        isLoadingMore: isLoadingMore ?? this.isLoadingMore,
        filter: filter ?? this.filter,
      );

  @override
  List<Object?> get props => [posts, hasMore, isLoadingMore, filter];
}

class FeedError extends FeedState {
  final String message;
  const FeedError(this.message);
  @override
  List<Object?> get props => [message];
}

class PublishPostResult extends Equatable {
  final bool savedLocally;
  final bool syncedRemotely;
  final String message;

  const PublishPostResult({
    required this.savedLocally,
    required this.syncedRemotely,
    required this.message,
  });

  @override
  List<Object?> get props => [savedLocally, syncedRemotely, message];
}

/// Active filter criteria for the feed.
class FeedFilter extends Equatable {
  final String? faculty;
  final String? category;
  final String? type; // 'project' | 'opportunity' | null = all
  final String? recency;
  final bool groupsOnly;
  final bool savedOnly;
  final bool followingOnly;
  final String? searchedUserId;
  final String? searchedUserName;

  const FeedFilter({
    this.faculty,
    this.category,
    this.type,
    this.recency,
    this.groupsOnly = false,
    this.savedOnly = false,
    this.followingOnly = false,
    this.searchedUserId,
    this.searchedUserName,
  });

  bool get isActive =>
      faculty != null ||
      category != null ||
      type != null ||
      recency != null ||
      groupsOnly ||
      savedOnly ||
      followingOnly ||
      searchedUserId != null;

  FeedFilter copyWith({
    String? faculty,
    String? category,
    String? type,
    String? recency,
    bool? groupsOnly,
    bool? savedOnly,
    bool? followingOnly,
    String? searchedUserId,
    String? searchedUserName,
    bool clearFaculty = false,
    bool clearCategory = false,
    bool clearType = false,
    bool clearRecency = false,
    bool clearGroupsOnly = false,
    bool clearSavedOnly = false,
    bool clearFollowingOnly = false,
    bool clearSearchedUser = false,
  }) =>
      FeedFilter(
        faculty: clearFaculty ? null : faculty ?? this.faculty,
        category: clearCategory ? null : category ?? this.category,
        type: clearType ? null : type ?? this.type,
        recency: clearRecency ? null : recency ?? this.recency,
        groupsOnly: clearGroupsOnly ? false : groupsOnly ?? this.groupsOnly,
        savedOnly: clearSavedOnly ? false : savedOnly ?? this.savedOnly,
        followingOnly:
            clearFollowingOnly ? false : followingOnly ?? this.followingOnly,
        searchedUserId:
            clearSearchedUser ? null : searchedUserId ?? this.searchedUserId,
        searchedUserName: clearSearchedUser
            ? null
            : searchedUserName ?? this.searchedUserName,
      );

  @override
  List<Object?> get props => [
        faculty,
        category,
        type,
        recency,
        groupsOnly,
        savedOnly,
        followingOnly,
        searchedUserId,
        searchedUserName,
      ];
}

// ── Cubit ─────────────────────────────────────────────────────────────────────

class FeedCubit extends Cubit<FeedState> {
  final PostDao _postDao;
  final UserDao _userDao;
  final ActivityLogDao _activityLogDao;
  final CommentDao _commentDao;
  final RecommenderService _recommenderService;
  final SkillPatternService? _skillPatternService;
  final RecommendationLogDao? _recLogDao;
  final SyncQueueDao _syncQueue;
  final SyncService? _syncService;
  final String? _currentUserId;
  final AuthCubit? _authCubit;
  final FirestoreService? _firestore;
  StreamSubscription<AuthState>? _authSub;
  StreamSubscription<int>? _feedRealtimeSub;
  Timer? _feedRefreshDebounce;
  String? _lastObservedAuthUserId;
  DateTime? _lastSuccessfulLoadAt;
  DateTime? _lastHybridRerankAt;
  bool _hybridRerankInFlight = false;
  static const _pageSize = 40;
  static const _targetAuthorGroups = 12;
  static const _maxPrefetchPages = 6;
  static const _videoPrefetchBatchSize = 6;
  static const _fastStartVideoSampleSize = 18;
  static const _directPostSyncTimeout = Duration(seconds: 8);
  DateTime? _lastVideoPrefetchAt;
  String? _lastFeedUserId;
  final Set<String> _videoPrefetchedSources = <String>{};
  final Set<String> _videoPrefetchInFlight = <String>{};

  FeedCubit({
    PostDao? postDao,
    UserDao? userDao,
    ActivityLogDao? activityLogDao,
    CommentDao? commentDao,
    RecommenderService? recommenderService,
    SkillPatternService? skillPatternService,
    RecommendationLogDao? recLogDao,
    SyncQueueDao? syncQueue,
    SyncService? syncService,
    FirestoreService? firestore,
    String? currentUserId,
    AuthCubit? authCubit,
  })  : _postDao = postDao ?? PostDao(),
        _userDao = userDao ?? UserDao(),
        _activityLogDao = activityLogDao ?? ActivityLogDao(),
        _commentDao = commentDao ?? CommentDao(),
        _recommenderService = recommenderService ?? RecommenderService(),
        _skillPatternService = skillPatternService,
        _recLogDao = recLogDao,
        _syncQueue = syncQueue ?? SyncQueueDao(),
        _syncService = syncService,
        _firestore = firestore,
        _currentUserId = currentUserId,
        _authCubit = authCubit,
        super(const FeedInitial());

  void _ensureAuthListener() {
    if (_authSub != null) {
      return;
    }

    _lastObservedAuthUserId = _activeUserId;
    _authSub = _authCubit?.stream.listen((_) {
      final nextUserId = _activeUserId;
      if (nextUserId == _lastObservedAuthUserId) {
        return;
      }

      _lastObservedAuthUserId = nextUserId;
      // Always reset to "All" when auth identity changes so the new session
      // starts from an unfiltered feed. Users can then apply filters in UI.
      final shouldForceSync = nextUserId != null && nextUserId.isNotEmpty;
      unawaited(
        loadFeed(
          filter: const FeedFilter(),
          forceSync: shouldForceSync,
        ),
      );
    });
  }

  String? get _activeUserId => _authCubit?.currentUser?.id ?? _currentUserId;

  bool get _canViewPendingModeration {
    final user = _authCubit?.currentUser;
    if (user == null) return false;
    return user.role == UserRole.admin || user.role == UserRole.superAdmin;
  }

  void _emitIfOpen(FeedState nextState) {
    if (!isClosed) {
      emit(nextState);
    }
  }

  void _traceAction(
    String action,
    String step, {
    String? userId,
    Map<String, Object?> details = const {},
  }) {
    debugPrint(
      '=========== user=${userId ?? _activeUserId ?? 'guest'} action=$action step=$step ===========',
    );
    if (details.isNotEmpty) {
      debugPrint('[FeedCubit][$action][$step] $details');
    }
  }

  void _markRecommendationInteracted({
    required String userId,
    required String postId,
  }) {
    _recLogDao?.markInteracted(userId: userId, itemId: postId).catchError(
        (e) => debugPrint('[FeedCubit] rec interaction mark failed: $e'));
  }

  // ── Load first page ────────────────────────────────────────────────────────

  Future<void> ensureLoaded(
      {Duration staleAfter = const Duration(minutes: 2)}) async {
    _ensureAuthListener();

    final current = state;
    if (current is FeedInitial || current is FeedError) {
      await loadFeed();
      return;
    }

    if (current is! FeedLoaded) return;

    final loadedAt = _lastSuccessfulLoadAt;
    if (loadedAt == null) {
      _lastSuccessfulLoadAt = DateTime.now();
      unawaited(_syncFeedInBackground(filter: current.filter));
      return;
    }

    final age = DateTime.now().difference(loadedAt);
    if (age >= staleAfter) {
      unawaited(_syncFeedInBackground(filter: current.filter));
    }
  }

  Future<void> loadFeed({
    FeedFilter? filter,
    bool forceSync = false,
  }) async {
    _ensureAuthListener();
    final shouldForceSync = forceSync;
    final requestedFilter = filter ?? const FeedFilter();
    final activeUserId = _activeUserId;
    final isUserContextChanged = _lastFeedUserId != activeUserId;
    final shouldPrimeFastStart = _shouldPrimeFastStartVideos(
      filter: requestedFilter,
      isUserContextChanged: isUserContextChanged,
    );

    var didEmitFastStart = false;
    if (shouldPrimeFastStart) {
      didEmitFastStart = await _emitFastStartVideos(
        filter: requestedFilter,
      );
    }

    final shouldBlockForUserSwitch =
        isUserContextChanged && activeUserId != null && activeUserId.isNotEmpty;
    final shouldBlockWithLoading =
        !didEmitFastStart && (state is! FeedLoaded || shouldBlockForUserSwitch);
    if (shouldBlockWithLoading) {
      _emitIfOpen(const FeedLoading());
    }

    try {
      final startTime = DateTime.now();
      debugPrint(
        '[FeedCubit] loadFeed starting '
        'filter=${requestedFilter.type ?? 'all'} '
        'user=${_activeUserId ?? 'guest'} '
        'at=${startTime.millisecondsSinceEpoch}',
      );
      final f = requestedFilter;

      if (shouldForceSync) {
        await _syncService?.syncRemoteToLocal(postLimit: _pageSize * 2);
        if (isClosed) return;
        final syncEndTime = DateTime.now();
        debugPrint(
          '[FeedCubit] loadFeed sync finished '
          'filter=${requestedFilter.type ?? 'all'} '
          'user=${_activeUserId ?? 'guest'} '
          'syncDuration=${syncEndTime.difference(startTime).inMilliseconds}ms',
        );
      }

      final batch = await _loadGroupedBatch(
        filter: f,
        existingAuthorIds: const <String>{},
        useHybridRanking: false,
      );
      final queryEndTime = DateTime.now();
      debugPrint(
        '[FeedCubit] loadFeed query finished '
        'posts=${batch.posts.length} '
        'totalDuration=${queryEndTime.difference(startTime).inMilliseconds}ms',
      );
      final previous = state;
      final stablePosts = previous is FeedLoaded && previous.filter == f
          ? _stabilizeVideoFeedTransition(
              filter: f,
              previousPosts: previous.posts,
              nextPosts: batch.posts,
            )
          : batch.posts;
      _emitIfOpen(FeedLoaded(
        posts: stablePosts,
        hasMore: batch.hasMore,
        filter: f,
      ));
      _lastFeedUserId = _activeUserId;
      _lastSuccessfulLoadAt = DateTime.now();
      _startFeedRealtimeWatcher();
      _prefetchAuthenticatedVideos(batch.posts);

      unawaited(_maybeRerankWithHybrid(filter: f));

      if (!shouldForceSync) {
        unawaited(_syncFeedInBackground(filter: f));
      }
    } catch (e) {
      debugPrint('Feed load error: $e');
      if (state is! FeedLoaded) {
        _emitIfOpen(const FeedError(
          'Could not load your feed right now. Please try again.',
        ));
      }
    }
  }

  bool _shouldPrimeFastStartVideos({
    required FeedFilter filter,
    required bool isUserContextChanged,
  }) {
    if (filter.isActive) return false;

    final current = state;
    if (current is FeedLoaded &&
        current.posts.isNotEmpty &&
        !isUserContextChanged) {
      return false;
    }
    return true;
  }

  Future<bool> _emitFastStartVideos({
    required FeedFilter filter,
  }) async {
    final uid = _activeUserId;
    if (uid != null && uid.isNotEmpty) {
      final didSeedFaculty = await _emitFacultyVideoFastStart(filter: filter);
      if (didSeedFaculty) {
        return true;
      }
    }
    return _emitGlobalVideoFastStart(filter: filter);
  }

  Future<bool> _emitFacultyVideoFastStart({
    required FeedFilter filter,
  }) async {
    try {
      final faculty = await _resolveViewerFaculty();
      if (faculty == null || faculty.isEmpty) return false;

      final facultyPosts = await _postDao.getFeedPage(
        pageSize: _pageSize * 2,
        filterFaculty: faculty,
        currentUserId: _activeUserId,
        includePendingForAdmin: _canViewPendingModeration,
      );
      final videoPool = facultyPosts
          .where((post) => !_isExpiredAdvert(post))
          .where(_isVideoPost)
          .toList(growable: false);
      if (videoPool.isEmpty) return false;

      final randomized = List<PostModel>.from(videoPool)..shuffle(Random());
      final seeded =
          randomized.take(_fastStartVideoSampleSize).toList(growable: false);
      final hasMore = videoPool.length > seeded.length;

      _emitIfOpen(FeedLoaded(
        posts: seeded,
        hasMore: hasMore,
        filter: filter,
      ));
      _lastFeedUserId = _activeUserId;
      _startFeedRealtimeWatcher();
      _prefetchAuthenticatedVideos(seeded);
      debugPrint(
        '[FeedCubit] fast-start seeded '
        'faculty=$faculty videos=${seeded.length}',
      );
      return true;
    } catch (e) {
      debugPrint('[FeedCubit] fast-start skipped: $e');
      return false;
    }
  }

  Future<bool> _emitGlobalVideoFastStart({
    required FeedFilter filter,
  }) async {
    try {
      final posts = await _postDao.getFeedPage(
        pageSize: _pageSize * 2,
        currentUserId: _activeUserId,
        includePendingForAdmin: _canViewPendingModeration,
      );
      final videoPool = posts
          .where((post) => !_isExpiredAdvert(post))
          .where(_isVideoPost)
          .toList(growable: false);
      if (videoPool.isEmpty) return false;

      final randomized = List<PostModel>.from(videoPool)..shuffle(Random());
      final seeded =
          randomized.take(_fastStartVideoSampleSize).toList(growable: false);
      final hasMore = videoPool.length > seeded.length;

      _emitIfOpen(FeedLoaded(
        posts: seeded,
        hasMore: hasMore,
        filter: filter,
      ));
      _lastFeedUserId = _activeUserId;
      _startFeedRealtimeWatcher();
      _prefetchAuthenticatedVideos(seeded);
      debugPrint(
        '[FeedCubit] fast-start seeded '
        'scope=global videos=${seeded.length}',
      );
      return true;
    } catch (e) {
      debugPrint('[FeedCubit] global fast-start skipped: $e');
      return false;
    }
  }

  Future<String?> _resolveViewerFaculty() async {
    final fromAuth = _authCubit?.currentUser?.profile?.faculty?.trim();
    if (fromAuth != null && fromAuth.isNotEmpty) {
      return fromAuth;
    }

    final uid = _activeUserId;
    if (uid == null || uid.isEmpty) return null;
    final localUser = await _userDao.getUserById(uid);
    final fromLocal = localUser?.profile?.faculty?.trim();
    if (fromLocal == null || fromLocal.isEmpty) return null;
    return fromLocal;
  }

  Future<void> _syncFeedInBackground({required FeedFilter filter}) async {
    try {
      await _syncService?.syncRemoteToLocal(postLimit: _pageSize * 2);
      if (isClosed) return;

      final current = state;
      if (current is FeedLoaded && current.filter != filter) {
        return;
      }

      final refreshedBatch = await _loadGroupedBatch(
        filter: filter,
        existingAuthorIds: const <String>{},
        useHybridRanking: false,
      );

      final latest = state;
      if (latest is FeedLoaded && latest.filter == filter) {
        final stablePosts = _stabilizeVideoFeedTransition(
          filter: filter,
          previousPosts: latest.posts,
          nextPosts: refreshedBatch.posts,
        );
        _emitIfOpen(latest.copyWith(
          posts: stablePosts,
          hasMore: refreshedBatch.hasMore,
        ));
        _lastFeedUserId = _activeUserId;
        _lastSuccessfulLoadAt = DateTime.now();
        unawaited(_maybeRerankWithHybrid(filter: filter));
      }
    } catch (e) {
      debugPrint('[FeedCubit] background sync failed: $e');
    }
  }

  // ── Load next page ─────────────────────────────────────────────────────────

  Future<void> loadMore() async {
    final current = state;
    if (current is! FeedLoaded) return;
    if (!current.hasMore || current.isLoadingMore) return;

    _emitIfOpen(current.copyWith(isLoadingMore: true));

    try {
      final batch = await _loadGroupedBatch(
        filter: current.filter,
        afterCursor: current.posts.isNotEmpty
            ? current.posts.last.createdAt.millisecondsSinceEpoch
            : null,
        existingAuthorIds: current.posts.map((post) => post.authorId).toSet(),
      );

      _emitIfOpen(current.copyWith(
        posts: [...current.posts, ...batch.posts],
        hasMore: batch.hasMore,
        isLoadingMore: false,
      ));
      _prefetchAuthenticatedVideos(batch.posts);
    } catch (e) {
      _emitIfOpen(current.copyWith(isLoadingMore: false));
    }
  }

  void _prefetchAuthenticatedVideos(List<PostModel> posts) {
    final uid = _activeUserId;
    if (uid == null || uid.isEmpty) return;
    if (posts.isEmpty) return;

    final lastRun = _lastVideoPrefetchAt;
    if (lastRun != null &&
        DateTime.now().difference(lastRun) < const Duration(seconds: 20)) {
      return;
    }
    _lastVideoPrefetchAt = DateTime.now();

    var scheduled = 0;
    for (final post in posts) {
      final source = _resolveVideoSource(post);
      if (source == null) continue;
      if (_videoPrefetchedSources.contains(source)) continue;
      if (!_videoPrefetchInFlight.add(source)) continue;

      scheduled++;
      unawaited(() async {
        try {
          await resolveVideoFile(getPreferredPlaybackSource(source));
          _videoPrefetchedSources.add(source);
        } catch (_) {
          // Best effort prefetch: keep playback path resilient on failures.
        } finally {
          _videoPrefetchInFlight.remove(source);
        }
      }());

      if (scheduled >= _videoPrefetchBatchSize) {
        break;
      }
    }
  }

  String? _resolveVideoSource(PostModel post) {
    for (final mediaUrl in post.mediaUrls) {
      if (_isVideoCandidate(mediaUrl)) {
        return mediaUrl;
      }
    }

    final youtube = post.youtubeUrl?.trim();
    if (youtube != null && youtube.isNotEmpty && _isVideoCandidate(youtube)) {
      return youtube;
    }
    return null;
  }

  bool _isVideoCandidate(String source) {
    if (isVideoMediaPath(source)) return true;
    final lower = source.toLowerCase();
    // Only explicit video file extensions are a reliable signal.
    // Cloudinary's /video/upload/ CDN path is used for ALL media types,
    // so we cannot use it as a discriminator here either.
    return RegExp(r'\.(mp4|mov|m4v|3gp|webm|mkv)(\?|$)').hasMatch(lower);
  }

  Future<_FeedBatchResult> _loadGroupedBatch({
    required FeedFilter filter,
    required Set<String> existingAuthorIds,
    int? afterCursor,
    bool useHybridRanking = true,
  }) async {
    final collectedPosts = <PostModel>[];
    final seenPostIds = <String>{};
    final seenAuthorIds = <String>{...existingAuthorIds};

    var cursor = afterCursor;
    var hasMore = true;
    final currentUserId = _activeUserId;

    var enforceFollowingOnly = filter.followingOnly;
    Set<String> followedAuthorIds = const <String>{};
    if (enforceFollowingOnly) {
      if (currentUserId == null || currentUserId.isEmpty) {
        debugPrint(
          '[FeedCubit] followingOnly requested for guest; falling back to unfiltered feed.',
        );
        enforceFollowingOnly = false;
      } else {
        followedAuthorIds = await _postDao.getFollowedUserIds(currentUserId);
        if (followedAuthorIds.isEmpty) {
          return const _FeedBatchResult(posts: <PostModel>[], hasMore: false);
        }
      }
    }

    for (var page = 0; page < _maxPrefetchPages; page++) {
      final pagePosts = await _postDao.getFeedPage(
        pageSize: _pageSize,
        afterCursor: cursor,
        filterFaculty: filter.faculty,
        filterCategory: filter.category,
        filterType: filter.type,
        groupsOnly: filter.groupsOnly,
        savedOnly: filter.savedOnly,
        currentUserId: _activeUserId,
        includePendingForAdmin: _canViewPendingModeration,
      );

      if (pagePosts.isEmpty) {
        hasMore = false;
        break;
      }

      var scopedPagePosts = pagePosts;
      if (enforceFollowingOnly) {
        scopedPagePosts = scopedPagePosts
            .where((post) => followedAuthorIds.contains(post.authorId))
            .toList(growable: false);
      }
      if (filter.searchedUserId != null && filter.searchedUserId!.isNotEmpty) {
        scopedPagePosts = scopedPagePosts
            .where((post) => post.authorId == filter.searchedUserId)
            .toList(growable: false);
      }
      scopedPagePosts = scopedPagePosts
          .where((post) => !_isExpiredAdvert(post))
          .toList(growable: false);

      for (final post in scopedPagePosts) {
        if (seenPostIds.add(post.id)) {
          collectedPosts.add(post);
          seenAuthorIds.add(post.authorId);
        }
      }

      if (pagePosts.length < _pageSize) {
        hasMore = false;
        break;
      }

      cursor = pagePosts.last.createdAt.millisecondsSinceEpoch;

      if (seenAuthorIds.length >=
          existingAuthorIds.length + _targetAuthorGroups) {
        break;
      }
    }

    final rankedPosts = await _rankPosts(
      posts: collectedPosts,
      useHybrid: useHybridRanking && afterCursor == null,
    );

    var finalPosts = rankedPosts.isEmpty && collectedPosts.isNotEmpty
        ? collectedPosts
        : rankedPosts;

    if (filter.faculty != null && filter.faculty!.trim().isNotEmpty) {
      finalPosts = [...finalPosts]..shuffle(Random());
    }

    debugPrint(
      '[FeedCubit] ✅ batch ready — '
      'raw=${collectedPosts.length} ranked=${rankedPosts.length} '
      'serving=${finalPosts.length} '
      'filter=${filter.type ?? 'all'} user=${_activeUserId ?? 'guest'}',
    );

    return _FeedBatchResult(posts: finalPosts, hasMore: hasMore);
  }

  Future<void> _maybeRerankWithHybrid({
    required FeedFilter filter,
    Duration minInterval = const Duration(minutes: 3),
  }) async {
    if (_hybridRerankInFlight) return;

    final current = state;
    if (current is! FeedLoaded || current.filter != filter) return;
    if (current.posts.isEmpty) return;
    if (_activeUserId == null || _activeUserId!.isEmpty) return;

    final last = _lastHybridRerankAt;
    if (last != null && DateTime.now().difference(last) < minInterval) {
      return;
    }

    _hybridRerankInFlight = true;
    try {
      final reranked = await _rankPosts(
        posts: current.posts,
        useHybrid: true,
      );

      final latest = state;
      if (latest is FeedLoaded && latest.filter == filter) {
        final stablePosts = _stabilizeVideoFeedTransition(
          filter: filter,
          previousPosts: latest.posts,
          nextPosts: reranked,
        );
        _emitIfOpen(latest.copyWith(posts: stablePosts));
        _lastFeedUserId = _activeUserId;
        _lastHybridRerankAt = DateTime.now();
      }
    } catch (e) {
      debugPrint('[FeedCubit] hybrid rerank skipped: $e');
    } finally {
      _hybridRerankInFlight = false;
    }
  }

  Future<List<PostModel>> _rankPosts({
    required List<PostModel> posts,
    required bool useHybrid,
  }) async {
    final log = StringBuffer();
    log.writeln('');
    log.writeln('══════════════════════════════════════════════════════');
    log.writeln('  📊 RECOMMENDATION ENGINE');
    log.writeln('══════════════════════════════════════════════════════');
    log.writeln('  Candidates : ${posts.length}');

    // ── Fallback helper ─────────────────────────────────────────────────────
    List<PostModel> dateSorted([List<PostModel>? input]) => ([
          ...(input ?? posts)
        ]..sort((a, b) => b.createdAt.compareTo(a.createdAt)));

    if (posts.isEmpty) {
      log.writeln('  ⚠  Nothing to rank — list is empty');
      log.writeln('══════════════════════════════════════════════════════');
      debugPrint(log.toString());
      return posts;
    }

    // ── User context ─────────────────────────────────────────────────────────
    final currentUserId = _activeUserId;
    if (currentUserId == null || currentUserId.isEmpty) {
      log.writeln('  User       : guest (unauthenticated)');
      log.writeln('  Strategy   : date-descending (no profile available)');
      final sorted = dateSorted();
      log.writeln('  ✓ Serving  : ${sorted.length} posts (newest → oldest)');
      log.writeln('══════════════════════════════════════════════════════');
      debugPrint(log.toString());
      return sorted;
    }

    final uidTail = currentUserId.length > 8
        ? '…${currentUserId.substring(currentUserId.length - 8)}'
        : currentUserId;
    log.writeln('  User       : $uidTail');

    final user = await _userDao.getUserById(currentUserId);
    if (user == null || user.profile == null) {
      log.writeln(
          '  Profile    : ⚠  not found in local DB (sync may still be running)');
      log.writeln('  Strategy   : date-descending fallback');
      final sorted = dateSorted();
      log.writeln('  ✓ Serving  : ${sorted.length} posts (newest → oldest)');
      log.writeln('══════════════════════════════════════════════════════');
      debugPrint(log.toString());
      return sorted;
    }

    // ── Profile summary ───────────────────────────────────────────────────────
    final profile = user.profile!;
    final skills = profile.skills;
    final skillPreview = skills.isEmpty
        ? 'none'
        : '${skills.take(3).join(', ')}${skills.length > 3 ? ' (+${skills.length - 3} more)' : ''}';
    log.writeln('  Role       : ${user.role.name}');
    log.writeln('  Faculty    : ${profile.faculty ?? 'unknown'}');
    log.writeln('  Program    : ${profile.programName ?? 'unknown'}');
    log.writeln('  Skills     : $skillPreview');

    // ── Activity signals ──────────────────────────────────────────────────────
    final recentlyViewedCategories =
        await _activityLogDao.getRecentCategorySignals(currentUserId);
    final recentlyViewedFaculties =
        await _activityLogDao.getRecentFacultySignals(currentUserId);
    final recentSearchTerms =
        await _activityLogDao.getRecentSearchTerms(currentUserId);
    final postRatingSignals =
        await _activityLogDao.getPostRatingSignalsForPosts(
      posts.map((post) => post.id).toList(),
    );
    final commentSnippetsByPost =
        await _commentDao.getRecentCommentSnippetsForPosts(
      posts.map((post) => post.id).toList(),
    );
    log.writeln(
        '  Viewed cats: ${recentlyViewedCategories.isEmpty ? 'none yet' : recentlyViewedCategories.take(4).join(', ')}');
    log.writeln(
        '  Faculty int: ${recentlyViewedFaculties.isEmpty ? 'none yet' : recentlyViewedFaculties.take(4).join(', ')}');
    log.writeln(
        '  Searches   : ${recentSearchTerms.isEmpty ? 'none yet' : recentSearchTerms.take(4).join(', ')}');
    log.writeln(
        '  Ratings    : lecturer=${postRatingSignals.lecturerRatings.length}, student=${postRatingSignals.studentRatings.length}');
    log.writeln(
        '  Comments   : snippets for ${commentSnippetsByPost.length} post(s)');

    // ── Stage 1: video candidate queue (behavior + preference filter) ──────
    final videoQueue = _recommenderService.buildFeedVideoQueue(
      user: user,
      candidates: posts,
      recentlyViewedCategories: recentlyViewedCategories,
      recentlyViewedFaculties: recentlyViewedFaculties,
      recentSearchTerms: recentSearchTerms,
    );
    final eligibleVideoIds = videoQueue
        .where((item) => item.isEligible)
        .map((item) => item.post.id)
        .toSet();
    final filteredPool = posts.where((post) {
      if (!_isVideoPost(post)) return true;
      return eligibleVideoIds.contains(post.id);
    }).toList(growable: false);
    final candidatePool = filteredPool.isEmpty ? posts : filteredPool;

    final eligibleVideos = videoQueue.where((item) => item.isEligible).length;
    final droppedVideos = videoQueue.length - eligibleVideos;
    log.writeln(
        '  Queue      : videos=${videoQueue.length}, eligible=$eligibleVideos, dropped=$droppedVideos');
    if (videoQueue.isNotEmpty) {
      final preview = videoQueue
          .take(3)
          .map((item) =>
              '${item.post.id}:${item.eligibilityScore.toStringAsFixed(2)}${item.isEligible ? '✓' : 'x'}')
          .join(' | ');
      log.writeln('  Queue top3 : $preview');
    }

    log.writeln(
        '  Mode       : ${useHybrid ? 'hybrid (local + OpenAI rerank)' : 'local scoring only'}');
    log.writeln('──────────────────────────────────────────────────────');

    SkillPatternResult? skillPatterns;
    if (_skillPatternService != null) {
      skillPatterns = await _skillPatternService.buildFromContext(
        userSkills: user.profile?.skills ?? const <String>[],
        candidatePosts: candidatePool,
        mode: useHybrid ? 'personalized' : 'feed',
      );
      log.writeln(
          '  Skill AI   : source=${skillPatterns.source}, clusters=${skillPatterns.clusters.length}, skills=${skillPatterns.normalizedSkills.length}');
    }

    // ── Run ranker ────────────────────────────────────────────────────────────
    List<RecommendedPost> ranked;
    HybridRerankDiagnostics? hybridDiagnostics;
    if (useHybrid) {
      final hybrid = await _recommenderService.rankHybridWithDiagnostics(
        user: user,
        candidates: candidatePool,
        skillPatterns: skillPatterns,
        recentlyViewedCategories: recentlyViewedCategories,
        recentlyViewedFaculties: recentlyViewedFaculties,
        recentSearchTerms: recentSearchTerms,
        lecturerRatingsByPost: postRatingSignals.lecturerRatings,
        studentRatingsByPost: postRatingSignals.studentRatings,
        commentSnippetsByPost: commentSnippetsByPost,
        allowProxyFallback: true,
      );
      ranked = hybrid.posts;
      hybridDiagnostics = hybrid.diagnostics;
      log.writeln(
        '  OpenAI     : configured=${hybridDiagnostics.openAiConfigured ? 1 : 0}, '
        'attempted=${hybridDiagnostics.openAiAttempted ? 1 : 0}, '
        'succeeded=${hybridDiagnostics.openAiSucceeded ? 1 : 0}, '
        'rows=${hybridDiagnostics.rankingRows}, '
        'status=${hybridDiagnostics.reason}',
      );
    } else {
      ranked = _recommenderService.rankLocally(
        user: user,
        candidates: candidatePool,
        skillPatterns: skillPatterns,
        recentlyViewedCategories: recentlyViewedCategories,
        recentlyViewedFaculties: recentlyViewedFaculties,
        recentSearchTerms: recentSearchTerms,
        lecturerRatingsByPost: postRatingSignals.lecturerRatings,
        studentRatingsByPost: postRatingSignals.studentRatings,
        commentSnippetsByPost: commentSnippetsByPost,
      );
    }

    // ── Log ranked results ────────────────────────────────────────────────────
    const maxLogRows = 5;
    if (ranked.isNotEmpty) {
      final logCount = ranked.length.clamp(0, maxLogRows);
      log.writeln('  Ranked ${ranked.length} post(s) — top $logCount shown:');
      for (var i = 0; i < logCount; i++) {
        final r = ranked[i];
        final scoreStr = r.score.toStringAsFixed(3);
        final title = r.post.title.length > 32
            ? '${r.post.title.substring(0, 29)}…'
            : r.post.title;
        final reasons = r.reasons.isEmpty ? 'baseline' : r.reasons.join(', ');
        log.writeln('    #${i + 1}  [$scoreStr]  "$title"');
        log.writeln('           signals: $reasons');
      }
      if (ranked.length > maxLogRows) {
        log.writeln(
            '    … ${ranked.length - maxLogRows} more post(s) below threshold');
      }
    } else {
      log.writeln(
          '  ⚠  Ranker returned 0 results (unexpected) — applying date fallback');
    }

    log.writeln('──────────────────────────────────────────────────────');

    // ── Guarantee non-empty result ────────────────────────────────────────────
    if (ranked.isEmpty) {
      final sorted = dateSorted(candidatePool);
      log.writeln('  FALLBACK   : date-descending (${sorted.length} posts)');
      log.writeln('══════════════════════════════════════════════════════');
      debugPrint(log.toString());
      return sorted;
    }

    final rankedPosts = ranked.map((entry) => entry.post).toList();
    final fairnessAdjusted = _injectCrossFacultyVideoFairness(
      posts: rankedPosts,
      homeFaculty: profile.faculty,
    );

    final movedSlots = _countMovedSlots(rankedPosts, fairnessAdjusted);
    if (movedSlots > 0) {
      await _activityLogDao.logAction(
        userId: currentUserId,
        action: 'feed_fairness_injected',
        entityType: DatabaseSchema.tablePosts,
        metadata: {
          'strategy': 'cross_faculty_video_3_to_1',
          'movedSlots': movedSlots,
          'candidateCount': rankedPosts.length,
        },
      );
    }

    log.writeln(
        '  ✓ Serving  : ${fairnessAdjusted.length} posts (ranked order)');
    log.writeln('══════════════════════════════════════════════════════');
    debugPrint(log.toString());

    // Log top 25 scored posts to recommendation_logs (SQLite + Firestore)
    if (_recLogDao != null && ranked.isNotEmpty) {
      final queueEntries = videoQueue.take(25).map((item) {
        final queueReasons = <String>[
          ...item.reasons,
          'queue_score:${item.eligibilityScore.toStringAsFixed(3)}',
          'queue_eligible:${item.isEligible ? 1 : 0}',
        ];
        return RecommendationLogEntry(
          userId: currentUserId,
          itemId: item.post.id,
          itemType: 'post',
          algorithm: 'feed_video_queue',
          score: item.eligibilityScore,
          reasons: queueReasons,
        );
      }).toList();

      final algoLabel = useHybrid ? 'hybrid' : 'local';
      final entries = [
        ...queueEntries,
        ...ranked.take(25).map((r) => RecommendationLogEntry(
              userId: currentUserId,
              itemId: r.post.id,
              itemType: 'post',
              algorithm: algoLabel,
              score: r.score,
              reasons: [
                ...r.reasons,
                if (hybridDiagnostics != null)
                  'openai_status:${hybridDiagnostics.reason}',
                if (hybridDiagnostics != null)
                  'openai_rows:${hybridDiagnostics.rankingRows}',
              ],
            )),
      ];
      _recLogDao.insertBatch(entries).catchError(
            (e) => debugPrint('[FeedCubit] rec log failed: $e'),
          );
    }

    return fairnessAdjusted;
  }

  List<PostModel> _injectCrossFacultyVideoFairness({
    required List<PostModel> posts,
    required String? homeFaculty,
  }) {
    final normalizedHomeFaculty = homeFaculty?.trim().toLowerCase();
    if (normalizedHomeFaculty == null || normalizedHomeFaculty.isEmpty) {
      return posts;
    }

    final otherFacultyVideos = posts.where((post) {
      final postFaculty = post.faculty?.trim().toLowerCase();
      return _isVideoPost(post) &&
          postFaculty != null &&
          postFaculty.isNotEmpty &&
          postFaculty != normalizedHomeFaculty;
    }).toList(growable: false);

    if (otherFacultyVideos.isEmpty || posts.length < 4) {
      return posts;
    }

    final exploreQueue = List<PostModel>.from(otherFacultyVideos)
      ..shuffle(Random());
    final exploreIds = exploreQueue.map((post) => post.id).toSet();
    final baseQueue = posts
        .where((post) => !exploreIds.contains(post.id))
        .toList(growable: false);
    if (baseQueue.length < 3) {
      return posts;
    }

    final rebuilt = <PostModel>[];
    final emitted = <String>{};
    var contentSinceExplore = 0;

    for (final post in baseQueue) {
      if (emitted.add(post.id)) {
        rebuilt.add(post);
        contentSinceExplore++;
      }

      if (contentSinceExplore >= 3 && exploreQueue.isNotEmpty) {
        final explorePost = exploreQueue.removeAt(0);
        if (emitted.add(explorePost.id)) {
          rebuilt.add(explorePost);
        }
        contentSinceExplore = 0;
      }
    }

    for (final post in exploreQueue) {
      if (emitted.add(post.id)) {
        rebuilt.add(post);
      }
    }

    return rebuilt.length == posts.length ? rebuilt : posts;
  }

  bool _isVideoPost(PostModel post) {
    if (post.youtubeUrl != null && post.youtubeUrl!.trim().isNotEmpty) {
      return true;
    }
    for (final url in post.mediaUrls) {
      if (isVideoMediaPath(url)) return true;
      final lower = url.toLowerCase();
      if (RegExp(r'\.(mp4|mov|m4v|3gp|webm|mkv)(\?|$)').hasMatch(lower)) {
        return true;
      }
    }
    return false;
  }

  List<PostModel> _stabilizeVideoFeedTransition({
    required FeedFilter filter,
    required List<PostModel> previousPosts,
    required List<PostModel> nextPosts,
  }) {
    if (filter.isActive) return nextPosts;
    if (previousPosts.isEmpty) return nextPosts;
    if (nextPosts.isEmpty) return previousPosts;

    final previousVideos =
        previousPosts.where(_isVideoPost).toList(growable: false);
    final hasPreviousVideos = previousVideos.isNotEmpty;
    final hasNextVideos = nextPosts.any(_isVideoPost);
    if (!hasPreviousVideos) {
      return nextPosts;
    }

    if (!hasNextVideos) {
      // Keep currently playable videos visible and append fresh feed data.
      final merged = <PostModel>[];
      final seenIds = <String>{};
      for (final post in previousVideos) {
        if (seenIds.add(post.id)) {
          merged.add(post);
        }
      }
      for (final post in nextPosts) {
        if (seenIds.add(post.id)) {
          merged.add(post);
        }
      }
      return merged;
    }

    // Background recommendation refreshes should not reorder the video queue
    // a viewer is already moving through. Preserve existing video slots and
    // append newly recommended videos behind them.
    final nextById = {for (final post in nextPosts) post.id: post};
    final stableVideos = <PostModel>[];
    final stableVideoIds = <String>{};
    for (final previousVideo in previousVideos) {
      if (stableVideoIds.add(previousVideo.id)) {
        stableVideos.add(nextById[previousVideo.id] ?? previousVideo);
      }
    }
    for (final nextPost in nextPosts) {
      if (_isVideoPost(nextPost) && stableVideoIds.add(nextPost.id)) {
        stableVideos.add(nextPost);
      }
    }

    final merged = <PostModel>[];
    final seenIds = <String>{};
    var stableVideoIndex = 0;
    for (final nextPost in nextPosts) {
      if (_isVideoPost(nextPost)) {
        while (stableVideoIndex < stableVideos.length) {
          final stableVideo = stableVideos[stableVideoIndex++];
          if (seenIds.add(stableVideo.id)) {
            merged.add(stableVideo);
            break;
          }
        }
      } else if (seenIds.add(nextPost.id)) {
        merged.add(nextPost);
      }
    }

    while (stableVideoIndex < stableVideos.length) {
      final stableVideo = stableVideos[stableVideoIndex++];
      if (seenIds.add(stableVideo.id)) {
        merged.add(stableVideo);
      }
    }

    for (final post in nextPosts) {
      if (seenIds.add(post.id)) {
        merged.add(post);
      }
    }

    return merged;
  }

  int _countMovedSlots(List<PostModel> original, List<PostModel> adjusted) {
    if (original.length != adjusted.length) return 0;
    var moved = 0;
    for (var i = 0; i < original.length; i++) {
      if (original[i].id != adjusted[i].id) moved++;
    }
    return moved;
  }

  bool _isExpiredAdvert(PostModel post) {
    if (post.type != 'advert') return false;
    final deadline = post.opportunityDeadline;
    if (deadline == null) return false;
    return deadline.isBefore(DateTime.now());
  }

  Future<void> ratePost({
    required PostModel post,
    required int stars,
  }) async {
    final current = state;
    if (current is! FeedLoaded) return;
    final currentUserId = _activeUserId;
    if (currentUserId == null || currentUserId.isEmpty) {
      debugPrint('[FeedCubit] Ignoring rating because user is guest.');
      return;
    }

    final safeStars = stars.clamp(1, 5);
    final role = _authCubit?.currentUser?.role.name ?? 'student';

    // Find the post and optimistically update rating state
    final index = current.posts.indexWhere((p) => p.id == post.id);
    if (index == -1) return;

    final original = current.posts[index];
    final optimistic = original.copyWith(
      isRatedByMe: true,
      myRatingStars: safeStars,
    );

    final updatedPosts = List<PostModel>.from(current.posts)
      ..[index] = optimistic;
    _emitIfOpen(current.copyWith(posts: updatedPosts));

    try {
      await _activityLogDao.logAction(
        userId: currentUserId,
        action: 'rate_post',
        entityType: DatabaseSchema.tablePosts,
        entityId: post.id,
        metadata: {
          'stars': safeStars,
          'rater_role': role,
          'post_title': post.title,
          'author_id': post.authorId,
        },
      );
      _markRecommendationInteracted(userId: currentUserId, postId: post.id);

      await _syncQueue.enqueue(
        operation: 'create',
        entity: 'post_ratings',
        entityId:
            '${currentUserId}_${post.id}_${DateTime.now().millisecondsSinceEpoch}',
        payload: {
          'post_id': post.id,
          'user_id': currentUserId,
          'stars': safeStars,
          'rater_role': role,
          'author_id': post.authorId,
          'post_title': post.title,
          'rater_name': _authCubit?.currentUser?.displayName ??
              _authCubit?.currentUser?.email ??
              'Someone',
          'rated_at': DateTime.now().toIso8601String(),
        },
      );

      await _postDao.updatePostActionState(
        postId: post.id,
        isRatedByMe: true,
        myRatingStars: safeStars,
      );

      unawaited(_syncService?.processPendingSync());
      debugPrint(
        '[FeedCubit] Rating logged post=${post.id} stars=$safeStars role=$role',
      );
    } catch (e) {
      debugPrint('[FeedCubit] ratePost failed: $e');
      // Rollback on error
      final rollback = List<PostModel>.from(current.posts)..[index] = original;
      _emitIfOpen(current.copyWith(posts: rollback));
    }
  }

  /// Increments comment count and emits updated post state
  Future<void> addCommentToPost(String postId) async {
    final current = state;
    if (current is! FeedLoaded) return;

    final index = current.posts.indexWhere((p) => p.id == postId);
    if (index == -1) return;

    final original = current.posts[index];
    final optimistic = original.copyWith(
      commentCount: original.commentCount + 1,
    );

    final updatedPosts = List<PostModel>.from(current.posts)
      ..[index] = optimistic;
    _emitIfOpen(current.copyWith(posts: updatedPosts));

    debugPrint(
        '[FeedCubit] Comment added to post=$postId new count=${optimistic.commentCount}');
  }

  Future<void> recordPostView(String postId) async {
    final current = state;
    if (current is! FeedLoaded) return;

    final currentUserId = _activeUserId;
    if (currentUserId == null || currentUserId.isEmpty) {
      return;
    }

    final index = current.posts.indexWhere((p) => p.id == postId);
    if (index == -1) return;

    final original = current.posts[index];
    if (original.isViewedByMe) {
      _traceAction(
        'view',
        'already_viewed',
        userId: currentUserId,
        details: {
          'postId': postId,
        },
      );
      return;
    }

    _traceAction(
      'view',
      'ui_open',
      userId: currentUserId,
      details: {
        'postId': postId,
        'authorId': original.authorId,
      },
    );

    final optimistic = original.copyWith(
      isViewedByMe: true,
      viewCount: original.viewCount + 1,
    );
    final updatedPosts = List<PostModel>.from(current.posts)
      ..[index] = optimistic;
    _emitIfOpen(current.copyWith(posts: updatedPosts));
    _traceAction(
      'view',
      'render_optimistic',
      userId: currentUserId,
      details: {
        'postId': postId,
        'viewCount': optimistic.viewCount,
      },
    );

    try {
      final isNewView = await _postDao.recordUniqueView(
        postId: postId,
        userId: currentUserId,
      );

      if (!isNewView) {
        final correctedPosts = List<PostModel>.from(current.posts)
          ..[index] = original.copyWith(isViewedByMe: true);
        _emitIfOpen(current.copyWith(posts: correctedPosts));
        _traceAction(
          'view',
          'already_persisted',
          userId: currentUserId,
          details: {
            'postId': postId,
          },
        );
        return;
      }

      await _postDao.incrementViewCount(postId);
      _markRecommendationInteracted(userId: currentUserId, postId: postId);
      await _activityLogDao.logAction(
        userId: currentUserId,
        action: 'view_post',
        entityType: DatabaseSchema.tablePosts,
        entityId: original.id,
        metadata: {
          'post_title': original.title,
          'author_id': original.authorId,
          'post_type': original.type,
          'faculty': original.faculty,
        },
      );
      _traceAction(
        'view',
        'local_persisted',
        userId: currentUserId,
        details: {
          'postId': postId,
          'viewCount': optimistic.viewCount,
        },
      );

      if (original.type == 'advert') {
        await _activityLogDao.logAction(
          userId: currentUserId,
          action: 'view_advert',
          entityType: DatabaseSchema.tablePosts,
          entityId: original.id,
          metadata: {
            'post_title': original.title,
            'target_faculty': original.faculty,
            'deadline': original.opportunityDeadline?.toIso8601String(),
          },
        );
      }

      await _syncQueue.enqueue(
        operation: 'create',
        entity: 'post_views',
        entityId: '${currentUserId}_${original.id}',
        payload: {
          'viewer_id': currentUserId,
          'viewer_name': _authCubit?.currentUser?.displayName ??
              _authCubit?.currentUser?.email ??
              'Someone',
          'author_id': original.authorId,
          'post_id': original.id,
          'post_title': original.title,
        },
      );
      _traceAction(
        'view',
        'remote_queued',
        userId: currentUserId,
        details: {
          'postId': postId,
          'authorId': original.authorId,
        },
      );

      unawaited(_syncService?.processPendingSync());
    } catch (e) {
      _traceAction(
        'view',
        'failed',
        userId: currentUserId,
        details: {
          'postId': postId,
          'error': e.toString(),
        },
      );
      final rollback = List<PostModel>.from(current.posts)..[index] = original;
      _emitIfOpen(current.copyWith(posts: rollback));
    }
  }

  /// Sets collaboration request state and emits updated post
  Future<void> requestCollaborationWithPost(String postId,
      {String? message}) async {
    final current = state;
    if (current is! FeedLoaded) return;
    final currentUserId = _activeUserId;
    if (currentUserId == null || currentUserId.isEmpty) return;

    final index = current.posts.indexWhere((p) => p.id == postId);
    if (index == -1) return;

    final original = current.posts[index];
    if (original.authorId == currentUserId) {
      _traceAction(
        'collaborate',
        'blocked_self_target',
        userId: currentUserId,
        details: {'postId': postId, 'authorId': original.authorId},
      );
      return;
    }

    _traceAction(
      'collaborate',
      'ui_tap',
      userId: currentUserId,
      details: {
        'postId': postId,
        'authorId': original.authorId,
      },
    );
    final optimistic = original.copyWith(
      hasCollaborationRequest: true,
    );

    final updatedPosts = List<PostModel>.from(current.posts)
      ..[index] = optimistic;
    _emitIfOpen(current.copyWith(posts: updatedPosts));
    _traceAction(
      'collaborate',
      'render_optimistic',
      userId: currentUserId,
      details: {
        'postId': postId,
        'hasCollaborationRequest': optimistic.hasCollaborationRequest,
      },
    );

    try {
      await _postDao.persistCollaborationRequest(
        senderId: currentUserId,
        receiverId: original.authorId,
        postId: postId,
        message: message,
      );
      _markRecommendationInteracted(userId: currentUserId, postId: postId);
      _traceAction(
        'collaborate',
        'local_persisted',
        userId: currentUserId,
        details: {
          'postId': postId,
          'receiverId': original.authorId,
        },
      );
      await _postDao.updatePostActionState(
        postId: postId,
        hasCollaborationRequest: true,
      );
      _traceAction(
        'collaborate',
        'render_state_saved',
        userId: currentUserId,
        details: {
          'postId': postId,
          'hasCollaborationRequest': true,
        },
      );
    } catch (e) {
      _traceAction(
        'collaborate',
        'failed',
        userId: currentUserId,
        details: {
          'postId': postId,
          'error': e.toString(),
        },
      );
      final rollback = List<PostModel>.from(current.posts)..[index] = original;
      _emitIfOpen(current.copyWith(posts: rollback));
    }
  }

  /// Sets follow state when user follows post author
  Future<void> followAuthor(String postId) async {
    final current = state;
    if (current is! FeedLoaded) return;
    final currentUserId = _activeUserId;
    if (currentUserId == null || currentUserId.isEmpty) return;

    final index = current.posts.indexWhere((p) => p.id == postId);
    if (index == -1) return;

    final original = current.posts[index];
    _traceAction(
      'follow',
      'ui_tap',
      userId: currentUserId,
      details: {
        'postId': postId,
        'authorId': original.authorId,
      },
    );
    final optimistic = original.copyWith(
      isFollowingAuthor: true,
    );

    final updatedPosts = List<PostModel>.from(current.posts)
      ..[index] = optimistic;
    _emitIfOpen(current.copyWith(posts: updatedPosts));
    _traceAction(
      'follow',
      'render_optimistic',
      userId: currentUserId,
      details: {
        'postId': postId,
        'authorId': original.authorId,
        'isFollowingAuthor': optimistic.isFollowingAuthor,
      },
    );

    try {
      await _postDao.persistFollowRelationship(
        followerId: currentUserId,
        followeeId: original.authorId,
      );
      _traceAction(
        'follow',
        'local_persisted',
        userId: currentUserId,
        details: {
          'postId': postId,
          'authorId': original.authorId,
        },
      );

      await _activityLogDao.logAction(
        userId: currentUserId,
        action: 'follow_user',
        entityType: 'users',
        entityId: original.authorId,
        metadata: {
          'author_name': original.authorName,
          'post_title': original.title,
        },
      );
      _markRecommendationInteracted(userId: currentUserId, postId: postId);
      _traceAction(
        'follow',
        'activity_logged',
        userId: currentUserId,
        details: {
          'postId': postId,
          'authorId': original.authorId,
        },
      );

      await _syncQueue.enqueue(
        operation: 'create',
        entity: 'follows',
        entityId: '${currentUserId}_${original.authorId}',
        payload: {
          'follower_id': currentUserId,
          'followed_id': original.authorId,
          'follower_name': _authCubit?.currentUser?.displayName ??
              _authCubit?.currentUser?.email ??
              'Someone',
          'followed_at': DateTime.now().toIso8601String(),
        },
      );

      // Push follow immediately so receiver notifications are created
      // without waiting for a later connectivity event.
      unawaited(_syncService?.processPendingSync());
      _traceAction(
        'follow',
        'remote_queued',
        userId: currentUserId,
        details: {
          'postId': postId,
          'authorId': original.authorId,
        },
      );

      await _postDao.updatePostActionState(
        postId: postId,
        isFollowingAuthor: true,
      );
      _traceAction(
        'follow',
        'render_state_saved',
        userId: currentUserId,
        details: {
          'postId': postId,
          'authorId': original.authorId,
          'isFollowingAuthor': true,
        },
      );
    } catch (e) {
      _traceAction(
        'follow',
        'failed',
        userId: currentUserId,
        details: {
          'postId': postId,
          'authorId': original.authorId,
          'error': e.toString(),
        },
      );
      final rollback = List<PostModel>.from(current.posts)..[index] = original;
      _emitIfOpen(current.copyWith(posts: rollback));
    }
  }

  // ── Apply filters ──────────────────────────────────────────────────────────

  Future<void> unfollowAuthor(String postId) async {
    final current = state;
    if (current is! FeedLoaded) return;
    final currentUserId = _activeUserId;
    if (currentUserId == null || currentUserId.isEmpty) return;

    final index = current.posts.indexWhere((p) => p.id == postId);
    if (index == -1) return;

    final original = current.posts[index];
    if (original.authorId.isEmpty || original.authorId == currentUserId) {
      return;
    }

    _traceAction(
      'unfollow',
      'ui_tap',
      userId: currentUserId,
      details: {
        'postId': postId,
        'authorId': original.authorId,
        'followingOnly': current.filter.followingOnly,
      },
    );

    final updatedPosts = current.filter.followingOnly
        ? current.posts
            .where((post) => post.authorId != original.authorId)
            .toList(growable: false)
        : current.posts
            .map((post) => post.authorId == original.authorId
                ? post.copyWith(isFollowingAuthor: false)
                : post)
            .toList(growable: false);

    _emitIfOpen(current.copyWith(posts: updatedPosts));

    try {
      await _postDao.deleteFollowRelationship(
        followerId: currentUserId,
        followeeId: original.authorId,
      );
      await _postDao.updateAuthorFollowState(
        authorId: original.authorId,
        isFollowingAuthor: false,
      );

      try {
        await _activityLogDao.logAction(
          userId: currentUserId,
          action: 'unfollow_user',
          entityType: 'users',
          entityId: original.authorId,
          metadata: {
            'author_name': original.authorName,
            'post_title': original.title,
          },
        );
      } catch (_) {}

      await _syncQueue.enqueue(
        operation: 'delete',
        entity: 'follows',
        entityId: '${currentUserId}_${original.authorId}',
        payload: {
          'follower_id': currentUserId,
          'followed_id': original.authorId,
          'following_id': original.authorId,
          'unfollowed_at': DateTime.now().toIso8601String(),
        },
      );

      unawaited(_syncService?.processPendingSync());
      _traceAction(
        'unfollow',
        'remote_queued',
        userId: currentUserId,
        details: {
          'postId': postId,
          'authorId': original.authorId,
        },
      );
    } catch (e) {
      _traceAction(
        'unfollow',
        'failed',
        userId: currentUserId,
        details: {
          'postId': postId,
          'authorId': original.authorId,
          'error': e.toString(),
        },
      );
      _emitIfOpen(current);
    }
  }

  Future<void> applyFilter(FeedFilter filter) async {
    final userId = _activeUserId;
    final previous = state is FeedLoaded ? state as FeedLoaded : null;
    if (previous != null && previous.filter != filter) {
      var previewPosts = previous.posts;
      if (filter.followingOnly) {
        previewPosts = previewPosts
            .where((post) => post.isFollowingAuthor)
            .toList(growable: false);
      } else if (filter.faculty != null && filter.faculty!.trim().isNotEmpty) {
        final faculty = filter.faculty!.trim().toLowerCase();
        previewPosts = previewPosts.where((post) {
          final primary = post.faculty?.trim().toLowerCase();
          return primary == faculty ||
              post.faculties
                  .map((item) => item.trim().toLowerCase())
                  .contains(faculty);
        }).toList(growable: false);
      }

      _emitIfOpen(previous.copyWith(
        posts: previewPosts,
        hasMore: true,
        isLoadingMore: false,
        filter: filter,
      ));
    }

    if (userId != null && userId.isNotEmpty) {
      final previousFilter = previous?.filter ?? const FeedFilter();
      unawaited(_activityLogDao.logAction(
        userId: userId,
        action: 'feed_filter_applied',
        entityType: DatabaseSchema.tablePosts,
        entityId: filter.searchedUserId,
        metadata: {
          'from': {
            'faculty': previousFilter.faculty,
            'type': previousFilter.type,
            'groupsOnly': previousFilter.groupsOnly,
            'savedOnly': previousFilter.savedOnly,
            'followingOnly': previousFilter.followingOnly,
            'searchedUserId': previousFilter.searchedUserId,
          },
          'to': {
            'faculty': filter.faculty,
            'type': filter.type,
            'groupsOnly': filter.groupsOnly,
            'savedOnly': filter.savedOnly,
            'followingOnly': filter.followingOnly,
            'searchedUserId': filter.searchedUserId,
            'searchedUserName': filter.searchedUserName,
          },
        },
      ).catchError(
        (e) => debugPrint('[FeedCubit] filter activity log failed: $e'),
      ));
    }
    await loadFeed(filter: filter);
  }

  Future<void> clearFilters() async {
    await loadFeed(filter: const FeedFilter());
  }

  Future<void> refreshPostFromLocal(String postId) async {
    final current = state;
    if (current is! FeedLoaded) return;

    final index = current.posts.indexWhere((post) => post.id == postId);
    if (index == -1) return;

    try {
      final latest =
          await _postDao.getPostById(postId, currentUserId: _activeUserId);
      if (latest == null) return;

      final updated = List<PostModel>.from(current.posts)..[index] = latest;
      _emitIfOpen(current.copyWith(posts: updated));
    } catch (e) {
      debugPrint(
          '[FeedCubit] refreshPostFromLocal failed for post=$postId: $e');
    }
  }

  // ── Optimistic Like ────────────────────────────────────────────────────────

  Future<void> likePost(String postId) async {
    final current = state;
    if (current is! FeedLoaded) return;
    final currentUserId = _activeUserId;
    if (currentUserId == null || currentUserId.isEmpty) {
      debugPrint(
          '[FeedCubit] Ignoring like for post=$postId because no authenticated user is available.');
      return;
    }

    // 1. Find the target post and optimistically toggle
    final index = current.posts.indexWhere((p) => p.id == postId);
    if (index == -1) return;

    final original = current.posts[index];
    final wasLiked = original.isLikedByMe;
    final optimistic = original.copyWith(
      isLikedByMe: !wasLiked,
      likeCount: wasLiked
          ? (original.likeCount - 1).clamp(0, 999999)
          : original.likeCount + 1,
    );

    final updatedPosts = List<PostModel>.from(current.posts)
      ..[index] = optimistic;

    // 2. Emit immediately → user sees feedback in <16ms
    _emitIfOpen(current.copyWith(posts: updatedPosts));

    try {
      debugPrint(
        '[FeedCubit] Toggling like locally for post=$postId user=$currentUserId wasLiked=$wasLiked',
      );
      // 3. Persist locally
      final newCount = await _postDao.toggleLike(
        postId: postId,
        userId: currentUserId,
      );
      await _activityLogDao.logAction(
        userId: currentUserId,
        action: wasLiked ? 'unlike_post' : 'like_post',
        entityType: 'posts',
        entityId: postId,
        metadata: {
          'post_title': original.title,
          'author_id': original.authorId,
        },
      );
      if (!wasLiked) {
        _markRecommendationInteracted(userId: currentUserId, postId: postId);
      }

      // 4. Enqueue for Firestore sync
      final actionAtIso = DateTime.now().toIso8601String();
      await _syncQueue.enqueue(
        operation: wasLiked ? 'delete' : 'create',
        entity: 'likes',
        entityId: '${currentUserId}_$postId',
        payload: {
          'post_id': postId,
          'user_id': currentUserId,
          'is_liking': !wasLiked,
          'liked_at': actionAtIso,
          'like_count': newCount,
          'author_id': original.authorId,
          'post_title': original.title,
          'actor_name': _authCubit?.currentUser?.displayName ??
              _authCubit?.currentUser?.email ??
              'Someone',
        },
      );
      if (!wasLiked && original.isDislikedByMe) {
        await _syncQueue.enqueue(
          operation: 'delete',
          entity: 'dislikes',
          entityId: '${currentUserId}_$postId',
          payload: {
            'post_id': postId,
            'user_id': currentUserId,
            'is_disliking': false,
          },
        );
      }
      debugPrint(
        '[FeedCubit] Like queued for post=$postId user=$currentUserId isLiking=${!wasLiked} localCount=$newCount',
      );
      unawaited(_syncService?.processPendingSync());

      // 5. Update with DB-confirmed count
      final confirmed = current.posts.toList()
        ..[index] = optimistic.copyWith(likeCount: newCount);
      if (state is FeedLoaded) {
        _emitIfOpen((state as FeedLoaded).copyWith(posts: confirmed));
      }
    } catch (_) {
      debugPrint(
          '[FeedCubit] Like toggle failed for post=$postId user=$_currentUserId. Rolling back optimistic UI.');
      // 6. Rollback on failure
      if (state is FeedLoaded) {
        final rolled = (state as FeedLoaded).posts.toList()..[index] = original;
        _emitIfOpen((state as FeedLoaded).copyWith(posts: rolled));
      }
    }
  }

  Future<void> toggleSavePost(String postId) async {
    final current = state;
    if (current is! FeedLoaded) return;
    final currentUserId = _activeUserId;
    if (currentUserId == null || currentUserId.isEmpty) {
      debugPrint(
        '[FeedCubit] Ignoring save for post=$postId because no authenticated user is available.',
      );
      return;
    }

    final index = current.posts.indexWhere((p) => p.id == postId);
    if (index == -1) return;

    final original = current.posts[index];
    final wasSaved = original.isSavedByMe;
    final optimistic = original.copyWith(isSavedByMe: !wasSaved);

    final updatedPosts = List<PostModel>.from(current.posts)
      ..[index] = optimistic;
    _emitIfOpen(current.copyWith(posts: updatedPosts));

    try {
      await _postDao.updatePostActionState(
        postId: postId,
        isSavedByMe: !wasSaved,
      );
      await _activityLogDao.logAction(
        userId: currentUserId,
        action: wasSaved ? 'unsave_post' : 'save_post',
        entityType: 'posts',
        entityId: postId,
        metadata: {
          'post_title': original.title,
          'author_id': original.authorId
        },
      );
      if (!wasSaved) {
        _markRecommendationInteracted(userId: currentUserId, postId: postId);
      }
    } catch (e) {
      debugPrint('[FeedCubit] Save toggle failed for post=$postId: $e');
      if (state is FeedLoaded) {
        final rolled = (state as FeedLoaded).posts.toList()..[index] = original;
        _emitIfOpen((state as FeedLoaded).copyWith(posts: rolled));
      }
    }
  }

  // ── Optimistic Dislike ─────────────────────────────────────────────────────

  Future<void> dislikePost(String postId) async {
    final current = state;
    if (current is! FeedLoaded) return;
    final currentUserId = _activeUserId;
    if (currentUserId == null || currentUserId.isEmpty) return;

    final index = current.posts.indexWhere((p) => p.id == postId);
    if (index == -1) return;

    final original = current.posts[index];
    final wasDisliked = original.isDislikedByMe;
    final optimistic = original.copyWith(
      isDislikedByMe: !wasDisliked,
      dislikeCount: wasDisliked
          ? (original.dislikeCount - 1).clamp(0, 999999)
          : original.dislikeCount + 1,
    );

    final updatedPosts = List<PostModel>.from(current.posts)
      ..[index] = optimistic;
    _emitIfOpen(current.copyWith(posts: updatedPosts));

    try {
      final newCount = await _postDao.toggleDislike(
        postId: postId,
        userId: currentUserId,
      );
      await _activityLogDao.logAction(
        userId: currentUserId,
        action: wasDisliked ? 'undislike_post' : 'dislike_post',
        entityType: 'posts',
        entityId: postId,
        metadata: {
          'post_title': original.title,
          'author_id': original.authorId
        },
      );
      if (!wasDisliked) {
        _markRecommendationInteracted(userId: currentUserId, postId: postId);
      }
      await _syncQueue.enqueue(
        operation: wasDisliked ? 'delete' : 'create',
        entity: 'dislikes',
        entityId: '${currentUserId}_$postId',
        payload: {
          'post_id': postId,
          'user_id': currentUserId,
          'is_disliking': !wasDisliked,
          'dislike_count': newCount,
          'author_id': original.authorId,
        },
      );
      if (!wasDisliked && original.isLikedByMe) {
        await _syncQueue.enqueue(
          operation: 'delete',
          entity: 'likes',
          entityId: '${currentUserId}_$postId',
          payload: {
            'post_id': postId,
            'user_id': currentUserId,
            'is_liking': false,
          },
        );
      }
      unawaited(_syncService?.processPendingSync());
      final confirmed = current.posts.toList()
        ..[index] = optimistic.copyWith(dislikeCount: newCount);
      if (state is FeedLoaded) {
        _emitIfOpen((state as FeedLoaded).copyWith(posts: confirmed));
      }
    } catch (_) {
      if (state is FeedLoaded) {
        final rolled = (state as FeedLoaded).posts.toList()..[index] = original;
        _emitIfOpen((state as FeedLoaded).copyWith(posts: rolled));
      }
    }
  }

  // ── Publish new post ───────────────────────────────────────────────────────

  bool _hasPendingLocalMedia(PostModel post) {
    return post.mediaUrls.any(isLocalMediaPath);
  }

  Future<bool> _tryDirectPostSync(PostModel post,
      {required String context}) async {
    final firestore = _firestore;
    if (firestore == null || _hasPendingLocalMedia(post)) return false;

    try {
      await firestore.setPost(post).timeout(_directPostSyncTimeout);
      return true;
    } catch (error) {
      debugPrint('[FeedCubit] direct $context sync failed: $error');
      return false;
    }
  }

  Future<PublishPostResult> publishPost(PostModel post) async {
    try {
      await _postDao.insertPost(post);
      await _syncQueue.enqueue(
        operation: 'create',
        entity: 'posts',
        entityId: post.id,
        payload: post.toMap(),
      );
      // Prepend to current feed for instant visibility
      if (state is FeedLoaded) {
        final current = state as FeedLoaded;
        _emitIfOpen(current.copyWith(posts: [post, ...current.posts]));
      } else {
        await loadFeed();
      }

      final syncedThisPost = await _tryDirectPostSync(
        post,
        context: 'publish_post',
      );
      if (syncedThisPost) {
        unawaited(_syncService?.processPendingSync());
        final typeLabel = post.type == 'opportunity' ? 'Opportunity' : 'Post';
        return PublishPostResult(
          savedLocally: true,
          syncedRemotely: true,
          message: '$typeLabel published successfully.',
        );
      }

      final syncResult = await _syncService?.processPendingSync();
      if (syncResult != null &&
          syncResult.failed == 0 &&
          syncResult.remaining == 0) {
        return const PublishPostResult(
          savedLocally: true,
          syncedRemotely: true,
          message: 'Post published successfully and synced to Firebase.',
        );
      }

      if (syncResult != null && syncResult.failed > 0) {
        return PublishPostResult(
          savedLocally: true,
          syncedRemotely: false,
          message: _hasPendingLocalMedia(post)
              ? 'Post saved locally. Media upload or remote sync is still pending and will retry automatically.'
              : 'Post saved locally, but Firebase sync is waiting for connection. It will retry automatically.',
        );
      }

      return PublishPostResult(
        savedLocally: true,
        syncedRemotely: false,
        message: _hasPendingLocalMedia(post)
            ? 'Post saved locally. Media upload is still pending and will continue automatically.'
            : 'Post saved locally. Firebase sync is still pending.',
      );
    } catch (e) {
      debugPrint('Publish post error: $e');
      _emitIfOpen(const FeedError(
        'Could not publish your post right now. Please try again.',
      ));
      return const PublishPostResult(
        savedLocally: false,
        syncedRemotely: false,
        message: 'Could not publish your post right now. Please try again.',
      );
    }
  }

  // ── Refresh ────────────────────────────────────────────────────────────────

  Future<void> refresh() async {
    _ensureAuthListener();
    final currentFilter =
        state is FeedLoaded ? (state as FeedLoaded).filter : const FeedFilter();
    await loadFeed(filter: currentFilter, forceSync: true);
  }

  void _startFeedRealtimeWatcher() {
    if (_feedRealtimeSub != null || _firestore == null) return;
    _feedRealtimeSub = _firestore.watchRecentPostActivityTicks().listen((_) {
      _feedRefreshDebounce?.cancel();
      _feedRefreshDebounce = Timer(const Duration(milliseconds: 800), () {
        final current = state;
        if (current is FeedLoaded) {
          unawaited(_refreshFeedFromRealtimeTick(filter: current.filter));
        }
      });
    });
  }

  Future<void> _refreshFeedFromRealtimeTick({
    required FeedFilter filter,
  }) async {
    final current = state;
    if (current is! FeedLoaded) return;

    final candidatePostIds =
        current.posts.take(120).map((post) => post.id).toList(growable: false);

    try {
      await _syncService?.syncRealtimeInteractionSlices(
        candidatePostIds: candidatePostIds,
      );

      final refreshedBatch = await _loadGroupedBatch(
        filter: filter,
        existingAuthorIds: const <String>{},
        useHybridRanking: false,
      );

      final latest = state;
      if (latest is FeedLoaded && latest.filter == filter) {
        final stablePosts = _stabilizeVideoFeedTransition(
          filter: filter,
          previousPosts: latest.posts,
          nextPosts: refreshedBatch.posts,
        );
        _emitIfOpen(latest.copyWith(
          posts: stablePosts,
          hasMore: refreshedBatch.hasMore,
        ));
        _lastFeedUserId = _activeUserId;
        _lastSuccessfulLoadAt = DateTime.now();
      }
    } catch (e) {
      debugPrint('[FeedCubit] realtime feed refresh failed: $e');
    }
  }

  void _stopFeedRealtimeWatcher() {
    _feedRefreshDebounce?.cancel();
    _feedRefreshDebounce = null;
    _feedRealtimeSub?.cancel();
    _feedRealtimeSub = null;
  }

  @override
  Future<void> close() async {
    _stopFeedRealtimeWatcher();
    await _authSub?.cancel();
    _authSub = null;
    return super.close();
  }
}

class _FeedBatchResult {
  final List<PostModel> posts;
  final bool hasMore;

  const _FeedBatchResult({
    required this.posts,
    required this.hasMore,
  });
}
