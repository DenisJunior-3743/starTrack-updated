import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_dimensions.dart';
import '../../../core/di/injection_container.dart';
import '../../../core/router/route_names.dart';
import '../../../data/local/dao/post_dao.dart';
import '../../../data/local/dao/user_dao.dart';
import '../../../data/models/post_model.dart';
import '../../../data/remote/firestore_service.dart';
import '../../../data/remote/recommender_service.dart';
import '../../auth/bloc/auth_cubit.dart';

class OpportunityRecommendationsScreen extends StatefulWidget {
  const OpportunityRecommendationsScreen({super.key});

  @override
  State<OpportunityRecommendationsScreen> createState() =>
      _OpportunityRecommendationsScreenState();
}

class _OpportunityRecommendationsScreenState
    extends State<OpportunityRecommendationsScreen> {
  bool _loading = true;
  String? _error;
  List<_OpportunityFit> _items = const <_OpportunityFit>[];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final authUser = sl<AuthCubit>().currentUser;
    final currentUserId = authUser?.id;
    if (currentUserId == null || currentUserId.isEmpty) {
      if (!mounted) return;
      setState(() {
        _items = const <_OpportunityFit>[];
        _loading = false;
      });
      return;
    }

    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    try {
      final userDao = sl<UserDao>();
      final currentUser = await userDao.getUserById(currentUserId) ?? authUser;
      if (currentUser == null) {
        if (!mounted) return;
        setState(() {
          _items = const <_OpportunityFit>[];
          _loading = false;
        });
        return;
      }
      if (!currentUser.isStudent || currentUser.profile == null) {
        if (!mounted) return;
        setState(() {
          _items = const <_OpportunityFit>[];
          _loading = false;
        });
        return;
      }

      final opportunities = await _loadOpportunities(currentUserId);
      final recommender = sl<RecommenderService>();
      final ranked = <_OpportunityFit>[];

      for (final opportunity in opportunities) {
        final matches = recommender.rankStudentsForOpportunity(
          opportunity: opportunity,
          candidates: [currentUser],
        );
        if (matches.isEmpty) continue;
        final match = matches.first;

        final qualification = (match.scoreBreakdown['opportunity_fit'] ?? 0.0)
            .clamp(0.0, 1.0)
            .toDouble();
        final overall = match.score.clamp(0.0, 1.0).toDouble();
        if (qualification < 0.25 && overall < 0.36) continue;

        ranked.add(
          _OpportunityFit(
            opportunity: opportunity,
            recommendation: match,
            qualification: qualification,
            requirements: _requirementsFor(opportunity),
          ),
        );
      }

      ranked.sort((a, b) {
        final qualificationCompare = b.qualification.compareTo(a.qualification);
        if (qualificationCompare != 0) return qualificationCompare;
        final scoreCompare =
            b.recommendation.score.compareTo(a.recommendation.score);
        if (scoreCompare != 0) return scoreCompare;
        return b.opportunity.createdAt.compareTo(a.opportunity.createdAt);
      });

      if (!mounted) return;
      setState(() {
        _items = ranked;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load recommended opportunities right now.';
        _loading = false;
      });
    }
  }

  Future<List<PostModel>> _loadOpportunities(String currentUserId) async {
    final postDao = sl<PostDao>();
    final byId = <String, PostModel>{};

    try {
      final local = await postDao.getFeedPage(
        pageSize: 120,
        filterType: 'opportunity',
        currentUserId: currentUserId,
      );
      for (final post in local) {
        byId[post.id] = post;
      }
    } catch (_) {}

    try {
      final remote = await sl<FirestoreService>().getRecentPosts(limit: 240);
      for (final post in remote
          .where((post) => post.type.trim().toLowerCase() == 'opportunity')) {
        byId[post.id] = post;
      }
    } catch (_) {}

    final now = DateTime.now();
    return byId.values
        .where((post) =>
            post.type.trim().toLowerCase() == 'opportunity' &&
            post.authorId != currentUserId &&
            !post.isArchived &&
            (post.opportunityDeadline == null ||
                post.opportunityDeadline!.isAfter(now)))
        .toList(growable: false);
  }

  List<String> _requirementsFor(PostModel opportunity) {
    final values = <String>{
      ...opportunity.skillsUsed,
      ...opportunity.tags,
      if ((opportunity.areaOfExpertise ?? '').trim().isNotEmpty)
        ...opportunity.areaOfExpertise!.split(RegExp(r'[,;|]')),
    };
    return values
        .map(_readableSkill)
        .where((item) => item.isNotEmpty)
        .take(8)
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 44, 16, 96),
        children: [
          const Icon(Icons.work_off_outlined,
              size: 62, color: AppColors.danger),
          const SizedBox(height: 14),
          Text(
            _error!,
            textAlign: TextAlign.center,
            style: GoogleFonts.plusJakartaSans(
              fontWeight: FontWeight.w700,
              fontSize: 15,
            ),
          ),
        ],
      );
    }

    return RefreshIndicator(
      color: AppColors.success,
      onRefresh: _load,
      child: _items.isEmpty
          ? ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 42, 16, 96),
              children: [
                const Icon(
                  Icons.work_outline_rounded,
                  size: 64,
                  color: AppColors.success,
                ),
                const SizedBox(height: 16),
                Text(
                  'No opportunity matches yet',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'When an active opportunity matches your skills and faculty profile, it will appear here.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13,
                    color: AppColors.textSecondaryLight,
                    height: 1.45,
                  ),
                ),
              ],
            )
          : ListView.builder(
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
              itemCount: _items.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return _OpportunityFitSummary(count: _items.length);
                }
                return _OpportunityFitCard(item: _items[index - 1]);
              },
            ),
    );
  }
}

class _OpportunityFit {
  const _OpportunityFit({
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

class _OpportunityFitSummary extends StatelessWidget {
  const _OpportunityFitSummary({required this.count});

  final int count;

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
            child: const Icon(Icons.auto_awesome_rounded, color: Colors.white),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$count opportunity ${count == 1 ? 'match' : 'matches'}',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Ranked by how closely your profile fits each requirement.',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    color: Colors.white.withValues(alpha: 0.86),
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

class _OpportunityFitCard extends StatelessWidget {
  const _OpportunityFitCard({required this.item});

  final _OpportunityFit item;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final opportunity = item.opportunity;
    final match = item.recommendation;
    final qualificationPercent = (item.qualification * 100).round();
    final overallPercent = (match.score * 100).round();
    final matchedSkills = match.matchedSkills
        .map(_readableSkill)
        .where((item) => item.isNotEmpty)
        .take(5)
        .toList(growable: false);

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.07)
            : Colors.white.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : AppColors.borderLight,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.20 : 0.05),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: AppColors.success.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
                ),
                child: const Icon(Icons.work_outline_rounded,
                    color: AppColors.success),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      opportunity.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: isDark
                            ? AppColors.textPrimaryDark
                            : AppColors.textPrimaryLight,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      opportunity.authorName ?? 'MUST StarTrack opportunity',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        color: isDark
                            ? AppColors.textSecondaryDark
                            : AppColors.textSecondaryLight,
                      ),
                    ),
                  ],
                ),
              ),
              _FitPill(percent: qualificationPercent),
            ],
          ),
          if ((opportunity.description ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              opportunity.description!.trim(),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12,
                height: 1.45,
                color: isDark
                    ? AppColors.textSecondaryDark
                    : AppColors.textSecondaryLight,
              ),
            ),
          ],
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: item.qualification,
              minHeight: 9,
              color: AppColors.success,
              backgroundColor: AppColors.success.withValues(alpha: 0.13),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                '$qualificationPercent% qualification fit',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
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
                  color: isDark
                      ? AppColors.textSecondaryDark
                      : AppColors.textSecondaryLight,
                ),
              ),
            ],
          ),
          if (item.requirements.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              'Requirements',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: isDark
                    ? AppColors.textPrimaryDark
                    : AppColors.textPrimaryLight,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: item.requirements
                  .map(
                    (skill) => _SmallChip(
                      label: skill,
                      highlighted: matchedSkills.any((matched) =>
                          matched.toLowerCase() == skill.toLowerCase()),
                    ),
                  )
                  .toList(growable: false),
            ),
          ],
          if (matchedSkills.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Matched: ${matchedSkills.join(', ')}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppColors.success,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (opportunity.faculties.isNotEmpty)
                      _MetaText(
                        icon: Icons.domain_rounded,
                        text: opportunity.faculties.take(2).join(', '),
                      ),
                    if (opportunity.opportunityDeadline != null)
                      _MetaText(
                        icon: Icons.event_rounded,
                        text: _deadlineLabel(opportunity.opportunityDeadline!),
                      ),
                  ],
                ),
              ),
              TextButton.icon(
                onPressed: () => context.push(
                  RouteNames.projectDetail
                      .replaceFirst(':postId', opportunity.id),
                ),
                icon: const Icon(Icons.arrow_forward_rounded, size: 17),
                label: const Text('View'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FitPill extends StatelessWidget {
  const _FitPill({required this.percent});

  final int percent;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.success.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppDimensions.radiusFull),
      ),
      child: Text(
        '$percent%',
        style: GoogleFonts.plusJakartaSans(
          fontSize: 12,
          fontWeight: FontWeight.w900,
          color: AppColors.success,
        ),
      ),
    );
  }
}

class _SmallChip extends StatelessWidget {
  const _SmallChip({
    required this.label,
    required this.highlighted,
  });

  final String label;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: highlighted
            ? AppColors.success.withValues(alpha: 0.14)
            : AppColors.primary.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(AppDimensions.radiusFull),
        border: Border.all(
          color: highlighted
              ? AppColors.success.withValues(alpha: 0.26)
              : AppColors.primary.withValues(alpha: 0.10),
        ),
      ),
      child: Text(
        label,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: highlighted ? AppColors.success : AppColors.primary,
        ),
      ),
    );
  }
}

class _MetaText extends StatelessWidget {
  const _MetaText({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: AppColors.textSecondaryLight),
        const SizedBox(width: 4),
        Text(
          text,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: AppColors.textSecondaryLight,
          ),
        ),
      ],
    );
  }
}

String _readableSkill(String value) {
  return value
      .trim()
      .replaceAll(RegExp(r'[_-]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ');
}

String _deadlineLabel(DateTime deadline) {
  final now = DateTime.now();
  final days = deadline.difference(now).inDays;
  if (days < 0) return 'Expired';
  if (days == 0) return 'Due today';
  if (days == 1) return '1 day left';
  return '$days days left';
}
