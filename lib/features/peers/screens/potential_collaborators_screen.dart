import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:uuid/uuid.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_dimensions.dart';
import '../../../core/di/injection_container.dart';
import '../../../core/router/route_names.dart';
import '../../../data/local/database_helper.dart';
import '../../../data/local/dao/activity_log_dao.dart';
import '../../../data/local/dao/message_dao.dart';
import '../../../data/local/dao/post_dao.dart';
import '../../../data/local/dao/sync_queue_dao.dart';
import '../../../data/local/dao/user_dao.dart';
import '../../../data/local/schema/database_schema.dart';
import '../../../data/models/post_model.dart';
import '../../../data/models/skill_pattern_model.dart';
import '../../../data/models/user_model.dart';
import '../../../data/remote/recommender_service.dart';
import '../../../data/remote/skill_pattern_service.dart';
import '../../../data/remote/sync_service.dart';
import '../../auth/bloc/auth_cubit.dart';

class PotentialCollaboratorsScreen extends StatefulWidget {
  const PotentialCollaboratorsScreen({super.key});

  @override
  State<PotentialCollaboratorsScreen> createState() =>
      _PotentialCollaboratorsScreenState();
}

class _PotentialCollaboratorsScreenState
    extends State<PotentialCollaboratorsScreen> {
  final _messageDao = MessageDao();
  static const _uuid = Uuid();

  bool _loading = true;
  bool _isLecturerMode = false;
  List<RecommendedUser> _ranked = const [];
  List<_OpportunityCollaboratorGroup> _opportunityGroups = const [];
  Set<String> _requestedIds = const <String>{};
  Set<String> _incomingRequestIds = const <String>{};
  Set<String> _collaboratingIds = const <String>{};
  final Set<String> _sendingIds = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final currentUserId = sl<AuthCubit>().currentUser?.id;
    if (currentUserId == null || currentUserId.isEmpty) {
      if (!mounted) return;
      setState(() {
        _ranked = const [];
        _opportunityGroups = const [];
        _loading = false;
      });
      return;
    }

    if (mounted) {
      setState(() => _loading = true);
    }

    final userDao = sl<UserDao>();
    final currentUser = await userDao.getUserById(currentUserId);
    if (currentUser == null || currentUser.profile == null) {
      if (!mounted) return;
      setState(() {
        _ranked = const [];
        _opportunityGroups = const [];
        _loading = false;
      });
      return;
    }

    final allStudents = await userDao.getAllUsers(
      role: 'student',
      includeSuspended: false,
      pageSize: 500,
    );
    final candidates = allStudents
        .where((student) =>
            student.id != currentUserId &&
            student.isActive &&
            student.profile != null)
        .toList(growable: false);

    final accepted = await _messageDao.getAcceptedCollaborators(
      userId: currentUserId,
    );
    final requests = await _messageDao.getCollaborationRequests(
      userId: currentUserId,
      incomingOnly: false,
      limit: 500,
    );

    final excludedIds = <String>{currentUserId};
    final collaboratingIds = accepted
        .map((item) => item.peerId.trim())
        .where((id) => id.isNotEmpty)
        .toSet();
    final requestedIds = requests
        .where((request) =>
            !request.isIncoming &&
            request.status.trim().toLowerCase() == 'pending')
        .map((request) => request.counterpartId.trim())
        .where((id) => id.isNotEmpty)
        .toSet();
    final incomingRequestIds = requests
        .where((request) =>
            request.isIncoming &&
            request.status.trim().toLowerCase() == 'pending')
        .map((request) => request.counterpartId.trim())
        .where((id) => id.isNotEmpty)
        .toSet();

    final profile = currentUser.profile!;
    final searchTerms = <String>{
      ...profile.skills,
      if ((profile.faculty ?? '').trim().isNotEmpty) profile.faculty!.trim(),
      if ((profile.department ?? '').trim().isNotEmpty)
        profile.department!.trim(),
      if ((profile.programName ?? '').trim().isNotEmpty)
        profile.programName!.trim(),
    };

    final recommender = sl<RecommenderService>();
    final isLecturerMode = currentUser.isLecturer;
    final postDao = sl<PostDao>();
    final opportunities = await postDao.getPostsByAuthor(
      currentUserId,
      pageSize: 80,
      includeArchived: false,
    );
    final activeOpportunities = opportunities
        .where((post) =>
            post.type.trim().toLowerCase() == 'opportunity' &&
            post.authorId == currentUserId &&
            !post.isArchived &&
            (post.opportunityDeadline == null ||
                post.opportunityDeadline!.isAfter(DateTime.now())))
        .toList(growable: false);

    final opportunityGroups = activeOpportunities
        .map((opportunity) {
          final matches = recommender
              .rankStudentsForOpportunity(
                opportunity: opportunity,
                candidates: candidates,
              )
              .where((item) => item.score > 0)
              .take(5)
              .toList(growable: false);
          return _OpportunityCollaboratorGroup(
            opportunity: opportunity,
            matches: matches,
          );
        })
        .where((group) => group.matches.isNotEmpty)
        .toList(growable: false)
      ..sort((a, b) {
        final topScoreCompare = b.matches.first.score.compareTo(
          a.matches.first.score,
        );
        if (topScoreCompare != 0) return topScoreCompare;
        return b.opportunity.createdAt.compareTo(a.opportunity.createdAt);
      });

    final opportunityUserIds = opportunityGroups
        .expand((group) => group.matches.map((item) => item.user.id))
        .toSet();

    SkillPatternResult? collaboratorSkillPatterns;
    if (!isLecturerMode) {
      try {
        final skillInputs = <String>{
          ...profile.skills,
          for (final candidate in candidates) ...?candidate.profile?.skills,
        };
        collaboratorSkillPatterns =
            await sl<SkillPatternService>().buildFromSkills(
          skills: skillInputs,
          mode: 'general_collaborator_matching',
          maxClusters: 8,
          remoteTimeout: const Duration(seconds: 3),
        );
      } catch (error) {
        debugPrint(
          '[PotentialCollaborators] skill clustering fallback failed: $error',
        );
      }
    }

    final ranked = isLecturerMode
        ? const <RecommendedUser>[]
        : recommender
            .rankCollaborators(
              currentUser: currentUser,
              candidates: candidates,
              excludedUserIds: excludedIds,
              recentSearchTerms: searchTerms,
              skillPatterns: collaboratorSkillPatterns,
            )
            .where((item) => !opportunityUserIds.contains(item.user.id))
            .toList();

    if (!mounted) return;
    setState(() {
      _isLecturerMode = isLecturerMode;
      _ranked = ranked;
      _opportunityGroups = opportunityGroups;
      _requestedIds = requestedIds;
      _incomingRequestIds = incomingRequestIds;
      _collaboratingIds = collaboratingIds;
      _loading = false;
    });
  }

  void _openProfile(UserModel user) {
    context.push(RouteNames.profile.replaceFirst(':userId', user.id));
  }

  void _openPortfolio(UserModel user) {
    context.push(RouteNames.authorPortfolio.replaceFirst(':userId', user.id));
  }

  void _openMessage(UserModel user) {
    context.push(
      RouteNames.chatDetail.replaceFirst(':threadId', user.id),
      extra: {
        'peerName': _displayName(user),
        'peerPhotoUrl': user.photoUrl,
        'isPeerLecturer': user.isLecturer,
      },
    );
  }

  Future<void> _requestCollaboration(
    UserModel user, {
    PostModel? opportunity,
  }) async {
    final currentUser = sl<AuthCubit>().currentUser;
    final currentUserId = currentUser?.id;
    if (currentUserId == null || currentUserId.isEmpty) return;
    if (_sendingIds.contains(user.id) ||
        _requestedIds.contains(user.id) ||
        _incomingRequestIds.contains(user.id) ||
        _collaboratingIds.contains(user.id)) {
      return;
    }

    setState(() => _sendingIds.add(user.id));

    final requestId = _uuid.v4();
    final now = DateTime.now().toIso8601String();
    final receiverName = _displayName(user);
    final opportunityTitle = opportunity?.title.trim();
    final message = opportunityTitle != null && opportunityTitle.isNotEmpty
        ? 'I found your profile as a strong match for "$opportunityTitle" and would like to collaborate with you.'
        : 'I found your profile in Potential Collaborators and would like to collaborate with you.';

    try {
      final db = await DatabaseHelper.instance.database;
      final existing = await db.query(
        DatabaseSchema.tableCollabRequests,
        columns: ['id', 'status'],
        where: '''
          ((sender_id = ? AND receiver_id = ?) OR
           (sender_id = ? AND receiver_id = ?))
          AND COALESCE(status, 'pending') IN ('pending', 'accepted')
        ''',
        whereArgs: [currentUserId, user.id, user.id, currentUserId],
        limit: 1,
      );

      if (existing.isNotEmpty) {
        final status =
            (existing.first['status'] as String? ?? 'pending').toLowerCase();
        if (!mounted) return;
        setState(() {
          _sendingIds.remove(user.id);
          if (status == 'accepted') {
            _collaboratingIds = {..._collaboratingIds, user.id};
          } else {
            _requestedIds = {..._requestedIds, user.id};
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(status == 'accepted'
                ? 'You are already collaborating with $receiverName.'
                : 'A collaboration request with $receiverName already exists.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }

      await db.insert(DatabaseSchema.tableCollabRequests, {
        'id': requestId,
        'sender_id': currentUserId,
        'receiver_id': user.id,
        'post_id': opportunity?.id,
        'message': message,
        'status': 'pending',
        'created_at': now,
        'updated_at': now,
        'sync_status': 0,
      });

      await sl<SyncQueueDao>().enqueue(
        operation: 'create',
        entity: 'collab_requests',
        entityId: requestId,
        payload: {
          'sender_id': currentUserId,
          'sender_name': currentUser?.displayName ?? currentUser?.email,
          'receiver_id': user.id,
          'post_id': opportunity?.id,
          'post_title': opportunityTitle ?? 'direct collaboration',
          'message': message,
          'status': 'pending',
        },
      );

      unawaited(sl<ActivityLogDao>().logAction(
        userId: currentUserId,
        action: 'send_collab_request',
        entityType: DatabaseSchema.tableCollabRequests,
        entityId: requestId,
        metadata: {
          'receiver_id': user.id,
          'receiver_name': receiverName,
          'source': opportunity == null
              ? 'potential_collaborators'
              : 'opportunity_collaborator_match',
          if (opportunity != null) 'opportunity_id': opportunity.id,
          if (opportunityTitle != null) 'opportunity_title': opportunityTitle,
        },
      ));
      unawaited(sl<SyncService>().processPendingSync());

      if (!mounted) return;
      setState(() {
        _sendingIds.remove(user.id);
        _requestedIds = {..._requestedIds, user.id};
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Collaboration request sent to $receiverName.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _sendingIds.remove(user.id));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to send request: $error'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_ranked.isEmpty && _opportunityGroups.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 40, 16, 96),
        children: [
          const Icon(Icons.radar_rounded, size: 64, color: Color(0xFF2563EB)),
          const SizedBox(height: 14),
          Text(
            'No ranked collaborators available',
            textAlign: TextAlign.center,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: isDark
                  ? AppColors.textPrimaryDark
                  : AppColors.textPrimaryLight,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _isLecturerMode
                ? 'Post an opportunity with clear required skills to see the strongest student matches here.'
                : 'Complete your profile skills and interests to unlock personalized potential collaborators.',
            textAlign: TextAlign.center,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 13,
              color: isDark
                  ? AppColors.textSecondaryDark
                  : AppColors.textSecondaryLight,
            ),
          ),
        ],
      );
    }

    return RefreshIndicator(
      color: const Color(0xFF2563EB),
      onRefresh: _load,
      child: ListView(
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 100),
        children: [
          if (_opportunityGroups.isNotEmpty) ...[
            const _PotentialSectionHeader(
              label: 'Project-based',
              icon: Icons.work_outline_rounded,
            ),
            for (final group in _opportunityGroups)
              _OpportunityCollaboratorPanel(
                group: group,
                collaborationStateFor: _collaborationStateFor,
                isSending: (userId) => _sendingIds.contains(userId),
                onViewPortfolio: _openPortfolio,
                onViewProfile: _openProfile,
                onMessage: _openMessage,
                onRequest: (user) => _requestCollaboration(
                  user,
                  opportunity: group.opportunity,
                ),
              ),
          ],
          if (!_isLecturerMode) ...[
            const _PotentialSectionHeader(
              label: 'General',
              icon: Icons.hub_outlined,
            ),
            if (_ranked.isEmpty)
              const _EmptySectionCard(
                text:
                    'No extra general recommendations right now. Opportunity matches above are using the strongest available candidates.',
              )
            else
              for (var index = 0; index < _ranked.length; index++)
                _PotentialCollaboratorCard(
                  rank: index + 1,
                  item: _ranked[index],
                  showSkillsWhenExpanded: true,
                  collaborationState:
                      _collaborationStateFor(_ranked[index].user.id),
                  isSendingRequest:
                      _sendingIds.contains(_ranked[index].user.id),
                  onViewPortfolio: () => _openPortfolio(_ranked[index].user),
                  onViewProfile: () => _openProfile(_ranked[index].user),
                  onMessage: () => _openMessage(_ranked[index].user),
                  onRequest: () => _requestCollaboration(_ranked[index].user),
                ),
          ],
        ],
      ),
    );
  }

  _CollaborationState _collaborationStateFor(String userId) {
    return _collaboratingIds.contains(userId)
        ? _CollaborationState.collaborating
        : _incomingRequestIds.contains(userId)
            ? _CollaborationState.incomingRequest
            : _requestedIds.contains(userId)
                ? _CollaborationState.requested
                : _CollaborationState.none;
  }
}

// ─────────────────────────────────────────────────────────────
// Data model
// ─────────────────────────────────────────────────────────────

class _OpportunityCollaboratorGroup {
  final PostModel opportunity;
  final List<RecommendedUser> matches;

  const _OpportunityCollaboratorGroup({
    required this.opportunity,
    required this.matches,
  });
}

// ─────────────────────────────────────────────────────────────
// Section header
// ─────────────────────────────────────────────────────────────

class _PotentialSectionHeader extends StatelessWidget {
  final String label;
  final IconData icon;

  const _PotentialSectionHeader({
    required this.label,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 16, 2, 10),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: const Color(0xFF2563EB).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: const Color(0xFF2563EB), size: 18),
          ),
          const SizedBox(width: 10),
          Text(
            label.toUpperCase(),
            style: GoogleFonts.plusJakartaSans(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.0,
              color: const Color(0xFF2563EB),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────
// Opportunity panel — collapses to title row
// ─────────────────────────────────────────────────────────────

class _OpportunityCollaboratorPanel extends StatefulWidget {
  final _OpportunityCollaboratorGroup group;
  final _CollaborationState Function(String userId) collaborationStateFor;
  final bool Function(String userId) isSending;
  final void Function(UserModel user) onViewPortfolio;
  final void Function(UserModel user) onViewProfile;
  final void Function(UserModel user) onMessage;
  final void Function(UserModel user) onRequest;

  const _OpportunityCollaboratorPanel({
    required this.group,
    required this.collaborationStateFor,
    required this.isSending,
    required this.onViewPortfolio,
    required this.onViewProfile,
    required this.onMessage,
    required this.onRequest,
  });

  @override
  State<_OpportunityCollaboratorPanel> createState() =>
      _OpportunityCollaboratorPanelState();
}

class _OpportunityCollaboratorPanelState
    extends State<_OpportunityCollaboratorPanel> {
  // Expanded by default so users see matches immediately
  bool _isExpanded = true;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor =
        isDark ? AppColors.textPrimaryDark : AppColors.textPrimaryLight;
    final secondaryTextColor =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;
    final opportunity = widget.group.opportunity;

    final skills = [
      ...opportunity.skillsUsed,
      if ((opportunity.areaOfExpertise ?? '').trim().isNotEmpty)
        opportunity.areaOfExpertise!.trim(),
    ].take(6).toList(growable: false);

    final faculties = opportunity.faculties; // already split by comma

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppColors.surface(context),
        borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
        border: Border.all(color: AppColors.border(context)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Title row — always visible, tap to collapse/expand
            InkWell(
              onTap: () => setState(() => _isExpanded = !_isExpanded),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF7C3AED), Color(0xFF2563EB)],
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.work_rounded,
                          color: Colors.white, size: 18),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        opportunity.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: titleColor,
                          height: 1.2,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      _isExpanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      color: const Color(0xFF2563EB),
                      size: 22,
                    ),
                  ],
                ),
              ),
            ),
            // Expanded: requirements block + ranked students
            if (_isExpanded) ...[
              Divider(height: 1, color: AppColors.border(context)),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Requirements block
                    if (skills.isNotEmpty || faculties.isNotEmpty) ...[
                      const _DetailLabel(text: 'Requirements'),
                      const SizedBox(height: 10),
                      if (skills.isNotEmpty) ...[
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Skills:',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: secondaryTextColor,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: skills
                                    .map((s) => _MiniSkillPill(
                                          label: s,
                                          color: const Color(0xFF7C3AED),
                                        ))
                                    .toList(growable: false),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                      ],
                      if (faculties.isNotEmpty) ...[
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Faculty:',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: secondaryTextColor,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: faculties
                                    .map((f) => _MiniSkillPill(
                                          label: f,
                                          color: const Color(0xFF2563EB),
                                        ))
                                    .toList(growable: false),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                      ],
                      Divider(
                        height: 16,
                        color: AppColors.border(context),
                      ),
                    ],
                    // Ranked students
                    for (var i = 0; i < widget.group.matches.length; i++)
                      _PotentialCollaboratorCard(
                        rank: i + 1,
                        item: widget.group.matches[i],
                        showSkillsWhenExpanded: true,
                        collaborationState: widget.collaborationStateFor(
                            widget.group.matches[i].user.id),
                        isSendingRequest:
                            widget.isSending(widget.group.matches[i].user.id),
                        onViewPortfolio: () => widget
                            .onViewPortfolio(widget.group.matches[i].user),
                        onViewProfile: () =>
                            widget.onViewProfile(widget.group.matches[i].user),
                        onMessage: () =>
                            widget.onMessage(widget.group.matches[i].user),
                        onRequest: () =>
                            widget.onRequest(widget.group.matches[i].user),
                      ),
                    const SizedBox(height: 4),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────
// Empty section card
// ─────────────────────────────────────────────────────────────

class _EmptySectionCard extends StatelessWidget {
  final String text;

  const _EmptySectionCard({required this.text});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface(context),
        borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
        border: Border.all(color: AppColors.border(context)),
      ),
      child: Text(
        text,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 12,
          height: 1.4,
          color: isDark
              ? AppColors.textSecondaryDark
              : AppColors.textSecondaryLight,
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────
// Collaboration state enum
// ─────────────────────────────────────────────────────────────

enum _CollaborationState {
  none,
  requested,
  incomingRequest,
  collaborating,
}

// ─────────────────────────────────────────────────────────────
// Collaborator card — compact row + collapsible details
// ─────────────────────────────────────────────────────────────

class _PotentialCollaboratorCard extends StatefulWidget {
  final int rank;
  final RecommendedUser item;
  final _CollaborationState collaborationState;
  final bool isSendingRequest;
  final bool showSkillsWhenExpanded;
  final VoidCallback onViewPortfolio;
  final VoidCallback onViewProfile;
  final VoidCallback onMessage;
  final VoidCallback onRequest;

  const _PotentialCollaboratorCard({
    required this.rank,
    required this.item,
    required this.collaborationState,
    required this.isSendingRequest,
    this.showSkillsWhenExpanded = false,
    required this.onViewPortfolio,
    required this.onViewProfile,
    required this.onMessage,
    required this.onRequest,
  });

  @override
  State<_PotentialCollaboratorCard> createState() =>
      _PotentialCollaboratorCardState();
}

class _PotentialCollaboratorCardState
    extends State<_PotentialCollaboratorCard> {
  bool _isExpanded = false;

  @override
  Widget build(BuildContext context) {
    final user = widget.item.user;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryTextColor =
        isDark ? AppColors.textPrimaryDark : AppColors.textPrimaryLight;
    final secondaryTextColor =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;

    final scorePercent = (widget.item.score * 100).clamp(0, 100).round();
    final isRequested =
        widget.collaborationState == _CollaborationState.requested;
    final isIncoming =
        widget.collaborationState == _CollaborationState.incomingRequest;
    final isCollaborating =
        widget.collaborationState == _CollaborationState.collaborating;
    final requestEnabled =
        widget.collaborationState == _CollaborationState.none &&
            !widget.isSendingRequest;

    final requestLabel = widget.isSendingRequest
        ? 'Sending...'
        : isCollaborating
            ? 'Collaborating'
            : isIncoming
                ? 'Requested you'
                : isRequested
                    ? 'Requested'
                    : 'Request Collaboration';
    final requestIcon = isCollaborating
        ? Icons.groups_rounded
        : (isRequested || isIncoming)
            ? Icons.schedule_rounded
            : Icons.handshake_rounded;
    final requestColor = isCollaborating
        ? const Color(0xFF2563EB)
        : (isRequested || isIncoming)
            ? const Color(0xFF64748B)
            : const Color(0xFF16A34A);

    final facultyLabel = user.profile?.faculty?.trim();
    final displaySkills = widget.item.matchedSkills.isNotEmpty
        ? widget.item.matchedSkills
        : (user.profile?.skills ?? const <String>[]);

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1A2235) : const Color(0xFFF8FAFF),
        borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
        border: Border.all(color: AppColors.border(context)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Compact row — always visible
            InkWell(
              onTap: () => setState(() => _isExpanded = !_isExpanded),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                child: Row(
                  children: [
                    // Rank badge
                    Container(
                      width: 28,
                      height: 28,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: const Color(0xFF2563EB).withValues(alpha: 0.13),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '${widget.rank}',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF1D4ED8),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    // Avatar
                    CircleAvatar(
                      radius: 19,
                      backgroundColor: AppColors.primaryTint10,
                      backgroundImage: user.photoUrl != null
                          ? CachedNetworkImageProvider(user.photoUrl!)
                          : null,
                      child: user.photoUrl == null
                          ? Text(
                              _displayName(user).isNotEmpty
                                  ? _displayName(user)[0].toUpperCase()
                                  : '?',
                              style: GoogleFonts.plusJakartaSans(
                                fontWeight: FontWeight.w700,
                                color: AppColors.primary,
                              ),
                            )
                          : null,
                    ),
                    const SizedBox(width: 9),
                    // Name + score bar
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _displayName(user),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: primaryTextColor,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Row(
                            children: [
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(999),
                                  child: LinearProgressIndicator(
                                    minHeight: 5,
                                    value: widget.item.score.clamp(0.0, 1.0),
                                    backgroundColor: const Color(0xFF2563EB)
                                        .withValues(alpha: 0.12),
                                    valueColor:
                                        const AlwaysStoppedAnimation<Color>(
                                            Color(0xFF2563EB)),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '$scorePercent%',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: const Color(0xFF1D4ED8),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    // Expand/collapse chevron
                    Icon(
                      _isExpanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 18,
                      color: const Color(0xFF2563EB),
                    ),
                    // Three-dots menu
                    PopupMenuButton<String>(
                      icon: Icon(
                        Icons.more_vert_rounded,
                        size: 18,
                        color: secondaryTextColor,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(AppDimensions.radiusMd),
                      ),
                      onSelected: (value) {
                        switch (value) {
                          case 'portfolio':
                            widget.onViewPortfolio();
                            break;
                          case 'profile':
                            widget.onViewProfile();
                            break;
                          case 'message':
                            widget.onMessage();
                            break;
                          case 'request':
                            if (requestEnabled) widget.onRequest();
                            break;
                        }
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: 'portfolio',
                          child: Row(children: [
                            const Icon(Icons.workspaces_outline,
                                size: 16, color: AppColors.primary),
                            const SizedBox(width: 10),
                            Text('View Portfolio',
                                style: GoogleFonts.plusJakartaSans(
                                    fontWeight: FontWeight.w600)),
                          ]),
                        ),
                        PopupMenuItem(
                          value: 'profile',
                          child: Row(children: [
                            const Icon(Icons.person_outline_rounded,
                                size: 16, color: AppColors.primary),
                            const SizedBox(width: 10),
                            Text('View Profile',
                                style: GoogleFonts.plusJakartaSans(
                                    fontWeight: FontWeight.w600)),
                          ]),
                        ),
                        PopupMenuItem(
                          value: 'message',
                          child: Row(children: [
                            const Icon(Icons.chat_bubble_outline_rounded,
                                size: 16, color: AppColors.primary),
                            const SizedBox(width: 10),
                            Text('Message',
                                style: GoogleFonts.plusJakartaSans(
                                    fontWeight: FontWeight.w600)),
                          ]),
                        ),
                        PopupMenuItem(
                          value: 'request',
                          enabled: requestEnabled,
                          child: Row(children: [
                            Icon(requestIcon,
                                size: 16,
                                color: requestEnabled
                                    ? requestColor
                                    : AppColors.textSecondaryLight),
                            const SizedBox(width: 10),
                            Text(requestLabel,
                                style: GoogleFonts.plusJakartaSans(
                                    fontWeight: FontWeight.w600)),
                          ]),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            // Expanded details
            if (_isExpanded) ...[
              Divider(height: 1, color: AppColors.border(context)),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (facultyLabel != null && facultyLabel.isNotEmpty) ...[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Faculty:',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: secondaryTextColor,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              facultyLabel,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: const Color(0xFF2563EB),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (widget.showSkillsWhenExpanded &&
                        displaySkills.isNotEmpty) ...[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Skills:',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: secondaryTextColor,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: displaySkills
                                  .take(5)
                                  .map((s) => _MiniSkillPill(label: s))
                                  .toList(growable: false),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                    ],
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: requestEnabled ? widget.onRequest : null,
                        style: FilledButton.styleFrom(
                          backgroundColor: requestColor,
                          disabledBackgroundColor:
                              requestColor.withValues(alpha: 0.14),
                          disabledForegroundColor: requestColor,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius:
                                BorderRadius.circular(AppDimensions.radiusMd),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 11),
                        ),
                        icon: widget.isSendingRequest
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white),
                              )
                            : Icon(requestIcon, size: 17),
                        label: Text(
                          requestLabel,
                          style: GoogleFonts.plusJakartaSans(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────
// Helpers
// ─────────────────────────────────────────────────────────────

String _displayName(UserModel user) {
  final cleanName = user.displayName?.trim() ?? '';
  if (cleanName.isNotEmpty) return cleanName;
  final local = user.email.split('@').first.trim();
  if (local.isNotEmpty) return local;
  return user.id.length > 8 ? user.id.substring(0, 8) : user.id;
}

class _DetailLabel extends StatelessWidget {
  final String text;
  const _DetailLabel({required this.text});

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      style: GoogleFonts.plusJakartaSans(
        fontSize: 9,
        fontWeight: FontWeight.w800,
        letterSpacing: 0.8,
        color: const Color(0xFF2563EB),
      ),
    );
  }
}

class _MiniSkillPill extends StatelessWidget {
  final String label;
  final Color color;

  const _MiniSkillPill({
    required this.label,
    this.color = const Color(0xFF2563EB),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppDimensions.radiusFull),
      ),
      child: Text(
        label.trim().replaceAll(RegExp(r'[_-]+'), ' '),
        style: GoogleFonts.plusJakartaSans(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}
