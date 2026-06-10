import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_dimensions.dart';
import '../../../core/di/injection_container.dart';
import '../../../core/router/route_names.dart';
import '../../../data/local/dao/message_dao.dart';
import '../../../data/local/dao/user_dao.dart';
import '../../../data/models/user_model.dart';
import '../../../data/remote/recommender_service.dart';
import '../../auth/bloc/auth_cubit.dart';
import '../../groups/screens/groups_overview_tab.dart';
import '../../peers/screens/opportunity_recommendations_screen.dart';
import '../../peers/screens/potential_collaborators_screen.dart';
import '../../shared/widgets/guest_auth_required_view.dart';

class PeersScreen extends StatefulWidget {
  const PeersScreen({super.key});

  @override
  State<PeersScreen> createState() => _PeersScreenState();
}

class _PeersScreenState extends State<PeersScreen> {
  static const Duration _staleAfter = Duration(minutes: 2);
  static DateTime? _cacheLoadedAt;
  static String? _cacheUserId;
  static List<AcceptedPeerCollaboration> _cachedCollaborators = const [];

  final _dao = MessageDao();

  bool _loading = true;
  List<AcceptedPeerCollaboration> _collaborators = const [];

  @override
  void initState() {
    super.initState();
    _load(useCacheFirst: true);
  }

  Future<void> _load({
    bool useCacheFirst = false,
    bool silentRefresh = false,
  }) async {
    final currentUserId = sl<AuthCubit>().currentUser?.id;
    if (currentUserId == null || currentUserId.isEmpty) {
      _cacheUserId = null;
      _cacheLoadedAt = null;
      _cachedCollaborators = const [];
      if (!mounted) return;
      setState(() {
        _collaborators = const [];
        _loading = false;
      });
      return;
    }

    if (useCacheFirst &&
        _cacheUserId == currentUserId &&
        _cacheLoadedAt != null) {
      if (mounted) {
        setState(() {
          _collaborators = _cachedCollaborators;
          _loading = false;
        });
      }

      final age = DateTime.now().difference(_cacheLoadedAt!);
      if (age >= _staleAfter) {
        unawaited(_load(useCacheFirst: false, silentRefresh: true));
      }
      return;
    }

    if (!silentRefresh && mounted) {
      setState(() => _loading = true);
    }

    final accepted = await _dao.getAcceptedCollaborators(userId: currentUserId);

    _cacheUserId = currentUserId;
    _cacheLoadedAt = DateTime.now();
    _cachedCollaborators = accepted;
    if (!mounted) return;
    setState(() {
      _collaborators = accepted;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isGuest = sl<AuthCubit>().currentUser == null;
    final collaborators = List<AcceptedPeerCollaboration>.of(_collaborators);

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final contentTopPadding = MediaQuery.of(context).padding.top +
        kToolbarHeight +
        kTextTabBarHeight +
        16;

    if (isGuest) {
      return Scaffold(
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
              SafeArea(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
                      child: Row(
                        children: [
                          const SizedBox(width: 8),
                          Text(
                            'Peers',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.3,
                              color: isDark
                                  ? AppColors.textPrimaryDark
                                  : AppColors.textPrimaryLight,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Expanded(
                      child: GuestAuthRequiredView(
                        icon: Icons.group_off_rounded,
                        title: 'Sign in to access Peers',
                        subtitle:
                            'Authentication is required to view collaborators, respond to requests, and manage groups.',
                        fromRoute: RouteNames.peers,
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

    if (_loading) {
      return Scaffold(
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
          child: const Center(child: CircularProgressIndicator()),
        ),
      );
    }

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          backgroundColor: isDark
              ? const Color(0xFF0B1222).withValues(alpha: 0.92)
              : const Color(0xFFF8FBFF).withValues(alpha: 0.92),
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text(
            'Peers',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.3,
              color: isDark
                  ? AppColors.textPrimaryDark
                  : AppColors.textPrimaryLight,
            ),
          ),
          actions: const [],
          bottom: TabBar(
            labelStyle: GoogleFonts.plusJakartaSans(
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
            unselectedLabelStyle: GoogleFonts.plusJakartaSans(
              fontSize: 13,
              fontWeight: FontWeight.w400,
            ),
            tabs: const [
              Tab(text: 'Collaborators'),
              Tab(text: 'Groups'),
            ],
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
              TabBarView(
                children: [
                  _CollaboratorsHub(
                    topInset: contentTopPadding,
                    collaborators: collaborators,
                    onRefreshActive: _load,
                  ),
                  GroupsOverviewTab(
                    topInset: contentTopPadding,
                    onChanged: () => _load(silentRefresh: true),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CollaboratorsHub extends StatelessWidget {
  final double topInset;
  final List<AcceptedPeerCollaboration> collaborators;
  final Future<void> Function({bool useCacheFirst, bool silentRefresh})
      onRefreshActive;

  const _CollaboratorsHub({
    required this.topInset,
    required this.collaborators,
    required this.onRefreshActive,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DefaultTabController(
      length: 3,
      initialIndex: 0,
      child: Column(
        children: [
          SizedBox(height: topInset),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Container(
              height: 44,
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : Colors.black.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(AppDimensions.radiusFull),
              ),
              child: TabBar(
                dividerColor: Colors.transparent,
                indicatorSize: TabBarIndicatorSize.tab,
                indicator: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppDimensions.radiusFull),
                  gradient: const LinearGradient(
                    colors: [Color(0xFF16A34A), Color(0xFF22C55E)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                labelColor: Colors.white,
                unselectedLabelColor: isDark
                    ? AppColors.textSecondaryDark
                    : AppColors.textSecondaryLight,
                labelStyle: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
                unselectedLabelStyle: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
                tabs: const [
                  Tab(text: 'Potential Collaborators'),
                  Tab(text: 'Active Peers'),
                  Tab(text: 'For you'),
                ],
              ),
            ),
          ),
          Expanded(
            child: TabBarView(
              physics: const BouncingScrollPhysics(),
              children: [
                const PotentialCollaboratorsScreen(),
                _ActiveCollaboratorsTab(
                  collaborators: collaborators,
                  onRefresh: onRefreshActive,
                ),
                const OpportunityRecommendationsScreen(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PotentialCollaboratorsTab extends StatefulWidget {
  final double topInset;

  const _PotentialCollaboratorsTab({required this.topInset});

  @override
  State<_PotentialCollaboratorsTab> createState() =>
      _PotentialCollaboratorsTabState();
}

class _PotentialCollaboratorsTabState
    extends State<_PotentialCollaboratorsTab> {
  bool _loading = true;
  List<RecommendedUser> _ranked = const <RecommendedUser>[];

  @override
  void initState() {
    super.initState();
    unawaited(_loadPotentialCollaborators());
  }

  Future<void> _loadPotentialCollaborators() async {
    final currentUserId = sl<AuthCubit>().currentUser?.id;
    if (currentUserId == null || currentUserId.isEmpty) {
      if (!mounted) return;
      setState(() {
        _ranked = const <RecommendedUser>[];
        _loading = false;
      });
      return;
    }

    if (mounted) setState(() => _loading = true);

    try {
      final userDao = sl<UserDao>();
      final currentUser = await userDao.getUserById(currentUserId);
      if (currentUser == null || currentUser.profile == null) {
        if (!mounted) return;
        setState(() {
          _ranked = const <RecommendedUser>[];
          _loading = false;
        });
        return;
      }

      final allStudents = await userDao.getAllUsers(
        role: 'student',
        includeSuspended: false,
        pageSize: 250,
      );
      final accepted = await sl<MessageDao>()
          .getAcceptedCollaborators(userId: currentUserId);
      final excludedIds = accepted.map((item) => item.peerId).toSet();

      final profile = currentUser.profile!;
      final ranked = sl<RecommenderService>().rankCollaborators(
        currentUser: currentUser,
        candidates: allStudents,
        excludedUserIds: excludedIds,
        recentSearchTerms: <String>{
          ...profile.skills,
          if ((profile.faculty ?? '').trim().isNotEmpty) profile.faculty!,
          if ((profile.programName ?? '').trim().isNotEmpty)
            profile.programName!,
        },
      );

      if (!mounted) return;
      setState(() {
        _ranked = ranked;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _ranked = const <RecommendedUser>[];
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    return RefreshIndicator(
      color: AppColors.success,
      onRefresh: _loadPotentialCollaborators,
      child: _ranked.isEmpty
          ? ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 40, 16, 96),
              children: [
                const Icon(
                  Icons.auto_awesome_rounded,
                  size: 64,
                  color: AppColors.success,
                ),
                const SizedBox(height: 16),
                Text(
                  'No potential collaborators yet',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Update your profile skills and interests to improve personalized ranking recommendations.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13,
                    color: AppColors.textSecondaryLight,
                  ),
                ),
              ],
            )
          : ListView.builder(
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
              itemCount: _ranked.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return _PotentialSummary(count: _ranked.length);
                }
                final item = _ranked[index - 1];
                return _PotentialCollaboratorCard(
                  rank: index,
                  item: item,
                );
              },
            ),
    );
  }
}

class _PotentialSummary extends StatelessWidget {
  final int count;

  const _PotentialSummary({required this.count});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF15803D), Color(0xFF22C55E)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF15803D).withValues(alpha: 0.24),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
            ),
            child: const Icon(Icons.trending_up_rounded, color: Colors.white),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$count ranked potential collaborators',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Sorted by personalized fit rank for faster teammate discovery.',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    color: Colors.white.withValues(alpha: 0.9),
                    height: 1.35,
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

class _PotentialCollaboratorCard extends StatelessWidget {
  final int rank;
  final RecommendedUser item;

  const _PotentialCollaboratorCard({required this.rank, required this.item});

  String _name(UserModel user) {
    final display = user.displayName?.trim() ?? '';
    if (display.isNotEmpty) return display;
    final local = user.email.split('@').first.trim();
    if (local.isNotEmpty) return local;
    return 'Student';
  }

  Future<void> _openRequest(BuildContext context) async {
    final userId = item.user.id.trim();
    if (userId.isEmpty) return;
    await context.push(RouteNames.profile.replaceFirst(':userId', userId));
  }

  void _openMenu(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        final name = _name(item.user);
        final userId = item.user.id;
        final canOpen = userId.trim().isNotEmpty;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.workspaces_outline,
                    color: AppColors.primary),
                title: Text('View Portfolio',
                    style: GoogleFonts.plusJakartaSans(
                        fontWeight: FontWeight.w700)),
                onTap: canOpen
                    ? () {
                        Navigator.pop(ctx);
                        context.push('/user/$userId/portfolio');
                      }
                    : null,
              ),
              ListTile(
                leading: const Icon(Icons.person_outline_rounded,
                    color: AppColors.primary),
                title: Text('View Profile',
                    style: GoogleFonts.plusJakartaSans(
                        fontWeight: FontWeight.w700)),
                onTap: canOpen
                    ? () {
                        Navigator.pop(ctx);
                        context.push(
                            RouteNames.profile.replaceFirst(':userId', userId));
                      }
                    : null,
              ),
              ListTile(
                leading: const Icon(Icons.chat_bubble_outline_rounded,
                    color: AppColors.primary),
                title: Text('Message',
                    style: GoogleFonts.plusJakartaSans(
                        fontWeight: FontWeight.w700)),
                onTap: canOpen
                    ? () {
                        Navigator.pop(ctx);
                        context.push(
                          RouteNames.chatDetail
                              .replaceFirst(':threadId', userId),
                          extra: {
                            'peerName': name,
                            'peerPhotoUrl': item.user.photoUrl,
                            'isPeerLecturer': item.user.isLecturer,
                          },
                        );
                      }
                    : null,
              ),
              ListTile(
                leading: const Icon(Icons.handshake_outlined,
                    color: AppColors.success),
                title: Text('Request Collaboration',
                    style: GoogleFonts.plusJakartaSans(
                        fontWeight: FontWeight.w700)),
                onTap: canOpen
                    ? () {
                        Navigator.pop(ctx);
                        _openRequest(context);
                      }
                    : null,
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final user = item.user;
    final scorePct = (item.score * 100).round();
    final displayName = _name(user);
    final roleLabel = _roleLabel(user.role.name);
    final faculty = user.profile?.faculty?.trim() ?? '';
    final program = user.profile?.programName?.trim() ?? '';

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: BoxDecoration(
        color: AppColors.surface(context),
        borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
        border: Border.all(color: AppColors.border(context)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.18 : 0.05),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFFDCFCE7),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '#$rank',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF166534),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              CircleAvatar(
                radius: 22,
                backgroundColor: AppColors.primaryTint10,
                backgroundImage: user.photoUrl != null
                    ? CachedNetworkImageProvider(user.photoUrl!)
                    : null,
                child: user.photoUrl == null
                    ? Text(
                        displayName.isNotEmpty
                            ? displayName[0].toUpperCase()
                            : '?',
                        style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary,
                        ),
                      )
                    : null,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$roleLabel • ${scorePct.clamp(0, 100)}% fit',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.success,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () => _openMenu(context),
                icon: const Icon(Icons.more_vert_rounded),
                tooltip: 'More actions',
              ),
            ],
          ),
          if (faculty.isNotEmpty || program.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              [faculty, program].where((e) => e.isNotEmpty).join(' • '),
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12,
                color: isDark
                    ? AppColors.textSecondaryDark
                    : AppColors.textSecondaryLight,
              ),
            ),
          ],
          if (item.matchedSkills.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: item.matchedSkills
                  .take(4)
                  .map(
                    (skill) => _MiniBadge(
                      label: skill.replaceAll('_', ' '),
                      color: AppColors.success,
                    ),
                  )
                  .toList(growable: false),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () => _openRequest(context),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF16A34A),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 11),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
                ),
              ),
              icon: const Icon(Icons.handshake_rounded, size: 18),
              label: Text(
                'Request Collaboration',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ActiveCollaboratorsTab extends StatelessWidget {
  final List<AcceptedPeerCollaboration> collaborators;
  final Future<void> Function({bool useCacheFirst, bool silentRefresh})
      onRefresh;

  const _ActiveCollaboratorsTab({
    required this.collaborators,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (collaborators.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: _PeersSummary(count: collaborators.length),
          ),
        Expanded(
          child: RefreshIndicator(
            color: AppColors.primary,
            onRefresh: onRefresh,
            child: collaborators.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 40, 16, 96),
                    children: [
                      const Icon(
                        Icons.group_off_rounded,
                        size: 64,
                        color: AppColors.primary,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'No accepted collaborators yet',
                        textAlign: TextAlign.center,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Accept collaboration requests to build your active peer network.',
                        textAlign: TextAlign.center,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13,
                          color: AppColors.textSecondaryLight,
                        ),
                      ),
                    ],
                  )
                : ListView.builder(
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
                    itemCount: collaborators.length,
                    itemBuilder: (context, index) {
                      final item = collaborators[index];
                      return KeyedSubtree(
                        key:
                            ValueKey<String>('collab_${item.requestId}_$index'),
                        child: _PeerCollaborationCard(item: item),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }
}

class _PeersSummary extends StatelessWidget {
  final int count;

  const _PeersSummary({required this.count});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF1152D4), Color(0xFF3B82F6)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF1152D4).withValues(alpha: 0.35),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
            ),
            child: const Icon(Icons.groups_2_rounded, color: Colors.white),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$count active peer${count == 1 ? '' : 's'}',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Accepted collaborations with direct project context and quick actions.',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    color: Colors.white.withValues(alpha: 0.9),
                    height: 1.35,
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

class _PeerCollaborationCard extends StatefulWidget {
  final AcceptedPeerCollaboration item;

  const _PeerCollaborationCard({required this.item});

  @override
  State<_PeerCollaborationCard> createState() => _PeerCollaborationCardState();
}

class _PeerCollaborationCardState extends State<_PeerCollaborationCard> {
  bool _expanded = false;

  String _roleAcronym(String role) {
    switch (role) {
      case 'lecturer':
      case 'staff':
        return 'lec';
      case 'admin':
      case 'super_admin':
        return 'adm';
      default:
        return 'std';
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = item.peerRole == 'lecturer' || item.peerRole == 'staff'
        ? AppColors.roleLecturer
        : item.peerRole == 'admin' || item.peerRole == 'super_admin'
            ? AppColors.roleAdmin
            : AppColors.primary;
    final secondaryColor =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;
    final primaryTextColor =
        isDark ? AppColors.textPrimaryDark : AppColors.textPrimaryLight;

    final hasDetails = item.postTitle.trim().isNotEmpty ||
        (item.postCategory?.trim().isNotEmpty ?? false) ||
        item.message.trim().isNotEmpty;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppColors.surface(context),
        borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
        border: Border.all(color: AppColors.border(context)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.16 : 0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Compact header row ──────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: AppColors.primaryTint10,
                  backgroundImage: item.peerPhotoUrl != null
                      ? CachedNetworkImageProvider(item.peerPhotoUrl!)
                      : null,
                  child: item.peerPhotoUrl == null
                      ? Text(
                          item.peerName.isNotEmpty
                              ? item.peerName[0].toUpperCase()
                              : '?',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primary,
                          ),
                        )
                      : null,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              item.peerName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.spaceGrotesk(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: primaryTextColor,
                                letterSpacing: -0.1,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: accentColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              _roleAcronym(item.peerRole),
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 9,
                                fontWeight: FontWeight.w800,
                                color: accentColor,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _formatRelative(item.acceptedAt),
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: secondaryColor,
                        ),
                      ),
                    ],
                  ),
                ),
                // Three-dot menu
                PopupMenuButton<String>(
                  icon: Icon(
                    Icons.more_vert_rounded,
                    size: 20,
                    color: secondaryColor,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
                  ),
                  onSelected: (value) {
                    if (item.peerId.isEmpty) return;
                    switch (value) {
                      case 'portfolio':
                        context.push('/user/${item.peerId}/portfolio');
                        break;
                      case 'profile':
                        context.push(
                          RouteNames.profile
                              .replaceFirst(':userId', item.peerId),
                        );
                        break;
                      case 'message':
                        context.push(
                          RouteNames.chatDetail
                              .replaceFirst(':threadId', item.peerId),
                          extra: {
                            'peerName': item.peerName,
                            'peerPhotoUrl': item.peerPhotoUrl,
                            'isPeerLecturer': item.peerRole == 'lecturer',
                          },
                        );
                        break;
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'portfolio',
                      child: Row(
                        children: [
                          const Icon(Icons.workspaces_outline,
                              size: 16, color: AppColors.primary),
                          const SizedBox(width: 10),
                          Text('View Portfolio',
                              style: GoogleFonts.plusJakartaSans(
                                  fontWeight: FontWeight.w600)),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: 'profile',
                      child: Row(
                        children: [
                          const Icon(Icons.person_outline_rounded,
                              size: 16, color: AppColors.primary),
                          const SizedBox(width: 10),
                          Text('View Profile',
                              style: GoogleFonts.plusJakartaSans(
                                  fontWeight: FontWeight.w600)),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: 'message',
                      child: Row(
                        children: [
                          const Icon(Icons.chat_bubble_outline_rounded,
                              size: 16, color: AppColors.primary),
                          const SizedBox(width: 10),
                          Text('Message',
                              style: GoogleFonts.plusJakartaSans(
                                  fontWeight: FontWeight.w600)),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // ── Collapsible details toggle ───────────────────────────────────
          if (hasDetails) ...[
            InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              borderRadius: BorderRadius.only(
                bottomLeft:
                    Radius.circular(_expanded ? 0 : AppDimensions.radiusLg),
                bottomRight:
                    Radius.circular(_expanded ? 0 : AppDimensions.radiusLg),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedRotation(
                      turns: _expanded ? 0.5 : 0.0,
                      duration: const Duration(milliseconds: 220),
                      child: const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 16,
                        color: AppColors.primary,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      _expanded ? 'Hide details' : 'Collaboration details',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppColors.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeInOut,
              alignment: Alignment.topCenter,
              child: _expanded
                  ? Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.03)
                            : AppColors.primary.withValues(alpha: 0.025),
                        borderRadius: const BorderRadius.only(
                          bottomLeft: Radius.circular(AppDimensions.radiusLg),
                          bottomRight: Radius.circular(AppDimensions.radiusLg),
                        ),
                        border: Border(
                          top: BorderSide(
                            color: AppColors.border(context),
                          ),
                        ),
                      ),
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (item.postTitle.trim().isNotEmpty)
                            _DetailRow(
                              label: 'Project',
                              value: item.postTitle,
                              primaryTextColor: primaryTextColor,
                              secondaryColor: secondaryColor,
                              labelColor: AppColors.primary,
                            ),
                          if ((item.postCategory?.trim().isNotEmpty) ?? false)
                            _DetailRow(
                              label: 'Category',
                              value: item.postCategory!,
                              primaryTextColor: primaryTextColor,
                              secondaryColor: secondaryColor,
                              labelColor: accentColor,
                            ),
                          if (item.message.trim().isNotEmpty)
                            _DetailRow(
                              label: 'Details',
                              value: item.message,
                              primaryTextColor: primaryTextColor,
                              secondaryColor: secondaryColor,
                              labelColor: secondaryColor,
                            ),
                        ],
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;
  final Color primaryTextColor;
  final Color secondaryColor;
  final Color labelColor;

  const _DetailRow({
    required this.label,
    required this.value,
    required this.primaryTextColor,
    required this.secondaryColor,
    required this.labelColor,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 60,
            child: Text(
              label,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                color: labelColor,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: primaryTextColor,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniBadge extends StatelessWidget {
  final String label;
  final Color color;

  const _MiniBadge({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppDimensions.radiusFull),
      ),
      child: Text(
        label,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

String _roleLabel(String role) {
  switch (role) {
    case 'lecturer':
    case 'staff':
      return 'Lecturer';
    case 'admin':
    case 'super_admin':
      return 'Admin';
    default:
      return 'Student';
  }
}

String _formatRelative(DateTime time) {
  final now = DateTime.now();
  final diff = now.difference(time);
  if (diff.inDays >= 1) return '${diff.inDays}d';
  if (diff.inHours >= 1) return '${diff.inHours}h';
  if (diff.inMinutes >= 1) return '${diff.inMinutes}m';
  return 'now';
}

// ── Glow Blob ────────────────────────────────────────────────────────────────────────────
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
