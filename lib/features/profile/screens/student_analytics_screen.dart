import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_dimensions.dart';
import '../../../core/di/injection_container.dart';
import '../../../data/local/dao/activity_log_dao.dart';
import '../../../data/local/dao/lecturer_student_rating_dao.dart';
import '../../../data/local/dao/post_dao.dart';
import '../../../data/local/dao/student_rank_snapshot_dao.dart';
import '../../../data/local/dao/user_dao.dart';
import '../../../data/models/post_model.dart';
import '../../../data/models/user_model.dart';
import '../../../data/remote/recommender_service.dart';
import '../../auth/bloc/auth_cubit.dart';

class StudentAnalyticsScreen extends StatefulWidget {
  final String? userId;

  const StudentAnalyticsScreen({
    super.key,
    this.userId,
  });

  @override
  State<StudentAnalyticsScreen> createState() => _StudentAnalyticsScreenState();
}

class _StudentAnalyticsScreenState extends State<StudentAnalyticsScreen> {
  late Future<_StudentAnalyticsData> _future;
  _AnalyticsRange _range = _AnalyticsRange.month;
  DateTimeRange? _customRange;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_StudentAnalyticsData> _load() async {
    final window = _selectedWindow();
    final authUser = sl<AuthCubit>().currentUser;
    if (authUser == null || authUser.id.trim().isEmpty) {
      return _StudentAnalyticsData.empty();
    }

    final targetUserId = widget.userId?.trim().isNotEmpty == true
        ? widget.userId!.trim()
        : authUser.id;
    final user = await sl<UserDao>().getUserById(targetUserId);
    if (user == null || user.profile == null) {
      return _StudentAnalyticsData.empty();
    }
    final posts = await sl<PostDao>().getPostsByAuthor(
      user.id,
      pageSize: 100,
      includeArchived: true,
    );
    final activityRows = await sl<ActivityLogDao>().getUserDailyActionSeries(
      userId: user.id,
      days: window.days,
    );
    final topActions = await sl<ActivityLogDao>().getUserTopActions(
      userId: user.id,
      days: window.days,
      limit: 5,
    );
    final lecturerRatings =
        await sl<LecturerStudentRatingDao>().getAverageRatingScoreByStudent();
    final recommender = sl<RecommenderService>();

    final projectedTrend = _buildRankTrend(
      user: user,
      posts: posts,
      activityRows: activityRows,
      lecturerRating: lecturerRatings[user.id],
      recommender: recommender,
      start: window.start,
      end: window.end,
      timeRange: window.timeRange,
    );
    final todayPoint = projectedTrend.isEmpty ? null : projectedTrend.last;
    if (todayPoint != null) {
      final snapshotDayEnd = DateTime(
        todayPoint.date.year,
        todayPoint.date.month,
        todayPoint.date.day,
        23,
        59,
        59,
      );
      final todayScore = _rankScoreFor(
        user: user,
        posts: posts,
        lecturerRating: lecturerRatings[user.id],
        recommender: recommender,
        dayEnd: snapshotDayEnd,
        activityStreak: user.profile?.activityStreak ?? 0,
      );
      await sl<StudentRankSnapshotDao>().upsertSnapshot(
        userId: user.id,
        day: todayPoint.date,
        points: todayPoint.points,
        score: todayScore.score,
        timeRange: window.timeRange.name,
        breakdown: todayScore.breakdown,
      );
    }
    final snapshots = await sl<StudentRankSnapshotDao>().getSnapshots(
      userId: user.id,
      start: window.start,
      end: window.end,
      timeRange: window.timeRange.name,
    );
    final trend = _mergeStoredSnapshots(projectedTrend, snapshots);

    final activeDays = activityRows.where((row) {
      final total = row['totalActions'] as int? ?? 0;
      return total > 0;
    }).length;

    final totalViews = posts.fold<int>(0, (sum, post) => sum + post.viewCount);
    final totalLikes = posts.fold<int>(0, (sum, post) => sum + post.likeCount);
    final totalComments =
        posts.fold<int>(0, (sum, post) => sum + post.commentCount);
    final totalShares =
        posts.fold<int>(0, (sum, post) => sum + post.shareCount);
    final current = trend.isEmpty ? 0 : trend.last.points;
    final previous =
        trend.length < 8 ? current : trend[trend.length - 8].points;

    return _StudentAnalyticsData(
      user: user,
      rankTrend: trend,
      posts: posts,
      topActions: topActions,
      activeDays: activeDays,
      totalViews: totalViews,
      totalLikes: totalLikes,
      totalComments: totalComments,
      totalShares: totalShares,
      currentPoints: current,
      weeklyChange: current - previous,
      rangeLabel: window.label,
      hasStoredHistory: snapshots.isNotEmpty,
    );
  }

  Future<void> _refresh() async {
    setState(() => _future = _load());
    await _future;
  }

  _TrendWindow _selectedWindow() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (_range == _AnalyticsRange.custom && _customRange != null) {
      final start = _dateOnly(_customRange!.start);
      final end = _dateOnly(_customRange!.end);
      return _TrendWindow(
        start: start,
        end: end,
        label: '${_shortDate(start)} - ${_shortDate(end)}',
        timeRange: end.difference(start).inDays > 90
            ? GlobalStudentRankTimeRange.term
            : GlobalStudentRankTimeRange.sprint,
      );
    }

    final days = switch (_range) {
      _AnalyticsRange.week => 7,
      _AnalyticsRange.month => 30,
      _AnalyticsRange.semester => 120,
      _AnalyticsRange.custom => 30,
    };
    return _TrendWindow(
      start: today.subtract(Duration(days: days - 1)),
      end: today,
      label: switch (_range) {
        _AnalyticsRange.week => 'Week',
        _AnalyticsRange.month => 'Month',
        _AnalyticsRange.semester => 'Semester',
        _AnalyticsRange.custom => 'Custom',
      },
      timeRange: _range == _AnalyticsRange.semester
          ? GlobalStudentRankTimeRange.term
          : GlobalStudentRankTimeRange.sprint,
    );
  }

  void _setRange(_AnalyticsRange range) {
    setState(() {
      _range = range;
      _future = _load();
    });
  }

  Future<void> _pickCustomRange() async {
    final now = DateTime.now();
    final initial = _customRange ??
        DateTimeRange(
          start: now.subtract(const Duration(days: 29)),
          end: now,
        );
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 2),
      lastDate: now,
      initialDateRange: initial,
      builder: (context, child) {
        if (child == null) return const SizedBox.shrink();
        final width = MediaQuery.sizeOf(context).width;
        final isCompact = width < 420;
        return Align(
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: isCompact ? 0.96 : 1,
            child: Padding(
              padding: EdgeInsets.only(right: isCompact ? 22 : 12),
              child: child,
            ),
          ),
        );
      },
    );
    if (picked == null || !mounted) return;
    setState(() {
      _range = _AnalyticsRange.custom;
      _customRange = picked;
      _future = _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor:
          isDark ? AppColors.backgroundDark : const Color(0xFFF0F4FF),
      appBar: AppBar(
        title: Text(
          'Analytics',
          style: GoogleFonts.spaceGrotesk(
            fontWeight: FontWeight.w800,
            fontSize: 18,
          ),
        ),
        elevation: 0,
        backgroundColor: isDark ? AppColors.surfaceDark : Colors.white,
        foregroundColor:
            isDark ? AppColors.textPrimaryDark : AppColors.textPrimaryLight,
        surfaceTintColor: Colors.transparent,
      ),
      body: FutureBuilder<_StudentAnalyticsData>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          final data = snapshot.data ?? _StudentAnalyticsData.empty();
          if (!data.hasUser) {
            return const _EmptyState();
          }

          return RefreshIndicator(
            onRefresh: _refresh,
            color: AppColors.primary,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 110),
              children: [
                _RankTrendHeader(data: data),
                const SizedBox(height: 14),
                _RangeSelector(
                  selected: _range,
                  customLabel: _customRange == null
                      ? 'Custom'
                      : '${_shortDate(_customRange!.start)} – ${_shortDate(_customRange!.end)}',
                  onSelected: _setRange,
                  onCustom: _pickCustomRange,
                ),
                const SizedBox(height: 14),
                _RankLineCard(data: data),
                const SizedBox(height: 16),
                _AnalyticsTabs(data: data),
              ],
            ),
          );
        },
      ),
    );
  }
}

// ── Hero header ───────────────────────────────────────────────────────────────

class _RankTrendHeader extends StatelessWidget {
  final _StudentAnalyticsData data;

  const _RankTrendHeader({required this.data});

  @override
  Widget build(BuildContext context) {
    final user = data.user!;
    final name = _displayName(user);
    final change = data.weeklyChange;
    final isPositive = change >= 0;
    final initial = name.isNotEmpty ? name[0].toUpperCase() : '?';
    final faculty = user.profile?.faculty?.trim();
    final program = user.profile?.programName?.trim();
    final subtitle = [
      if (program != null && program.isNotEmpty) program,
      if (faculty != null && faculty.isNotEmpty) faculty,
    ].join(' · ');

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0C1835), Color(0xFF1B3A8A)],
        ),
        borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0C1835).withValues(alpha: 0.30),
            blurRadius: 16,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: Colors.white.withValues(alpha: 0.15),
                backgroundImage: user.photoUrl?.trim().isNotEmpty == true
                    ? NetworkImage(user.photoUrl!.trim())
                    : null,
                child: user.photoUrl?.trim().isNotEmpty == true
                    ? null
                    : Text(
                        initial,
                        style: GoogleFonts.spaceGrotesk(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.spaceGrotesk(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2,
                      ),
                    ),
                    if (subtitle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.plusJakartaSans(
                          color: Colors.white.withValues(alpha: 0.55),
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: _HeaderPill(
                  label: 'Current points',
                  value: '${data.currentPoints}',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _HeaderPill(
                  label: '7-day change',
                  value: '${isPositive ? '+' : ''}$change',
                  accentColor:
                      isPositive ? AppColors.mustGreen : AppColors.danger,
                  icon: isPositive
                      ? Icons.trending_up_rounded
                      : Icons.trending_down_rounded,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── Range selector ────────────────────────────────────────────────────────────

class _RangeSelector extends StatelessWidget {
  final _AnalyticsRange selected;
  final String customLabel;
  final ValueChanged<_AnalyticsRange> onSelected;
  final VoidCallback onCustom;

  const _RangeSelector({
    required this.selected,
    required this.customLabel,
    required this.onSelected,
    required this.onCustom,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _RangeChip(
            label: 'Week',
            selected: selected == _AnalyticsRange.week,
            onTap: () => onSelected(_AnalyticsRange.week),
          ),
          _RangeChip(
            label: 'Month',
            selected: selected == _AnalyticsRange.month,
            onTap: () => onSelected(_AnalyticsRange.month),
          ),
          _RangeChip(
            label: 'Semester',
            selected: selected == _AnalyticsRange.semester,
            onTap: () => onSelected(_AnalyticsRange.semester),
          ),
          _RangeChip(
            label: customLabel,
            selected: selected == _AnalyticsRange.custom,
            onTap: onCustom,
            icon: Icons.date_range_rounded,
          ),
        ],
      ),
    );
  }
}

class _RangeChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  const _RangeChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: selected
            ? AppColors.primary
            : (isDark ? AppColors.surfaceDark : Colors.white),
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: selected ? AppColors.primary : AppColors.border(context),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(
                    icon,
                    size: 13,
                    color: selected ? Colors.white : AppColors.primary,
                  ),
                  const SizedBox(width: 5),
                ],
                Text(
                  label,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : AppColors.primary,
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

// ── Chart card ────────────────────────────────────────────────────────────────

class _RankLineCard extends StatelessWidget {
  final _StudentAnalyticsData data;

  const _RankLineCard({required this.data});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final points = data.rankTrend;
    final first = points.isEmpty ? 0 : points.first.points;
    final last = points.isEmpty ? 0 : points.last.points;
    final isUp = last >= first;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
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
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${data.rangeLabel} trend',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: isDark
                            ? AppColors.textPrimaryDark
                            : AppColors.textPrimaryLight,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Rank points over time',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 11,
                        color: isDark
                            ? AppColors.textSecondaryDark
                            : AppColors.textSecondaryLight,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: (isUp ? AppColors.mustGreen : AppColors.danger)
                      .withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isUp
                          ? Icons.trending_up_rounded
                          : Icons.trending_down_rounded,
                      size: 14,
                      color: isUp ? AppColors.mustGreen : AppColors.danger,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '$first → $last pts',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: isUp ? AppColors.mustGreen : AppColors.danger,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (points.isEmpty)
            SizedBox(
              height: 160,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.show_chart_rounded,
                      size: 36,
                      color: AppColors.primary.withValues(alpha: 0.3),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'No data for this range yet',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13,
                        color: isDark
                            ? AppColors.textSecondaryDark
                            : AppColors.textSecondaryLight,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            SizedBox(
              height: 210,
              width: double.infinity,
              child: CustomPaint(
                painter: _RankLinePainter(
                  points: points,
                  lineColor: AppColors.primary,
                  gridColor: AppColors.border(context),
                  textColor: isDark
                      ? AppColors.textSecondaryDark
                      : AppColors.textSecondaryLight,
                  isDark: isDark,
                ),
              ),
            ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                data.hasStoredHistory
                    ? Icons.history_rounded
                    : Icons.auto_graph_rounded,
                size: 12,
                color: isDark
                    ? AppColors.textSecondaryDark
                    : AppColors.textSecondaryLight,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  data.hasStoredHistory
                      ? 'Snapshots recorded daily. Missing days projected from the rank formula.'
                      : 'Projected from the rank formula — today\'s snapshot has now been saved.',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 10,
                    height: 1.45,
                    color: isDark
                        ? AppColors.textSecondaryDark
                        : AppColors.textSecondaryLight,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── Line chart painter ────────────────────────────────────────────────────────

class _RankLinePainter extends CustomPainter {
  final List<_RankPoint> points;
  final Color lineColor;
  final Color gridColor;
  final Color textColor;
  final bool isDark;

  const _RankLinePainter({
    required this.points,
    required this.lineColor,
    required this.gridColor,
    required this.textColor,
    this.isDark = false,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty || size.width <= 0 || size.height <= 0) return;

    const double leftPad = 44.0;
    const double rightPad = 14.0;
    const double topPad = 22.0;
    const double bottomPad = 30.0;
    final chart = Rect.fromLTWH(
      leftPad,
      topPad,
      size.width - leftPad - rightPad,
      size.height - topPad - bottomPad,
    );

    final allPts = points.map((p) => p.points).toList();
    final minPts = allPts.reduce(math.min);
    final maxPts = allPts.reduce(math.max);
    final range = math.max(1, maxPts - minPts);
    final yMin = math.max(0, minPts - (range * 0.18).round());
    final yMax = maxPts + (range * 0.18).round() + 1;
    final yRange = math.max(1, yMax - yMin);

    final tp = TextPainter(textDirection: TextDirection.ltr);

    // ── Horizontal dashed grid lines + y-axis labels ──────────────────────
    final gridPaint = Paint()
      ..color = gridColor.withValues(alpha: 0.55)
      ..strokeWidth = 0.7;

    for (var i = 0; i <= 4; i++) {
      final y = chart.top + (chart.height * i / 4);
      _dashed(canvas, Offset(chart.left, y), Offset(chart.right, y), gridPaint);
      final labelVal = (yMax - (yRange * i / 4)).round().toString();
      tp.text = TextSpan(
        text: labelVal,
        style: TextStyle(
          color: textColor,
          fontSize: 8.5,
          fontWeight: FontWeight.w600,
        ),
      );
      tp.layout();
      tp.paint(canvas, Offset(math.max(0, chart.left - tp.width - 5), y - 5.5));
    }

    // ── X-axis baseline ───────────────────────────────────────────────────
    canvas.drawLine(
      Offset(chart.left, chart.bottom),
      Offset(chart.right, chart.bottom),
      Paint()
        ..color = gridColor.withValues(alpha: 0.7)
        ..strokeWidth = 0.9,
    );

    // ── Map data to canvas coordinates ────────────────────────────────────
    Offset mapPt(int i, _RankPoint p) {
      final x = points.length == 1
          ? chart.center.dx
          : chart.left + chart.width * i / (points.length - 1);
      final norm = (p.points - yMin) / yRange;
      return Offset(x, chart.bottom - chart.height * norm.clamp(0.0, 1.0));
    }

    final mapped = [
      for (var i = 0; i < points.length; i++) mapPt(i, points[i])
    ];

    // ── Smooth bezier path ────────────────────────────────────────────────
    final linePath = Path()..moveTo(mapped.first.dx, mapped.first.dy);
    for (var i = 1; i < mapped.length; i++) {
      final p = mapped[i - 1];
      final c = mapped[i];
      final cx = (p.dx + c.dx) / 2;
      linePath.cubicTo(cx, p.dy, cx, c.dy, c.dx, c.dy);
    }

    // ── Gradient area fill ────────────────────────────────────────────────
    final fillPath = Path.from(linePath)
      ..lineTo(mapped.last.dx, chart.bottom)
      ..lineTo(mapped.first.dx, chart.bottom)
      ..close();

    final areaShader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        lineColor.withValues(alpha: isDark ? 0.22 : 0.14),
        lineColor.withValues(alpha: 0.0),
      ],
    ).createShader(
        Rect.fromLTWH(chart.left, chart.top, chart.width, chart.height));

    canvas.drawPath(fillPath, Paint()..shader = areaShader);

    // ── Gradient line (fades in left→right) ──────────────────────────────
    final lineShader = LinearGradient(
      colors: [lineColor.withValues(alpha: 0.45), lineColor],
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
    ).createShader(
        Rect.fromLTWH(chart.left, chart.top, chart.width, chart.height));

    canvas.drawPath(
      linePath,
      Paint()
        ..shader = lineShader
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke,
    );

    // ── Regular dots at first point and every 7th ─────────────────────────
    for (var i = 0; i < mapped.length - 1; i++) {
      if (i == 0 || i % 7 == 0) {
        _dot(canvas, mapped[i], lineColor, 2.8, 1.4);
      }
    }

    // ── "Today" dot — emphasized last point ──────────────────────────────
    if (mapped.isNotEmpty) {
      final last = mapped.last;
      canvas.drawCircle(
        last,
        10,
        Paint()..color = lineColor.withValues(alpha: 0.12),
      );
      _dot(canvas, last, lineColor, 5.0, 2.0);

      // Value label pill above last dot
      final labelText = '${points.last.points}';
      tp.text = TextSpan(
        text: labelText,
        style: TextStyle(
          color: lineColor,
          fontSize: 10,
          fontWeight: FontWeight.w800,
        ),
      );
      tp.layout();
      final lx =
          (last.dx - tp.width / 2).clamp(chart.left, chart.right - tp.width);
      final ly = last.dy - 22;
      final pillRRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(lx - 5, ly - 2, tp.width + 10, tp.height + 4),
        const Radius.circular(6),
      );
      canvas.drawRRect(
          pillRRect, Paint()..color = lineColor.withValues(alpha: 0.10));
      tp.paint(canvas, Offset(lx, ly));
    }

    // ── Date labels at bottom ──────────────────────────────────────────────
    final indices =
        points.length == 1 ? [0] : [0, points.length ~/ 2, points.length - 1];
    for (final idx in indices) {
      final p = points[idx];
      final x = mapped[idx].dx;
      tp.text = TextSpan(
        text: '${p.date.day}/${p.date.month}',
        style: TextStyle(
          color: textColor,
          fontSize: 9,
          fontWeight: FontWeight.w600,
        ),
      );
      tp.layout();
      tp.paint(
        canvas,
        Offset(
          (x - tp.width / 2).clamp(chart.left, chart.right - tp.width),
          chart.bottom + 8,
        ),
      );
    }
  }

  void _dot(Canvas canvas, Offset c, Color color, double r, double sw) {
    canvas.drawCircle(c, r, Paint()..color = color);
    canvas.drawCircle(
      c,
      r + sw,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = sw,
    );
  }

  void _dashed(Canvas canvas, Offset a, Offset b, Paint paint) {
    final dx = b.dx - a.dx;
    final dy = b.dy - a.dy;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len == 0) return;
    const dash = 3.0;
    const gap = 4.5;
    final nx = dx / len;
    final ny = dy / len;
    var pos = 0.0;
    while (pos < len) {
      final end = math.min(pos + dash, len);
      canvas.drawLine(
        Offset(a.dx + nx * pos, a.dy + ny * pos),
        Offset(a.dx + nx * end, a.dy + ny * end),
        paint,
      );
      pos += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _RankLinePainter old) =>
      old.points != points ||
      old.lineColor != lineColor ||
      old.gridColor != gridColor ||
      old.isDark != isDark;
}

// ── Analytics tabs ────────────────────────────────────────────────────────────

class _AnalyticsTabs extends StatelessWidget {
  final _StudentAnalyticsData data;

  const _AnalyticsTabs({required this.data});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DefaultTabController(
      length: 3,
      child: Container(
        decoration: BoxDecoration(
          color: isDark ? AppColors.surfaceDark : Colors.white,
          borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
          border: Border.all(color: AppColors.border(context)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.14 : 0.04),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          children: [
            ClipRRect(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(AppDimensions.radiusLg),
              ),
              child: TabBar(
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
                indicatorSize: TabBarIndicatorSize.label,
                dividerColor: AppColors.border(context),
                tabs: const [
                  Tab(text: 'Streak'),
                  Tab(text: 'Projects'),
                  Tab(text: 'Engagement'),
                ],
              ),
            ),
            SizedBox(
              height: 228,
              child: TabBarView(
                children: [
                  _StreakTab(data: data),
                  _ProjectsTab(data: data),
                  _EngagementTab(data: data),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Tab content ───────────────────────────────────────────────────────────────

class _StreakTab extends StatelessWidget {
  final _StudentAnalyticsData data;

  const _StreakTab({required this.data});

  @override
  Widget build(BuildContext context) {
    final streak = data.user?.profile?.activityStreak ?? 0;
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _SmallMetric(
                  icon: Icons.local_fire_department_rounded,
                  label: 'Current streak',
                  value: '$streak days',
                  color: const Color(0xFFF97316),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _SmallMetric(
                  icon: Icons.calendar_month_rounded,
                  label: 'Active days',
                  value: '${data.activeDays}',
                  color: AppColors.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _ActionSummary(actions: data.topActions),
        ],
      ),
    );
  }
}

class _ProjectsTab extends StatelessWidget {
  final _StudentAnalyticsData data;

  const _ProjectsTab({required this.data});

  @override
  Widget build(BuildContext context) {
    final topPosts = data.posts.toList()
      ..sort((a, b) => _postImpact(b).compareTo(_postImpact(a)));

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _SmallMetric(
                  icon: Icons.rocket_launch_rounded,
                  label: 'Uploaded',
                  value: '${data.posts.length}',
                  color: AppColors.primary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _SmallMetric(
                  icon: Icons.visibility_outlined,
                  label: 'Total views',
                  value: '${data.totalViews}',
                  color: const Color(0xFF7C3AED),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (topPosts.isEmpty)
            const _SoftEmpty(
                text: 'Upload projects to build a visible impact score.')
          else
            for (final post in topPosts.take(3)) _ProjectRow(post: post),
        ],
      ),
    );
  }
}

class _EngagementTab extends StatelessWidget {
  final _StudentAnalyticsData data;

  const _EngagementTab({required this.data});

  @override
  Widget build(BuildContext context) {
    final followers = data.user?.profile?.totalFollowers ?? 0;
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _SmallMetric(
                  icon: Icons.thumb_up_alt_outlined,
                  label: 'Likes',
                  value: '${data.totalLikes}',
                  color: AppColors.mustGreen,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _SmallMetric(
                  icon: Icons.group_outlined,
                  label: 'Followers',
                  value: '$followers',
                  color: const Color(0xFFEA580C),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _SmallMetric(
                  icon: Icons.chat_bubble_outline_rounded,
                  label: 'Comments',
                  value: '${data.totalComments}',
                  color: const Color(0xFF0891B2),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _SmallMetric(
                  icon: Icons.ios_share_rounded,
                  label: 'Shares',
                  value: '${data.totalShares}',
                  color: const Color(0xFF9333EA),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── Shared primitives ─────────────────────────────────────────────────────────

class _HeaderPill extends StatelessWidget {
  final String label;
  final String value;
  final Color? accentColor;
  final IconData? icon;

  const _HeaderPill({
    required this.label,
    required this.value,
    this.accentColor,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final accent = accentColor ?? Colors.white;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 14, color: accent),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.spaceGrotesk(
                    color: accent,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    height: 1.0,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.plusJakartaSans(
              color: Colors.white.withValues(alpha: 0.55),
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _SmallMetric extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color color;

  const _SmallMetric({
    required this.icon,
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
      decoration: BoxDecoration(
        color: isDark ? AppColors.backgroundDark : const Color(0xFFF8FAFF),
        borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
        border: Border.all(
          color: color.withValues(alpha: isDark ? 0.28 : 0.18),
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 14, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.spaceGrotesk(
                    color: isDark
                        ? AppColors.textPrimaryDark
                        : AppColors.textPrimaryLight,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    height: 1.0,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    color: isDark
                        ? AppColors.textSecondaryDark
                        : AppColors.textSecondaryLight,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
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

class _ActionSummary extends StatelessWidget {
  final List<Map<String, dynamic>> actions;

  const _ActionSummary({required this.actions});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (actions.isEmpty) {
      return const _SoftEmpty(text: 'Use the app daily to build a streak.');
    }

    final max = actions.fold<int>(
      1,
      (v, row) => math.max(v, row['total'] as int? ?? 0),
    );

    return Column(
      children: [
        for (final row in actions.take(3))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Expanded(
                  flex: 3,
                  child: Text(
                    _actionLabel(row['action']?.toString() ?? ''),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: isDark
                          ? AppColors.textPrimaryDark
                          : AppColors.textPrimaryLight,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 5,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: ((row['total'] as int? ?? 0) / max)
                          .clamp(0.0, 1.0)
                          .toDouble(),
                      minHeight: 7,
                      backgroundColor:
                          AppColors.primary.withValues(alpha: 0.10),
                      valueColor: const AlwaysStoppedAnimation<Color>(
                          AppColors.primary),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '${row['total'] ?? 0}',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _ProjectRow extends StatelessWidget {
  final PostModel post;

  const _ProjectRow({required this.post});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final impact = _postImpact(post);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 28,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              post.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: isDark
                    ? AppColors.textPrimaryDark
                    : AppColors.textPrimaryLight,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              '$impact pts',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: AppColors.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SoftEmpty extends StatelessWidget {
  final String text;

  const _SoftEmpty({required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
        border: Border.all(
          color: AppColors.primary.withValues(alpha: 0.12),
        ),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: AppColors.primary.withValues(alpha: 0.7),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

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
              child: Icon(
                Icons.analytics_outlined,
                size: 36,
                color: AppColors.primary.withValues(alpha: 0.5),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Sign in to view analytics',
              style: GoogleFonts.spaceGrotesk(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: isDark
                    ? AppColors.textPrimaryDark
                    : AppColors.textPrimaryLight,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Data models ───────────────────────────────────────────────────────────────

class _StudentAnalyticsData {
  final UserModel? user;
  final List<_RankPoint> rankTrend;
  final List<PostModel> posts;
  final List<Map<String, dynamic>> topActions;
  final int activeDays;
  final int totalViews;
  final int totalLikes;
  final int totalComments;
  final int totalShares;
  final int currentPoints;
  final int weeklyChange;
  final String rangeLabel;
  final bool hasStoredHistory;

  const _StudentAnalyticsData({
    required this.user,
    required this.rankTrend,
    required this.posts,
    required this.topActions,
    required this.activeDays,
    required this.totalViews,
    required this.totalLikes,
    required this.totalComments,
    required this.totalShares,
    required this.currentPoints,
    required this.weeklyChange,
    required this.rangeLabel,
    required this.hasStoredHistory,
  });

  bool get hasUser => user != null;

  factory _StudentAnalyticsData.empty() {
    return const _StudentAnalyticsData(
      user: null,
      rankTrend: [],
      posts: [],
      topActions: [],
      activeDays: 0,
      totalViews: 0,
      totalLikes: 0,
      totalComments: 0,
      totalShares: 0,
      currentPoints: 0,
      weeklyChange: 0,
      rangeLabel: 'Month',
      hasStoredHistory: false,
    );
  }
}

enum _AnalyticsRange { week, month, semester, custom }

class _TrendWindow {
  final DateTime start;
  final DateTime end;
  final String label;
  final GlobalStudentRankTimeRange timeRange;

  const _TrendWindow({
    required this.start,
    required this.end,
    required this.label,
    required this.timeRange,
  });

  int get days => end.difference(start).inDays + 1;
}

class _RankPoint {
  final DateTime date;
  final int points;

  const _RankPoint({required this.date, required this.points});
}

// ── Pure computation helpers ──────────────────────────────────────────────────

List<_RankPoint> _buildRankTrend({
  required UserModel user,
  required List<PostModel> posts,
  required List<Map<String, dynamic>> activityRows,
  required double? lecturerRating,
  required RecommenderService recommender,
  required DateTime start,
  required DateTime end,
  required GlobalStudentRankTimeRange timeRange,
}) {
  final profile = user.profile;
  if (profile == null) return const [];

  final activeDays = {
    for (final row in activityRows)
      if ((row['totalActions'] as int? ?? 0) > 0) row['day']?.toString() ?? '',
  };
  final safeStart = _dateOnly(start);
  final safeEnd = _dateOnly(end);
  final days = math.max(1, safeEnd.difference(safeStart).inDays + 1);
  var runningActiveDays = 0;

  return List.generate(days, (index) {
    final day = safeStart.add(Duration(days: index));
    final dayEnd = DateTime(day.year, day.month, day.day, 23, 59, 59);
    final dayKey =
        '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

    if (activeDays.contains(dayKey)) runningActiveDays++;

    final visiblePosts = posts
        .where((post) =>
            post.type == 'project' &&
            !post.isArchived &&
            !post.createdAt.isAfter(dayEnd))
        .toList(growable: false);

    final projectedUser = user.copyWith(
      updatedAt: dayEnd,
      profile: profile.copyWith(
        totalPosts: visiblePosts.length,
        activityStreak: math.min(runningActiveDays, profile.activityStreak),
      ),
    );
    final score = recommender.computeGlobalStudentRankScore(
      student: projectedUser,
      projects: visiblePosts,
      followerCount: profile.totalFollowers,
      lecturerStudentRating: lecturerRating,
    );
    final points = recommender.computeGlobalStudentRankPoints(
      score: score.score,
      updatedAt: dayEnd,
      timeRange: timeRange,
    );
    return _RankPoint(date: day, points: points);
  });
}

GlobalStudentRankScore _rankScoreFor({
  required UserModel user,
  required List<PostModel> posts,
  required double? lecturerRating,
  required RecommenderService recommender,
  required DateTime dayEnd,
  required int activityStreak,
}) {
  final profile = user.profile;
  if (profile == null) {
    return const GlobalStudentRankScore(
      score: 0,
      breakdown: {},
      projectCount: 0,
      projectTitles: [],
    );
  }
  final visiblePosts = posts
      .where((post) =>
          post.type == 'project' &&
          !post.isArchived &&
          !post.createdAt.isAfter(dayEnd))
      .toList(growable: false);
  return recommender.computeGlobalStudentRankScore(
    student: user.copyWith(
      updatedAt: dayEnd,
      profile: profile.copyWith(
        totalPosts: visiblePosts.length,
        activityStreak: activityStreak,
      ),
    ),
    projects: visiblePosts,
    followerCount: profile.totalFollowers,
    lecturerStudentRating: lecturerRating,
  );
}

List<_RankPoint> _mergeStoredSnapshots(
  List<_RankPoint> projected,
  List<Map<String, dynamic>> snapshots,
) {
  if (projected.isEmpty || snapshots.isEmpty) return projected;
  final pointsByDay = <String, int>{
    for (final row in snapshots)
      row['day']?.toString() ?? '': row['points'] as int? ?? 0,
  }..remove('');

  return projected.map((point) {
    final stored = pointsByDay[_dayKey(point.date)];
    return stored == null
        ? point
        : _RankPoint(date: point.date, points: stored);
  }).toList(growable: false);
}

DateTime _dateOnly(DateTime date) => DateTime(date.year, date.month, date.day);

String _dayKey(DateTime day) {
  return '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';
}

String _shortDate(DateTime date) {
  return '${date.day}/${date.month}/${date.year.toString().substring(2)}';
}

String _displayName(UserModel user) {
  final name = user.displayName?.trim();
  if (name != null && name.isNotEmpty) return name;
  return user.email.split('@').first;
}

String _actionLabel(String action) {
  return switch (action) {
    'view_post' => 'Viewed posts',
    'like_post' => 'Liked posts',
    'comment_post' => 'Comments',
    'reply_comment' => 'Replies',
    'share_post' => 'Shares',
    'join_opportunity' => 'Opportunities',
    'rate_post' => 'Ratings',
    _ when action.startsWith('search_') => 'Searches',
    _ => action
        .replaceAll('_', ' ')
        .split(' ')
        .where((part) => part.isNotEmpty)
        .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
        .join(' '),
  };
}

int _postImpact(PostModel post) {
  return post.likeCount +
      (post.commentCount * 2) +
      (post.shareCount * 3) +
      (post.viewCount * 0.12).round();
}
