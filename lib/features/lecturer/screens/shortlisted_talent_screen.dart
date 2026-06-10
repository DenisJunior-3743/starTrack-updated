// lib/features/lecturer/screens/shortlisted_talent_screen.dart
//
// MUST StarTrack — Shortlisted Talent
//
// Shows all the lecturer's active opportunities with their applicants
// ranked by the AI recommender. Grouped into tiers:
//   • Top Match  (score >= 0.65)
//   • Good Match (score >= 0.35)
//   • Other      (score < 0.35)
//
// Data flow:
//   1. Load lecturer's opp posts from PostDao
//   2. For each opp, load applicants from PostJoinDao
//   3. Rank with RecommenderService.rankStudentsForOpportunity()
//   4. Log to RecommendationLogDao (SQLite + Firestore)
//   5. Render tiered cards

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/di/injection_container.dart';
import '../../../core/router/route_names.dart';
import '../../../data/local/dao/post_dao.dart';
import '../../../data/local/dao/post_join_dao.dart';
import '../../../data/local/dao/recommendation_log_dao.dart';
import '../../../data/models/post_model.dart';
import '../../../data/remote/recommender_service.dart';
import '../../auth/bloc/auth_cubit.dart';

// ── Data models ───────────────────────────────────────────────────────────────

class _OppWithRanking {
  final PostModel opportunity;
  final List<RecommendedUser> topMatch;
  final List<RecommendedUser> goodMatch;
  final List<RecommendedUser> other;

  const _OppWithRanking({
    required this.opportunity,
    required this.topMatch,
    required this.goodMatch,
    required this.other,
  });

  int get total => topMatch.length + goodMatch.length + other.length;
}

// ── Screen ────────────────────────────────────────────────────────────────────

class ShortlistedTalentScreen extends StatefulWidget {
  const ShortlistedTalentScreen({super.key});

  @override
  State<ShortlistedTalentScreen> createState() =>
      _ShortlistedTalentScreenState();
}

class _ShortlistedTalentScreenState extends State<ShortlistedTalentScreen> {
  late Future<List<_OppWithRanking>> _future;
  String? _selectedOppId;

  @override
  void initState() {
    super.initState();
    _future = _loadAll();
  }

  Future<List<_OppWithRanking>> _loadAll() async {
    final lecturerId = sl<AuthCubit>().currentUser?.id ?? '';
    if (lecturerId.isEmpty) return [];

    final posts = await sl<PostDao>().getPostsByAuthor(
      lecturerId,
      pageSize: 100,
      includeArchived: false,
    );
    final opps = posts.where((p) => p.type == 'opportunity').toList();
    if (opps.isEmpty) return [];

    final results = <_OppWithRanking>[];
    final logEntries = <RecommendationLogEntry>[];

    for (final opp in opps) {
      final applicants = await sl<PostJoinDao>().getApplicantsForPost(opp.id);
      if (applicants.isEmpty) {
        results.add(_OppWithRanking(
          opportunity: opp,
          topMatch: [],
          goodMatch: [],
          other: [],
        ));
        continue;
      }

      final ranked = sl<RecommenderService>().rankStudentsForOpportunity(
        opportunity: opp,
        candidates: applicants,
      );

      for (final r in ranked) {
        logEntries.add(RecommendationLogEntry(
          userId: lecturerId,
          itemId: r.user.id,
          itemType: 'user',
          algorithm: 'applicant',
          score: r.score,
          reasons: r.reasons,
        ));
      }

      results.add(_OppWithRanking(
        opportunity: opp,
        topMatch: ranked.where((r) => r.score >= 0.65).toList(),
        goodMatch:
            ranked.where((r) => r.score >= 0.35 && r.score < 0.65).toList(),
        other: ranked.where((r) => r.score < 0.35).toList(),
      ));
    }

    if (logEntries.isNotEmpty) {
      sl<RecommendationLogDao>().insertBatch(logEntries).ignore();
    }

    return results;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor:
          isDark ? AppColors.backgroundDark : const Color(0xFFF0F4FF),
      body: FutureBuilder<List<_OppWithRanking>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return _ErrorView(error: snapshot.error.toString());
          }
          final data = snapshot.data ?? [];

          return CustomScrollView(
            slivers: [
              // ── Gradient SliverAppBar ────────────────────────────────────
              SliverAppBar(
                pinned: true,
                expandedHeight: 110,
                backgroundColor: const Color(0xFF072FA8),
                foregroundColor: Colors.white,
                elevation: 0,
                actions: [
                  IconButton(
                    icon: const Icon(Icons.refresh_rounded),
                    tooltip: 'Refresh',
                    onPressed: () => setState(() => _future = _loadAll()),
                  ),
                ],
                flexibleSpace: FlexibleSpaceBar(
                  background: Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color(0xFF072FA8),
                          Color(0xFF1D4ED8),
                          Color(0xFF3B82F6),
                        ],
                      ),
                    ),
                    child: SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'SHORTLISTED TALENT',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: Colors.white60,
                                letterSpacing: 1.4,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'AI-Ranked Applicants',
                              style: GoogleFonts.spaceGrotesk(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                                letterSpacing: -0.3,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              // ── Empty state ──────────────────────────────────────────────
              if (data.isEmpty)
                SliverFillRemaining(
                  child: _EmptyView(isDark: isDark),
                )
              else ...[
                // ── Filter bar ─────────────────────────────────────────────
                SliverToBoxAdapter(
                  child: _OppFilterBar(
                    opportunities: data.map((d) => d.opportunity).toList(),
                    selectedId: _selectedOppId,
                    onSelect: (id) => setState(() => _selectedOppId = id),
                  ),
                ),

                // ── Ranked tiers ───────────────────────────────────────────
                _RankingSliver(
                  data: _selectedOppId == null
                      ? data
                      : data
                          .where((d) => d.opportunity.id == _selectedOppId)
                          .toList(),
                  isDark: isDark,
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

// ── Opportunity filter bar ────────────────────────────────────────────────────

class _OppFilterBar extends StatelessWidget {
  final List<PostModel> opportunities;
  final String? selectedId;
  final ValueChanged<String?> onSelect;

  const _OppFilterBar({
    required this.opportunities,
    required this.selectedId,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        children: [
          _FilterPill(
            label: 'All',
            selected: selectedId == null,
            onTap: () => onSelect(null),
          ),
          ...opportunities.map(
            (o) => _FilterPill(
              label: o.title,
              selected: selectedId == o.id,
              onTap: () => onSelect(o.id),
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.mustGreen
              : AppColors.primary.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected
                ? AppColors.mustGreen
                : AppColors.primary.withValues(alpha: 0.25),
          ),
        ),
        child: Text(
          label,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : AppColors.primary,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}

// ── Ranking sliver ────────────────────────────────────────────────────────────

class _RankingSliver extends StatelessWidget {
  final List<_OppWithRanking> data;
  final bool isDark;

  const _RankingSliver({required this.data, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];

    for (final opp in data) {
      children.add(_OppHeader(opp: opp, isDark: isDark));

      if (opp.topMatch.isNotEmpty) {
        children.add(_TierLabel(
          label: 'Top Match',
          color: AppColors.success,
          icon: Icons.star_rounded,
          count: opp.topMatch.length,
        ));
        for (final rec in opp.topMatch) {
          children
              .add(_ApplicantCard(rec: rec, tier: _Tier.top, isDark: isDark));
        }
      }

      if (opp.goodMatch.isNotEmpty) {
        children.add(_TierLabel(
          label: 'Good Match',
          color: AppColors.primary,
          icon: Icons.check_circle_outline_rounded,
          count: opp.goodMatch.length,
        ));
        for (final rec in opp.goodMatch) {
          children
              .add(_ApplicantCard(rec: rec, tier: _Tier.good, isDark: isDark));
        }
      }

      if (opp.other.isNotEmpty) {
        children
            .add(_CollapsibleOtherSection(items: opp.other, isDark: isDark));
      }

      if (opp.total == 0) {
        children.add(Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 16, 12),
          child: Text(
            'No applicants yet',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 13,
              color: AppColors.textSecondaryLight,
              fontStyle: FontStyle.italic,
            ),
          ),
        ));
      }

      children.add(const SizedBox(height: 8));
    }

    children.add(const SizedBox(height: 32));

    return SliverList(
      delegate: SliverChildBuilderDelegate(
        (_, i) => children[i],
        childCount: children.length,
      ),
    );
  }
}

// ── Opportunity header card ───────────────────────────────────────────────────

class _OppHeader extends StatelessWidget {
  final _OppWithRanking opp;
  final bool isDark;

  const _OppHeader({required this.opp, required this.isDark});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF072FA8), Color(0xFF1D4ED8)],
        ),
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: 0.25),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.campaign_rounded,
                    color: Colors.white, size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  opp.opportunity.title,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.mustGreen,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '${opp.total} applicant${opp.total == 1 ? '' : 's'}',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
          if (opp.total > 0) ...[
            const SizedBox(height: 10),
            _MatchBar(
              topCount: opp.topMatch.length,
              goodCount: opp.goodMatch.length,
              otherCount: opp.other.length,
            ),
          ],
        ],
      ),
    );
  }
}

// ── Visual match bar ──────────────────────────────────────────────────────────

class _MatchBar extends StatelessWidget {
  final int topCount;
  final int goodCount;
  final int otherCount;

  const _MatchBar({
    required this.topCount,
    required this.goodCount,
    required this.otherCount,
  });

  @override
  Widget build(BuildContext context) {
    final total = topCount + goodCount + otherCount;
    if (total == 0) return const SizedBox.shrink();
    return Row(
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: SizedBox(
              height: 6,
              child: Row(
                children: [
                  if (topCount > 0)
                    Flexible(
                      flex: topCount * 100 ~/ total,
                      child: Container(color: AppColors.success),
                    ),
                  if (goodCount > 0)
                    Flexible(
                      flex: goodCount * 100 ~/ total,
                      child: Container(color: AppColors.primary),
                    ),
                  if (otherCount > 0)
                    Flexible(
                      flex: otherCount * 100 ~/ total,
                      child: Container(
                        color: Colors.white.withValues(alpha: 0.25),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Text(
          '${topCount}T · ${goodCount}G · ${otherCount}O',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 10,
            color: Colors.white70,
          ),
        ),
      ],
    );
  }
}

// ── Tier label row ────────────────────────────────────────────────────────────

class _TierLabel extends StatelessWidget {
  final String label;
  final Color color;
  final IconData icon;
  final int count;

  const _TierLabel({
    required this.label,
    required this.color,
    required this.icon,
    required this.count,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 16, 4),
      child: Row(
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '$count',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Collapsible "Other" section ───────────────────────────────────────────────

class _CollapsibleOtherSection extends StatefulWidget {
  final List<RecommendedUser> items;
  final bool isDark;

  const _CollapsibleOtherSection({required this.items, required this.isDark});

  @override
  State<_CollapsibleOtherSection> createState() =>
      _CollapsibleOtherSectionState();
}

class _CollapsibleOtherSectionState extends State<_CollapsibleOtherSection> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GestureDetector(
          onTap: () => setState(() => _expanded = !_expanded),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 16, 4),
            child: Row(
              children: [
                Icon(
                  _expanded
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  size: 14,
                  color: AppColors.textSecondaryLight,
                ),
                const SizedBox(width: 6),
                Text(
                  'Other (${widget.items.length})',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondaryLight,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_expanded)
          ...widget.items.map(
            (r) => _ApplicantCard(
              rec: r,
              tier: _Tier.other,
              isDark: widget.isDark,
            ),
          ),
      ],
    );
  }
}

// ── Applicant card (ExpansionTile) ────────────────────────────────────────────

enum _Tier { top, good, other }

class _ApplicantCard extends StatelessWidget {
  final RecommendedUser rec;
  final _Tier tier;
  final bool isDark;

  const _ApplicantCard({
    required this.rec,
    required this.tier,
    required this.isDark,
  });

  Color get _tierColor => switch (tier) {
        _Tier.top => AppColors.success,
        _Tier.good => AppColors.primary,
        _Tier.other => AppColors.textSecondaryLight,
      };

  @override
  Widget build(BuildContext context) {
    final user = rec.user;
    final profile = user.profile;
    final name = user.displayName?.trim().isNotEmpty == true
        ? user.displayName!.trim()
        : user.email;
    final initials = name.isNotEmpty ? name[0].toUpperCase() : '?';
    final fitPct = (rec.score * 100).round();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Container(
        decoration: BoxDecoration(
          color: isDark ? AppColors.surfaceDark : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: _tierColor.withValues(alpha: isDark ? 0.35 : 0.20),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.15 : 0.04),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: IntrinsicHeight(
            child: Row(
              children: [
                // Tier accent bar
                Container(width: 4, color: _tierColor),
                // ExpansionTile
                Expanded(
                  child: Theme(
                    data: Theme.of(context)
                        .copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      shape: const Border(),
                      collapsedShape: const Border(),
                      tilePadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 4),
                      childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      leading: CircleAvatar(
                        radius: 20,
                        backgroundColor: AppColors.primary,
                        backgroundImage: user.photoUrl != null &&
                                user.photoUrl!.trim().isNotEmpty
                            ? NetworkImage(user.photoUrl!.trim())
                            : null,
                        child: user.photoUrl == null ||
                                user.photoUrl!.trim().isEmpty
                            ? Text(
                                initials,
                                style: GoogleFonts.plusJakartaSans(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13,
                                ),
                              )
                            : null,
                      ),
                      title: Text(
                        name,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: isDark
                              ? AppColors.textPrimaryDark
                              : AppColors.textPrimaryLight,
                        ),
                      ),
                      subtitle: profile?.programName != null ||
                              profile?.faculty != null
                          ? Text(
                              profile?.programName ?? profile?.faculty ?? '',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 11,
                                color: isDark
                                    ? AppColors.textSecondaryDark
                                    : AppColors.textSecondaryLight,
                              ),
                              overflow: TextOverflow.ellipsis,
                            )
                          : null,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 3),
                            decoration: BoxDecoration(
                              color: _tierColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                  color: _tierColor.withValues(alpha: 0.30)),
                            ),
                            child: Text(
                              '$fitPct%',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: _tierColor,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            Icons.expand_more_rounded,
                            size: 18,
                            color: isDark
                                ? AppColors.textSecondaryDark
                                : AppColors.textSecondaryLight,
                          ),
                        ],
                      ),
                      children: [
                        const Divider(height: 1),
                        const SizedBox(height: 10),
                        // Matched skills
                        if (rec.matchedSkills.isNotEmpty) ...[
                          Row(
                            children: [
                              const Icon(Icons.auto_awesome_rounded,
                                  size: 12, color: AppColors.mustGreen),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: rec.matchedSkills
                                      .take(4)
                                      .map(
                                        (s) => Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 7, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: AppColors.mustGreen
                                                .withValues(alpha: 0.10),
                                            borderRadius:
                                                BorderRadius.circular(10),
                                            border: Border.all(
                                                color: AppColors.mustGreen
                                                    .withValues(alpha: 0.25)),
                                          ),
                                          child: Text(
                                            s,
                                            style: GoogleFonts.plusJakartaSans(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w600,
                                              color: AppColors.mustGreenDark,
                                            ),
                                          ),
                                        ),
                                      )
                                      .toList(),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                        ],
                        // Action buttons
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () => context.push(
                                  RouteNames.authorPortfolio
                                      .replaceFirst(':userId', user.id),
                                ),
                                icon: const Icon(Icons.open_in_new_rounded,
                                    size: 14),
                                label: const Text('Portfolio'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppColors.primary,
                                  side: BorderSide(
                                      color: AppColors.primary
                                          .withValues(alpha: 0.55)),
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 8),
                                  textStyle: GoogleFonts.plusJakartaSans(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700),
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10)),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: () => context.push(
                                  '/chat/${user.id}',
                                  extra: {
                                    'peerName': user.displayName ?? user.email,
                                    'peerPhotoUrl': user.photoUrl,
                                    'isPeerLecturer': false,
                                  },
                                ),
                                icon: const Icon(
                                    Icons.chat_bubble_outline_rounded,
                                    size: 14),
                                label: const Text('Message'),
                                style: FilledButton.styleFrom(
                                  backgroundColor: AppColors.mustGreen,
                                  foregroundColor: Colors.white,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 8),
                                  textStyle: GoogleFonts.plusJakartaSans(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700),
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
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Empty / error views ───────────────────────────────────────────────────────

class _EmptyView extends StatelessWidget {
  final bool isDark;
  const _EmptyView({required this.isDark});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.campaign_outlined,
                size: 40,
                color: AppColors.primary.withValues(alpha: 0.45),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'No active opportunities',
              style: GoogleFonts.spaceGrotesk(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: isDark
                    ? AppColors.textPrimaryDark
                    : AppColors.textPrimaryLight,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Post an opportunity to see ranked applicants here.',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 13,
                color: AppColors.textSecondaryLight,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  final String error;
  const _ErrorView({required this.error});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48, color: Colors.grey),
            const SizedBox(height: 12),
            Text(error, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}
