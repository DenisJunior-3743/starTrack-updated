import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_dimensions.dart';
import '../../../core/di/injection_container.dart';
import '../../../core/router/route_names.dart';
import '../../../data/local/dao/lecturer_student_rating_dao.dart';
import '../../../data/models/user_model.dart';
import '../../auth/bloc/auth_cubit.dart';
import '../bloc/lecturer_cubit.dart';

const _rankGreen = AppColors.mustGreen;

class LecturerRankingScreen extends StatefulWidget {
  const LecturerRankingScreen({super.key});

  @override
  State<LecturerRankingScreen> createState() => _LecturerRankingScreenState();
}

class _LecturerRankingScreenState extends State<LecturerRankingScreen> {
  final _searchCtrl = TextEditingController();

  String? get _lecturerId => sl<AuthCubit>().currentUser?.id;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadRankings());
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _loadRankings() {
    final lecturerId = _lecturerId;
    if (lecturerId == null || lecturerId.isEmpty) return;
    context.read<LecturerCubit>().loadRanking(
          lecturerId: lecturerId,
          query: _searchCtrl.text.trim(),
        );
  }

  void _openPortfolio(UserModel user) {
    context.push(RouteNames.authorPortfolio.replaceFirst(':userId', user.id));
  }

  void _openAnalytics(UserModel user) {
    context.push(
      '${RouteNames.studentAnalytics}?userId=${Uri.encodeComponent(user.id)}',
    );
  }

  Future<void> _editRank(LecturerRatedStudent item) async {
    final lecturerId = _lecturerId;
    if (lecturerId == null || lecturerId.isEmpty) return;
    var stars = item.rating.stars;
    var saving = false;
    var noteText = item.rating.note ?? '';
    final name = item.student.displayName?.trim().isNotEmpty == true
        ? item.student.displayName!.trim()
        : item.student.email;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).brightness == Brightness.dark
          ? AppColors.surfaceDark
          : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final isDark = Theme.of(ctx).brightness == Brightness.dark;
            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  18,
                  16,
                  18,
                  MediaQuery.of(ctx).viewInsets.bottom + 18,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 42,
                        height: 4,
                        decoration: BoxDecoration(
                          color:
                              AppColors.textHintLight.withValues(alpha: 0.35),
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Edit Student Rank',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: isDark
                            ? AppColors.textPrimaryDark
                            : AppColors.textPrimaryLight,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      name,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13,
                        color: isDark
                            ? AppColors.textSecondaryDark
                            : AppColors.textSecondaryLight,
                      ),
                    ),
                    const SizedBox(height: 16),
                    // Stars — disabled while saving
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: List.generate(5, (index) {
                        final value = index + 1;
                        final filled = value <= stars;
                        return IconButton(
                          tooltip: '$value star${value == 1 ? '' : 's'}',
                          onPressed: saving
                              ? null
                              : () => setSheetState(() => stars = value),
                          icon: Icon(
                            filled
                                ? Icons.star_rounded
                                : Icons.star_border_rounded,
                            color: filled
                                ? AppColors.warning
                                : AppColors.borderLight,
                            size: 36,
                          ),
                        );
                      }),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      initialValue: noteText,
                      enabled: !saving,
                      maxLines: 3,
                      onChanged: (value) => noteText = value,
                      decoration: InputDecoration(
                        hintText: 'Optional follow-up note',
                        border: OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(AppDimensions.radiusMd),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: (saving || stars == 0)
                            ? null
                            : () async {
                                setSheetState(() => saving = true);
                                // Capture messenger before any async gap.
                                final messenger = ScaffoldMessenger.of(context);
                                final cubit = context.read<LecturerCubit>();
                                try {
                                  await cubit.rateStudent(
                                    lecturerId: lecturerId,
                                    studentId: item.student.id,
                                    stars: stars,
                                    note: noteText,
                                  );
                                  if (!ctx.mounted) return;
                                  Navigator.pop(ctx);
                                  messenger
                                    ..hideCurrentSnackBar()
                                    ..showSnackBar(SnackBar(
                                      content: Text(
                                        '$name rated $stars star${stars == 1 ? '' : 's'} — ranking updated.',
                                      ),
                                      backgroundColor: _rankGreen,
                                      behavior: SnackBarBehavior.floating,
                                      duration: const Duration(seconds: 3),
                                    ));
                                } catch (_) {
                                  if (!ctx.mounted) return;
                                  setSheetState(() => saving = false);
                                  messenger
                                    ..hideCurrentSnackBar()
                                    ..showSnackBar(const SnackBar(
                                      content: Text(
                                          'Failed to save rank. Try again.'),
                                      behavior: SnackBarBehavior.floating,
                                    ));
                                }
                              },
                        icon: saving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.star_rounded),
                        label: Text(saving ? 'Saving…' : 'Update Rank'),
                        style: FilledButton.styleFrom(
                          backgroundColor: _rankGreen,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          textStyle: GoogleFonts.plusJakartaSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius:
                                BorderRadius.circular(AppDimensions.radiusMd),
                          ),
                        ),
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

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor:
          isDark ? AppColors.backgroundDark : const Color(0xFFF0F4FF),
      appBar: AppBar(
        backgroundColor: isDark ? AppColors.surfaceDark : Colors.white,
        foregroundColor:
            isDark ? AppColors.textPrimaryDark : AppColors.textPrimaryLight,
        elevation: 0,
        title: Text(
          'My Student Rankings',
          style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w800),
        ),
      ),
      body: Stack(
        children: [
          const Positioned(
            top: -90,
            right: -70,
            child: _GlowBlob(size: 230, color: Color(0x332563EB)),
          ),
          const Positioned(
            bottom: -110,
            left: -85,
            child: _GlowBlob(size: 260, color: Color(0x221152D4)),
          ),
          RefreshIndicator(
            onRefresh: () async => _loadRankings(),
            child: BlocBuilder<LecturerCubit, LecturerState>(
              builder: (context, state) {
                final loading = state is LecturerLoading;
                final items = state is StudentRankingLoaded
                    ? state.ratedStudents
                    : const <LecturerRatedStudent>[];
                return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 88),
                  children: [
                    _SummaryPanel(items: items, loading: loading),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _searchCtrl,
                      onSubmitted: (_) => _loadRankings(),
                      decoration: InputDecoration(
                        hintText: 'Search ranked students…',
                        hintStyle: GoogleFonts.plusJakartaSans(
                          fontSize: 13,
                          color: isDark
                              ? AppColors.textSecondaryDark
                              : AppColors.textSecondaryLight,
                        ),
                        prefixIcon: Icon(Icons.search_rounded,
                            color: AppColors.primary.withValues(alpha: 0.7)),
                        suffixIcon: IconButton(
                          tooltip: 'Search',
                          icon: const Icon(Icons.arrow_forward_rounded,
                              color: AppColors.primary),
                          onPressed: _loadRankings,
                        ),
                        filled: true,
                        fillColor:
                            isDark ? AppColors.surfaceDark : Colors.white,
                        enabledBorder: OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(AppDimensions.radiusMd),
                          borderSide: BorderSide(
                            color: AppColors.primary.withValues(alpha: 0.22),
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(AppDimensions.radiusMd),
                          borderSide: const BorderSide(
                            color: AppColors.primary,
                            width: 1.5,
                          ),
                        ),
                        border: OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(AppDimensions.radiusMd),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (state is LecturerError)
                      _EmptyState(
                        icon: Icons.error_outline_rounded,
                        title: 'Could not load rankings',
                        subtitle: state.message,
                      )
                    else if (loading)
                      const Padding(
                        padding: EdgeInsets.only(top: 48),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (items.isEmpty)
                      const _EmptyState(
                        icon: Icons.star_border_rounded,
                        title: 'No ranked students yet',
                        subtitle:
                            'Use Search Students to rank learners by excellence.',
                      )
                    else
                      ...items.map(
                        (item) => _RankedStudentCard(
                          item: item,
                          onPortfolio: () => _openPortfolio(item.student),
                          onAnalytics: () => _openAnalytics(item.student),
                          onEdit: () => _editRank(item),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SummaryPanel extends StatelessWidget {
  final List<LecturerRatedStudent> items;
  final bool loading;

  const _SummaryPanel({
    required this.items,
    required this.loading,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final avg = items.isEmpty
        ? 0.0
        : items.map((item) => item.rating.stars).reduce((a, b) => a + b) /
            items.length;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1E3A8A), Color(0xFF3B82F6)],
        ),
        borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: isDark ? 0.24 : 0.20),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'FOLLOW-UP LIST',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: Colors.white70,
                    letterSpacing: 1.2,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  loading
                      ? 'Loading rankings'
                      : '${items.length} students ranked',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.star_rounded,
                        color: AppColors.warning, size: 18),
                    const SizedBox(width: 4),
                    Text(
                      'Average ${avg.toStringAsFixed(1)} / 5',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Icon(Icons.assignment_ind_rounded,
                color: Colors.white, size: 30),
          ),
        ],
      ),
    );
  }
}

class _RankedStudentCard extends StatelessWidget {
  final LecturerRatedStudent item;
  final VoidCallback onPortfolio;
  final VoidCallback onAnalytics;
  final VoidCallback onEdit;

  const _RankedStudentCard({
    required this.item,
    required this.onPortfolio,
    required this.onAnalytics,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final user = item.student;
    final profile = user.profile;
    final name = user.displayName?.trim().isNotEmpty == true
        ? user.displayName!.trim()
        : user.email;
    final hasNote = item.rating.note?.trim().isNotEmpty == true;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        decoration: BoxDecoration(
          color: isDark ? AppColors.surfaceDark : Colors.white,
          borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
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
              backgroundImage:
                  user.photoUrl != null && user.photoUrl!.trim().isNotEmpty
                      ? NetworkImage(user.photoUrl!.trim())
                      : null,
              backgroundColor: AppColors.primary,
              child: user.photoUrl == null || user.photoUrl!.trim().isEmpty
                  ? Text(
                      name.characters.first.toUpperCase(),
                      style: GoogleFonts.plusJakartaSans(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                      ),
                    )
                  : null,
            ),
            title: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: isDark
                    ? AppColors.textPrimaryDark
                    : AppColors.textPrimaryLight,
              ),
            ),
            subtitle: Text(
              profile?.programName ?? profile?.faculty ?? 'Student',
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
                _Stars(stars: item.rating.stars),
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
              const SizedBox(height: 12),
              // Note
              if (hasNote) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                        color: AppColors.primary.withValues(alpha: 0.14)),
                  ),
                  child: Text(
                    item.rating.note!.trim(),
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12,
                      color: isDark
                          ? AppColors.textSecondaryDark
                          : AppColors.textSecondaryLight,
                      height: 1.4,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: onAnalytics,
                  icon: const Icon(Icons.bar_chart_rounded, size: 15),
                  label: const Text('View Analytics'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.primary,
                    side: BorderSide(
                        color: AppColors.primary.withValues(alpha: 0.5)),
                    padding: const EdgeInsets.symmetric(vertical: 9),
                    textStyle: GoogleFonts.plusJakartaSans(
                        fontSize: 12, fontWeight: FontWeight.w700),
                    shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(AppDimensions.radiusMd),
                    ),
                  ),
                ),
              ),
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
                            color: AppColors.primary.withValues(alpha: 0.55)),
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        textStyle: GoogleFonts.plusJakartaSans(
                            fontSize: 12, fontWeight: FontWeight.w700),
                        shape: RoundedRectangleBorder(
                          borderRadius:
                              BorderRadius.circular(AppDimensions.radiusMd),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: onEdit,
                      icon: const Icon(Icons.edit_rounded, size: 15),
                      label: const Text('Edit Rank'),
                      style: FilledButton.styleFrom(
                        backgroundColor: _rankGreen,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        textStyle: GoogleFonts.plusJakartaSans(
                            fontSize: 12, fontWeight: FontWeight.w700),
                        shape: RoundedRectangleBorder(
                          borderRadius:
                              BorderRadius.circular(AppDimensions.radiusMd),
                        ),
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

class _Stars extends StatelessWidget {
  final int stars;

  const _Stars({required this.stars});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(
        5,
        (index) => Icon(
          index < stars ? Icons.star_rounded : Icons.star_border_rounded,
          color: index < stars ? AppColors.warning : AppColors.borderLight,
          size: 16,
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  const _EmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(top: 54),
      child: Column(
        children: [
          Icon(
            icon,
            size: 54,
            color: AppColors.textHintLight.withValues(alpha: 0.55),
          ),
          const SizedBox(height: 12),
          Text(
            title,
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
            subtitle,
            textAlign: TextAlign.center,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              color: isDark
                  ? AppColors.textSecondaryDark
                  : AppColors.textSecondaryLight,
            ),
          ),
        ],
      ),
    );
  }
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
