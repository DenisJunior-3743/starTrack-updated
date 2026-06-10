import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/config/openai_config.dart';
import '../../../firebase_options.dart';
import '../../../core/constants/app_dimensions.dart';
import '../../../data/models/lecturer_student_rating_model.dart';
import '../../../data/models/post_model.dart';
import '../../../data/models/skill_pattern_model.dart';
import '../../../data/models/user_model.dart';
import '../../../data/remote/firestore_service.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../../../data/remote/openai_service.dart';
import '../../../data/remote/recommender_service.dart';
import '../../../data/remote/skill_pattern_service.dart';
import 'web_recommendation_benchmark.dart';
import '../../admin/screens/recommendation_web_lab_screen.dart';
import '../../admin/widgets/js_visualization_panel.dart';
import '../../admin/widgets/js_skill_graph_panel.dart';

const _webOpenAiApiKeyFromEnv = String.fromEnvironment(
  'OPENAI_API_KEY',
  defaultValue: OpenAiConfig.bundledApiKey,
);

enum _WebRecommendationCategory { feed, personalized, general }

enum _DashboardSection {
  overview,
  studentLab,
  projectApproval,
  kmeans,
  localMath,
  aiStage,
  benchmark,
  feedResults,
  personalResults,
  generalResults,
  studentExplorer,
  skillPatternLab,
}

class _ApprovalAiReview {
  const _ApprovalAiReview({
    required this.decision,
    required this.confidence,
    required this.summary,
    required this.findings,
    required this.evidence,
    required this.scores,
  });

  final String decision;
  final double confidence;
  final String summary;
  final List<String> findings;
  final List<String> evidence;
  final Map<String, int> scores;

  factory _ApprovalAiReview.fromPayload(Map<String, dynamic>? payload) {
    if (payload == null) {
      return const _ApprovalAiReview(
        decision: 'needs_human',
        confidence: 0,
        summary: 'Local AI did not return a project review.',
        findings: <String>[],
        evidence: <String>[],
        scores: <String, int>{},
      );
    }

    final rawDecision =
        (payload['decision'] ?? 'needs_human').toString().trim().toLowerCase();
    final decision = switch (rawDecision) {
      'approve' || 'approved' => 'approve',
      'reject' || 'rejected' => 'reject',
      'needs_human' || 'manual_review' => 'needs_human',
      _ => 'needs_human',
    };

    final rawScores = payload['scores'];
    final scores = <String, int>{};
    if (rawScores is Map) {
      for (final entry in rawScores.entries) {
        final key = entry.key.toString().trim();
        if (key.isEmpty) continue;
        final parsed = _parseInt(entry.value);
        if (parsed != null) {
          scores[key] = parsed.clamp(0, 100);
        }
      }
    }

    final findings = _stringList(payload['findings'] ?? payload['flags']);
    final evidence = _stringList(
      payload['evidence'] ?? payload['evidence_needed'],
    );
    final finalTake = (payload['final_take'] ??
            payload['finalTake'] ??
            payload['admin_summary'] ??
            '')
        .toString()
        .trim();

    return _ApprovalAiReview(
      decision: decision,
      confidence: _parseDouble(payload['confidence'])?.clamp(0, 1) ?? 0,
      summary: finalTake.isNotEmpty ? finalTake : _defaultSummary(decision),
      findings: findings,
      evidence: evidence,
      scores: scores,
    );
  }

  factory _ApprovalAiReview.error(Object error) {
    return _ApprovalAiReview(
      decision: 'needs_human',
      confidence: 0,
      summary: 'Local AI review failed.',
      findings: <String>[error.toString()],
      evidence: const <String>[],
      scores: const <String, int>{},
    );
  }

  static String _defaultSummary(String decision) {
    switch (decision) {
      case 'approve':
        return 'Local AI would approve this project.';
      case 'reject':
        return 'Local AI would reject this project.';
      default:
        return 'Local AI recommends manual review for this project.';
    }
  }

  static List<String> _stringList(Object? raw) {
    if (raw is Iterable) {
      return raw
          .map((item) => item.toString().trim())
          .where((item) => item.isNotEmpty)
          .toList(growable: false);
    }
    final value = raw?.toString().trim() ?? '';
    if (value.isEmpty) return const <String>[];
    return <String>[value];
  }

  static double? _parseDouble(Object? value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '');
  }

  static int? _parseInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.round();
    return int.tryParse(value?.toString() ?? '');
  }
}

class StarTrackWebRecommendationsApp extends StatelessWidget {
  const StarTrackWebRecommendationsApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'MUST StarTrack Recommendation Dashboard',
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: AppColors.primary),
        scaffoldBackgroundColor: AppColors.backgroundLight,
        textTheme: GoogleFonts.plusJakartaSansTextTheme(),
      ),
      home: const _WebAdminGate(),
    );
  }
}

// ── Dot grid background painter for login left panel ─────────────────────────

class _DotGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.06)
      ..style = PaintingStyle.fill;
    const spacing = 28.0;
    const radius = 2.0;
    for (double x = 0; x < size.width; x += spacing) {
      for (double y = 0; y < size.height; y += spacing) {
        canvas.drawCircle(Offset(x, y), radius, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DotGridPainter oldDelegate) => false;
}

// ── Admin login gate ──────────────────────────────────────────────────────────

class _WebAdminGate extends StatefulWidget {
  const _WebAdminGate();

  @override
  State<_WebAdminGate> createState() => _WebAdminGateState();
}

class _WebAdminGateState extends State<_WebAdminGate> {
  final _emailController = TextEditingController(text: 'admin@must.ac.ug');
  final _passwordController = TextEditingController();
  bool _loading = false;
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    if (email.isEmpty || password.isEmpty) {
      setState(() => _error = 'Enter your email and password.');
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      // Ensure Firebase is ready before auth call.
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(options: DefaultFirebaseOptions.web);
      }

      final credential = await FirebaseAuth.instance
          .signInWithEmailAndPassword(email: email, password: password);

      // Verify admin/super_admin role via ID token claims or Firestore.
      final token = await credential.user?.getIdTokenResult();
      final role = token?.claims?['role'] as String? ?? '';

      final isAdmin = role == 'admin' || role == 'super_admin';

      // If custom claims not set, fall back to checking Firestore profile.
      if (!isAdmin) {
        final doc = await _getFirestoreRole(credential.user!.uid);
        if (doc != 'admin' && doc != 'super_admin') {
          await FirebaseAuth.instance.signOut();
          setState(() {
            _loading = false;
            _error =
                'Access denied. Only admin accounts can access this dashboard.';
          });
          return;
        }
      }

      if (mounted) setState(() => _loading = false);
    } on FirebaseAuthException catch (e) {
      setState(() {
        _loading = false;
        _error = switch (e.code) {
          'user-not-found' => 'No account found for that email.',
          'wrong-password' || 'invalid-credential' => 'Incorrect password.',
          'too-many-requests' => 'Too many attempts. Try again later.',
          _ => 'Sign-in failed: ${e.message}',
        };
      });
    } catch (e) {
      setState(() {
        _loading = false;
        _error = 'Unexpected error: $e';
      });
    }
  }

  Future<String> _getFirestoreRole(String uid) async {
    try {
      await FirebaseAuth.instance.currentUser
          ?.getIdToken(); // keep session alive
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .get(const GetOptions(source: Source.server));
      return (doc.data()?['role'] as String?) ?? '';
    } catch (_) {
      return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        backgroundColor: Color(0xFF0D1B8F),
        body: Center(
          child: CircularProgressIndicator(color: Colors.white),
        ),
      );
    }

    // Check auth synchronously — after _signIn succeeds setState rebuilds here.
    // Wrap in try-catch: if Firebase is not yet initialised (e.g. hot-restart
    // race on web) we treat it as "not signed in" and show the login form.
    User? current;
    try {
      current = FirebaseAuth.instance.currentUser;
    } catch (_) {
      current = null;
    }
    if (current != null) {
      return const _WebRecommendationDashboard();
    }

    return Scaffold(
      body: Row(
        children: [
          // ── Left branding panel ────────────────────────────────────────
          Expanded(
            flex: 55,
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xFF0D1B8F), Color(0xFF1952C8)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              child: Stack(
                children: [
                  // Background pattern dots
                  Positioned.fill(
                    child: CustomPaint(painter: _DotGridPainter()),
                  ),
                  // Gold top accent
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: Container(height: 5, color: const Color(0xFFF4B400)),
                  ),
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 48),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // MUST Star logo
                          Container(
                            width: 80,
                            height: 80,
                            decoration: BoxDecoration(
                              color: const Color(0xFFF4B400),
                              borderRadius: BorderRadius.circular(20),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFFF4B400)
                                      .withValues(alpha: 0.4),
                                  blurRadius: 24,
                                  offset: const Offset(0, 8),
                                ),
                              ],
                            ),
                            child: const Icon(
                              Icons.star_rounded,
                              color: Color(0xFF0D1B8F),
                              size: 46,
                            ),
                          ),
                          const SizedBox(height: 28),
                          Text(
                            'MUST StarTrack',
                            style: GoogleFonts.plusJakartaSans(
                              color: Colors.white,
                              fontSize: 34,
                              fontWeight: FontWeight.w900,
                              letterSpacing: -0.5,
                            ),
                          ),
                          const SizedBox(height: 10),
                          // Gold accent divider
                          Container(
                            width: 56,
                            height: 4,
                            decoration: BoxDecoration(
                              color: const Color(0xFFF4B400),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'AI Recommendation Dashboard',
                            style: GoogleFonts.plusJakartaSans(
                              color: Colors.white.withValues(alpha: 0.9),
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Mbarara University of Science and Technology',
                            style: GoogleFonts.plusJakartaSans(
                              color: Colors.white.withValues(alpha: 0.6),
                              fontSize: 12,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 40),
                          const Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            alignment: WrapAlignment.center,
                            children: [
                              _FeatureChip(
                                icon: Icons.psychology_outlined,
                                label: 'K-Means AI',
                              ),
                              _FeatureChip(
                                icon: Icons.bar_chart_rounded,
                                label: 'Live Analytics',
                              ),
                              _FeatureChip(
                                icon: Icons.people_outline,
                                label: 'Student Profiles',
                              ),
                              _FeatureChip(
                                icon: Icons.auto_awesome,
                                label: 'AI Rerank',
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          // ── Right form panel ───────────────────────────────────────────
          Expanded(
            flex: 45,
            child: Container(
              color: const Color(0xFFF6F6F8),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 380),
                  child: Padding(
                    padding: const EdgeInsets.all(44),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Welcome back',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 28,
                            fontWeight: FontWeight.w900,
                            color: const Color(0xFF0D1B8F),
                            letterSpacing: -0.5,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Sign in to access the recommendation lab',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13,
                            color: AppColors.textSecondaryLight,
                          ),
                        ),
                        const SizedBox(height: 34),
                        TextField(
                          controller: _emailController,
                          keyboardType: TextInputType.emailAddress,
                          decoration: InputDecoration(
                            labelText: 'Admin email',
                            labelStyle:
                                GoogleFonts.plusJakartaSans(fontSize: 13),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(
                                  color: Color(0xFF0D1B8F), width: 2),
                            ),
                            prefixIcon:
                                const Icon(Icons.alternate_email, size: 18),
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 14),
                          ),
                          onSubmitted: (_) => _signIn(),
                        ),
                        const SizedBox(height: 14),
                        TextField(
                          controller: _passwordController,
                          obscureText: _obscure,
                          decoration: InputDecoration(
                            labelText: 'Password',
                            labelStyle:
                                GoogleFonts.plusJakartaSans(fontSize: 13),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(
                                  color: Color(0xFF0D1B8F), width: 2),
                            ),
                            prefixIcon:
                                const Icon(Icons.lock_outline, size: 18),
                            suffixIcon: IconButton(
                              icon: Icon(
                                _obscure
                                    ? Icons.visibility_off
                                    : Icons.visibility,
                                size: 18,
                              ),
                              onPressed: () =>
                                  setState(() => _obscure = !_obscure),
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 14),
                          ),
                          onSubmitted: (_) => _signIn(),
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.red.shade50,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.red.shade200),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.error_outline,
                                    color: Colors.red.shade600, size: 16),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _error!,
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 12,
                                      color: Colors.red.shade700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 22),
                        FilledButton(
                          onPressed: _loading ? null : _signIn,
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF0D1B8F),
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: _loading
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.2,
                                    color: Colors.white,
                                  ),
                                )
                              : Text(
                                  'Sign in',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15,
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WebRecommendationDashboard extends StatefulWidget {
  const _WebRecommendationDashboard();

  @override
  State<_WebRecommendationDashboard> createState() =>
      _WebRecommendationDashboardState();
}

class _WebRecommendationDashboardState
    extends State<_WebRecommendationDashboard> {
  static const String _allFaculties = 'All Faculties';
  static const int _studentLoadLimit = 5000;
  static const int _projectSignalLimit = 800;

  late final RecommenderService _recommender;
  late final OpenAiService _openAi;
  late final SkillPatternService _skillPatternService;
  FirestoreService? _firestore;

  List<UserModel> _users = const <UserModel>[];
  List<PostModel> _posts = const <PostModel>[];
  List<PostModel> _approvalPosts = const <PostModel>[];
  _KMeansTrace? _kMeansTrace;

  StreamSubscription<List<UserModel>>? _usersSubscription;
  StreamSubscription<List<PostModel>>? _postsSubscription;
  StreamSubscription<List<PostModel>>? _approvalPostsSubscription;
  StreamSubscription<List<Map<String, dynamic>>>? _activityLogsSubscription;
  bool _loadingRemote = true;
  String? _remoteError;
  int _recomputeToken = 0;
  final Map<String, _ApprovalAiReview> _approvalAiByPostId =
      <String, _ApprovalAiReview>{};
  final Set<String> _approvalAiInFlightPostIds = <String>{};

  _WebRecommendationCategory _category = _WebRecommendationCategory.feed;
  String? _selectedUserId;
  String _selectedFaculty = _allFaculties;
  _DashboardSection _activeSection = _DashboardSection.overview;
  _WebRecommendationCategory _studentLabCategory =
      _WebRecommendationCategory.feed;
  bool _algorithmExpanded = true;
  bool _resultsExpanded = true;

  List<RecommendedPost> _feedLocalResults = const <RecommendedPost>[];
  List<RecommendedPost> _feedAiResults = const <RecommendedPost>[];
  List<FeedVideoQueueItem> _feedVideoQueue = const <FeedVideoQueueItem>[];
  List<RecommendedPost> _personalLocalResults = const <RecommendedPost>[];
  List<RecommendedPost> _personalAiResults = const <RecommendedPost>[];
  HybridRerankDiagnostics? _feedHybridDiagnostics;
  HybridRerankDiagnostics? _personalHybridDiagnostics;
  List<RecommendedUser> _collaboratorResults = const <RecommendedUser>[];
  List<_WebOpportunityCollaboratorGroup> _opportunityCollaboratorGroups =
      const <_WebOpportunityCollaboratorGroup>[];
  List<_WebOpportunityFit> _opportunityFitResults =
      const <_WebOpportunityFit>[];
  List<_GeneralStudentScore> _generalResults = const <_GeneralStudentScore>[];
  List<Map<String, dynamic>> _remoteRecommendationLogs =
      const <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _remoteActivityLogs =
      const <Map<String, dynamic>>[];
  Map<String, int> _followerCountsIndex = const <String, int>{};
  Map<String, String> _userNameById = const <String, String>{};
  Map<String, double> _lecturerRatingByStudent = const <String, double>{};
  Map<String, List<String>> _projectCommentSnippetsByPost =
      const <String, List<String>>{};
  Map<String, double> _generalCommentSentimentByStudent =
      const <String, double>{};
  String _projectCommentSignature = '';
  List<String> _remoteFaculties = const <String>[];
  final bool _useFirestoreRecs = false;
  RecommendationBenchmarkSnapshot? _benchmark;

  @override
  void initState() {
    super.initState();
    _openAi = OpenAiService(apiKey: _webOpenAiApiKeyFromEnv);
    _skillPatternService = SkillPatternService(openAiService: _openAi);
    _recommender = RecommenderService(
      openAiService: _openAi,
    );
    unawaited(_bootstrapRemoteData());
  }

  @override
  void dispose() {
    _usersSubscription?.cancel();
    _postsSubscription?.cancel();
    _approvalPostsSubscription?.cancel();
    _activityLogsSubscription?.cancel();
    super.dispose();
  }

  UserModel? get _selectedUser {
    if (_users.isEmpty) return null;
    final requestedId = _selectedUserId;
    if (requestedId == null || requestedId.isEmpty) return null;
    for (final user in _users) {
      if (user.id == requestedId) return user;
    }
    return null;
  }

  bool get _activeSectionNeedsSelectedStudent => switch (_activeSection) {
        _DashboardSection.studentLab =>
          _studentLabCategory != _WebRecommendationCategory.general,
        _DashboardSection.feedResults ||
        _DashboardSection.personalResults =>
          true,
        _DashboardSection.localMath ||
        _DashboardSection.aiStage ||
        _DashboardSection.benchmark =>
          _category != _WebRecommendationCategory.general,
        _ => false,
      };

  _KMeansTrace get _currentKMeansTrace {
    return _kMeansTrace ??
        const _KMeansTrace(
          points: <_StudentPoint>[],
          iterations: <_KMeansIteration>[],
          finalAssignments: <String, int>{},
        );
  }

  List<PostModel> get _videoCandidates =>
      _posts.where(_isVideoCandidate).toList(growable: false);

  int _effectivePostCountForUser(UserModel user) {
    final profileCount = user.profile?.totalPosts ?? 0;
    final inferredCount =
        _posts.where((post) => post.authorId == user.id).length;
    return math.max(profileCount, inferredCount);
  }

  int _effectiveCollabCountForUser(UserModel user) {
    final profileCount = user.profile?.totalCollabs ?? 0;
    final inferredCount = _posts
        .where((post) => post.authorId == user.id)
        .fold<int>(0, (total, post) => total + math.max(0, post.joinCount));
    return math.max(profileCount, inferredCount);
  }

  int _effectiveFollowerCountForUser(UserModel user) {
    final profileCount = user.profile?.totalFollowers ?? 0;
    final indexedCount = _followerCountsIndex[user.id] ?? 0;
    return math.max(profileCount, indexedCount);
  }

  List<Map<String, dynamic>> _runtimeLogsForSelectedUser(String algorithm) {
    final userId = _selectedUserId;
    if (userId == null || userId.isEmpty) return const <Map<String, dynamic>>[];

    final rows = _remoteRecommendationLogs.where((row) {
      final rowUserId =
          (row['user_id'] ?? row['userId'] ?? '').toString().trim();
      final rowAlgorithm =
          (row['algorithm'] ?? row['algo'] ?? '').toString().trim();
      final rowItemType =
          (row['item_type'] ?? row['itemType'] ?? 'post').toString().trim();
      return rowUserId == userId &&
          rowAlgorithm == algorithm &&
          rowItemType == 'post';
    }).toList(growable: false);

    rows.sort((a, b) {
      final bTs = (b['logged_at'] ?? b['loggedAt'] ?? '').toString();
      final aTs = (a['logged_at'] ?? a['loggedAt'] ?? '').toString();
      return bTs.compareTo(aTs);
    });
    return rows;
  }

  double _avgScoreFromRuntimeRows(List<Map<String, dynamic>> rows) {
    if (rows.isEmpty) return 0.0;
    var total = 0.0;
    var count = 0;
    for (final row in rows) {
      final scoreRaw = row['score'];
      final score = scoreRaw is num
          ? scoreRaw.toDouble()
          : double.tryParse(scoreRaw?.toString() ?? '');
      if (score == null) continue;
      total += score;
      count += 1;
    }
    if (count == 0) return 0.0;
    return total / count;
  }

  int _openAiCountFor(List<RecommendedPost> rows) {
    return rows
        .where((row) => row.scoreBreakdown['openai_score'] != null)
        .length;
  }

  int _realOpenAiCountFor(List<RecommendedPost> rows) {
    return rows
        .where((row) => row.scoreBreakdown['ai_source_openai'] == 1.0)
        .length;
  }

  int _proxyAiCountFor(List<RecommendedPost> rows) {
    return rows
        .where((row) => row.scoreBreakdown['ai_source_proxy'] == 1.0)
        .length;
  }

  HybridRerankDiagnostics? get _activeHybridDiagnostics {
    switch (_category) {
      case _WebRecommendationCategory.feed:
        return _feedHybridDiagnostics;
      case _WebRecommendationCategory.personalized:
        return _personalHybridDiagnostics;
      case _WebRecommendationCategory.general:
        return null;
    }
  }

  double _aiCoverageFor(List<RecommendedPost> rows) {
    if (rows.isEmpty) return 0.0;
    return _openAiCountFor(rows) / rows.length;
  }

  double _avgOpenAiScoreFor(List<RecommendedPost> rows) {
    var total = 0.0;
    var count = 0;
    for (final row in rows) {
      final raw = row.scoreBreakdown['openai_score'];
      final value = (raw as num?)?.toDouble();
      if (value == null) continue;
      total += value;
      count += 1;
    }
    if (count == 0) return 0.0;
    return total / count;
  }

  double _avgAiLiftFor(List<RecommendedPost> rows) {
    if (rows.isEmpty) return 0.0;
    var total = 0.0;
    for (final row in rows) {
      final localRaw = row.scoreBreakdown['local_score'];
      final local = (localRaw as num?)?.toDouble() ?? row.score;
      total += (row.score - local);
    }
    return total / rows.length;
  }

  List<_GeneralStudentScore> get _allStudentScores {
    if (_users.isEmpty) return const <_GeneralStudentScore>[];
    return _buildGeneralRecommendation(
      students: _users,
      faculty: null,
      clusterAssignments: _currentKMeansTrace.finalAssignments,
      commentSentimentByStudent: _generalCommentSentimentByStudent,
    );
  }

  String get _bestFacultyName {
    final counts = <String, int>{};
    for (final user in _users) {
      final faculty = (user.profile?.faculty ?? 'Unknown Faculty').trim();
      final key = faculty.isEmpty ? 'Unknown Faculty' : faculty;
      counts[key] = (counts[key] ?? 0) + 1;
    }
    if (counts.isEmpty) return _allFaculties;
    return (counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
        .first
        .key;
  }

  String get _explorerFaculty {
    return _selectedFaculty;
  }

  List<UserModel> _studentsForFaculty(String faculty) {
    if (faculty == _allFaculties) {
      return _users.toList(growable: false)
        ..sort(
          (a, b) => _displayName(a)
              .toLowerCase()
              .compareTo(_displayName(b).toLowerCase()),
        );
    }
    return _users.where((user) {
      final value = (user.profile?.faculty ?? '').trim();
      final normalized = value.isEmpty ? 'Unknown Faculty' : value;
      return normalized == faculty;
    }).toList(growable: false)
      ..sort(
        (a, b) => _displayName(a)
            .toLowerCase()
            .compareTo(_displayName(b).toLowerCase()),
      );
  }

  List<MapEntry<String, List<_GeneralStudentScore>>> get _topStudentsByFaculty {
    final grouped = <String, List<_GeneralStudentScore>>{};
    for (final item in _allStudentScores) {
      final faculty = (item.user.profile?.faculty ?? 'Unknown Faculty').trim();
      final key = faculty.isEmpty ? 'Unknown Faculty' : faculty;
      grouped.putIfAbsent(key, () => <_GeneralStudentScore>[]).add(item);
    }

    final entries = grouped.entries.toList()
      ..sort((a, b) {
        final bestA = a.value.isEmpty ? 0.0 : a.value.first.score;
        final bestB = b.value.isEmpty ? 0.0 : b.value.first.score;
        return bestB.compareTo(bestA);
      });
    return entries;
  }

  List<String> get _facultyOptions {
    final userFaculties = _users
        .map((user) => (user.profile?.faculty ?? '').trim())
        .where((faculty) => faculty.isNotEmpty);
    final options = <String>{
      _allFaculties,
      ..._remoteFaculties,
      ...userFaculties,
    }.toList(growable: false)
      ..sort((a, b) {
        if (a == _allFaculties) return -1;
        if (b == _allFaculties) return 1;
        return a.toLowerCase().compareTo(b.toLowerCase());
      });
    return options;
  }

  List<UserModel> get _visibleStudents {
    return _users.where((user) {
      final rawFaculty = (user.profile?.faculty ?? '').trim();
      final faculty = rawFaculty.isEmpty ? 'Unknown Faculty' : rawFaculty;
      return _selectedFaculty == _allFaculties || faculty == _selectedFaculty;
    }).toList(growable: false);
  }

  void _selectFaculty(String faculty) {
    setState(() {
      _selectedFaculty = faculty;
      final filtered = _visibleStudents;
      if (filtered.isEmpty) {
        _selectedUserId = null;
      } else if (!filtered.any((user) => user.id == _selectedUserId)) {
        _selectedUserId = filtered.first.id;
      }
    });
    unawaited(_recompute());
  }

  void _selectStudent(UserModel user) {
    setState(() {
      _selectedUserId = user.id;
      _activeSection = _DashboardSection.studentLab;
    });
    unawaited(_recompute());
  }

  Future<void> _openTopBarStudentPicker() async {
    final candidates = _visibleStudents.isNotEmpty ? _visibleStudents : _users;
    if (candidates.isEmpty) return;

    final selectedId = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        var query = '';
        return StatefulBuilder(
          builder: (context, setModalState) {
            final filtered = candidates.where((user) {
              final needle = query.trim().toLowerCase();
              if (needle.isEmpty) return true;
              final name = _displayName(user).toLowerCase();
              final email = user.email.toLowerCase();
              final faculty = (user.profile?.faculty ?? '').toLowerCase();
              return name.contains(needle) ||
                  email.contains(needle) ||
                  faculty.contains(needle);
            }).toList(growable: false);

            return SafeArea(
              child: Container(
                margin: const EdgeInsets.all(12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.borderLight),
                ),
                child: SizedBox(
                  height: 460,
                  child: Column(
                    children: [
                      TextField(
                        onChanged: (value) {
                          setModalState(() => query = value);
                        },
                        decoration: InputDecoration(
                          hintText: 'Search student...',
                          prefixIcon:
                              const Icon(Icons.search_rounded, size: 18),
                          isDense: true,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: ListView.separated(
                          itemCount: filtered.length,
                          separatorBuilder: (_, __) => const Divider(
                              height: 1, color: AppColors.borderLight),
                          itemBuilder: (context, index) {
                            final user = filtered[index];
                            final active = user.id == _selectedUserId;
                            return ListTile(
                              onTap: () => Navigator.of(context).pop(user.id),
                              leading: _UserAvatar(user: user, radius: 14),
                              title: Text(
                                _displayName(user),
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimaryLight,
                                ),
                              ),
                              subtitle: Text(
                                user.profile?.faculty ?? user.email,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 11,
                                  color: AppColors.textSecondaryLight,
                                ),
                              ),
                              trailing: active
                                  ? const Icon(Icons.check_circle_rounded,
                                      color: AppColors.primary, size: 18)
                                  : null,
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    if (!mounted || selectedId == null || selectedId == _selectedUserId) return;
    setState(() {
      _selectedUserId = selectedId;
    });
    unawaited(_recompute());
  }

  String _modeLabel(_WebRecommendationCategory category) {
    switch (category) {
      case _WebRecommendationCategory.feed:
        return 'Feed';
      case _WebRecommendationCategory.personalized:
        return 'Personal';
      case _WebRecommendationCategory.general:
        return 'General';
    }
  }

  List<RecommendedPost> _postResultsFor(
    _WebRecommendationCategory category,
    bool ai,
  ) {
    switch (category) {
      case _WebRecommendationCategory.feed:
        return ai ? _feedAiResults : _feedLocalResults;
      case _WebRecommendationCategory.personalized:
        return ai ? _personalAiResults : _personalLocalResults;
      case _WebRecommendationCategory.general:
        return const <RecommendedPost>[];
    }
  }

  String _buildAnalyticsReport({
    required UserModel user,
    required _WebRecommendationCategory category,
  }) {
    final local = _postResultsFor(category, false);
    final ai = _postResultsFor(category, true);
    final profile = user.profile;
    final skills = profile?.skills.join(', ') ?? 'None';
    final effectivePosts = _effectivePostCountForUser(user);
    final effectiveCollabs = _effectiveCollabCountForUser(user);
    final effectiveFollowers = _effectiveFollowerCountForUser(user);

    final lines = <String>[
      'MUST StarTrack Student Analytics Report',
      'Student: ${_displayName(user)} (${user.email})',
      'Mode: ${_modeLabel(category)} Recommendation',
      'Faculty: ${profile?.faculty ?? 'Unknown'}',
      'Program: ${profile?.programName ?? 'Unknown'}',
      'Skills: $skills',
      'Activity streak: ${profile?.activityStreak ?? 0}',
      'Posts: $effectivePosts',
      'Collaborations: $effectiveCollabs',
      'Followers: $effectiveFollowers',
      '',
      'Top Local Results:',
      ...local.take(5).map(
            (item) =>
                '- ${item.post.title}: ${(item.score * 100).toStringAsFixed(1)}%',
          ),
      '',
      if (category != _WebRecommendationCategory.general) ...[
        'Top AI/Hybrid Results:',
        ...ai.take(5).map(
              (item) =>
                  '- ${item.post.title}: ${(item.score * 100).toStringAsFixed(1)}%',
            ),
      ] else
        'General ranking is computed locally (no AI rerank applied).',
      '',
      'Generated: ${DateTime.now().toIso8601String()}',
    ];

    return lines.join('\n');
  }

  Future<void> _openPrintableAnalytics(
    BuildContext context,
    UserModel user,
    _WebRecommendationCategory category,
  ) async {
    final report = _buildAnalyticsReport(user: user, category: category);

    await showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(
            'Printable Analytics',
            style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700),
          ),
          content: SizedBox(
            width: 760,
            child: SingleChildScrollView(
              child: SelectableText(
                report,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  height: 1.45,
                ),
              ),
            ),
          ),
          actions: [
            TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: report));
                if (context.mounted) {
                  Navigator.of(context).pop();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Analytics copied. Open browser print (Ctrl+P) to print.',
                      ),
                    ),
                  );
                }
              },
              icon: const Icon(Icons.copy_all_rounded, size: 16),
              label: const Text('Copy'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  Widget _studentSignalPanel(
    UserModel user,
    _WebRecommendationCategory category,
  ) {
    final profile = user.profile;
    final cluster = _currentKMeansTrace.finalAssignments[user.id];
    final globalScore = _generalResults
        .where((item) => item.user.id == user.id)
        .map((item) => item.score)
        .cast<double?>()
        .firstWhere((_) => true, orElse: () => null);

    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Step 1: Signal aggregation',
            style: GoogleFonts.plusJakartaSans(
              fontWeight: FontWeight.w700,
              fontSize: 14,
              color: AppColors.textPrimaryLight,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _InlineMetricChip(
                label: 'faculty',
                value: profile?.faculty ?? 'Unknown',
              ),
              _InlineMetricChip(
                label: 'program',
                value: profile?.programName ?? 'Unknown',
              ),
              _InlineMetricChip(
                label: 'skills_count',
                value: '${profile?.skills.length ?? 0}',
              ),
              _InlineMetricChip(
                label: 'activity_streak',
                value: '${profile?.activityStreak ?? 0}',
              ),
              _InlineMetricChip(
                label: 'total_posts',
                value: '${_effectivePostCountForUser(user)}',
              ),
              _InlineMetricChip(
                label: 'total_collabs',
                value: '${_effectiveCollabCountForUser(user)}',
              ),
              _InlineMetricChip(
                label: 'total_followers',
                value: '${_effectiveFollowerCountForUser(user)}',
              ),
              _InlineMetricChip(
                label: 'cluster',
                value: cluster != null ? 'C$cluster' : 'Unknown',
              ),
              _InlineMetricChip(
                label: 'global_score',
                value: _d(globalScore),
              ),
              _InlineMetricChip(
                label: 'mode',
                value: _modeLabel(category),
              ),
            ],
          ),
          if ((profile?.skills.isNotEmpty ?? false)) ...[
            const SizedBox(height: 10),
            Text(
              'Skill signals: ${profile!.skills.take(12).join(', ')}',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12,
                color: AppColors.textSecondaryLight,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _algorithmStepPanel(_WebRecommendationCategory category) {
    final local = _postResultsFor(category, false);
    final ai = _postResultsFor(category, true);
    final eligibleQueue = _feedVideoQueue.where((item) => item.isEligible);
    final droppedQueue = _feedVideoQueue.where((item) => !item.isEligible);

    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Step 2: Ranking algorithm trace',
            style: GoogleFonts.plusJakartaSans(
              fontWeight: FontWeight.w700,
              fontSize: 14,
              color: AppColors.textPrimaryLight,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            category == _WebRecommendationCategory.general
                ? 'General mode computes cohort score locally using streak, posts, collabs, followers, profile completeness, and skill density.'
                : 'Local scores are computed first, then AI rerank blends with semantic confidence for final ordering.',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              color: AppColors.textSecondaryLight,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 10),
          JsVisualizationPanel(
            chartId:
                'student-lab-${category.name}-${_selectedUserId ?? 'none'}',
            title: category == _WebRecommendationCategory.general
                ? 'Global student score trend'
                : 'Local vs AI top-score comparison',
            labels: category == _WebRecommendationCategory.general
                ? _generalResults
                    .take(6)
                    .map((item) => _displayName(item.user))
                    .toList(growable: false)
                : local.take(6).map((item) => item.post.title).toList(
                      growable: false,
                    ),
            values: category == _WebRecommendationCategory.general
                ? _generalResults.take(6).map((item) => item.score).toList(
                      growable: false,
                    )
                : local
                    .take(6)
                    .map((item) => item.score)
                    .toList(growable: false),
            color: category == _WebRecommendationCategory.general
                ? AppColors.mustGoldDark
                : AppColors.primary,
            height: 240,
          ),
          if (category != _WebRecommendationCategory.general &&
              ai.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'AI stage preview: ${ai.take(3).map((item) => item.post.title).join(' | ')}',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11,
                color: AppColors.textSecondaryLight,
              ),
            ),
          ],
          if (category == _WebRecommendationCategory.feed &&
              _feedVideoQueue.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              'Queue stage: eligible ${eligibleQueue.length}/${_feedVideoQueue.length}, dropped ${droppedQueue.length}',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11,
                color: AppColors.textSecondaryLight,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _studentOutputPanel(
    _WebRecommendationCategory category,
    Color textPrimary,
    Color textSecondary,
  ) {
    return switch (category) {
      _WebRecommendationCategory.feed =>
        _feedResultsPanel(textPrimary, textSecondary),
      _WebRecommendationCategory.personalized =>
        _personalResultsPanel(textPrimary, textSecondary),
      _WebRecommendationCategory.general =>
        _generalResultsPanel(textPrimary, textSecondary),
    };
  }

  Widget _studentLabTabs() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: _WebRecommendationCategory.values.map((category) {
        final selected = _studentLabCategory == category;
        return ChoiceChip(
          selected: selected,
          label: Text(
            _modeLabel(category),
            style: GoogleFonts.plusJakartaSans(
              fontWeight: FontWeight.w700,
              fontSize: 12,
            ),
          ),
          avatar: Icon(
            switch (category) {
              _WebRecommendationCategory.feed => Icons.rss_feed_outlined,
              _WebRecommendationCategory.personalized =>
                Icons.person_pin_circle_outlined,
              _WebRecommendationCategory.general => Icons.groups_2_outlined,
            },
            size: 16,
          ),
          selectedColor: AppColors.primaryTint10,
          onSelected: (_) {
            setState(() {
              _studentLabCategory = category;
              _category = category;
            });
          },
        );
      }).toList(growable: false),
    );
  }

  Widget _buildStudentLabSection() {
    const p = AppColors.textPrimaryLight;
    const s = AppColors.textSecondaryLight;
    final user = _selectedUser;
    final needsSelectedStudent =
        _studentLabCategory != _WebRecommendationCategory.general;

    if (needsSelectedStudent && user == null) {
      return Center(
        child: Text(
          'Select a student to open recommendation analytics lab.',
          style: GoogleFonts.plusJakartaSans(
            color: AppColors.textSecondaryLight,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (needsSelectedStudent && user != null)
            Row(
              children: [
                _UserAvatar(user: user, radius: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _displayName(user),
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: p,
                        ),
                      ),
                      Text(
                        'Recommendation signals + step-by-step analytics',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          color: s,
                        ),
                      ),
                    ],
                  ),
                ),
                FilledButton.icon(
                  onPressed: () => _openPrintableAnalytics(
                    context,
                    user,
                    _studentLabCategory,
                  ),
                  icon: const Icon(Icons.print_outlined, size: 16),
                  label: const Text('Print Analytics'),
                ),
              ],
            )
          else
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppColors.primaryTint10,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.groups_2_outlined,
                    color: AppColors.primary,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'General student ranking',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: p,
                        ),
                      ),
                      Text(
                        'Cohort-wide scores without selecting an individual student',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          color: s,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          const SizedBox(height: 14),
          _studentLabTabs(),
          const SizedBox(height: 14),
          if (needsSelectedStudent && user != null) ...[
            _studentSignalPanel(user, _studentLabCategory),
            const SizedBox(height: 12),
          ],
          _algorithmStepPanel(_studentLabCategory),
          const SizedBox(height: 12),
          _studentOutputPanel(_studentLabCategory, p, s),
        ],
      ),
    );
  }

  Future<void> _bootstrapRemoteData() async {
    try {
      await _ensureFirebaseInitializedForWeb();
      _firestore ??= FirestoreService();
      final firestore = _firestore!;

      final users = await _webSafeLoad<List<UserModel>>(
        'users',
        () => firestore.getAllUsersFromRemote(limit: _studentLoadLimit),
        const <UserModel>[],
      );
      final posts = await _webSafeLoad<List<PostModel>>(
        'approved posts',
        () => firestore.getRecentPosts(limit: 800),
        const <PostModel>[],
      );
      final approvalPosts = await _webSafeLoad<List<PostModel>>(
        'pending approval posts',
        () => firestore.getRecentPosts(
          limit: 300,
          includePendingForAdmin: true,
        ),
        posts,
      );
      final logs = await _webSafeLoad<List<Map<String, dynamic>>>(
        'recommendation logs',
        () => firestore.getRecentRecommendationLogs(limit: 400),
        const <Map<String, dynamic>>[],
      );
      final activityLogs = await _webSafeLoad<List<Map<String, dynamic>>>(
        'activity logs',
        () => firestore.getRecentActivityLogs(limit: 800),
        const <Map<String, dynamic>>[],
      );
      final faculties = await _webSafeLoad<List<String>>(
        'faculties',
        () => firestore.getActiveFacultyNames(limit: 200),
        const <String>[],
      );
      final followerIndex = await _webSafeLoad<Map<String, int>>(
        'follower index',
        () => firestore.getFollowerCountIndex(limit: 5000),
        const <String, int>{},
      );
      final lecturerRatings =
          await _webSafeLoad<List<LecturerStudentRatingModel>>(
        'lecturer student ratings',
        () => firestore.getLecturerStudentRatings(limit: 5000),
        const <LecturerStudentRatingModel>[],
      );

      _applyRemoteSnapshot(
        users: users,
        posts: posts,
        recommendationLogs: logs,
        activityLogs: activityLogs,
        faculties: faculties,
        followerCounts: followerIndex,
        lecturerRatingByStudent:
            _averageLecturerRatingsByStudent(lecturerRatings),
        allowSetState: true,
      );
      _applyApprovalSnapshot(approvalPosts, allowSetState: true);

      _usersSubscription?.cancel();
      _usersSubscription = firestore
          .watchAllUsers(limit: _studentLoadLimit)
          .listen((remoteUsers) {
        _applyRemoteSnapshot(
          users: remoteUsers,
          posts: _posts,
          recommendationLogs: _remoteRecommendationLogs,
          activityLogs: _remoteActivityLogs,
          followerCounts: _followerCountsIndex,
          lecturerRatingByStudent: _lecturerRatingByStudent,
        );
      }, onError: (Object error) {
        debugPrint('[WebRecommendation] users stream unavailable: $error');
      });

      _postsSubscription?.cancel();
      _postsSubscription = firestore.watchRecentPosts(limit: 800).listen(
        (remotePosts) {
          _applyRemoteSnapshot(
            users: _users,
            posts: remotePosts,
            recommendationLogs: _remoteRecommendationLogs,
            activityLogs: _remoteActivityLogs,
            followerCounts: _followerCountsIndex,
            lecturerRatingByStudent: _lecturerRatingByStudent,
          );
        },
        onError: (Object error) {
          debugPrint('[WebRecommendation] posts stream unavailable: $error');
        },
      );

      _activityLogsSubscription?.cancel();
      _activityLogsSubscription =
          firestore.watchRecentActivityLogs(limit: 800).listen((rows) {
        _applyRemoteSnapshot(
          users: _users,
          posts: _posts,
          recommendationLogs: _remoteRecommendationLogs,
          activityLogs: rows,
          followerCounts: _followerCountsIndex,
          lecturerRatingByStudent: _lecturerRatingByStudent,
        );
      }, onError: (Object error) {
        debugPrint(
          '[WebRecommendation] activity log stream unavailable: $error',
        );
      });

      _approvalPostsSubscription?.cancel();
      _approvalPostsSubscription = firestore
          .watchRecentPosts(limit: 300, includePendingForAdmin: true)
          .listen(
        (remotePosts) {
          _applyApprovalSnapshot(remotePosts);
        },
        onError: (Object error) {
          debugPrint(
            '[WebRecommendation] approval stream unavailable: $error',
          );
        },
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _remoteError =
            'Could not load Firestore data on web. Check your Firebase web config and security rules. Details: $error';
        _loadingRemote = false;
      });
    }
  }

  Future<void> _ensureFirebaseInitializedForWeb() async {
    if (Firebase.apps.isNotEmpty) return;
    await Firebase.initializeApp(options: DefaultFirebaseOptions.web);
  }

  Future<T> _webSafeLoad<T>(
    String label,
    Future<T> Function() loader,
    T fallback,
  ) async {
    try {
      return await loader();
    } catch (error) {
      debugPrint('[WebRecommendation] $label unavailable: $error');
      return fallback;
    }
  }

  void _applyRemoteSnapshot({
    required List<UserModel> users,
    required List<PostModel> posts,
    List<Map<String, dynamic>>? recommendationLogs,
    List<Map<String, dynamic>>? activityLogs,
    List<String>? faculties,
    Map<String, int>? followerCounts,
    Map<String, double>? lecturerRatingByStudent,
    bool allowSetState = false,
  }) {
    // Recommendation dashboard is student-centric; exclude lecturers/admins.
    _userNameById = {
      for (final user in users)
        if (user.id.trim().isNotEmpty) user.id: _displayName(user),
    };
    final cleanUsers = users
        .where(
          (user) => user.isStudent && user.isActive && user.profile != null,
        )
        .toList();
    final selectedId = _selectedUserId;
    final resolvedSelectedId = cleanUsers.isEmpty
        ? null
        : (selectedId != null && cleanUsers.any((u) => u.id == selectedId)
            ? selectedId
            : cleanUsers.first.id);

    _users = cleanUsers;
    _posts = posts;
    if (recommendationLogs != null) {
      _remoteRecommendationLogs = recommendationLogs;
    }
    if (activityLogs != null) {
      _remoteActivityLogs = activityLogs;
    }
    if (faculties != null) {
      _remoteFaculties = faculties;
    }
    if (followerCounts != null) {
      _followerCountsIndex = followerCounts;
    }
    if (lecturerRatingByStudent != null) {
      _lecturerRatingByStudent = lecturerRatingByStudent;
    }

    if (_selectedFaculty != _allFaculties) {
      final facultyExists = _remoteFaculties.contains(_selectedFaculty) ||
          cleanUsers.any((u) => u.profile?.faculty == _selectedFaculty);
      if (!facultyExists) {
        _selectedFaculty = _allFaculties;
      }
    }

    _selectedUserId = resolvedSelectedId;
    _kMeansTrace = cleanUsers.isEmpty ? null : _buildKMeansTrace(cleanUsers);
    _loadingRemote = false;
    _remoteError = null;
    _refreshProjectCommentSnippets(posts);

    if (cleanUsers.isEmpty) {
      _feedLocalResults = const <RecommendedPost>[];
      _feedAiResults = const <RecommendedPost>[];
      _feedVideoQueue = const <FeedVideoQueueItem>[];
      _personalLocalResults = const <RecommendedPost>[];
      _personalAiResults = const <RecommendedPost>[];
      _feedHybridDiagnostics = null;
      _personalHybridDiagnostics = null;
      _collaboratorResults = const <RecommendedUser>[];
      _opportunityCollaboratorGroups =
          const <_WebOpportunityCollaboratorGroup>[];
      _opportunityFitResults = const <_WebOpportunityFit>[];
      _generalCommentSentimentByStudent = const <String, double>{};
      _generalResults = const <_GeneralStudentScore>[];
      _benchmark = null;
      if (mounted && allowSetState) setState(() {});
      return;
    }

    unawaited(_recompute(allowSetState: true));
  }

  Map<String, double> _averageLecturerRatingsByStudent(
    List<LecturerStudentRatingModel> ratings,
  ) {
    final sums = <String, double>{};
    final counts = <String, int>{};
    for (final rating in ratings) {
      final studentId = rating.studentId.trim();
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

  void _applyApprovalSnapshot(
    List<PostModel> posts, {
    bool allowSetState = false,
  }) {
    final approvalPosts = posts
        .where((post) => post.type.toLowerCase() == 'project')
        .where((post) => !post.isArchived)
        .toList(growable: false)
      ..sort((a, b) {
        final aPending = a.moderationStatus.name == 'pending' ? 0 : 1;
        final bPending = b.moderationStatus.name == 'pending' ? 0 : 1;
        if (aPending != bPending) return aPending.compareTo(bPending);
        return b.createdAt.compareTo(a.createdAt);
      });

    _approvalPosts = approvalPosts;
    for (final post in approvalPosts.take(12)) {
      if (post.moderationStatus.name == 'pending') {
        _ensureApprovalAiReview(post);
      }
    }

    if (mounted && allowSetState) {
      setState(() {});
    } else if (mounted && _activeSection == _DashboardSection.projectApproval) {
      setState(() {});
    }
  }

  void _ensureApprovalAiReview(PostModel post) {
    if (_approvalAiByPostId.containsKey(post.id) ||
        _approvalAiInFlightPostIds.contains(post.id)) {
      return;
    }
    _approvalAiInFlightPostIds.add(post.id);
    unawaited(() async {
      try {
        final payload = await _openAi.validateProjectPost(post: post.toJson());
        final review = _ApprovalAiReview.fromPayload(payload);
        if (!mounted) return;
        setState(() {
          _approvalAiByPostId[post.id] = review;
          _approvalAiInFlightPostIds.remove(post.id);
        });
      } catch (error) {
        if (!mounted) return;
        setState(() {
          _approvalAiByPostId[post.id] = _ApprovalAiReview.error(error);
          _approvalAiInFlightPostIds.remove(post.id);
        });
      }
    }());
  }

  void _refreshProjectCommentSnippets(List<PostModel> posts) {
    final firestore = _firestore;
    if (firestore == null) return;

    final projectPosts = _projectSignalPosts(posts);
    final postIds = projectPosts
        .map((post) => post.id.trim())
        .where((id) => id.isNotEmpty)
        .toList(growable: false)
      ..sort();
    final signature = postIds.join('|');
    if (signature == _projectCommentSignature) return;

    _projectCommentSignature = signature;
    if (postIds.isEmpty) {
      _projectCommentSnippetsByPost = const <String, List<String>>{};
      return;
    }

    unawaited(() async {
      try {
        final snippets = await firestore.getRecentCommentSnippetsForPosts(
          postIds: postIds,
          perPost: 5,
        );
        _projectCommentSnippetsByPost = snippets;
        if (mounted) {
          unawaited(_recompute());
        }
      } catch (_) {
        _projectCommentSnippetsByPost = const <String, List<String>>{};
      }
    }());
  }

  Future<Map<String, double>> _aiCommentSentimentByStudent({
    required List<UserModel> students,
    required String? faculty,
  }) async {
    final projectPosts = _projectSignalPosts(_posts);
    if (projectPosts.isEmpty) return const <String, double>{};
    return _recommender.scoreProjectCommentSentimentByStudent(
      students: students,
      projects: projectPosts,
      commentSnippetsByPost: _projectCommentSnippetsByPost,
      faculty: faculty,
    );
  }

  Future<void> _recompute({bool allowSetState = true}) async {
    final recomputeToken = ++_recomputeToken;
    UserModel? currentUser = _selectedUser;
    final trace = _currentKMeansTrace;
    if (currentUser == null) {
      final fallbackStudents = _visibleStudents;
      if (fallbackStudents.isNotEmpty) {
        final fallback = fallbackStudents.first;
        _selectedUserId = fallback.id;
        currentUser = fallback;
        if (allowSetState && mounted) {
          setState(() {});
        }
      } else {
        return;
      }
    }

    // If Firestore mode enabled and precomputed data exists, use it directly
    if (_useFirestoreRecs) {
      final firestore = _firestore;
      if (firestore != null) {
        final precomputed =
            await firestore.getUserRecommendations(userId: currentUser.id);
        if (precomputed.isNotEmpty && recomputeToken == _recomputeToken) {
          _applyFirestoreRecs(precomputed, currentUser);
          if (mounted && allowSetState) setState(() {});
          return;
        }
      }
    }

    debugPrint(
      '[WebRecommendation] category=${_category.name} user=${currentUser.displayName}',
    );

    final feedSearchTerms =
        currentUser.profile?.skills.take(2).toSet() ?? const <String>{};
    final feedViewedCategories = {
      if ((currentUser.profile?.faculty ?? '').isNotEmpty)
        currentUser.profile!.faculty!,
    };
    final feedSourceCandidates =
        _videoCandidates.isNotEmpty ? _videoCandidates : _posts;

    final feedQueue = _recommender.buildFeedVideoQueue(
      user: currentUser,
      candidates: feedSourceCandidates,
      recentSearchTerms: feedSearchTerms,
      recentlyViewedCategories: feedViewedCategories,
    );
    final eligibleFeedVideos = feedQueue
        .where((item) => item.isEligible)
        .map((item) => item.post)
        .toList(growable: false);
    final feedCandidates =
        eligibleFeedVideos.isEmpty ? feedSourceCandidates : eligibleFeedVideos;

    final feedLocal = _recommender.rankLocally(
      user: currentUser,
      candidates: feedCandidates,
      recentSearchTerms: feedSearchTerms,
      recentlyViewedCategories: feedViewedCategories,
    );
    final feedHybrid = await _rankHybridWithGuard(
      user: currentUser,
      candidates: feedCandidates,
      recentSearchTerms: feedSearchTerms,
      recentlyViewedCategories: feedViewedCategories,
      localFallback: feedLocal,
      allowProxyFallback: true,
      scope: 'feed',
    );
    final feedLocalServed = _shapeFeedVideoServingOrder(
      ranked: feedLocal,
      currentUser: currentUser,
    );
    final feedAi = _shapeFeedVideoServingOrder(
      ranked: feedHybrid.posts,
      currentUser: currentUser,
    );

    final personalLocal = _recommender.rankLocally(
      user: currentUser,
      candidates: _posts,
      recentSearchTerms: {
        ...currentUser.profile?.skills.take(3) ?? const <String>[],
        if ((currentUser.profile?.programName ?? '').isNotEmpty)
          currentUser.profile!.programName!,
      },
      recentlyViewedCategories: {
        if ((currentUser.profile?.faculty ?? '').isNotEmpty)
          currentUser.profile!.faculty!,
        if ((currentUser.profile?.programName ?? '').isNotEmpty)
          currentUser.profile!.programName!,
      },
    );
    final personalHybrid = await _rankHybridWithGuard(
      user: currentUser,
      candidates: _posts,
      recentSearchTerms: {
        ...currentUser.profile?.skills.take(3) ?? const <String>[],
        if ((currentUser.profile?.programName ?? '').isNotEmpty)
          currentUser.profile!.programName!,
      },
      recentlyViewedCategories: {
        if ((currentUser.profile?.faculty ?? '').isNotEmpty)
          currentUser.profile!.faculty!,
        if ((currentUser.profile?.programName ?? '').isNotEmpty)
          currentUser.profile!.programName!,
      },
      localFallback: personalLocal,
      allowProxyFallback: true,
      scope: 'personal',
    );
    final personalAi = personalHybrid.posts;

    final studentCandidates = _users
        .where((user) =>
            user.id != currentUser!.id &&
            user.isStudent &&
            user.isActive &&
            user.profile != null)
        .toList(growable: false);
    final isLecturerMode = currentUser.isLecturer;
    final opportunitySource = _posts.where((post) {
      if (post.type.trim().toLowerCase() != 'opportunity') return false;
      if (post.opportunityDeadline != null &&
          post.opportunityDeadline!.isBefore(DateTime.now())) {
        return false;
      }
      return isLecturerMode
          ? post.authorId == currentUser!.id
          : post.authorId != currentUser!.id;
    }).toList(growable: false);
    final opportunityCollaboratorGroups = opportunitySource
        .map((opportunity) {
          final matches = _recommender
              .rankStudentsForOpportunity(
                opportunity: opportunity,
                candidates: studentCandidates,
              )
              .where((item) => item.score > 0)
              .take(5)
              .toList(growable: false);
          return _WebOpportunityCollaboratorGroup(
            opportunity: opportunity,
            matches: matches,
          );
        })
        .where((group) => group.matches.isNotEmpty)
        .toList(growable: false)
      ..sort((a, b) {
        final topScoreCompare =
            b.matches.first.score.compareTo(a.matches.first.score);
        if (topScoreCompare != 0) return topScoreCompare;
        return b.opportunity.createdAt.compareTo(a.opportunity.createdAt);
      });
    final opportunityFitResults = currentUser.isStudent
        ? _rankOpportunityFitsForUser(
            opportunities: opportunitySource,
            currentUser: currentUser,
          )
        : const <_WebOpportunityFit>[];
    final opportunityUserIds = opportunityCollaboratorGroups
        .expand((group) => group.matches.map((item) => item.user.id))
        .toSet();
    SkillPatternResult? collaboratorSkillPatterns;
    if (!isLecturerMode) {
      try {
        final skillInputs = <String>{
          ...?currentUser.profile?.skills,
          for (final student in studentCandidates) ...?student.profile?.skills,
        };
        collaboratorSkillPatterns = await _skillPatternService.buildFromSkills(
          skills: skillInputs,
          mode: 'web_general_collaborator_matching',
          maxClusters: 8,
          remoteTimeout: const Duration(seconds: 3),
        );
      } catch (error) {
        debugPrint('[WebRecommendation] collaborator skill AI skipped: $error');
      }
    }
    final collaborators = isLecturerMode
        ? const <RecommendedUser>[]
        : _recommender
            .rankCollaborators(
              currentUser: currentUser,
              candidates: studentCandidates,
              excludedUserIds: {currentUser.id},
              recentSearchTerms:
                  currentUser.profile?.skills.toSet() ?? const <String>{},
              skillPatterns: collaboratorSkillPatterns,
            )
            .where((item) => !opportunityUserIds.contains(item.user.id))
            .toList(growable: false);

    final commentSentimentByStudent = await _aiCommentSentimentByStudent(
      students: _users,
      faculty: null,
    );

    final general = _buildGeneralRecommendation(
      students: _users,
      faculty: _selectedFaculty == _allFaculties ? null : _selectedFaculty,
      clusterAssignments: trace.finalAssignments,
      commentSentimentByStudent: commentSentimentByStudent,
    );

    final benchmark = buildRecommendationBenchmark(
      localResults: personalLocal,
      hybridResults: personalAi,
      remoteLogs: _remoteRecommendationLogs,
      opportunityCollaboratorGroups: opportunityCollaboratorGroups
          .map(
            (group) => OpportunityMatchBenchmarkGroup(
              opportunityId: group.opportunity.id,
              opportunityTitle: group.opportunity.title,
              matches: group.matches,
            ),
          )
          .toList(growable: false),
      topN: 10,
    );

    if (recomputeToken != _recomputeToken) return;

    void applyRecomputeResults() {
      _feedLocalResults = feedLocalServed;
      _feedAiResults = _stableAiRows(
        nextRows: feedAi,
        previousRows: _feedAiResults,
        diagnostics: feedHybrid.diagnostics,
      );
      _feedVideoQueue = feedQueue;
      _personalLocalResults = personalLocal;
      _personalAiResults = _stableAiRows(
        nextRows: personalAi,
        previousRows: _personalAiResults,
        diagnostics: personalHybrid.diagnostics,
      );
      _feedHybridDiagnostics = feedHybrid.diagnostics;
      _personalHybridDiagnostics = personalHybrid.diagnostics;
      _collaboratorResults = collaborators;
      _opportunityCollaboratorGroups = opportunityCollaboratorGroups;
      _opportunityFitResults = opportunityFitResults;
      _generalCommentSentimentByStudent = commentSentimentByStudent;
      _generalResults = general;
      _benchmark = benchmark;
    }

    if (allowSetState && mounted) {
      setState(applyRecomputeResults);
    } else {
      applyRecomputeResults();
    }
  }

  List<RecommendedPost> _shapeFeedVideoServingOrder({
    required List<RecommendedPost> ranked,
    required UserModel currentUser,
  }) {
    if (ranked.isEmpty) return ranked;

    final videoRanked =
        ranked.where((item) => _isVideoCandidate(item.post)).toList();
    if (videoRanked.isEmpty) return ranked;

    final adverts = _rankWebAdvertsForViewer(
      videoRanked.where((item) => item.post.type == 'advert').toList(),
      viewerFaculty: currentUser.profile?.faculty,
    );
    final content = videoRanked
        .where((item) => item.post.type != 'advert')
        .toList(growable: false);

    final fairnessAdjusted = _injectCrossFacultyVideoExploration(
      ranked: content,
      homeFaculty: currentUser.profile?.faculty,
    );

    return _injectWebVideoAds(
      content: fairnessAdjusted,
      adverts: adverts,
      every: 6,
    );
  }

  List<RecommendedPost> _rankWebAdvertsForViewer(
    List<RecommendedPost> adverts, {
    required String? viewerFaculty,
  }) {
    if (adverts.isEmpty) return const <RecommendedPost>[];

    final normalizedViewer = viewerFaculty?.trim().toLowerCase();
    final sorted = [...adverts]
      ..sort((a, b) => b.post.createdAt.compareTo(a.post.createdAt));

    if (normalizedViewer == null || normalizedViewer.isEmpty) {
      return sorted;
    }

    final matched = <RecommendedPost>[];
    final global = <RecommendedPost>[];
    final others = <RecommendedPost>[];
    for (final advert in sorted) {
      final faculties =
          advert.post.faculties.map((faculty) => faculty.toLowerCase()).toSet();
      if (faculties.contains(normalizedViewer)) {
        matched.add(advert);
      } else if (faculties.contains('all faculties') ||
          faculties.contains('all')) {
        global.add(advert);
      } else {
        others.add(advert);
      }
    }

    return [...matched, ...global, ...others];
  }

  List<RecommendedPost> _injectWebVideoAds({
    required List<RecommendedPost> content,
    required List<RecommendedPost> adverts,
    required int every,
  }) {
    if (content.isEmpty) return adverts;
    if (adverts.isEmpty || every <= 0) return content;

    final injected = <RecommendedPost>[];
    var adIndex = 0;
    for (var i = 0; i < content.length; i++) {
      injected.add(content[i]);
      if ((i + 1) % every == 0) {
        injected.add(adverts[adIndex % adverts.length]);
        adIndex++;
      }
    }
    return injected;
  }

  List<RecommendedPost> _injectCrossFacultyVideoExploration({
    required List<RecommendedPost> ranked,
    required String? homeFaculty,
  }) {
    final normalizedHomeFaculty = homeFaculty?.trim().toLowerCase();
    if (normalizedHomeFaculty == null || normalizedHomeFaculty.isEmpty) {
      return ranked;
    }

    final otherFacultyVideos = ranked.where((item) {
      final postFaculty = item.post.faculty?.trim().toLowerCase();
      return _isVideoCandidate(item.post) &&
          postFaculty != null &&
          postFaculty.isNotEmpty &&
          postFaculty != normalizedHomeFaculty;
    }).toList(growable: false);

    if (otherFacultyVideos.isEmpty || ranked.length < 4) {
      return ranked;
    }

    final exploreQueue = List<RecommendedPost>.from(otherFacultyVideos);
    exploreQueue.shuffle(math.Random(DateTime.now().day + ranked.length));
    final exploreIds = exploreQueue.map((item) => item.post.id).toSet();
    final baseQueue = ranked
        .where((item) => !exploreIds.contains(item.post.id))
        .toList(growable: false);
    if (baseQueue.length < 3) return ranked;

    final rebuilt = <RecommendedPost>[];
    final emitted = <String>{};
    var contentSinceExplore = 0;

    for (final item in baseQueue) {
      if (emitted.add(item.post.id)) {
        rebuilt.add(item);
        contentSinceExplore++;
      }

      if (contentSinceExplore >= 3 && exploreQueue.isNotEmpty) {
        final exploreItem = exploreQueue.removeAt(0);
        if (emitted.add(exploreItem.post.id)) {
          rebuilt.add(exploreItem);
        }
        contentSinceExplore = 0;
      }
    }

    for (final item in exploreQueue) {
      if (emitted.add(item.post.id)) {
        rebuilt.add(item);
      }
    }

    return rebuilt.length == ranked.length ? rebuilt : ranked;
  }

  List<_WebOpportunityFit> _rankOpportunityFitsForUser({
    required List<PostModel> opportunities,
    required UserModel currentUser,
  }) {
    final ranked = opportunities
        .where((opportunity) => opportunity.authorId != currentUser.id)
        .map((opportunity) {
          final matches = _recommender.rankStudentsForOpportunity(
            opportunity: opportunity,
            candidates: [currentUser],
          );
          if (matches.isEmpty) return null;
          final match = matches.first;
          final qualification = (match.scoreBreakdown['opportunity_fit'] ?? 0.0)
              .clamp(0.0, 1.0)
              .toDouble();
          final overall = match.score.clamp(0.0, 1.0).toDouble();
          if (qualification < 0.25 && overall < 0.36) return null;
          return _WebOpportunityFit(
            opportunity: opportunity,
            recommendation: match,
            qualification: qualification,
            requirements: _requirementsForOpportunity(opportunity),
          );
        })
        .whereType<_WebOpportunityFit>()
        .toList(growable: false);

    ranked.sort((a, b) {
      final qualificationCompare = b.qualification.compareTo(a.qualification);
      if (qualificationCompare != 0) return qualificationCompare;
      final scoreCompare =
          b.recommendation.score.compareTo(a.recommendation.score);
      if (scoreCompare != 0) return scoreCompare;
      return b.opportunity.createdAt.compareTo(a.opportunity.createdAt);
    });
    return ranked;
  }

  List<String> _requirementsForOpportunity(PostModel opportunity) {
    final values = <String>{
      ...opportunity.skillsUsed,
      ...opportunity.tags,
      if ((opportunity.areaOfExpertise ?? '').trim().isNotEmpty)
        ...opportunity.areaOfExpertise!.split(RegExp(r'[,;|]')),
    };
    return values
        .map(_webReadableSkill)
        .where((item) => item.isNotEmpty)
        .take(8)
        .toList(growable: false);
  }

  _CollaboratorSkillGraph _buildCollaboratorSkillGraph({
    required UserModel currentUser,
    required List<RecommendedUser> collaborators,
  }) {
    final nodesById = <String, SkillGraphNode>{};
    final edgeKeys = <String>{};
    final edges = <SkillGraphEdge>[];
    final currentId = 'user:${currentUser.id}';
    final currentSkills = currentUser.profile?.skills
            .map(_webNormalizeGraphToken)
            .where((skill) => skill.isNotEmpty)
            .toSet() ??
        const <String>{};

    nodesById[currentId] = SkillGraphNode(
      id: currentId,
      label: _displayName(currentUser),
      type: 'current',
      weight: 1,
    );

    void addSkillNode(String skill, {double weight = 0.45}) {
      final normalized = _webNormalizeGraphToken(skill);
      if (normalized.isEmpty) return;
      final id = 'skill:$normalized';
      nodesById[id] = SkillGraphNode(
        id: id,
        label: _webReadableSkill(normalized),
        type: 'skill',
        weight: math.max(nodesById[id]?.weight ?? 0, weight).toDouble(),
      );
    }

    void addEdge({
      required String from,
      required String to,
      required String kind,
      required double weight,
    }) {
      if (from == to) return;
      final key = '$from>$to>$kind';
      if (!edgeKeys.add(key)) return;
      edges.add(SkillGraphEdge(
        from: from,
        to: to,
        kind: kind,
        weight: weight.clamp(0.0, 1.0).toDouble(),
      ));
    }

    for (final skill in currentSkills.take(6)) {
      addSkillNode(skill, weight: 0.58);
      addEdge(
        from: currentId,
        to: 'skill:$skill',
        kind: 'skill',
        weight: 0.82,
      );
    }

    for (final item in collaborators) {
      final user = item.user;
      final userId = 'user:${user.id}';
      final graphAffinity =
          item.scoreBreakdown['graph_transitive_affinity'] ?? 0.0;
      final clusterAffinity = item.scoreBreakdown['cluster_affinity'] ?? 0.0;
      final contentSimilarity =
          item.scoreBreakdown['content_similarity'] ?? 0.0;
      final userSkills = user.profile?.skills
              .map(_webNormalizeGraphToken)
              .where((skill) => skill.isNotEmpty)
              .toSet() ??
          const <String>{};

      nodesById[userId] = SkillGraphNode(
        id: userId,
        label: _displayName(user),
        type: 'collaborator',
        weight: item.score,
      );

      if (contentSimilarity > 0 || clusterAffinity > 0) {
        addEdge(
          from: currentId,
          to: userId,
          kind: 'direct',
          weight: math.max(contentSimilarity, clusterAffinity * 0.75),
        );
      }
      if (graphAffinity > 0) {
        addEdge(
          from: currentId,
          to: userId,
          kind: 'transitive',
          weight: graphAffinity,
        );
      }

      final shared = currentSkills.intersection(userSkills).take(4).toList();
      final showcased =
          shared.isNotEmpty ? shared : userSkills.take(4).toList();
      for (final skill in showcased) {
        addSkillNode(skill, weight: shared.contains(skill) ? 0.72 : 0.42);
        addEdge(
          from: userId,
          to: 'skill:$skill',
          kind: shared.contains(skill) ? 'skill' : 'related_skill',
          weight: shared.contains(skill) ? 0.78 : 0.42,
        );
      }
    }

    return _CollaboratorSkillGraph(
      nodes: nodesById.values.toList(growable: false),
      edges: edges,
      transitiveCount: edges.where((edge) => edge.kind == 'transitive').length,
      maxGraphAffinity: collaborators.fold<double>(
        0,
        (best, item) => math.max(
          best,
          item.scoreBreakdown['graph_transitive_affinity'] ?? 0.0,
        ),
      ),
    );
  }

  List<RecommendedPost> _stableAiRows({
    required List<RecommendedPost> nextRows,
    required List<RecommendedPost> previousRows,
    required HybridRerankDiagnostics diagnostics,
  }) {
    if (nextRows.isEmpty) {
      return previousRows.isNotEmpty ? previousRows : nextRows;
    }
    final nextHasAi = _openAiCountFor(nextRows) > 0;
    final previousHasAi = _openAiCountFor(previousRows) > 0;
    if (!nextHasAi &&
        previousHasAi &&
        diagnostics.openAiAttempted &&
        !diagnostics.openAiSucceeded) {
      return previousRows;
    }
    return nextRows;
  }

  Future<HybridRerankResult> _rankHybridWithGuard({
    required UserModel user,
    required List<PostModel> candidates,
    required Set<String> recentSearchTerms,
    required Set<String> recentlyViewedCategories,
    required List<RecommendedPost> localFallback,
    required bool allowProxyFallback,
    required String scope,
  }) async {
    try {
      return await _recommender
          .rankHybridWithDiagnostics(
            user: user,
            candidates: candidates,
            recentSearchTerms: recentSearchTerms,
            recentlyViewedCategories: recentlyViewedCategories,
            allowProxyFallback: allowProxyFallback,
          )
          .timeout(const Duration(seconds: 20));
    } on TimeoutException {
      debugPrint(
        '[WebRecommendation] $scope hybrid rerank timed out; falling back to local ranking.',
      );
      return HybridRerankResult(
        posts: localFallback,
        diagnostics: const HybridRerankDiagnostics(
          openAiConfigured: true,
          openAiAttempted: true,
          openAiSucceeded: false,
          usedOpenAi: false,
          usedProxy: false,
          rankingRows: 0,
          reason: 'web_dashboard_timeout_fallback_local',
        ),
      );
    } catch (error) {
      debugPrint(
        '[WebRecommendation] $scope hybrid rerank failed: $error',
      );
      return HybridRerankResult(
        posts: localFallback,
        diagnostics: HybridRerankDiagnostics(
          openAiConfigured: true,
          openAiAttempted: true,
          openAiSucceeded: false,
          usedOpenAi: false,
          usedProxy: false,
          rankingRows: 0,
          reason: 'web_dashboard_guard_exception_${error.runtimeType}',
        ),
      );
    }
  }

  List<_GeneralStudentScore> _buildGeneralRecommendation({
    required List<UserModel> students,
    required Map<String, int> clusterAssignments,
    required Map<String, double> commentSentimentByStudent,
    String? faculty,
  }) {
    final filtered = students.where((student) {
      if (faculty == null || faculty.isEmpty) return true;
      return student.profile?.faculty == faculty;
    }).toList(growable: false);

    final projectSignals = _projectSignalPosts(_posts);

    final ranked = filtered.map((student) {
      final rankScore = _recommender.computeGlobalStudentRankScore(
        student: student,
        projects: projectSignals,
        followerCount: _followerCountsIndex[student.id] ?? 0,
        aiCommentSentiment: commentSentimentByStudent[student.id],
        lecturerStudentRating: _lecturerRatingByStudent[student.id],
      );

      return _GeneralStudentScore(
        user: student,
        score: rankScore.score,
        cluster: clusterAssignments[student.id] ?? 0,
        scoreBreakdown: rankScore.breakdown,
      );
    }).toList(growable: false)
      ..sort((a, b) {
        final pointsCompare = _scoreToPoints(b.score, b.user.updatedAt)
            .compareTo(_scoreToPoints(a.score, a.user.updatedAt));
        if (pointsCompare != 0) return pointsCompare;

        final scoreCompare = b.score.compareTo(a.score);
        if (scoreCompare != 0) return scoreCompare;

        return b.user.updatedAt.compareTo(a.user.updatedAt);
      });

    return ranked;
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

  _KMeansTrace _buildKMeansTrace(List<UserModel> students) {
    final points = students
        .map(
          (user) => _StudentPoint(
            user: user,
            vector: _FeatureVector(
              skillsDensity: ((user.profile?.skills.length ?? 0) / 10.0)
                  .clamp(0.0, 1.0)
                  .toDouble(),
              activityDensity:
                  (((_effectivePostCountForUser(user) / 12.0) * 0.55) +
                          ((_effectiveCollabCountForUser(user) / 8.0) * 0.45))
                      .clamp(0.0, 1.0)
                      .toDouble(),
              completeness: _profileCompleteness(user),
            ),
          ),
        )
        .toList(growable: false);

    final seedA = points.first.vector;
    final seedB = points[(points.length / 2).floor()].vector;
    final seedC = points.last.vector;

    var centroids = <_FeatureVector>[seedA, seedB, seedC];
    final iterations = <_KMeansIteration>[];

    for (var i = 0; i < 4; i++) {
      final assignments = <String, int>{};
      final grouped = <int, List<_StudentPoint>>{0: [], 1: [], 2: []};

      for (final point in points) {
        var bestCluster = 0;
        var bestDistance = double.infinity;
        for (var cluster = 0; cluster < centroids.length; cluster++) {
          final distance = point.vector.distanceTo(centroids[cluster]);
          if (distance < bestDistance) {
            bestDistance = distance;
            bestCluster = cluster;
          }
        }
        assignments[point.user.id] = bestCluster;
        grouped[bestCluster]!.add(point);
      }

      final nextCentroids = List<_FeatureVector>.generate(3, (cluster) {
        final members = grouped[cluster]!;
        if (members.isEmpty) return centroids[cluster];

        final summed = members.fold<_FeatureVector>(
          const _FeatureVector(
            skillsDensity: 0,
            activityDensity: 0,
            completeness: 0,
          ),
          (acc, point) => _FeatureVector(
            skillsDensity: acc.skillsDensity + point.vector.skillsDensity,
            activityDensity: acc.activityDensity + point.vector.activityDensity,
            completeness: acc.completeness + point.vector.completeness,
          ),
        );

        return _FeatureVector(
          skillsDensity: summed.skillsDensity / members.length,
          activityDensity: summed.activityDensity / members.length,
          completeness: summed.completeness / members.length,
        );
      });

      iterations.add(
        _KMeansIteration(
          iteration: i + 1,
          centroids: centroids,
          assignments: assignments,
        ),
      );

      centroids = nextCentroids;
    }

    return _KMeansTrace(
      points: points,
      iterations: iterations,
      finalAssignments: iterations.last.assignments,
    );
  }

  double _profileCompleteness(UserModel user) {
    final profile = user.profile;
    if (profile == null) return 0.0;

    final completed = [
      (profile.bio ?? '').trim().isNotEmpty,
      (profile.programName ?? '').trim().isNotEmpty,
      (profile.faculty ?? '').trim().isNotEmpty,
      profile.skills.isNotEmpty,
    ].where((value) => value).length;

    return (completed / 4.0).clamp(0.0, 1.0).toDouble();
  }

  double _clusterScore(_FeatureVector v) =>
      v.skillsDensity * 0.45 + v.activityDensity * 0.35 + v.completeness * 0.20;

  String _clusterName(int clusterId, List<_FeatureVector> centroids) {
    if (centroids.isEmpty || clusterId >= centroids.length) {
      return 'Group ${clusterId + 1}';
    }
    final ranked = centroids.asMap().entries.toList()
      ..sort(
          (a, b) => _clusterScore(b.value).compareTo(_clusterScore(a.value)));
    final rank = ranked.indexWhere((e) => e.key == clusterId);
    return switch (rank) {
      0 => 'Star Performers',
      1 => 'Skill Builders',
      _ => 'Emerging Talents',
    };
  }

  void _applyFirestoreRecs(Map<String, dynamic> recs, UserModel user) {
    final feed =
        (recs['feed'] as List?)?.cast<Map<String, dynamic>>().toList() ?? [];
    final personal =
        (recs['personal'] as List?)?.cast<Map<String, dynamic>>().toList() ??
            [];
    final collaborators = (recs['collaborators'] as List?)
            ?.cast<Map<String, dynamic>>()
            .toList() ??
        [];

    final postsById = <String, PostModel>{
      for (final post in _posts) post.id: post
    };
    final usersById = <String, UserModel>{
      for (final candidate in _users) candidate.id: candidate
    };

    List<RecommendedPost> mapPostRecommendations(
        List<Map<String, dynamic>> rows) {
      final mapped = <RecommendedPost>[];
      for (final row in rows) {
        final postId = row['postId'] as String?;
        if (postId == null || postId.isEmpty) continue;
        final post = postsById[postId];
        if (post == null) continue;
        mapped.add(
          RecommendedPost(
            post: post,
            score: (row['score'] as num?)?.toDouble() ?? 0.0,
            reasons:
                (row['reasons'] as List?)?.cast<String>() ?? const <String>[],
          ),
        );
      }
      return mapped;
    }

    final mappedCollaborators = <RecommendedUser>[];
    for (final row in collaborators) {
      final userId = row['userId'] as String?;
      if (userId == null || userId.isEmpty) continue;
      final collabUser = usersById[userId];
      if (collabUser == null) continue;
      mappedCollaborators.add(
        RecommendedUser(
          user: collabUser,
          score: (row['score'] as num?)?.toDouble() ?? 0.0,
          reasons:
              (row['reasons'] as List?)?.cast<String>() ?? const <String>[],
          matchedSkills: (row['matchedSkills'] as List?)?.cast<String>() ??
              const <String>[],
        ),
      );
    }

    _feedAiResults = mapPostRecommendations(feed);
    _feedVideoQueue = const <FeedVideoQueueItem>[];
    _personalAiResults = mapPostRecommendations(personal);
    _feedHybridDiagnostics = null;
    _personalHybridDiagnostics = null;
    _collaboratorResults = mappedCollaborators;
    _opportunityCollaboratorGroups = const <_WebOpportunityCollaboratorGroup>[];
    _opportunityFitResults = const <_WebOpportunityFit>[];

    _feedLocalResults = _feedAiResults;
    _personalLocalResults = _personalAiResults;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF2F4F7),
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildSidebar(),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildTopBar(),
                Expanded(child: _buildMainContent()),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Sidebar ───────────────────────────────────────────────────────────────

  Widget _buildSidebar() {
    const sidebarBg = Color(0xFF0D1B8F);
    const activeBg = Color(0xFF8CC63F);
    const goldAccent = Color(0xFFF4B400);
    const itemTextColor = Color(0xFFCDD5F0);

    return Container(
      width: 256,
      color: sidebarBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── Logo header ────────────────────────────────────────────────
          Container(
            padding: const EdgeInsets.fromLTRB(18, 26, 18, 18),
            color: Colors.black.withValues(alpha: 0.18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: goldAccent,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: const Icon(Icons.star_rounded,
                          color: Color(0xFF0D1B8F), size: 24),
                    ),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'StarTrack',
                          style: GoogleFonts.plusJakartaSans(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        Text(
                          'MUST Admin',
                          style: GoogleFonts.plusJakartaSans(
                            color: goldAccent,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: _loadingRemote
                              ? goldAccent
                              : const Color(0xFF8CC63F),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _loadingRemote
                              ? 'Loading data...'
                              : '${_users.length} students · ${_posts.length} posts',
                          style: GoogleFonts.plusJakartaSans(
                            color: Colors.white.withValues(alpha: 0.75),
                            fontSize: 10,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // ── Nav items ──────────────────────────────────────────────────
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
              children: [
                _sidebarNavItem(
                  icon: Icons.dashboard_outlined,
                  label: 'Overview',
                  section: _DashboardSection.overview,
                  activeBg: activeBg,
                  textColor: itemTextColor,
                ),
                _sidebarNavItem(
                  icon: Icons.people_alt_outlined,
                  label: 'Student Explorer',
                  section: _DashboardSection.studentExplorer,
                  activeBg: activeBg,
                  textColor: itemTextColor,
                ),
                _sidebarNavItem(
                  icon: Icons.verified_user_outlined,
                  label: 'Project Approval',
                  section: _DashboardSection.projectApproval,
                  activeBg: activeBg,
                  textColor: itemTextColor,
                ),
                const SizedBox(height: 10),
                _sidebarParentItem(
                  icon: Icons.science_outlined,
                  label: 'Algorithm Steps',
                  goldAccent: goldAccent,
                  expanded: _algorithmExpanded,
                  onToggle: () =>
                      setState(() => _algorithmExpanded = !_algorithmExpanded),
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeInOut,
                  child: _algorithmExpanded
                      ? Column(
                          children: [
                            _sidebarChildItem(
                                label: 'K-Means Clustering',
                                section: _DashboardSection.kmeans,
                                activeBg: activeBg,
                                textColor: itemTextColor),
                            _sidebarChildItem(
                                label: 'Local Math',
                                section: _DashboardSection.localMath,
                                activeBg: activeBg,
                                textColor: itemTextColor),
                            _sidebarChildItem(
                                label: 'AI Rerank',
                                section: _DashboardSection.aiStage,
                                activeBg: activeBg,
                                textColor: itemTextColor),
                            _sidebarChildItem(
                                label: 'Benchmark',
                                section: _DashboardSection.benchmark,
                                activeBg: activeBg,
                                textColor: itemTextColor),
                          ],
                        )
                      : const SizedBox.shrink(),
                ),
                const SizedBox(height: 10),
                _sidebarParentItem(
                  icon: Icons.bar_chart_outlined,
                  label: 'Recommendations',
                  goldAccent: goldAccent,
                  expanded: _resultsExpanded,
                  onToggle: () =>
                      setState(() => _resultsExpanded = !_resultsExpanded),
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeInOut,
                  child: _resultsExpanded
                      ? Column(
                          children: [
                            _sidebarChildItem(
                                label: 'Feed',
                                section: _DashboardSection.feedResults,
                                activeBg: activeBg,
                                textColor: itemTextColor),
                            _sidebarChildItem(
                                label: 'Personalized',
                                section: _DashboardSection.personalResults,
                                activeBg: activeBg,
                                textColor: itemTextColor),
                            _sidebarChildItem(
                                label: 'General Ranking',
                                section: _DashboardSection.generalResults,
                                activeBg: activeBg,
                                textColor: itemTextColor),
                          ],
                        )
                      : const SizedBox.shrink(),
                ),
                const SizedBox(height: 10),
                _sidebarExternalNavItem(
                  icon: Icons.hub_outlined,
                  label: 'Open Skill Pattern Lab (Step 0)',
                  onTap: _openRecommendationWebLab,
                  textColor: itemTextColor,
                ),
              ],
            ),
          ),
          // ── Sign-out footer ────────────────────────────────────────────
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              border: Border(
                  top: BorderSide(color: Colors.white.withValues(alpha: 0.1))),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 15,
                  backgroundColor: Colors.white.withValues(alpha: 0.15),
                  child:
                      const Icon(Icons.person, color: Colors.white, size: 17),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    FirebaseAuth.instance.currentUser?.email ?? 'Admin',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(
                      color: Colors.white.withValues(alpha: 0.75),
                      fontSize: 11,
                    ),
                  ),
                ),
                IconButton(
                  icon:
                      const Icon(Icons.logout, color: Colors.white54, size: 17),
                  tooltip: 'Sign out',
                  onPressed: () => FirebaseAuth.instance.signOut(),
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 30, minHeight: 30),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sidebarNavItem({
    required IconData icon,
    required String label,
    required _DashboardSection section,
    required Color activeBg,
    required Color textColor,
  }) {
    final isActive = _activeSection == section;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: isActive ? activeBg : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          hoverColor: Colors.white.withValues(alpha: 0.08),
          onTap: () => setState(() => _activeSection = section),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Row(
              children: [
                Icon(icon,
                    color: isActive ? Colors.white : textColor, size: 18),
                const SizedBox(width: 10),
                Text(
                  label,
                  style: GoogleFonts.plusJakartaSans(
                    color: isActive ? Colors.white : textColor,
                    fontSize: 13,
                    fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _sidebarParentItem({
    required IconData icon,
    required String label,
    required Color goldAccent,
    required bool expanded,
    required VoidCallback onToggle,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onToggle,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        child: Row(
          children: [
            Icon(icon, color: goldAccent, size: 15),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label.toUpperCase(),
                style: GoogleFonts.plusJakartaSans(
                  color: goldAccent,
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2,
                ),
              ),
            ),
            Icon(
              expanded ? Icons.expand_less : Icons.expand_more,
              color: goldAccent,
              size: 15,
            ),
          ],
        ),
      ),
    );
  }

  Widget _sidebarChildItem({
    required String label,
    required _DashboardSection section,
    required Color activeBg,
    required Color textColor,
  }) {
    final isActive = _activeSection == section;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2, left: 16),
      child: Material(
        color: isActive ? activeBg : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          hoverColor: Colors.white.withValues(alpha: 0.08),
          onTap: () {
            // Sync _category with result sections so panels render correctly.
            if (section == _DashboardSection.feedResults) {
              _category = _WebRecommendationCategory.feed;
            } else if (section == _DashboardSection.personalResults) {
              _category = _WebRecommendationCategory.personalized;
            } else if (section == _DashboardSection.generalResults) {
              _category = _WebRecommendationCategory.general;
            }
            setState(() => _activeSection = section);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    color: isActive ? Colors.white : Colors.white38,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  label,
                  style: GoogleFonts.plusJakartaSans(
                    color: isActive ? Colors.white : textColor,
                    fontSize: 12,
                    fontWeight: isActive ? FontWeight.w700 : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _sidebarExternalNavItem({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    required Color textColor,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          hoverColor: Colors.white.withValues(alpha: 0.08),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Row(
              children: [
                Icon(icon, color: textColor, size: 18),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    style: GoogleFonts.plusJakartaSans(
                      color: textColor,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const Icon(Icons.open_in_new, color: Colors.white54, size: 14),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openRecommendationWebLab() async {
    setState(() {
      _activeSection = _DashboardSection.skillPatternLab;
    });
  }

  // ── Top bar ───────────────────────────────────────────────────────────────

  Widget _buildTopBar() {
    final showStudentScopedContext = _activeSectionNeedsSelectedStudent;
    final aiCoveragePercent =
        (_aiCoverageFor(_topBarCoverageRows) * 100).toStringAsFixed(0);
    final aiSourceLabel = _openAi.aiSourceLabelForPath('openAiRerank');
    final topBarDiagnostics = _topBarAiDiagnostics;
    final showAiFallbackChip = showStudentScopedContext &&
        topBarDiagnostics != null &&
        topBarDiagnostics.openAiAttempted &&
        !topBarDiagnostics.openAiSucceeded;
    const sectionNames = {
      _DashboardSection.overview: 'Dashboard Overview',
      _DashboardSection.studentLab: 'Student Recommendation Lab',
      _DashboardSection.projectApproval: 'Project Approval',
      _DashboardSection.kmeans: 'K-Means Clustering',
      _DashboardSection.localMath: 'Local Ranking Math',
      _DashboardSection.aiStage: 'AI Rerank Stage',
      _DashboardSection.benchmark: 'Benchmark & Validation',
      _DashboardSection.feedResults: 'Feed Recommendations',
      _DashboardSection.personalResults: 'Personalized Recommendations',
      _DashboardSection.generalResults: 'General Student Ranking',
      _DashboardSection.studentExplorer: 'Student Explorer',
      _DashboardSection.skillPatternLab: 'Step 0: AI Skill Pattern Lab',
    };

    return Container(
      height: 62,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      decoration: BoxDecoration(
        color: Colors.white,
        border: const Border(bottom: BorderSide(color: AppColors.borderLight)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 24,
            decoration: BoxDecoration(
              color: const Color(0xFF8CC63F),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            sectionNames[_activeSection] ?? 'Dashboard',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimaryLight,
            ),
          ),
          if (_loadingRemote) ...[
            const SizedBox(width: 14),
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 6),
            Text(
              'Syncing...',
              style: GoogleFonts.plusJakartaSans(
                  fontSize: 11, color: AppColors.textSecondaryLight),
            ),
          ],
          const Spacer(),
          if (_remoteError != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.red.shade50,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.warning_amber_rounded,
                      color: Colors.red.shade600, size: 14),
                  const SizedBox(width: 4),
                  Text(
                    'Firestore error',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 11,
                      color: Colors.red.shade700,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          if (showAiFallbackChip) ...[
            const SizedBox(width: 8),
            Container(
              constraints: const BoxConstraints(maxWidth: 300),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: AppColors.mustGold.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                    color: AppColors.mustGold.withValues(alpha: 0.34)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.sync_problem_rounded,
                    color: AppColors.mustGoldDark,
                    size: 14,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      _topBarAiFallbackLabel(topBarDiagnostics.reason),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 11,
                        color: AppColors.mustGoldDark,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (showStudentScopedContext) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFF7C3AED).withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.auto_awesome,
                      color: Color(0xFF7C3AED), size: 14),
                  const SizedBox(width: 4),
                  Text(
                    'AI $aiCoveragePercent%',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 11,
                      color: const Color(0xFF7C3AED),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.hub_outlined,
                      color: AppColors.primary, size: 14),
                  const SizedBox(width: 4),
                  Text(
                    'Source: $aiSourceLabel',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 11,
                      color: AppColors.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (showStudentScopedContext && _selectedUser != null) ...[
            const SizedBox(width: 8),
            Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: _openTopBarStudentPicker,
                child: Ink(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: AppColors.borderLight),
                  ),
                  child: Row(
                    children: [
                      _UserAvatar(user: _selectedUser!, radius: 14),
                      const SizedBox(width: 6),
                      Text(
                        _displayName(_selectedUser!),
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondaryLight,
                        ),
                      ),
                      const SizedBox(width: 2),
                      const Icon(
                        Icons.expand_more_rounded,
                        size: 17,
                        color: AppColors.textSecondaryLight,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── Main content switcher ─────────────────────────────────────────────────

  Widget _buildMainContent() {
    const p = AppColors.textPrimaryLight;
    const s = AppColors.textSecondaryLight;
    return switch (_activeSection) {
      _DashboardSection.overview => _buildOverviewSection(),
      _DashboardSection.studentLab => _buildStudentLabSection(),
      _DashboardSection.studentExplorer => _buildStudentExplorer(),
      _DashboardSection.projectApproval => _buildProjectApprovalSection(p, s),
      _DashboardSection.kmeans => ListView(
          padding: const EdgeInsets.all(20),
          children: [_kMeansPanel(p, s)],
        ),
      _DashboardSection.localMath => ListView(
          padding: const EdgeInsets.all(20),
          children: [_localMathPanel(p, s)],
        ),
      _DashboardSection.aiStage => ListView(
          padding: const EdgeInsets.all(20),
          children: [_aiStagePanel(p, s)],
        ),
      _DashboardSection.benchmark => ListView(
          padding: const EdgeInsets.all(20),
          children: [_benchmarkPanel(p, s)],
        ),
      _DashboardSection.feedResults => ListView(
          padding: const EdgeInsets.all(20),
          children: [_feedResultsPanel(p, s)],
        ),
      _DashboardSection.personalResults => ListView(
          padding: const EdgeInsets.all(20),
          children: [_personalResultsPanel(p, s)],
        ),
      _DashboardSection.generalResults => ListView(
          padding: const EdgeInsets.all(20),
          children: [_generalResultsPanel(p, s)],
        ),
      _DashboardSection.skillPatternLab => const RecommendationWebLabScreen(),
    };
  }

  // ── Overview section ──────────────────────────────────────────────────────

  Widget _buildOverviewSection() {
    const p = AppColors.textPrimaryLight;
    const s = AppColors.textSecondaryLight;
    // Use SingleChildScrollView + Column instead of ListView to avoid the
    // Flutter web sliver hit-test bug where RenderIndexedSemantics can have
    // layoutOffset set but size MISSING when a pointer event arrives before
    // performLayout completes for a lazily-built sliver child.
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildStatsRow(),
          const SizedBox(height: 16),
          _behaviorObservabilityPanel(p, s),
          const SizedBox(height: 16),
          _heroCard(p),
          const SizedBox(height: 16),
          _overviewFacultySummaryPanel(p, s),
          const SizedBox(height: 16),
          _overviewFacultySpotlightsPanel(p, s),
          if (_remoteError != null) ...[
            const SizedBox(height: 14),
            _panel(
              child: Row(
                children: [
                  Icon(Icons.warning_amber_rounded,
                      color: Colors.red.shade600, size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _remoteError!,
                      style: GoogleFonts.plusJakartaSans(
                          fontSize: 12, color: Colors.red.shade700),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (!_loadingRemote && _users.isEmpty) ...[
            const SizedBox(height: 14),
            _panel(
              child: Text(
                'No users found from Firestore. Ensure your users collection contains profile data.',
                style: GoogleFonts.plusJakartaSans(fontSize: 12, color: s),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _overviewFacultySummaryPanel(Color textPrimary, Color textSecondary) {
    final bestFaculty = _bestFacultyName;
    final students = _studentsForFaculty(bestFaculty);
    final topStudent = _topStudentsByFaculty
        .where((entry) => entry.key == bestFaculty)
        .map((entry) => entry.value.firstOrNull)
        .cast<_GeneralStudentScore?>()
        .firstWhere((_) => true, orElse: () => null);

    return _panel(
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: AppColors.mustGoldLight,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.workspace_premium_outlined,
              color: AppColors.mustGoldDark,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Best Performing Faculty',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    color: textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  bestFaculty,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${students.length} students${topStudent != null ? ' · top student ${_displayName(topStudent.user)}' : ''}',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    color: textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _overviewFacultySpotlightsPanel(
    Color textPrimary,
    Color textSecondary,
  ) {
    final topEntries = _topStudentsByFaculty.take(4).toList(growable: false);

    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Best Students Per Faculty',
            style: GoogleFonts.plusJakartaSans(
              fontWeight: FontWeight.w700,
              fontSize: 14,
              color: textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'A clean snapshot of the strongest student in each top faculty based on the current global scoring model.',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              color: textSecondary,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 12),
          ...topEntries.map((entry) {
            final topStudent = entry.value.first;
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.borderLight),
              ),
              child: Row(
                children: [
                  _UserAvatar(user: topStudent.user, radius: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.key,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 11,
                            color: textSecondary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _displayName(topStudent.user),
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 14,
                            color: textPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppColors.primaryTint10,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '${(topStudent.score * 100).round()}%',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: AppColors.primaryDark,
                      ),
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildProjectApprovalSection(Color textPrimary, Color textSecondary) {
    if (_loadingRemote && _approvalPosts.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    final pending = _approvalPosts
        .where((post) => post.moderationStatus.name == 'pending')
        .toList(growable: false);
    final approved = _approvalPosts
        .where((post) => post.moderationStatus.name == 'approved')
        .length;
    final rejected = _approvalPosts
        .where((post) => post.moderationStatus.name == 'rejected')
        .length;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: AppColors.primaryTint10,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.verified_user_outlined,
                        color: AppColors.primaryDark,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Project Approval',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: textPrimary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Pending projects are checked through the local AI proxy, then mapped to approve, reject, or manual review.',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              color: textSecondary,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                    FilledButton.icon(
                      onPressed: () {
                        for (final post in pending) {
                          _ensureApprovalAiReview(post);
                        }
                      },
                      icon: const Icon(Icons.auto_awesome, size: 16),
                      label: const Text('Run AI Review'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _InlineMetricChip(
                      label: 'pending_projects',
                      value: '${pending.length}',
                    ),
                    _InlineMetricChip(
                      label: 'approved_visible',
                      value: '$approved',
                    ),
                    _InlineMetricChip(
                      label: 'rejected',
                      value: '$rejected',
                    ),
                    _InlineMetricChip(
                      label: 'ai_reviewed',
                      value: '${_approvalAiByPostId.length}',
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (_approvalPosts.isEmpty)
            _panel(
              child: Text(
                'No project approval records loaded yet.',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  color: textSecondary,
                ),
              ),
            )
          else
            ..._approvalPosts.take(80).map(
                  (post) => _projectApprovalCard(
                    post: post,
                    textPrimary: textPrimary,
                    textSecondary: textSecondary,
                  ),
                ),
        ],
      ),
    );
  }

  Widget _projectApprovalCard({
    required PostModel post,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    final review = _approvalAiByPostId[post.id];
    final inFlight = _approvalAiInFlightPostIds.contains(post.id);
    final status = post.moderationStatus.name;
    final decision = review?.decision ?? (inFlight ? 'checking' : 'not_run');
    final decisionColor = _approvalDecisionColor(decision);
    final finalResult = _approvalFinalResult(status, review);

    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  post.title,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: textPrimary,
                  ),
                ),
              ),
              _statusPill(status, AppColors.textSecondaryLight),
              const SizedBox(width: 8),
              _statusPill(decision, decisionColor),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${post.authorName ?? post.authorId} • ${post.faculty ?? 'Unknown faculty'} • ${post.createdAt.toLocal()}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 11,
              color: textSecondary,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            post.description?.trim().isNotEmpty == true
                ? post.description!.trim()
                : 'No project description supplied.',
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              height: 1.45,
              color: textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _InlineMetricChip(
                label: 'skills',
                value: post.skillsUsed.isEmpty
                    ? '0'
                    : post.skillsUsed.take(4).join(', '),
              ),
              _InlineMetricChip(
                label: 'media',
                value: '${post.mediaUrls.length}',
              ),
              _InlineMetricChip(
                label: 'links',
                value: '${post.externalLinks.length}',
              ),
              _InlineMetricChip(
                label: 'final_result',
                value: finalResult,
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (inFlight)
            Row(
              children: [
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
                Text(
                  'Local AI is reviewing this project...',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    color: textSecondary,
                  ),
                ),
              ],
            )
          else if (review != null) ...[
            Text(
              review.summary,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: decisionColor,
              ),
            ),
            if (review.findings.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                review.findings.take(3).join(' | '),
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 11,
                  color: textSecondary,
                  height: 1.4,
                ),
              ),
            ],
            if (review.scores.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: review.scores.entries
                    .take(6)
                    .map(
                      (entry) => _InlineMetricChip(
                        label: entry.key,
                        value: entry.value.toStringAsFixed(0),
                      ),
                    )
                    .toList(growable: false),
              ),
            ],
          ] else
            OutlinedButton.icon(
              onPressed: () => _ensureApprovalAiReview(post),
              icon: const Icon(Icons.auto_awesome, size: 16),
              label: const Text('Run local AI review'),
            ),
        ],
      ),
    );
  }

  Widget _statusPill(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.18)),
      ),
      child: Text(
        label,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 10,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }

  Color _approvalDecisionColor(String decision) {
    switch (decision.toLowerCase()) {
      case 'approve':
      case 'approved':
        return const Color(0xFF0F9D58);
      case 'reject':
      case 'rejected':
        return Colors.red.shade700;
      case 'needs_human':
      case 'pending':
        return AppColors.mustGoldDark;
      case 'checking':
        return AppColors.primaryDark;
      default:
        return AppColors.textSecondaryLight;
    }
  }

  String _approvalFinalResult(String currentStatus, _ApprovalAiReview? review) {
    if (currentStatus != 'pending') return currentStatus;
    final decision = review?.decision.toLowerCase();
    if (decision == 'approve') return 'would_approve';
    if (decision == 'reject') return 'would_reject';
    if (decision == 'needs_human') return 'manual_review';
    return 'pending_ai';
  }

  Widget _buildStatsRow() {
    final byFaculty = <String, int>{};
    for (final u in _users) {
      final f = u.profile?.faculty ?? 'Unknown';
      byFaculty[f] = (byFaculty[f] ?? 0) + 1;
    }
    final topFaculty = byFaculty.isEmpty
        ? 'N/A'
        : (byFaculty.entries.toList()
              ..sort((a, b) => b.value.compareTo(a.value)))
            .first
            .key;
    final short =
        topFaculty.length > 18 ? '${topFaculty.substring(0, 18)}…' : topFaculty;

    return Row(
      children: [
        _statCard(
          icon: Icons.people_rounded,
          label: 'Total Students',
          value: '${_users.length}',
          color: const Color(0xFF0D1B8F),
        ),
        const SizedBox(width: 12),
        _statCard(
          icon: Icons.article_outlined,
          label: 'Content Pool',
          value: '${_posts.length}',
          color: const Color(0xFF1B8A4B),
        ),
        const SizedBox(width: 12),
        _statCard(
          icon: Icons.videocam_outlined,
          label: 'Video Posts',
          value: '${_videoCandidates.length}',
          color: const Color(0xFF7C3AED),
        ),
        const SizedBox(width: 12),
        _statCard(
          icon: Icons.school_outlined,
          label: 'Top Faculty',
          value: short,
          color: const Color(0xFFE65100),
        ),
      ],
    );
  }

  int _countActivityActions(
    Set<String> actions, {
    String? userId,
  }) {
    var total = 0;
    for (final row in _remoteActivityLogs) {
      final rowUserId = (row['user_id'] ?? row['userId'] ?? '').toString();
      if (userId != null && userId.isNotEmpty && rowUserId != userId) {
        continue;
      }
      final action = (row['action'] ?? '').toString().trim().toLowerCase();
      if (actions.contains(action)) {
        total += 1;
      }
    }
    return total;
  }

  int _countSearchActions({String? userId}) {
    var total = 0;
    for (final row in _remoteActivityLogs) {
      final rowUserId = (row['user_id'] ?? row['userId'] ?? '').toString();
      if (userId != null && userId.isNotEmpty && rowUserId != userId) {
        continue;
      }
      final action = (row['action'] ?? '').toString().trim().toLowerCase();
      if (action.startsWith('search_')) {
        total += 1;
      }
    }
    return total;
  }

  String _rowUserId(Map<String, dynamic> row) {
    return (row['user_id'] ?? row['userId'] ?? '').toString().trim();
  }

  String _rowAction(Map<String, dynamic> row) {
    return (row['action'] ?? '').toString().trim().toLowerCase();
  }

  Map<String, dynamic> _asStringKeyMap(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) {
      return value.map((key, val) => MapEntry(key.toString(), val));
    }
    if (value is String && value.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(value);
        if (decoded is Map<String, dynamic>) return decoded;
        if (decoded is Map) {
          return decoded.map((key, val) => MapEntry(key.toString(), val));
        }
      } catch (_) {}
    }
    return const <String, dynamic>{};
  }

  Map<String, dynamic> _rowMetadata(Map<String, dynamic> row) {
    final direct = row['metadata'];
    final directMap = _asStringKeyMap(direct);
    if (directMap.isNotEmpty) return directMap;
    return _asStringKeyMap(row['metadata_json']);
  }

  String _displayNameForUserId(String userId) {
    if (userId.trim().isEmpty) return 'Unknown';
    final indexedName = _userNameById[userId];
    if (indexedName != null && indexedName.trim().isNotEmpty) {
      return indexedName;
    }
    for (final user in _users) {
      if (user.id == userId) {
        return _displayName(user);
      }
    }
    return userId;
  }

  String _postTitleForId(String postId) {
    if (postId.trim().isEmpty) return 'Unknown post';
    for (final post in _posts) {
      if (post.id == postId) {
        final title = post.title.trim();
        return title.isEmpty ? 'Untitled post' : title;
      }
    }
    return postId;
  }

  String _entityLabelForActivityRow(Map<String, dynamic> row) {
    final entityType =
        (row['entity_type'] ?? row['entityType'] ?? '').toString().trim();
    final entityId =
        (row['entity_id'] ?? row['entityId'] ?? '').toString().trim();
    final metadata = _rowMetadata(row);

    if (entityId.isEmpty) return 'target=Unknown';

    if (entityType == 'posts' ||
        entityType == 'post' ||
        entityType == 'project' ||
        entityType == 'opportunity') {
      final metadataTitle =
          (metadata['post_title'] ?? metadata['title'] ?? '').toString().trim();
      final title =
          metadataTitle.isNotEmpty ? metadataTitle : _postTitleForId(entityId);
      return 'post=$title';
    }

    if (entityType == 'users' || entityType == 'user') {
      return 'target=${_displayNameForUserId(entityId)}';
    }

    if (entityType == 'search_history') {
      final query = (metadata['query'] ?? entityId).toString().trim();
      return 'search=$query';
    }

    final action = _rowAction(row);
    if (action == 'follow_user') {
      return 'target=${_displayNameForUserId(entityId)}';
    }

    return '$entityType=$entityId';
  }

  String _activityRowSummary(Map<String, dynamic> row) {
    final action = (row['action'] ?? 'unknown').toString();
    final userId = _rowUserId(row);
    final actor = _displayNameForUserId(userId);
    final target = _entityLabelForActivityRow(row);
    return '${_shortTimestamp(row['created_at'] ?? row['createdAt'])}  ·  $action  ·  user=$actor  ·  $target';
  }

  List<Map<String, dynamic>> _groupSignalsByUser({int limit = 12}) {
    final grouped = <String, Map<String, dynamic>>{};
    for (final row in _remoteActivityLogs) {
      final userId = _rowUserId(row);
      if (userId.isEmpty) continue;
      final action = _rowAction(row);
      final metadata = _rowMetadata(row);

      final bucket = grouped.putIfAbsent(
        userId,
        () => <String, dynamic>{
          'userId': userId,
          'name': _displayNameForUserId(userId),
          'total': 0,
          'views': 0,
          'likes': 0,
          'comments': 0,
          'follows': 0,
          'saves': 0,
          'dislikes': 0,
          'rates': 0,
          'searches': 0,
          'collab': 0,
          'reports': 0,
          'lastAt': '',
        },
      );

      bucket['total'] = (bucket['total'] as int) + 1;
      final createdAt =
          (row['created_at'] ?? row['createdAt'] ?? '').toString();
      final prevLast = (bucket['lastAt'] as String?) ?? '';
      if (createdAt.compareTo(prevLast) > 0) {
        bucket['lastAt'] = createdAt;
      }

      if (action == 'view_post' || action == 'view_advert') {
        bucket['views'] = (bucket['views'] as int) + 1;
      } else if (action == 'like_post' || action == 'unlike_post') {
        bucket['likes'] = (bucket['likes'] as int) + 1;
      } else if (action == 'comment_post') {
        bucket['comments'] = (bucket['comments'] as int) + 1;
      } else if (action == 'follow_user') {
        bucket['follows'] = (bucket['follows'] as int) + 1;
      } else if (action == 'save_post' || action == 'unsave_post') {
        bucket['saves'] = (bucket['saves'] as int) + 1;
      } else if (action == 'dislike_post' || action == 'undislike_post') {
        bucket['dislikes'] = (bucket['dislikes'] as int) + 1;
      } else if (action == 'rate_post') {
        bucket['rates'] = (bucket['rates'] as int) + 1;
      } else if (action.startsWith('search_')) {
        bucket['searches'] = (bucket['searches'] as int) + 1;
      } else if (action == 'request_collaborate') {
        bucket['collab'] = (bucket['collab'] as int) + 1;
      } else if (action == 'report_post') {
        bucket['reports'] = (bucket['reports'] as int) + 1;
      }

      // Count target-user filter as an explicit user-search signal.
      if (action == 'feed_filter_applied') {
        final toMap = _asStringKeyMap(metadata['to']);
        final searchedUserId =
            (toMap['searchedUserId'] ?? '').toString().trim();
        if (searchedUserId.isNotEmpty) {
          bucket['searches'] = (bucket['searches'] as int) + 1;
        }
      }
    }

    final rows = grouped.values.toList(growable: false)
      ..sort((a, b) => (b['total'] as int).compareTo(a['total'] as int));
    return rows.take(limit).toList(growable: false);
  }

  List<Map<String, String>> _whoSearchedWhoRows({int limit = 20}) {
    final pairs = <Map<String, String>>[];
    for (final row in _remoteActivityLogs) {
      final action = _rowAction(row);
      if (action != 'feed_filter_applied') continue;

      final metadata = _rowMetadata(row);
      final toMap = _asStringKeyMap(metadata['to']);
      final targetUserId = (toMap['searchedUserId'] ?? '').toString().trim();
      if (targetUserId.isEmpty) continue;

      final actorUserId = _rowUserId(row);
      final actorName = _displayNameForUserId(actorUserId);
      final targetName = _displayNameForUserId(targetUserId);
      final at = _shortTimestamp(row['created_at'] ?? row['createdAt']);

      pairs.add({
        'actorId': actorUserId,
        'actorName': actorName,
        'targetId': targetUserId,
        'targetName': targetName,
        'at': at,
      });
    }
    return pairs.take(limit).toList(growable: false);
  }

  List<MapEntry<String, int>> _topActivityActions({int limit = 8}) {
    final counts = <String, int>{};
    for (final row in _remoteActivityLogs) {
      final action = (row['action'] ?? '').toString().trim();
      if (action.isEmpty) continue;
      counts[action] = (counts[action] ?? 0) + 1;
    }
    final entries = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return entries.take(limit).toList(growable: false);
  }

  String _shortTimestamp(Object? raw) {
    final text = raw?.toString() ?? '';
    final parsed = DateTime.tryParse(text);
    if (parsed == null) {
      return text.isEmpty ? '-' : text;
    }
    final local = parsed.toLocal();
    final iso = local.toIso8601String();
    return iso.length >= 16 ? iso.substring(0, 16).replaceFirst('T', ' ') : iso;
  }

  String _csvEscape(Object? value) {
    final text = (value ?? '').toString();
    final escaped = text.replaceAll('"', '""');
    return '"$escaped"';
  }

  String _buildBehaviorCsv({
    required List<Map<String, dynamic>> groupedByUser,
    required List<Map<String, String>> whoSearchedWho,
  }) {
    final lines = <String>[];
    lines.add(
        'section,row_type,user_id,user_name,views,likes,comments,follows,searches,rates,saves,dislikes,collab,reports,total,last_at,actor_id,actor_name,target_id,target_name,at');

    for (final row in groupedByUser) {
      lines.add([
        _csvEscape('grouped_signals'),
        _csvEscape('user_summary'),
        _csvEscape(row['userId']),
        _csvEscape(row['name']),
        _csvEscape(row['views']),
        _csvEscape(row['likes']),
        _csvEscape(row['comments']),
        _csvEscape(row['follows']),
        _csvEscape(row['searches']),
        _csvEscape(row['rates']),
        _csvEscape(row['saves']),
        _csvEscape(row['dislikes']),
        _csvEscape(row['collab']),
        _csvEscape(row['reports']),
        _csvEscape(row['total']),
        _csvEscape(row['lastAt']),
        _csvEscape(''),
        _csvEscape(''),
        _csvEscape(''),
        _csvEscape(''),
        _csvEscape(''),
      ].join(','));
    }

    for (final row in whoSearchedWho) {
      lines.add([
        _csvEscape('who_searched_who'),
        _csvEscape('search_pair'),
        _csvEscape(''),
        _csvEscape(''),
        _csvEscape(''),
        _csvEscape(''),
        _csvEscape(''),
        _csvEscape(''),
        _csvEscape(''),
        _csvEscape(''),
        _csvEscape(''),
        _csvEscape(''),
        _csvEscape(''),
        _csvEscape(''),
        _csvEscape(''),
        _csvEscape(''),
        _csvEscape(row['actorId']),
        _csvEscape(row['actorName']),
        _csvEscape(row['targetId']),
        _csvEscape(row['targetName']),
        _csvEscape(row['at']),
      ].join(','));
    }

    return lines.join('\n');
  }

  Widget _behaviorObservabilityPanel(Color textPrimary, Color textSecondary) {
    final selectedUserId = _selectedUserId;
    final uniqueUsers = _remoteActivityLogs
        .map((row) => (row['user_id'] ?? row['userId'] ?? '').toString().trim())
        .where((id) => id.isNotEmpty)
        .toSet()
        .length;

    final viewActions = _countActivityActions({'view_post', 'view_advert'});
    final likeActions = _countActivityActions({'like_post', 'unlike_post'});
    final commentActions = _countActivityActions({'comment_post'});
    final followActions = _countActivityActions({'follow_user'});
    final searchActions = _countSearchActions();

    final selectedViewActions = selectedUserId == null
        ? 0
        : _countActivityActions({'view_post', 'view_advert'},
            userId: selectedUserId);
    final selectedLikeActions = selectedUserId == null
        ? 0
        : _countActivityActions({'like_post', 'unlike_post'},
            userId: selectedUserId);
    final selectedCommentActions = selectedUserId == null
        ? 0
        : _countActivityActions({'comment_post'}, userId: selectedUserId);
    final selectedSearchActions = selectedUserId == null
        ? 0
        : _countSearchActions(userId: selectedUserId);

    final topActions = _topActivityActions(limit: 8);
    final recentRows = _remoteActivityLogs.take(8).toList(growable: false);
    final groupedByUser = _groupSignalsByUser(limit: 12);
    final whoSearchedWho = _whoSearchedWhoRows(limit: 20);

    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Behavior telemetry (Firestore)',
            style: GoogleFonts.plusJakartaSans(
              fontWeight: FontWeight.w700,
              fontSize: 14,
              color: textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () async {
                final csv = _buildBehaviorCsv(
                  groupedByUser: groupedByUser,
                  whoSearchedWho: whoSearchedWho,
                );
                await Clipboard.setData(ClipboardData(text: csv));
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Behavior CSV copied to clipboard'),
                  ),
                );
              },
              icon: const Icon(Icons.content_copy_rounded, size: 16),
              label: Text(
                'Copy CSV',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Live engagement events captured from student devices and synced from activity_logs.',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              color: textSecondary,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _InlineMetricChip(
                label: 'total_logs',
                value: '${_remoteActivityLogs.length}',
              ),
              _InlineMetricChip(label: 'active_users', value: '$uniqueUsers'),
              _InlineMetricChip(label: 'views', value: '$viewActions'),
              _InlineMetricChip(label: 'likes', value: '$likeActions'),
              _InlineMetricChip(label: 'comments', value: '$commentActions'),
              _InlineMetricChip(label: 'follows', value: '$followActions'),
              _InlineMetricChip(label: 'searches', value: '$searchActions'),
            ],
          ),
          if (selectedUserId != null && selectedUserId.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Selected student activity snapshot',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _InlineMetricChip(
                    label: 'user_views', value: '$selectedViewActions'),
                _InlineMetricChip(
                    label: 'user_likes', value: '$selectedLikeActions'),
                _InlineMetricChip(
                    label: 'user_comments', value: '$selectedCommentActions'),
                _InlineMetricChip(
                    label: 'user_searches', value: '$selectedSearchActions'),
              ],
            ),
          ],
          if (topActions.isNotEmpty) ...[
            const SizedBox(height: 10),
            JsVisualizationPanel(
              chartId: 'behavior-top-actions',
              title: 'Top behavior actions (current remote window)',
              labels:
                  topActions.map((entry) => entry.key).toList(growable: false),
              values: topActions
                  .map((entry) => entry.value.toDouble())
                  .toList(growable: false),
              color: AppColors.mustGreen,
              height: 220,
            ),
          ],
          if (groupedByUser.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              'Signals grouped by user',
              style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.w700,
                fontSize: 12,
                color: textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                headingTextStyle: GoogleFonts.plusJakartaSans(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: textPrimary,
                ),
                dataTextStyle: GoogleFonts.plusJakartaSans(
                  fontSize: 11,
                  color: textSecondary,
                ),
                columns: const [
                  DataColumn(label: Text('Student')),
                  DataColumn(label: Text('Views')),
                  DataColumn(label: Text('Likes')),
                  DataColumn(label: Text('Comments')),
                  DataColumn(label: Text('Follows')),
                  DataColumn(label: Text('Searches')),
                  DataColumn(label: Text('Rates')),
                  DataColumn(label: Text('Saves')),
                  DataColumn(label: Text('Dislikes')),
                  DataColumn(label: Text('Collab')),
                  DataColumn(label: Text('Reports')),
                  DataColumn(label: Text('Total')),
                ],
                rows: groupedByUser.map((row) {
                  return DataRow(
                    cells: [
                      DataCell(Text((row['name'] ?? row['userId']).toString())),
                      DataCell(Text('${row['views'] ?? 0}')),
                      DataCell(Text('${row['likes'] ?? 0}')),
                      DataCell(Text('${row['comments'] ?? 0}')),
                      DataCell(Text('${row['follows'] ?? 0}')),
                      DataCell(Text('${row['searches'] ?? 0}')),
                      DataCell(Text('${row['rates'] ?? 0}')),
                      DataCell(Text('${row['saves'] ?? 0}')),
                      DataCell(Text('${row['dislikes'] ?? 0}')),
                      DataCell(Text('${row['collab'] ?? 0}')),
                      DataCell(Text('${row['reports'] ?? 0}')),
                      DataCell(Text('${row['total'] ?? 0}')),
                    ],
                  );
                }).toList(growable: false),
              ),
            ),
          ],
          if (whoSearchedWho.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              'Who searched who (feed user filter)',
              style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.w700,
                fontSize: 12,
                color: textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            ...whoSearchedWho.take(10).map((row) {
              final actor = row['actorName'] ?? row['actorId'] ?? 'unknown';
              final target = row['targetName'] ?? row['targetId'] ?? 'unknown';
              final at = row['at'] ?? '-';
              return Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '$at  ·  $actor -> $target',
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: 10,
                    color: textSecondary,
                  ),
                ),
              );
            }),
          ],
          if (recentRows.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              'Latest synced activity rows',
              style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.w700,
                fontSize: 12,
                color: textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            ...recentRows.map((row) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  _activityRowSummary(row),
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: 10,
                    color: textSecondary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  Widget _statCard({
    required IconData icon,
    required String label,
    required String value,
    required Color color,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.borderLight),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    value,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                      color: AppColors.textPrimaryLight,
                    ),
                  ),
                  Text(
                    label,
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
    );
  }

  // ── Student Explorer ──────────────────────────────────────────────────────

  Widget _buildStudentExplorer() {
    if (_loadingRemote) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_users.isEmpty) {
      return Center(
        child: Text(
          'No students loaded yet.',
          style:
              GoogleFonts.plusJakartaSans(color: AppColors.textSecondaryLight),
        ),
      );
    }

    final studentScores = <String, double>{
      for (final item in _allStudentScores) item.user.id: item.score,
    };
    final clusterColors = [
      const Color(0xFF0D1B8F),
      const Color(0xFF1B8A4B),
      const Color(0xFFE65100),
    ];
    final activeFaculty = _explorerFaculty;
    final students = _studentsForFaculty(activeFaculty);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.borderLight),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.03),
              blurRadius: 12,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.account_balance_outlined,
                    size: 18,
                    color: AppColors.primaryDark,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      activeFaculty,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimaryLight,
                      ),
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppColors.primaryTint10,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '${students.length} students',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primaryDark,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  PopupMenuButton<String>(
                    tooltip: 'Select faculty',
                    icon: const Icon(
                      Icons.filter_alt_outlined,
                      color: AppColors.textSecondaryLight,
                    ),
                    onSelected: _selectFaculty,
                    itemBuilder: (context) {
                      return _facultyOptions
                          .where((faculty) => faculty != _allFaculties)
                          .map(
                            (faculty) => PopupMenuItem<String>(
                              value: faculty,
                              child: Text(
                                faculty,
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          )
                          .toList(growable: false);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (students.isEmpty)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Text(
                      'No students found for this faculty. Use the filter icon to switch faculty.',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.plusJakartaSans(
                        color: AppColors.textSecondaryLight,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                )
              else
                LayoutBuilder(
                  builder: (context, constraints) {
                    final columns =
                        (constraints.maxWidth / 280).floor().clamp(1, 6);
                    final totalSpacing = (columns - 1) * 14;
                    final itemWidth =
                        (constraints.maxWidth - totalSpacing) / columns;

                    return Wrap(
                      spacing: 14,
                      runSpacing: 14,
                      children: students.asMap().entries.map((studentEntry) {
                        final user = studentEntry.value;
                        final score = studentScores[user.id];
                        final cluster =
                            _currentKMeansTrace.finalAssignments[user.id];
                        final color = cluster != null
                            ? clusterColors[cluster % 3]
                            : AppColors.primary;
                        final studentDelay =
                            math.min(studentEntry.key * 24, 140);

                        return TweenAnimationBuilder<double>(
                          duration: Duration(milliseconds: 220 + studentDelay),
                          curve: Curves.easeOutCubic,
                          tween: Tween(begin: 0, end: 1),
                          builder: (context, value, child) {
                            return Opacity(
                              opacity: value,
                              child: Transform.translate(
                                offset: Offset(0, (1 - value) * 10),
                                child: child,
                              ),
                            );
                          },
                          child: SizedBox(
                            width: itemWidth,
                            child: _StudentExplorerCard(
                              user: user,
                              score: score,
                              cluster: cluster,
                              clusterColor: color,
                              onSelect: () => _selectStudent(user),
                            ),
                          ),
                        );
                      }).toList(growable: false),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _heroCard(Color textPrimary) {
    final currentUser = _selectedUser;
    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF0D1B8F), Color(0xFF1963D2)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0D1B8F).withValues(alpha: 0.35),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Gold top accent bar ─────────────────────────────────────
          Container(
            height: 4,
            decoration: const BoxDecoration(
              color: Color(0xFFF4B400),
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(AppDimensions.radiusLg),
                topRight: Radius.circular(AppDimensions.radiusLg),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF4B400).withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: const Color(0xFFF4B400).withValues(alpha: 0.4),
                        ),
                      ),
                      child: Text(
                        'LIVE',
                        style: GoogleFonts.plusJakartaSans(
                          color: const Color(0xFFF4B400),
                          fontSize: 9,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'Recommendation Lab',
                      style: GoogleFonts.plusJakartaSans(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  _categoryDescription,
                  style: GoogleFonts.plusJakartaSans(
                    color: Colors.white.withValues(alpha: 0.85),
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _MetricPill(label: 'Students', value: '${_users.length}'),
                    _MetricPill(
                        label: 'Content Pool', value: '${_posts.length}'),
                    _MetricPill(
                      label: 'AI Stage',
                      value:
                          '${(_aiCoverageFor(_activeAiPostResults) * 100).toStringAsFixed(0)}% scored',
                    ),
                  ],
                ),
                if (currentUser != null) ...[
                  const SizedBox(height: 14),
                  const Divider(color: Colors.white24, height: 1),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      _UserAvatar(user: currentUser, radius: 22),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _displayName(currentUser),
                              style: GoogleFonts.plusJakartaSans(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                              ),
                            ),
                            Text(
                              currentUser.profile?.faculty ?? currentUser.email,
                              style: GoogleFonts.plusJakartaSans(
                                color: Colors.white.withValues(alpha: 0.7),
                                fontSize: 11,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      if ((currentUser.profile?.programName ?? '').isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                                color: Colors.white.withValues(alpha: 0.25)),
                          ),
                          child: Text(
                            currentUser.profile!.programName!,
                            style: GoogleFonts.plusJakartaSans(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                              fontSize: 11,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _kMeansPanel(Color textPrimary, Color textSecondary) {
    final trace = _currentKMeansTrace;

    final finalCentroids = trace.iterations.isNotEmpty
        ? trace.iterations.last.centroids
        : const <_FeatureVector>[];

    final counts = <int, int>{0: 0, 1: 0, 2: 0};
    for (final cluster in trace.finalAssignments.values) {
      counts[cluster] = (counts[cluster] ?? 0) + 1;
    }

    const clusterColors = <Color>[
      Color(0xFF1F6FEB),
      Color(0xFF0F9D58),
      Color(0xFFE67E22),
    ];
    final clusterNames =
        List.generate(3, (i) => _clusterName(i, finalCentroids));

    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Header ──────────────────────────────────────────────────────────
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.bubble_chart_rounded,
                    size: 18, color: AppColors.primary),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Step 1: K-Means Clustering',
                      style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: textPrimary),
                    ),
                    Text(
                      'Student cohort grouping by skills, activity & profile completeness',
                      style: GoogleFonts.plusJakartaSans(
                          fontSize: 11, color: textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // ── Cluster summary cards ────────────────────────────────────────────
          Row(
            children: List.generate(3, (i) {
              final count = counts[i] ?? 0;
              final color = clusterColors[i];
              final name = clusterNames[i];
              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: i < 2 ? 10 : 0),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.07),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: color.withValues(alpha: 0.28)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                  color: color, shape: BoxShape.circle),
                            ),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                name,
                                style: GoogleFonts.plusJakartaSans(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: color),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Text(
                          '$count',
                          style: GoogleFonts.plusJakartaSans(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: textPrimary),
                        ),
                        Text(
                          'students',
                          style: GoogleFonts.plusJakartaSans(
                              fontSize: 10, color: textSecondary),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ),
          const SizedBox(height: 14),

          // ── Convergence trace ────────────────────────────────────────────────
          Text(
            'Convergence Trace',
            style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.w700, fontSize: 12, color: textPrimary),
          ),
          const SizedBox(height: 6),
          ...trace.iterations.map((iteration) {
            final iterationCounts = <int, int>{0: 0, 1: 0, 2: 0};
            for (final cluster in iteration.assignments.values) {
              iterationCounts[cluster] = (iterationCounts[cluster] ?? 0) + 1;
            }
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: AppColors.primary.withValues(alpha: 0.10)),
                ),
                child: Row(
                  children: [
                    Text(
                      'Iter ${iteration.iteration}',
                      style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w700,
                          fontSize: 11,
                          color: textPrimary),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Wrap(
                        spacing: 10,
                        children: List.generate(3, (i) {
                          return Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                    color: clusterColors[i],
                                    shape: BoxShape.circle),
                              ),
                              const SizedBox(width: 3),
                              Text(
                                '${iterationCounts[i] ?? 0}',
                                style: GoogleFonts.plusJakartaSans(
                                    fontSize: 11, color: textSecondary),
                              ),
                            ],
                          );
                        }),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
          const SizedBox(height: 12),

          // ── Final student assignments ────────────────────────────────────────
          Text(
            'Final Student Assignments',
            style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.w700, fontSize: 12, color: textPrimary),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: trace.points.map((point) {
              final cluster =
                  (trace.finalAssignments[point.user.id] ?? 0).clamp(0, 2);
              final color = clusterColors[cluster];
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.09),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: color.withValues(alpha: 0.30)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration:
                          BoxDecoration(color: color, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      _displayName(point.user),
                      style: GoogleFonts.plusJakartaSans(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: color),
                    ),
                  ],
                ),
              );
            }).toList(growable: false),
          ),
          const SizedBox(height: 16),

          // ── Visualizations ───────────────────────────────────────────────────
          LayoutBuilder(
            builder: (context, constraints) {
              final isCompact = constraints.maxWidth < 900;
              final histogram = JsVisualizationPanel(
                chartId: 'kmeans-${_chartToken(_selectedFaculty)}',
                title: 'Cluster distribution (histogram)',
                labels: clusterNames,
                values: [
                  (counts[0] ?? 0).toDouble(),
                  (counts[1] ?? 0).toDouble(),
                  (counts[2] ?? 0).toDouble(),
                ],
                color: AppColors.primary,
                height: 260,
              );
              final scatter = _ClusterScatterPlot(
                points: trace.points,
                assignments: trace.finalAssignments,
                clusterNames: clusterNames,
              );

              if (isCompact) {
                return Column(
                  children: [
                    histogram,
                    const SizedBox(height: 12),
                    scatter,
                  ],
                );
              }

              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: histogram),
                  const SizedBox(width: 12),
                  Expanded(child: scatter),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _localMathPanel(Color textPrimary, Color textSecondary) {
    if (_category == _WebRecommendationCategory.general) {
      return _generalLocalMathPanel(textPrimary, textSecondary);
    }

    final results = _activeLocalPostResults;
    const weights = {
      'content_similarity': 0.30,
      'behavioral_relevance': 0.18,
      'cluster_affinity': 0.08,
      'quality_score': 0.18,
      'freshness': 0.13,
      'diversity': 0.07,
      'trust_adjusted': 0.06,
    };

    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Step 2: Local ranking mathematics',
            style: GoogleFonts.plusJakartaSans(
              fontWeight: FontWeight.w700,
              fontSize: 14,
              color: textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.mustGold.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              border:
                  Border.all(color: AppColors.mustGold.withValues(alpha: 0.35)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Aim',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Score each post by relevance + quality, then rank by final blended local score.',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    color: textSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Formula',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'final_local = Σ(weight_i × component_i) + advert_adjustment',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: textPrimary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: weights.entries
                .map(
                  (entry) => _InlineMetricChip(
                    label: entry.key,
                    value: entry.value.toStringAsFixed(2),
                  ),
                )
                .toList(growable: false),
          ),
          const SizedBox(height: 10),
          JsVisualizationPanel(
            chartId: 'local-${_category.name}-${_selectedUserId ?? 'none'}',
            title: 'Top local scores',
            labels: results.take(8).map((item) => item.post.title).toList(),
            values: results.take(8).map((item) => item.score).toList(),
            color: const Color(0xFF1B8A4B),
            height: 250,
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 12,
              headingRowHeight: 36,
              dataRowMinHeight: 32,
              dataRowMaxHeight: 40,
              columns: const [
                DataColumn(label: Text('Post')),
                DataColumn(label: Text('Content')),
                DataColumn(label: Text('Behavior')),
                DataColumn(label: Text('Cluster')),
                DataColumn(label: Text('Quality')),
                DataColumn(label: Text('Freshness')),
                DataColumn(label: Text('Final')),
              ],
              rows: results.take(8).map((item) {
                final breakdown = item.scoreBreakdown;
                return DataRow(
                  cells: [
                    DataCell(
                      SizedBox(
                        width: 160,
                        child: Text(
                          item.post.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.plusJakartaSans(fontSize: 11),
                        ),
                      ),
                    ),
                    DataCell(SizedBox(
                        width: 54,
                        child: Text(_d(breakdown['content_similarity']),
                            style: GoogleFonts.plusJakartaSans(fontSize: 11)))),
                    DataCell(SizedBox(
                        width: 54,
                        child: Text(_d(breakdown['behavioral_relevance']),
                            style: GoogleFonts.plusJakartaSans(fontSize: 11)))),
                    DataCell(SizedBox(
                        width: 54,
                        child: Text(_d(breakdown['cluster_affinity']),
                            style: GoogleFonts.plusJakartaSans(fontSize: 11)))),
                    DataCell(SizedBox(
                        width: 54,
                        child: Text(_d(breakdown['quality_score']),
                            style: GoogleFonts.plusJakartaSans(fontSize: 11)))),
                    DataCell(SizedBox(
                        width: 54,
                        child: Text(_d(breakdown['freshness']),
                            style: GoogleFonts.plusJakartaSans(fontSize: 11)))),
                    DataCell(SizedBox(
                        width: 54,
                        child: Text(_d(item.score),
                            style: GoogleFonts.plusJakartaSans(
                                fontSize: 11, fontWeight: FontWeight.w700)))),
                  ],
                );
              }).toList(growable: false),
            ),
          ),
        ],
      ),
    );
  }

  Widget _generalLocalMathPanel(Color textPrimary, Color textSecondary) {
    const weights = {
      'lecturer_student_rating': 0.42,
      'profile_score': 0.30,
      'project_portfolio_score': 0.20,
      'follower_score': 0.08,
      'sentiment_delta': 0.12,
    };

    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Step 2: General ranking formula',
            style: GoogleFonts.plusJakartaSans(
              fontWeight: FontWeight.w700,
              fontSize: 14,
              color: textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border:
                  Border.all(color: AppColors.primary.withValues(alpha: 0.25)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Aim',
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                    color: textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Use the same shared scorer as mobile leaderboard: lecturer ranking first, then profile, project portfolio, follower strength, and sentiment delta.',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    color: textSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Working',
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                    color: textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'base = 0.42*lecturer_rating + 0.30*profile + 0.20*project_portfolio + 0.08*follower',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    color: textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  'sentiment_delta = clamp((ai_comment_sentiment - 0.5) × 0.12, -0.06, 0.06)',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    color: textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  'final_score = clamp(base + sentiment_delta, 0, 1)',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    color: textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: weights.entries
                .map(
                  (entry) => _InlineMetricChip(
                    label: entry.key,
                    value: entry.value.toStringAsFixed(2),
                  ),
                )
                .toList(growable: false),
          ),
          const SizedBox(height: 10),
          JsVisualizationPanel(
            chartId: 'general-${_chartToken(_selectedFaculty)}',
            title: 'General student scores',
            labels: _generalResults
                .take(8)
                .map((item) => _displayName(item.user))
                .toList(),
            values: _generalResults.take(8).map((item) => item.score).toList(),
            color: AppColors.mustGoldDark,
            height: 250,
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 12,
              headingRowHeight: 36,
              dataRowMinHeight: 32,
              dataRowMaxHeight: 40,
              columns: const [
                DataColumn(label: Text('Student')),
                DataColumn(label: Text('Cluster')),
                DataColumn(label: Text('Streak')),
                DataColumn(label: Text('Posts')),
                DataColumn(label: Text('Collabs')),
                DataColumn(label: Text('Followers')),
                DataColumn(label: Text('AI Sent')),
                DataColumn(label: Text('Final')),
              ],
              rows: _generalResults.take(8).map((item) {
                final breakdown = item.scoreBreakdown;
                return DataRow(
                  cells: [
                    DataCell(SizedBox(
                        width: 130,
                        child: Text(_displayName(item.user),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.plusJakartaSans(fontSize: 11)))),
                    DataCell(SizedBox(
                        width: 40,
                        child: Text('C${item.cluster}',
                            style: GoogleFonts.plusJakartaSans(fontSize: 11)))),
                    DataCell(SizedBox(
                        width: 54,
                        child: Text(_d(breakdown['activity_score']),
                            style: GoogleFonts.plusJakartaSans(fontSize: 11)))),
                    DataCell(SizedBox(
                        width: 54,
                        child: Text(_d(breakdown['profile_post_score']),
                            style: GoogleFonts.plusJakartaSans(fontSize: 11)))),
                    DataCell(SizedBox(
                        width: 54,
                        child: Text(_d(breakdown['profile_collab_score']),
                            style: GoogleFonts.plusJakartaSans(fontSize: 11)))),
                    DataCell(SizedBox(
                        width: 54,
                        child: Text(_d(breakdown['follower_score']),
                            style: GoogleFonts.plusJakartaSans(fontSize: 11)))),
                    DataCell(SizedBox(
                        width: 54,
                        child: Text(_d(breakdown['ai_comment_sentiment']),
                            style: GoogleFonts.plusJakartaSans(
                                fontSize: 11, fontWeight: FontWeight.w700)))),
                    DataCell(SizedBox(
                        width: 54,
                        child: Text(_d(item.score),
                            style: GoogleFonts.plusJakartaSans(
                                fontSize: 11, fontWeight: FontWeight.w700)))),
                  ],
                );
              }).toList(growable: false),
            ),
          ),
        ],
      ),
    );
  }

  Widget _aiStagePanel(Color textPrimary, Color textSecondary) {
    if (_category == _WebRecommendationCategory.general) {
      return _panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Step 3: AI stage',
              style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.w700,
                fontSize: 14,
                color: textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'General recommendation is cohort-wide and stays local in this dashboard. No AI reranking is applied here because the goal is a stable faculty-filtered leaderboard.',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12,
                height: 1.45,
                color: textSecondary,
              ),
            ),
          ],
        ),
      );
    }

    final rows = _activeAiPostResults.take(8).toList(growable: false);
    final diagnostics = _activeHybridDiagnostics;
    final aiCoverage = _aiCoverageFor(rows);
    final aiCoveragePercent = (aiCoverage * 100).toStringAsFixed(1);
    final aiCount = _openAiCountFor(rows);
    final realAiCount = _realOpenAiCountFor(rows);
    final proxyAiCount = _proxyAiCountFor(rows);
    final appLocalRows = _runtimeLogsForSelectedUser('local');
    final appHybridRows = _runtimeLogsForSelectedUser('hybrid');
    final appQueueRows = _runtimeLogsForSelectedUser('feed_video_queue');

    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Step 3: AI rerank stage',
            style: GoogleFonts.plusJakartaSans(
              fontWeight: FontWeight.w700,
              fontSize: 14,
              color: textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            realAiCount > 0
                ? 'Hybrid ranking is active with real OpenAI rerank values in this batch.'
                : proxyAiCount > 0
                    ? 'Hybrid ranking is active with deterministic proxy-AI rerank (OpenAI response unavailable for this batch).'
                    : 'Hybrid ranking currently has no AI score entries for this batch.',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              height: 1.45,
              color: textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _InlineMetricChip(
                label: 'ai_coverage',
                value: '$aiCount/${rows.length} ($aiCoveragePercent%)',
              ),
              _InlineMetricChip(
                label: 'ai_real',
                value: '$realAiCount',
              ),
              _InlineMetricChip(
                label: 'ai_proxy',
                value: '$proxyAiCount',
              ),
              _InlineMetricChip(
                label: 'openai_avg',
                value: _d(_avgOpenAiScoreFor(rows)),
              ),
              _InlineMetricChip(
                label: 'avg_ai_lift',
                value: _d(_avgAiLiftFor(rows)),
              ),
              _InlineMetricChip(
                label: 'app_local_logs',
                value: '${appLocalRows.length}',
              ),
              _InlineMetricChip(
                label: 'app_hybrid_logs',
                value: '${appHybridRows.length}',
              ),
              _InlineMetricChip(
                label: 'app_queue_logs',
                value: '${appQueueRows.length}',
              ),
              _InlineMetricChip(
                label: 'app_local_avg',
                value: _d(_avgScoreFromRuntimeRows(appLocalRows)),
              ),
              _InlineMetricChip(
                label: 'app_hybrid_avg',
                value: _d(_avgScoreFromRuntimeRows(appHybridRows)),
              ),
              if (diagnostics != null) ...[
                _InlineMetricChip(
                  label: 'openai_configured',
                  value: diagnostics.openAiConfigured ? '1' : '0',
                ),
                _InlineMetricChip(
                  label: 'openai_attempted',
                  value: diagnostics.openAiAttempted ? '1' : '0',
                ),
                _InlineMetricChip(
                  label: 'openai_succeeded',
                  value: diagnostics.openAiSucceeded ? '1' : '0',
                ),
                _InlineMetricChip(
                  label: 'openai_rows',
                  value: '${diagnostics.rankingRows}',
                ),
              ],
            ],
          ),
          if (diagnostics != null) ...[
            const SizedBox(height: 8),
            Text(
              'rerank_status: ${diagnostics.reason}',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11,
                color: textSecondary,
              ),
            ),
          ],
          const SizedBox(height: 10),
          JsVisualizationPanel(
            chartId: 'ai-${_category.name}-${_selectedUserId ?? 'none'}',
            title: 'Blended AI scores',
            labels: rows.take(8).map((item) => item.post.title).toList(),
            values: rows.take(8).map((item) => item.score).toList(),
            color: const Color(0xFF7C3AED),
            height: 250,
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 12,
              headingRowHeight: 36,
              dataRowMinHeight: 32,
              dataRowMaxHeight: 40,
              columns: const [
                DataColumn(label: Text('Post')),
                DataColumn(label: Text('Local')),
                DataColumn(label: Text('AI')),
                DataColumn(label: Text('Blended')),
              ],
              rows: rows.map((item) {
                final breakdown = item.scoreBreakdown;
                final localScore = breakdown['local_score'] ??
                    breakdown['blended_score'] ??
                    item.score;
                final aiScore = breakdown['openai_score'] ??
                    breakdown['blended_score'] ??
                    item.score;
                return DataRow(
                  cells: [
                    DataCell(
                      SizedBox(
                        width: 160,
                        child: Text(
                          item.post.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.plusJakartaSans(fontSize: 11),
                        ),
                      ),
                    ),
                    DataCell(SizedBox(
                        width: 54,
                        child: Text(_d(localScore),
                            style: GoogleFonts.plusJakartaSans(fontSize: 11)))),
                    DataCell(SizedBox(
                        width: 54,
                        child: Text(_d(aiScore),
                            style: GoogleFonts.plusJakartaSans(fontSize: 11)))),
                    DataCell(SizedBox(
                        width: 54,
                        child: Text(_d(item.score),
                            style: GoogleFonts.plusJakartaSans(
                                fontSize: 11, fontWeight: FontWeight.w700)))),
                  ],
                );
              }).toList(growable: false),
            ),
          ),
        ],
      ),
    );
  }

  Widget _benchmarkPanel(Color textPrimary, Color textSecondary) {
    final benchmark = _benchmark;
    if (benchmark == null) {
      return _panel(
        child: Text(
          'Benchmark will appear after recommendation computation completes.',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 12,
            color: textSecondary,
          ),
        ),
      );
    }

    final reasonEntries = benchmark.reasonDistribution.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final logEntries = benchmark.algorithmLogCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final opportunityBench = benchmark.opportunityMatchValidation;

    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Step 3.5: Benchmark and validation layer',
            style: GoogleFonts.plusJakartaSans(
              fontWeight: FontWeight.w700,
              fontSize: 14,
              color: textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Benchmarks compare local ranking and hybrid ranking on the same Firestore records. This quantifies whether reranking changes quality and ordering.',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              height: 1.45,
              color: textSecondary,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _InlineMetricChip(
                label: 'local_avg@10',
                value: benchmark.localAverageTopN.toStringAsFixed(3),
              ),
              _InlineMetricChip(
                label: 'hybrid_avg@10',
                value: benchmark.hybridAverageTopN.toStringAsFixed(3),
              ),
              _InlineMetricChip(
                label: 'lift_%',
                value: benchmark.liftPercent.toStringAsFixed(2),
              ),
              _InlineMetricChip(
                label: 'top10_overlap',
                value: benchmark.topNOverlapRatio.toStringAsFixed(3),
              ),
              _InlineMetricChip(
                label: 'compared_count',
                value: '${benchmark.comparedCount}',
              ),
              _InlineMetricChip(
                label: 'opp_groups',
                value: '${opportunityBench.opportunityCount}',
              ),
              _InlineMetricChip(
                label: 'opp_skill_fit',
                value: opportunityBench.averageSkillFit.toStringAsFixed(3),
              ),
              _InlineMetricChip(
                label: 'strong_skill_hits',
                value: '${opportunityBench.strongSkillMatchCount}',
              ),
            ],
          ),
          const SizedBox(height: 10),
          JsVisualizationPanel(
            chartId: 'benchmark-${_category.name}-${_selectedUserId ?? 'none'}',
            title: 'Local vs Hybrid average score (Top 10)',
            labels: const ['Local', 'Hybrid'],
            values: [
              benchmark.localAverageTopN,
              benchmark.hybridAverageTopN,
            ],
            color: AppColors.primaryDark,
            height: 230,
          ),
          const SizedBox(height: 10),
          if (reasonEntries.isNotEmpty) ...[
            Text(
              'Top reasons in current hybrid output',
              style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.w700,
                fontSize: 12,
                color: textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: reasonEntries
                  .take(8)
                  .map(
                    (entry) => _InlineMetricChip(
                      label: entry.key,
                      value: '${entry.value}',
                    ),
                  )
                  .toList(growable: false),
            ),
            const SizedBox(height: 10),
          ],
          if (logEntries.isNotEmpty) ...[
            Text(
              'Recent recommendation_logs distribution (Firestore)',
              style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.w700,
                fontSize: 12,
                color: textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: logEntries
                  .take(8)
                  .map(
                    (entry) => _InlineMetricChip(
                      label: entry.key,
                      value: '${entry.value}',
                    ),
                  )
                  .toList(growable: false),
            ),
          ],
        ],
      ),
    );
  }

  Widget _feedResultsPanel(Color textPrimary, Color textSecondary) {
    final results = _feedAiResults;
    final eligibleQueue = _feedVideoQueue
        .where((item) => item.isEligible)
        .take(5)
        .toList(growable: false);
    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Step 4: Feed recommendation output',
            style: GoogleFonts.plusJakartaSans(
              fontWeight: FontWeight.w700,
              fontSize: 14,
              color: textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'These are the recommended videos the selected student would see after queue filtering, local scoring, AI-preview blend, cross-faculty exploration, and every-six video advert insertion.',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              color: textSecondary,
            ),
          ),
          if (_feedVideoQueue.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Potential queue: ${eligibleQueue.length} eligible from ${_feedVideoQueue.length} video candidates before ranking.',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11,
                color: textSecondary,
              ),
            ),
          ],
          const SizedBox(height: 8),
          ...results
              .take(10)
              .toList(growable: false)
              .asMap()
              .entries
              .map((entry) {
            final rank = entry.key + 1;
            final item = entry.value;
            return _RankedPostTile(rank: rank, item: item);
          }),
        ],
      ),
    );
  }

  Widget _personalResultsPanel(Color textPrimary, Color textSecondary) {
    final selectedUser = _selectedUser;
    final isStudent = selectedUser?.isStudent ?? true;
    final hasCollaboratorRows = _opportunityCollaboratorGroups.isNotEmpty ||
        _collaboratorResults.isNotEmpty;
    final graph = selectedUser == null
        ? null
        : _buildCollaboratorSkillGraph(
            currentUser: selectedUser,
            collaborators: _collaboratorResults.take(8).toList(growable: false),
          );

    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Step 4: Personal recommendation outputs',
            style: GoogleFonts.plusJakartaSans(
              fontWeight: FontWeight.w700,
              fontSize: 14,
              color: textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            isStudent
                ? 'Personalized web output now mirrors mobile: potential collaborators are separated from the opportunities this student is qualified for.'
                : 'Lecturer/staff view prioritizes the students most suitable for the opportunities they posted.',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              height: 1.45,
              color: textSecondary,
            ),
          ),
          const SizedBox(height: 10),
          _ResultSubsection(
            title: isStudent
                ? 'Potential collaborators'
                : 'Potential collaborators for posted opportunities',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_opportunityCollaboratorGroups.isNotEmpty) ...[
                  ..._opportunityCollaboratorGroups
                      .take(3)
                      .toList(growable: false)
                      .map(
                        (group) => _WebOpportunityGroupCard(
                          group: group,
                          textPrimary: textPrimary,
                          textSecondary: textSecondary,
                        ),
                      ),
                ],
                if (_collaboratorResults.isNotEmpty) ...[
                  if (_opportunityCollaboratorGroups.isNotEmpty)
                    const SizedBox(height: 4),
                  Text(
                    'General skill-similarity matches',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: textSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (graph != null && graph.nodes.isNotEmpty) ...[
                    _CollaboratorGraphSummary(
                      graph: graph,
                      textSecondary: textSecondary,
                    ),
                    const SizedBox(height: 8),
                    JsSkillGraphPanel(
                      graphId:
                          'personal-${_selectedUserId ?? 'none'}-${_collaboratorResults.length}',
                      title:
                          'Skill graph: direct and transitive collaborator paths',
                      nodes: graph.nodes,
                      edges: graph.edges,
                      height: 350,
                    ),
                    const SizedBox(height: 10),
                  ],
                  ..._collaboratorResults
                      .take(5)
                      .toList(growable: false)
                      .asMap()
                      .entries
                      .map(
                        (entry) => _WebCollaboratorTile(
                          rank: entry.key + 1,
                          item: entry.value,
                          textPrimary: textPrimary,
                          textSecondary: textSecondary,
                        ),
                      ),
                ],
                if (!hasCollaboratorRows)
                  _WebEmptyRecommendationBox(
                    message:
                        'No collaborator candidates for this selected profile yet.',
                    textSecondary: textSecondary,
                  ),
              ],
            ),
          ),
          if (isStudent) ...[
            const SizedBox(height: 12),
            _ResultSubsection(
              title: 'Opportunities recommended for this student',
              child: Column(
                children: _opportunityFitResults.isEmpty
                    ? [
                        _WebEmptyRecommendationBox(
                          message:
                              'No active opportunity matches this student strongly enough yet.',
                          textSecondary: textSecondary,
                        ),
                      ]
                    : _opportunityFitResults
                        .take(6)
                        .toList(growable: false)
                        .asMap()
                        .entries
                        .map(
                          (entry) => _WebOpportunityFitTile(
                            rank: entry.key + 1,
                            item: entry.value,
                            textPrimary: textPrimary,
                            textSecondary: textSecondary,
                          ),
                        )
                        .toList(growable: false),
              ),
            ),
          ],
          if (_personalAiResults.isNotEmpty) ...[
            const SizedBox(height: 12),
            _ResultSubsection(
              title: 'Ranked content context',
              child: Column(
                children: _personalAiResults
                    .take(4)
                    .toList(growable: false)
                    .asMap()
                    .entries
                    .map(
                      (entry) => _RankedPostTile(
                        rank: entry.key + 1,
                        item: entry.value,
                      ),
                    )
                    .toList(growable: false),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _generalResultsPanel(Color textPrimary, Color textSecondary) {
    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Step 4: General recommendation output',
            style: GoogleFonts.plusJakartaSans(
              fontWeight: FontWeight.w700,
              fontSize: 14,
              color: textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'This list ranks students irrespective of viewer. Scores are shown as raw decimal and converted points to mirror the mobile leaderboard style.',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              height: 1.45,
              color: textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          ..._generalResults
              .take(12)
              .toList(growable: false)
              .asMap()
              .entries
              .map((entry) {
            final rank = entry.key + 1;
            final item = entry.value;
            final clusterColors = [
              const Color(0xFF0D1B8F),
              const Color(0xFF1B8A4B),
              const Color(0xFFE65100),
            ];
            final clusterColor = clusterColors[item.cluster % 3];
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.mustGoldLight,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: AppColors.mustGold.withValues(alpha: 0.28),
                ),
              ),
              child: Row(
                children: [
                  // Rank badge
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: rank <= 3
                          ? AppColors.mustGold
                          : AppColors.mustGold.withValues(alpha: 0.2),
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: Text(
                        '$rank',
                        style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w900,
                          color:
                              rank <= 3 ? Colors.white : AppColors.mustGoldDark,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  _UserAvatar(user: item.user, radius: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _displayName(item.user),
                          style: GoogleFonts.plusJakartaSans(
                            fontWeight: FontWeight.w700,
                            color: textPrimary,
                            fontSize: 13,
                          ),
                        ),
                        Text(
                          item.scoreBreakdown.entries
                              .map((e) => '${e.key}=${_d(e.value)}')
                              .join(' · '),
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 10,
                            color: textSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: clusterColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      'C${item.cluster}',
                      style: GoogleFonts.plusJakartaSans(
                        color: clusterColor,
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        _d(item.score),
                        style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w900,
                          color: AppColors.mustGoldDark,
                          fontSize: 14,
                        ),
                      ),
                      Text(
                        '${_scoreToPoints(item.score, item.user.updatedAt)} pts',
                        style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _panel({required Widget child}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
        border: Border.all(color: AppColors.borderLight),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: child,
    );
  }

  List<RecommendedPost> get _activeLocalPostResults {
    switch (_category) {
      case _WebRecommendationCategory.feed:
        return _feedLocalResults;
      case _WebRecommendationCategory.personalized:
        return _personalLocalResults;
      case _WebRecommendationCategory.general:
        return const <RecommendedPost>[];
    }
  }

  List<RecommendedPost> get _activeAiPostResults {
    switch (_category) {
      case _WebRecommendationCategory.feed:
        return _feedAiResults;
      case _WebRecommendationCategory.personalized:
        return _personalAiResults;
      case _WebRecommendationCategory.general:
        return const <RecommendedPost>[];
    }
  }

  List<RecommendedPost> get _topBarCoverageRows {
    if (!_activeSectionNeedsSelectedStudent) {
      return const <RecommendedPost>[];
    }
    switch (_activeSection) {
      case _DashboardSection.studentLab:
        return _postResultsFor(_studentLabCategory, true);
      case _DashboardSection.feedResults:
        return _feedAiResults;
      case _DashboardSection.personalResults:
        return _personalAiResults;
      case _DashboardSection.aiStage:
      case _DashboardSection.localMath:
      case _DashboardSection.benchmark:
        return _activeAiPostResults;
      default:
        return const <RecommendedPost>[];
    }
  }

  HybridRerankDiagnostics? get _topBarAiDiagnostics {
    if (!_activeSectionNeedsSelectedStudent) return null;
    switch (_activeSection) {
      case _DashboardSection.studentLab:
        if (_studentLabCategory == _WebRecommendationCategory.feed) {
          return _feedHybridDiagnostics;
        }
        if (_studentLabCategory == _WebRecommendationCategory.personalized) {
          return _personalHybridDiagnostics;
        }
        return null;
      case _DashboardSection.feedResults:
        return _feedHybridDiagnostics;
      case _DashboardSection.personalResults:
        return _personalHybridDiagnostics;
      case _DashboardSection.aiStage:
      case _DashboardSection.localMath:
      case _DashboardSection.benchmark:
        return _activeHybridDiagnostics;
      default:
        return _activeHybridDiagnostics;
    }
  }

  String _topBarAiFallbackLabel(String reason) {
    final normalized = reason.trim().toLowerCase();
    if (normalized.contains('timeout')) {
      return 'AI timeout: using local ranking';
    }
    if (normalized.contains('not_configured')) {
      return 'AI key missing: using local ranking';
    }
    if (normalized.contains('empty_ranking') ||
        normalized.contains('invalid_ranking')) {
      return 'AI response incomplete: using local ranking';
    }
    if (normalized.contains('exception')) {
      return 'AI error: using local ranking';
    }
    return 'AI fallback active: using local ranking';
  }

  String get _categoryDescription {
    switch (_category) {
      case _WebRecommendationCategory.feed:
        return 'Feed recommendation ranks video-first posts for the selected student. It explains why one video rises above another using local weights, then shows a separate AI rerank stage.';
      case _WebRecommendationCategory.personalized:
        return 'Personal recommendation separates potential collaborators from opportunities the selected student is qualified for, using the same matching weights as mobile.';
      case _WebRecommendationCategory.general:
        return 'General recommendation ranks students irrespective of a viewer. It is cohort-based, faculty-filtered, and designed to surface the strongest overall student profiles.';
    }
  }

  String _displayName(UserModel user) {
    final name = (user.displayName ?? '').trim();
    return name.isNotEmpty ? name : user.email;
  }

  String _chartToken(String value) {
    return value.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');
  }

  int _scoreToPoints(double? value, DateTime updatedAt) {
    final safe = (value ?? 0).clamp(0.0, 1.0);
    return _recommender.computeGlobalStudentRankPoints(
      score: safe,
      updatedAt: updatedAt,
      timeRange: GlobalStudentRankTimeRange.sprint,
    );
  }

  String _d(double? value) => (value ?? 0).toStringAsFixed(3);
}

class _ResultSubsection extends StatelessWidget {
  const _ResultSubsection({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 13,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 8),
        child,
      ],
    );
  }
}

class _WebOpportunityCollaboratorGroup {
  const _WebOpportunityCollaboratorGroup({
    required this.opportunity,
    required this.matches,
  });

  final PostModel opportunity;
  final List<RecommendedUser> matches;
}

class _WebOpportunityFit {
  const _WebOpportunityFit({
    required this.opportunity,
    required this.recommendation,
    required this.qualification,
    required this.requirements,
  });

  final PostModel opportunity;
  final RecommendedUser recommendation;
  final double qualification;
  final List<String> requirements;
}

class _CollaboratorSkillGraph {
  const _CollaboratorSkillGraph({
    required this.nodes,
    required this.edges,
    required this.transitiveCount,
    required this.maxGraphAffinity,
  });

  final List<SkillGraphNode> nodes;
  final List<SkillGraphEdge> edges;
  final int transitiveCount;
  final double maxGraphAffinity;
}

class _CollaboratorGraphSummary extends StatelessWidget {
  const _CollaboratorGraphSummary({
    required this.graph,
    required this.textSecondary,
  });

  final _CollaboratorSkillGraph graph;
  final Color textSecondary;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _InlineMetricChip(label: 'vertices', value: '${graph.nodes.length}'),
        _InlineMetricChip(label: 'edges', value: '${graph.edges.length}'),
        _InlineMetricChip(
          label: 'transitive_edges',
          value: '${graph.transitiveCount}',
        ),
        _InlineMetricChip(
          label: 'best_graph',
          value: graph.maxGraphAffinity.toStringAsFixed(3),
        ),
        Text(
          'Dashed green edges represent A -> bridge -> C transitive paths.',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 11,
            color: textSecondary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _WebEmptyRecommendationBox extends StatelessWidget {
  const _WebEmptyRecommendationBox({
    required this.message,
    required this.textSecondary,
  });

  final String message;
  final Color textSecondary;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: AppColors.primary.withValues(alpha: 0.14),
        ),
      ),
      child: Text(
        message,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 12,
          color: textSecondary,
        ),
      ),
    );
  }
}

class _WebOpportunityFitTile extends StatelessWidget {
  const _WebOpportunityFitTile({
    required this.rank,
    required this.item,
    required this.textPrimary,
    required this.textSecondary,
  });

  final int rank;
  final _WebOpportunityFit item;
  final Color textPrimary;
  final Color textSecondary;

  @override
  Widget build(BuildContext context) {
    final opportunity = item.opportunity;
    final recommendation = item.recommendation;
    final qualificationPercent = (item.qualification * 100).round();
    final overallPercent = (recommendation.score * 100).round();
    final matchedSkills = recommendation.matchedSkills
        .map(_webReadableSkill)
        .where((skill) => skill.isNotEmpty)
        .take(5)
        .toList(growable: false);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.success.withValues(alpha: 0.045),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.success.withValues(alpha: 0.16)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: AppColors.success.withValues(alpha: 0.13),
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: Text(
                    '#$rank',
                    style: GoogleFonts.plusJakartaSans(
                      fontWeight: FontWeight.w900,
                      color: AppColors.success,
                      fontSize: 11,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      opportunity.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(
                        fontWeight: FontWeight.w800,
                        color: textPrimary,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      opportunity.authorName ?? 'MUST StarTrack opportunity',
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
              const SizedBox(width: 8),
              _WebFitPill(percent: qualificationPercent),
            ],
          ),
          if ((opportunity.description ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              opportunity.description!.trim(),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                color: textSecondary,
                fontSize: 11,
                height: 1.35,
              ),
            ),
          ],
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: item.qualification.clamp(0.0, 1.0).toDouble(),
              minHeight: 7,
              color: AppColors.success,
              backgroundColor: AppColors.success.withValues(alpha: 0.13),
            ),
          ),
          const SizedBox(height: 7),
          Row(
            children: [
              Text(
                '$qualificationPercent% qualification fit',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: AppColors.success,
                ),
              ),
              const Spacer(),
              Text(
                '$overallPercent% overall match',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: textSecondary,
                ),
              ),
            ],
          ),
          if (item.requirements.isNotEmpty) ...[
            const SizedBox(height: 9),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: item.requirements
                  .map(
                    (requirement) => _WebRequirementChip(
                      label: requirement,
                      highlighted: matchedSkills.any(
                        (skill) =>
                            skill.toLowerCase() == requirement.toLowerCase(),
                      ),
                    ),
                  )
                  .toList(growable: false),
            ),
          ],
          if (matchedSkills.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Matched: ${matchedSkills.join(', ')}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: AppColors.success,
              ),
            ),
          ],
          if (opportunity.faculties.isNotEmpty ||
              opportunity.opportunityDeadline != null) ...[
            const SizedBox(height: 8),
            Text(
              [
                if (opportunity.faculties.isNotEmpty)
                  'Faculty: ${opportunity.faculties.take(2).join(', ')}',
                if (opportunity.opportunityDeadline != null)
                  'Deadline: ${_webDateLabel(opportunity.opportunityDeadline!)}',
              ].join('  |  '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 10,
                color: textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _WebFitPill extends StatelessWidget {
  const _WebFitPill({required this.percent});

  final int percent;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: AppColors.success.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        '$percent%',
        style: GoogleFonts.plusJakartaSans(
          fontSize: 11,
          fontWeight: FontWeight.w900,
          color: AppColors.success,
        ),
      ),
    );
  }
}

class _WebRequirementChip extends StatelessWidget {
  const _WebRequirementChip({
    required this.label,
    required this.highlighted,
  });

  final String label;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: highlighted
            ? AppColors.success.withValues(alpha: 0.14)
            : AppColors.primary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: highlighted
              ? AppColors.success.withValues(alpha: 0.26)
              : AppColors.primary.withValues(alpha: 0.10),
        ),
      ),
      child: Text(
        label,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: highlighted ? AppColors.success : AppColors.primaryDark,
        ),
      ),
    );
  }
}

class _WebOpportunityGroupCard extends StatelessWidget {
  const _WebOpportunityGroupCard({
    required this.group,
    required this.textPrimary,
    required this.textSecondary,
  });

  final _WebOpportunityCollaboratorGroup group;
  final Color textPrimary;
  final Color textSecondary;

  @override
  Widget build(BuildContext context) {
    final opportunity = group.opportunity;
    final skills = [
      ...opportunity.skillsUsed,
      if ((opportunity.areaOfExpertise ?? '').trim().isNotEmpty)
        opportunity.areaOfExpertise!.trim(),
    ].take(4).toList(growable: false);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.035),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.13)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.work_outline_rounded,
                  size: 18, color: AppColors.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  opportunity.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w800,
                    color: textPrimary,
                    fontSize: 13,
                  ),
                ),
              ),
              Text(
                'top ${group.matches.length}',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: AppColors.primary,
                ),
              ),
            ],
          ),
          if (skills.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Required skills: ${skills.map(_webReadableSkill).join(', ')}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11,
                color: textSecondary,
              ),
            ),
          ],
          const SizedBox(height: 8),
          ...group.matches.take(5).toList(growable: false).asMap().entries.map(
                (entry) => _WebCollaboratorTile(
                  rank: entry.key + 1,
                  item: entry.value,
                  textPrimary: textPrimary,
                  textSecondary: textSecondary,
                  compact: true,
                ),
              ),
        ],
      ),
    );
  }
}

class _WebCollaboratorTile extends StatelessWidget {
  const _WebCollaboratorTile({
    required this.rank,
    required this.item,
    required this.textPrimary,
    required this.textSecondary,
    this.compact = false,
  });

  final int rank;
  final RecommendedUser item;
  final Color textPrimary;
  final Color textSecondary;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: EdgeInsets.all(compact ? 9 : 12),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: compact ? 0.025 : 0.04),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: AppColors.primary.withValues(alpha: compact ? 0.09 : 0.14),
        ),
      ),
      child: Row(
        children: [
          _UserAvatar(user: item.user, radius: compact ? 17 : 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '#$rank',
                      style: GoogleFonts.plusJakartaSans(
                        fontWeight: FontWeight.w800,
                        color: AppColors.primary,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _webDisplayName(item.user),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w700,
                          color: textPrimary,
                          fontSize: compact ? 12 : 13,
                        ),
                      ),
                    ),
                    _WebScorePill(score: item.score),
                  ],
                ),
                if (item.matchedSkills.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Skills: ${item.matchedSkills.map(_webReadableSkill).join(', ')}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 11,
                      color: textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _WebScorePill extends StatelessWidget {
  const _WebScorePill({required this.score});

  final double score;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        score.toStringAsFixed(3),
        style: GoogleFonts.plusJakartaSans(
          fontWeight: FontWeight.w800,
          color: AppColors.primaryDark,
          fontSize: 11,
        ),
      ),
    );
  }
}

String _webDisplayName(UserModel user) {
  final name = (user.displayName ?? '').trim();
  return name.isNotEmpty ? name : user.email;
}

String _webReadableSkill(String value) {
  return value
      .trim()
      .replaceAll(RegExp(r'[_-]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ');
}

String _webNormalizeGraphToken(String value) {
  return value
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[_-]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ');
}

String _webDateLabel(DateTime value) {
  final local = value.toLocal();
  final month = local.month.toString().padLeft(2, '0');
  final day = local.day.toString().padLeft(2, '0');
  return '${local.year}-$month-$day';
}

class _RankedPostTile extends StatelessWidget {
  const _RankedPostTile({required this.rank, required this.item});

  final int rank;
  final RecommendedPost item;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        color: AppColors.primary.withValues(alpha: 0.05),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.16)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '#$rank',
                style: GoogleFonts.plusJakartaSans(
                  fontWeight: FontWeight.w800,
                  color: AppColors.primary,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  item.post.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                '${(item.score * 100).round()}%',
                style: GoogleFonts.plusJakartaSans(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Reasons: ${item.reasons.join(', ')}',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 11,
              color: AppColors.textSecondaryLight,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            item.scoreBreakdown.entries
                .map(
                  (entry) => '${entry.key}=${entry.value.toStringAsFixed(3)}',
                )
                .join(' | '),
            style: GoogleFonts.plusJakartaSans(
              fontSize: 11,
              color: AppColors.textSecondaryLight,
            ),
          ),
        ],
      ),
    );
  }
}

class _MetricPill extends StatelessWidget {
  const _MetricPill({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
      ),
      child: RichText(
        text: TextSpan(
          style: GoogleFonts.plusJakartaSans(
            fontSize: 11,
            color: Colors.white,
          ),
          children: [
            TextSpan(
              text: '$label: ',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            TextSpan(
              text: value,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ],
        ),
      ),
    );
  }
}

class _InlineMetricChip extends StatelessWidget {
  const _InlineMetricChip({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.primaryTint10,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        '$label = $value',
        style: GoogleFonts.plusJakartaSans(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: AppColors.primaryDark,
        ),
      ),
    );
  }
}

class _ClusterScatterPlot extends StatelessWidget {
  const _ClusterScatterPlot({
    required this.points,
    required this.assignments,
    required this.clusterNames,
  });

  final List<_StudentPoint> points;
  final Map<String, int> assignments;
  final List<String> clusterNames;

  static const _clusterColors = <Color>[
    Color(0xFF1F6FEB),
    Color(0xFF0F9D58),
    Color(0xFFE67E22),
  ];

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      height: 260,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.20)),
        color: isDark ? const Color(0xFF0D1524) : const Color(0xFFF8FBFF),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Cluster spread — skills vs activity',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: isDark
                  ? AppColors.textPrimaryDark
                  : AppColors.textPrimaryLight,
            ),
          ),
          const SizedBox(height: 5),
          Wrap(
            spacing: 10,
            children: List.generate(
              clusterNames.length.clamp(0, 3),
              (i) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                        color: _clusterColors[i], shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    clusterNames[i],
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: _clusterColors[i],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: CustomPaint(
              painter: _ClusterScatterPainter(
                points: points,
                assignments: assignments,
                isDark: isDark,
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ],
      ),
    );
  }
}

class _ClusterScatterPainter extends CustomPainter {
  const _ClusterScatterPainter({
    required this.points,
    required this.assignments,
    this.isDark = false,
  });

  final List<_StudentPoint> points;
  final Map<String, int> assignments;
  final bool isDark;

  static const _clusterColors = <Color>[
    Color(0xFF1F6FEB),
    Color(0xFF0F9D58),
    Color(0xFFE67E22),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final chart = Rect.fromLTWH(30, 8, size.width - 42, size.height - 32);

    final axisColor =
        isDark ? const Color(0xFF3D4F66) : const Color(0xFF9AA4B2);
    final gridColor =
        isDark ? const Color(0x1AFFFFFF) : const Color(0x1A0F172A);
    final labelColor =
        isDark ? const Color(0xFF8899AA) : const Color(0xFF5B6676);

    final axisPaint = Paint()
      ..color = axisColor
      ..strokeWidth = 1;
    canvas.drawLine(chart.bottomLeft, chart.bottomRight, axisPaint);
    canvas.drawLine(chart.bottomLeft, chart.topLeft, axisPaint);

    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (var i = 1; i <= 4; i++) {
      final y = chart.bottom - (chart.height * (i / 5));
      canvas.drawLine(Offset(chart.left, y), Offset(chart.right, y), gridPaint);
    }

    for (final point in points) {
      final cluster = assignments[point.user.id] ?? 0;
      final color = _clusterColors[cluster.clamp(0, _clusterColors.length - 1)];
      final x = chart.left +
          (point.vector.skillsDensity.clamp(0.0, 1.0) * chart.width);
      final y = chart.bottom -
          (point.vector.activityDensity.clamp(0.0, 1.0) * chart.height);

      canvas.drawCircle(Offset(x, y), 4.5, Paint()..color = color);
      canvas.drawCircle(
        Offset(x, y),
        7,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = color.withValues(alpha: 0.35),
      );
    }

    final labelStyle = GoogleFonts.plusJakartaSans(
      fontSize: 10,
      fontWeight: FontWeight.w600,
      color: labelColor,
    );
    final xPainter = TextPainter(
      text: TextSpan(text: 'Skills density →', style: labelStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    xPainter.paint(
        canvas, Offset(chart.right - xPainter.width, chart.bottom + 6));

    final yPainter = TextPainter(
      text: TextSpan(text: 'Activity ↑', style: labelStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    yPainter.paint(canvas, Offset(2, chart.top));
  }

  @override
  bool shouldRepaint(covariant _ClusterScatterPainter oldDelegate) {
    return oldDelegate.points != points ||
        oldDelegate.assignments != assignments ||
        oldDelegate.isDark != isDark;
  }
}

class _GeneralStudentScore {
  const _GeneralStudentScore({
    required this.user,
    required this.score,
    required this.cluster,
    required this.scoreBreakdown,
  });

  final UserModel user;
  final double score;
  final int cluster;
  final Map<String, double> scoreBreakdown;
}

// ── Profile picture avatar with initials fallback ─────────────────────────────

class _UserAvatar extends StatelessWidget {
  const _UserAvatar({required this.user, this.radius = 20});

  final UserModel user;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final photoUrl = user.photoUrl;
    final name = (user.displayName ?? user.email).trim();
    final initials = name.isNotEmpty
        ? name
            .split(' ')
            .take(2)
            .map((w) => w.isNotEmpty ? w[0].toUpperCase() : '')
            .join()
        : '?';

    return CircleAvatar(
      radius: radius,
      backgroundColor: AppColors.primary.withValues(alpha: 0.18),
      backgroundImage: (photoUrl != null && photoUrl.isNotEmpty)
          ? NetworkImage(photoUrl)
          : null,
      child: (photoUrl == null || photoUrl.isEmpty)
          ? Text(
              initials,
              style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.w800,
                fontSize: radius * 0.65,
                color: AppColors.primary,
              ),
            )
          : null,
    );
  }
}

// ── Student Explorer grid card ────────────────────────────────────────────────

class _StudentExplorerCard extends StatefulWidget {
  const _StudentExplorerCard({
    required this.user,
    required this.onSelect,
    this.score,
    this.cluster,
    this.clusterColor,
  });

  final UserModel user;
  final double? score;
  final int? cluster;
  final Color? clusterColor;
  final VoidCallback onSelect;

  @override
  State<_StudentExplorerCard> createState() => _StudentExplorerCardState();
}

class _StudentExplorerCardState extends State<_StudentExplorerCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final profile = widget.user.profile;
    final faculty = profile?.faculty ?? '';
    final skills = profile?.skills.take(3).toList() ?? const <String>[];
    final color = widget.clusterColor ?? AppColors.primary;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedScale(
        scale: _hovered ? 1.015 : 1,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        child: Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: widget.onSelect,
            hoverColor: AppColors.primaryTint10,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 170),
              curve: Curves.easeOut,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: _hovered
                      ? color.withValues(alpha: 0.38)
                      : AppColors.borderLight,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: _hovered ? 0.09 : 0.04,
                    ),
                    blurRadius: _hovered ? 16 : 8,
                    offset: Offset(0, _hovered ? 6 : 2),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      _UserAvatar(user: widget.user, radius: 22),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.user.displayName ?? widget.user.email,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.plusJakartaSans(
                                fontWeight: FontWeight.w700,
                                fontSize: 12,
                                color: AppColors.textPrimaryLight,
                              ),
                            ),
                            if (faculty.isNotEmpty)
                              Text(
                                faculty,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 10,
                                  color: AppColors.textSecondaryLight,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (widget.cluster != null)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            'C${widget.cluster}',
                            style: GoogleFonts.plusJakartaSans(
                              color: color,
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (skills.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: skills
                          .map(
                            (skill) => Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppColors.primaryTint10,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                skill,
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 9,
                                  color: AppColors.primaryDark,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          )
                          .toList(growable: false),
                    ),
                  ],
                  const SizedBox(height: 6),
                  if (widget.score != null) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: LinearProgressIndicator(
                            value: widget.score,
                            backgroundColor: AppColors.borderLight,
                            color: color,
                            minHeight: 4,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${(widget.score! * 100).round()}%',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: color,
                          ),
                        ),
                      ],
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

// ── Feature chip for login branding panel ─────────────────────────────────────

class _FeatureChip extends StatelessWidget {
  const _FeatureChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: Colors.white, size: 14),
          const SizedBox(width: 6),
          Text(
            label,
            style: GoogleFonts.plusJakartaSans(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _KMeansTrace {
  const _KMeansTrace({
    required this.points,
    required this.iterations,
    required this.finalAssignments,
  });

  final List<_StudentPoint> points;
  final List<_KMeansIteration> iterations;
  final Map<String, int> finalAssignments;
}

class _KMeansIteration {
  const _KMeansIteration({
    required this.iteration,
    required this.centroids,
    required this.assignments,
  });

  final int iteration;
  final List<_FeatureVector> centroids;
  final Map<String, int> assignments;
}

class _StudentPoint {
  const _StudentPoint({required this.user, required this.vector});

  final UserModel user;
  final _FeatureVector vector;
}

class _FeatureVector {
  const _FeatureVector({
    required this.skillsDensity,
    required this.activityDensity,
    required this.completeness,
  });

  final double skillsDensity;
  final double activityDensity;
  final double completeness;

  double distanceTo(_FeatureVector other) {
    return math.sqrt(
      math.pow(skillsDensity - other.skillsDensity, 2) +
          math.pow(activityDensity - other.activityDensity, 2) +
          math.pow(completeness - other.completeness, 2),
    );
  }
}

bool _isVideoCandidate(PostModel post) {
  if (post.youtubeUrl != null && post.youtubeUrl!.trim().isNotEmpty) {
    return true;
  }

  final videoPattern = RegExp(
    r'\.(mp4|mov|m4v|3gp|webm|mkv)(\?|$)',
    caseSensitive: false,
  );

  return post.mediaUrls.any((url) {
    final lower = url.toLowerCase();
    return videoPattern.hasMatch(lower) ||
        lower.contains('/videos/') ||
        lower.contains('video/upload');
  });
}
