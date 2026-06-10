// lib/features/lecturer/screens/opportunity_skill_matches_screen.dart

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_dimensions.dart';
import '../../../core/di/injection_container.dart';
import '../../../core/router/route_names.dart';
import '../../../data/local/dao/user_dao.dart';
import '../../../data/models/post_model.dart';
import '../../../data/models/user_model.dart';
import '../../../data/remote/recommender_service.dart';
import '../bloc/lecturer_cubit.dart';

class OpportunitySkillMatchesScreen extends StatefulWidget {
  final PostModel opportunity;

  const OpportunitySkillMatchesScreen({
    super.key,
    required this.opportunity,
  });

  @override
  State<OpportunitySkillMatchesScreen> createState() =>
      _OpportunitySkillMatchesScreenState();
}

class _OpportunitySkillMatchesScreenState
    extends State<OpportunitySkillMatchesScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  late final LecturerCubit _cubit;

  bool _loading = true;
  List<String> _requiredSkills = const [];
  List<RecommendedUser> _matches = const [];
  bool _applicantsStarted = false;

  @override
  void initState() {
    super.initState();
    _cubit = sl<LecturerCubit>();
    _tabCtrl = TabController(length: 2, vsync: this);
    _tabCtrl.addListener(() {
      if (_tabCtrl.index == 1 && !_applicantsStarted) {
        _applicantsStarted = true;
        _cubit.loadApplicants(widget.opportunity);
      }
    });
    _loadSkillMatches();
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _cubit.close();
    super.dispose();
  }

  Future<void> _loadSkillMatches() async {
    if (mounted) setState(() => _loading = true);
    final requiredSkills = _skillsForOpportunity(widget.opportunity);
    if (requiredSkills.isEmpty) {
      if (!mounted) return;
      setState(() {
        _requiredSkills = const [];
        _matches = const [];
        _loading = false;
      });
      return;
    }

    final students = await sl<UserDao>().getAllUsers(
      role: 'student',
      includeSuspended: false,
      pageSize: 600,
    );
    final matches = students
        .where((s) =>
            s.id != widget.opportunity.authorId &&
            s.isActive &&
            s.profile != null)
        .map((s) => _rankBySkillsOnly(
              opportunitySkills: requiredSkills,
              student: s,
            ))
        .where((item) => item.score > 0)
        .toList()
      ..sort((a, b) {
        final score = b.score.compareTo(a.score);
        if (score != 0) return score;
        final matched =
            b.matchedSkills.length.compareTo(a.matchedSkills.length);
        if (matched != 0) return matched;
        return _displayName(a.user).compareTo(_displayName(b.user));
      });

    if (!mounted) return;
    setState(() {
      _requiredSkills = requiredSkills;
      _matches = matches;
      _loading = false;
    });
  }

  Future<void> _refreshApplicants() async {
    _cubit.loadApplicants(widget.opportunity);
  }

  void _openPortfolio(UserModel user) {
    context.push(RouteNames.authorPortfolio.replaceFirst(':userId', user.id));
  }

  void _openAnalytics(UserModel user) {
    context.push(
      '${RouteNames.studentAnalytics}?userId=${Uri.encodeComponent(user.id)}',
    );
  }

  void _openMessage(UserModel user) {
    context.push(
      RouteNames.chatDetail.replaceFirst(':threadId', user.id),
      extra: {
        'peerName': _displayName(user),
        'peerPhotoUrl': user.photoUrl,
        'isPeerLecturer': false,
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final opp = widget.opportunity;

    return BlocProvider.value(
      value: _cubit,
      child: Scaffold(
        backgroundColor:
            isDark ? AppColors.backgroundDark : const Color(0xFFF5F7FF),
        appBar: AppBar(
          backgroundColor: isDark ? AppColors.surfaceDark : Colors.white,
          foregroundColor:
              isDark ? AppColors.textPrimaryDark : AppColors.textPrimaryLight,
          elevation: 0,
          surfaceTintColor: Colors.transparent,
          title: Text(
            'Skill Matches',
            style: GoogleFonts.spaceGrotesk(
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        body: Column(
          children: [
            _HeroPanel(
              opportunity: opp,
              matchCount: _matches.length,
              skillCount: _requiredSkills.length,
            ),
            Container(
              color: isDark ? AppColors.surfaceDark : Colors.white,
              child: TabBar(
                controller: _tabCtrl,
                labelStyle: GoogleFonts.plusJakartaSans(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
                unselectedLabelStyle: GoogleFonts.plusJakartaSans(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
                indicatorColor: AppColors.primary,
                labelColor: AppColors.primary,
                unselectedLabelColor: isDark
                    ? AppColors.textSecondaryDark
                    : AppColors.textSecondaryLight,
                tabs: [
                  Tab(
                    child: _TabBadge(
                      label: 'Skill Matches',
                      count: _loading ? null : _matches.length,
                    ),
                  ),
                  Tab(
                    child: BlocBuilder<LecturerCubit, LecturerState>(
                      builder: (_, state) {
                        final count = state is ApplicantsLoaded
                            ? state.applicants.length
                            : null;
                        return _TabBadge(label: 'Applicants', count: count);
                      },
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: TabBarView(
                controller: _tabCtrl,
                children: [
                  _buildSkillMatchesTab(isDark),
                  _buildApplicantsTab(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSkillMatchesTab(bool isDark) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_requiredSkills.isEmpty) {
      return _ScrollableEmpty(
        onRefresh: _loadSkillMatches,
        child: const _EmptyState(
          icon: Icons.fact_check_outlined,
          title: 'No required skills found',
          body:
              'Edit this opportunity and add required skills to start matching students.',
        ),
      );
    }
    if (_matches.isEmpty) {
      return _ScrollableEmpty(
        onRefresh: _loadSkillMatches,
        child: _EmptyState(
          icon: Icons.person_search_rounded,
          title: 'No skill matches yet',
          body:
              'No student profiles share the required skills for this opportunity.',
          pills: _requiredSkills,
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _loadSkillMatches,
      color: AppColors.primary,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 90),
        itemCount: _matches.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return _RequirementsPanel(skills: _requiredSkills);
          }
          final item = _matches[index - 1];
          return _SkillMatchCard(
            rank: index,
            item: item,
            requiredSkillCount: _requiredSkills.length,
            onOpenPortfolio: () => _openPortfolio(item.user),
            onAnalytics: () => _openAnalytics(item.user),
            onMessage: () => _openMessage(item.user),
          );
        },
      ),
    );
  }

  Widget _buildApplicantsTab() {
    return BlocBuilder<LecturerCubit, LecturerState>(
      builder: (context, state) {
        if (state is LecturerLoading) {
          return const Center(child: CircularProgressIndicator());
        }
        if (state is LecturerError) {
          return _ScrollableEmpty(
            onRefresh: _refreshApplicants,
            child: _EmptyState(
              icon: Icons.error_outline_rounded,
              title: 'Something went wrong',
              body: state.message,
            ),
          );
        }
        if (state is ApplicantsLoaded) {
          if (state.applicants.isEmpty) {
            return _ScrollableEmpty(
              onRefresh: _refreshApplicants,
              child: const _EmptyState(
                icon: Icons.people_outline_rounded,
                title: 'No applicants yet',
                body:
                    'Students who apply to this opportunity will appear here.',
              ),
            );
          }
          return RefreshIndicator(
            onRefresh: _refreshApplicants,
            color: AppColors.primary,
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 90),
              itemCount: state.applicants.length,
              itemBuilder: (context, index) {
                final user = state.applicants[index];
                return _ApplicantCard(
                  user: user,
                  recommendation: state.recommendations[user.id],
                  onPortfolio: () => _openPortfolio(user),
                  onAnalytics: () => _openAnalytics(user),
                  onMessage: () => _openMessage(user),
                );
              },
            ),
          );
        }
        return const SizedBox.shrink();
      },
    );
  }
}

// ── Hero panel ────────────────────────────────────────────────────────────────

class _HeroPanel extends StatelessWidget {
  final PostModel opportunity;
  final int matchCount;
  final int skillCount;

  const _HeroPanel({
    required this.opportunity,
    required this.matchCount,
    required this.skillCount,
  });

  @override
  Widget build(BuildContext context) {
    final deadline = opportunity.opportunityDeadline;
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1E3A8A), Color(0xFF3B82F6)],
        ),
      ),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            opportunity.title,
            style: GoogleFonts.spaceGrotesk(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: Colors.white,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _StatPill(
                icon: Icons.psychology_alt_outlined,
                label:
                    '$skillCount required skill${skillCount == 1 ? '' : 's'}',
              ),
              _StatPill(
                icon: Icons.manage_search_rounded,
                label: '$matchCount match${matchCount == 1 ? '' : 'es'}',
              ),
              if (deadline != null)
                _StatPill(
                  icon: Icons.schedule_rounded,
                  label: '${deadline.day}/${deadline.month}/${deadline.year}',
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatPill extends StatelessWidget {
  final IconData icon;
  final String label;

  const _StatPill({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: Colors.white),
          const SizedBox(width: 5),
          Text(
            label,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Tab badge ─────────────────────────────────────────────────────────────────

class _TabBadge extends StatelessWidget {
  final String label;
  final int? count;

  const _TabBadge({required this.label, this.count});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label),
        if (count != null && count! > 0) ...[
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: AppColors.primary,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              '$count',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

// ── Requirements panel ────────────────────────────────────────────────────────

class _RequirementsPanel extends StatelessWidget {
  final List<String> skills;

  const _RequirementsPanel({required this.skills});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface(context),
        borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
        border: Border.all(color: AppColors.border(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'REQUIRED SKILLS',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 10,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.9,
              color: AppColors.primary,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: skills
                .map((skill) => _MiniSkillPill(
                      label: skill,
                      color: isDark ? AppColors.mustGreen : AppColors.primary,
                    ))
                .toList(growable: false),
          ),
        ],
      ),
    );
  }
}

// ── Skill match card ──────────────────────────────────────────────────────────

class _SkillMatchCard extends StatelessWidget {
  final int rank;
  final RecommendedUser item;
  final int requiredSkillCount;
  final VoidCallback onOpenPortfolio;
  final VoidCallback onAnalytics;
  final VoidCallback onMessage;

  const _SkillMatchCard({
    required this.rank,
    required this.item,
    required this.requiredSkillCount,
    required this.onOpenPortfolio,
    required this.onAnalytics,
    required this.onMessage,
  });

  @override
  Widget build(BuildContext context) {
    final user = item.user;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final scorePercent = (item.score * 100).round().clamp(0, 100);
    final name = _displayName(user);
    final initial = name.isNotEmpty ? name[0].toUpperCase() : '?';
    final subtitle = _studentCourseSubtitle(user);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1A2235) : Colors.white,
          borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
          border: Border.all(
            color: AppColors.primary.withValues(alpha: isDark ? 0.28 : 0.14),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.15 : 0.04),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            shape: const Border(),
            collapsedShape: const Border(),
            tilePadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            leading: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '#$rank',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: AppColors.primary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                CircleAvatar(
                  radius: 20,
                  backgroundColor: AppColors.primaryTint10,
                  backgroundImage: user.photoUrl?.trim().isNotEmpty == true
                      ? NetworkImage(user.photoUrl!.trim())
                      : null,
                  child: user.photoUrl?.trim().isNotEmpty == true
                      ? null
                      : Text(
                          initial,
                          style: GoogleFonts.plusJakartaSans(
                            fontWeight: FontWeight.w800,
                            color: AppColors.primary,
                          ),
                        ),
                ),
              ],
            ),
            title: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: isDark
                    ? AppColors.textPrimaryDark
                    : AppColors.textPrimaryLight,
              ),
            ),
            subtitle: Text(
              subtitle.isEmpty ? user.email : subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11,
                color: isDark
                    ? AppColors.textSecondaryDark
                    : AppColors.textSecondaryLight,
              ),
            ),
            trailing: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: AppColors.mustGreen,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '$scorePercent%',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ),
            children: [
              const Divider(height: 1),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  minHeight: 6,
                  value: item.score.clamp(0.0, 1.0),
                  backgroundColor: AppColors.primary.withValues(alpha: 0.10),
                  valueColor:
                      const AlwaysStoppedAnimation<Color>(AppColors.primary),
                ),
              ),
              if (item.matchedSkills.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: item.matchedSkills
                      .map((s) =>
                          _MiniSkillPill(label: s, color: AppColors.mustGreen))
                      .toList(growable: false),
                ),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  const Icon(Icons.auto_awesome_rounded,
                      size: 12, color: AppColors.mustGreen),
                  const SizedBox(width: 5),
                  Text(
                    '${item.matchedSkills.length} of $requiredSkillCount skills matched',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: AppColors.mustGreen,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _AnalyticsButton(onPressed: onAnalytics),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: onOpenPortfolio,
                      icon: const Icon(Icons.workspaces_outline, size: 15),
                      label: const Text('Portfolio'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.primary,
                        side: BorderSide(
                            color: AppColors.primary.withValues(alpha: 0.5)),
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        textStyle: GoogleFonts.plusJakartaSans(
                            fontSize: 12, fontWeight: FontWeight.w700),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: onMessage,
                      icon: const Icon(Icons.chat_bubble_outline_rounded,
                          size: 15),
                      label: const Text('Message'),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.mustGreen,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        textStyle: GoogleFonts.plusJakartaSans(
                            fontSize: 12, fontWeight: FontWeight.w700),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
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

// ── Applicant card ────────────────────────────────────────────────────────────

class _ApplicantCard extends StatelessWidget {
  final UserModel user;
  final RecommendedUser? recommendation;
  final VoidCallback onPortfolio;
  final VoidCallback onAnalytics;
  final VoidCallback onMessage;

  const _ApplicantCard({
    required this.user,
    required this.onPortfolio,
    required this.onAnalytics,
    required this.onMessage,
    this.recommendation,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final profile = user.profile;
    final skills = profile?.skills ?? [];
    final hasRec = recommendation != null;
    final fitPct = hasRec ? (recommendation!.score * 100).round() : 0;
    final name = user.displayName?.trim().isNotEmpty == true
        ? user.displayName!.trim()
        : user.email;
    final initial = name.isNotEmpty ? name[0].toUpperCase() : '?';

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1A2235) : Colors.white,
          borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
          border: Border.all(
            color: AppColors.primary.withValues(alpha: isDark ? 0.28 : 0.14),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.15 : 0.04),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            shape: const Border(),
            collapsedShape: const Border(),
            tilePadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            leading: CircleAvatar(
              radius: 22,
              backgroundColor: AppColors.primary,
              backgroundImage: user.photoUrl?.trim().isNotEmpty == true
                  ? NetworkImage(user.photoUrl!.trim())
                  : null,
              child: user.photoUrl?.trim().isNotEmpty == true
                  ? null
                  : Text(
                      initial,
                      style: GoogleFonts.plusJakartaSans(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
            ),
            title: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: isDark
                    ? AppColors.textPrimaryDark
                    : AppColors.textPrimaryLight,
              ),
            ),
            subtitle: Text(
              _studentCourseSubtitle(user),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11,
                color: isDark
                    ? AppColors.textSecondaryDark
                    : AppColors.textSecondaryLight,
              ),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasRec) ...[
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppColors.mustGreen,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      'AI $fitPct%',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                Icon(
                  Icons.expand_more_rounded,
                  size: 20,
                  color: isDark
                      ? AppColors.textSecondaryDark
                      : AppColors.textSecondaryLight,
                ),
              ],
            ),
            children: [
              const Divider(height: 1),
              const SizedBox(height: 12),
              if (skills.isNotEmpty) ...[
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: skills
                      .take(6)
                      .map((s) => _MiniSkillPill(label: s))
                      .toList(growable: false),
                ),
                const SizedBox(height: 10),
              ],
              if (hasRec && recommendation!.matchedSkills.isNotEmpty) ...[
                Row(
                  children: [
                    const Icon(Icons.auto_awesome_rounded,
                        size: 12, color: AppColors.mustGreen),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        'Matched: ${recommendation!.matchedSkills.take(3).join(', ')}',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 11,
                          color: AppColors.mustGreen,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
              if (profile != null && profile.activityStreak > 0) ...[
                Row(
                  children: [
                    Icon(Icons.local_fire_department,
                        size: 13, color: Colors.orange.shade400),
                    const SizedBox(width: 4),
                    Text(
                      '${profile.activityStreak}-day streak',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Colors.orange.shade400,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
              _AnalyticsButton(onPressed: onAnalytics),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: onPortfolio,
                      icon: const Icon(Icons.open_in_new_rounded, size: 15),
                      label: const Text('Portfolio'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.primary,
                        side: BorderSide(
                            color: AppColors.primary.withValues(alpha: 0.5)),
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        textStyle: GoogleFonts.plusJakartaSans(
                            fontSize: 12, fontWeight: FontWeight.w700),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: onMessage,
                      icon: const Icon(Icons.chat_bubble_outline_rounded,
                          size: 15),
                      label: const Text('Message'),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.mustGreen,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        textStyle: GoogleFonts.plusJakartaSans(
                            fontSize: 12, fontWeight: FontWeight.w700),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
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

// ── Empty state ───────────────────────────────────────────────────────────────

class _EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  final List<String> pills;

  const _EmptyState({
    required this.icon,
    required this.title,
    required this.body,
    this.pills = const [],
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 36, color: AppColors.primary),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: isDark
                    ? AppColors.textPrimaryDark
                    : AppColors.textPrimaryLight,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              body,
              textAlign: TextAlign.center,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 13,
                color: isDark
                    ? AppColors.textSecondaryDark
                    : AppColors.textSecondaryLight,
              ),
            ),
            if (pills.isNotEmpty) ...[
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 6,
                runSpacing: 6,
                children: pills
                    .map((s) => _MiniSkillPill(label: s))
                    .toList(growable: false),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ScrollableEmpty extends StatelessWidget {
  final Widget child;
  final Future<void> Function() onRefresh;

  const _ScrollableEmpty({required this.child, required this.onRefresh});

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: onRefresh,
      color: AppColors.primary,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.55,
          child: child,
        ),
      ),
    );
  }
}

// ── Mini skill pill ───────────────────────────────────────────────────────────

class _MiniSkillPill extends StatelessWidget {
  final String label;
  final Color color;

  const _MiniSkillPill({
    required this.label,
    this.color = AppColors.primary,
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

// ── Analytics button ──────────────────────────────────────────────────────────

class _AnalyticsButton extends StatelessWidget {
  final VoidCallback onPressed;

  const _AnalyticsButton({required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.bar_chart_rounded, size: 15),
        label: const Text('View Analytics'),
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.primary,
          side: BorderSide(color: AppColors.primary.withValues(alpha: 0.5)),
          padding: const EdgeInsets.symmetric(vertical: 9),
          textStyle: GoogleFonts.plusJakartaSans(
              fontSize: 12, fontWeight: FontWeight.w700),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
    );
  }
}

// ── Pure helpers ──────────────────────────────────────────────────────────────

String _studentCourseSubtitle(UserModel user) {
  final profile = user.profile;
  final seen = <String>{};
  final parts = <String>[];

  for (final value in [
    profile?.courseName,
    profile?.programName,
    profile?.faculty,
  ]) {
    final text = value?.trim();
    if (text == null || text.isEmpty) continue;
    if (seen.add(text.toLowerCase())) {
      parts.add(text);
    }
  }

  if (parts.isNotEmpty) return parts.join(' - ');
  return user.email;
}

RecommendedUser _rankBySkillsOnly({
  required List<String> opportunitySkills,
  required UserModel student,
}) {
  final candidateSkills = student.profile?.skills ?? const <String>[];
  final candidateTokens = candidateSkills.map(_normalizeSkill).toSet();
  final matched = opportunitySkills
      .where((skill) => candidateTokens.contains(_normalizeSkill(skill)))
      .toList(growable: false);
  final score = opportunitySkills.isEmpty
      ? 0.0
      : (matched.length / opportunitySkills.length).clamp(0.0, 1.0).toDouble();

  return RecommendedUser(
    user: student,
    score: score,
    reasons: matched.isEmpty
        ? const <String>[]
        : const <String>['required_skill_match'],
    matchedSkills: matched,
    scoreBreakdown: {
      'skill_match': score,
      'matched_skill_count': matched.length.toDouble(),
      'required_skill_count': opportunitySkills.length.toDouble(),
    },
    missingFields:
        candidateSkills.isEmpty ? const ['candidate.skills'] : const [],
  );
}

List<String> _skillsForOpportunity(PostModel opportunity) {
  final seen = <String>{};
  final skills = <String>[];

  void add(String value) {
    final clean = value.trim();
    if (clean.isEmpty) return;
    final key = _normalizeSkill(clean);
    if (key.isEmpty || !seen.add(key)) return;
    skills.add(clean);
  }

  for (final skill in opportunity.skillsUsed) {
    add(skill);
  }
  for (final tag in opportunity.tags) {
    add(tag);
  }
  final expertise = opportunity.areaOfExpertise?.trim();
  if (skills.isEmpty && expertise != null && expertise.isNotEmpty) {
    for (final token in expertise.split(RegExp(r'[,;/\n|]+'))) {
      add(token);
    }
  }
  return skills;
}

String _normalizeSkill(String value) {
  return value
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[_-]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ');
}

String _displayName(UserModel user) {
  final cleanName = user.displayName?.trim() ?? '';
  if (cleanName.isNotEmpty) return cleanName;
  final local = user.email.split('@').first.trim();
  if (local.isNotEmpty) return local;
  return user.id.length > 8 ? user.id.substring(0, 8) : user.id;
}
