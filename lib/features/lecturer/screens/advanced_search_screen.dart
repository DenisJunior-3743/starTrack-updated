// lib/features/lecturer/screens/advanced_search_screen.dart
//
// MUST StarTrack — Advanced Student Search (Lecturer)
//
// Multi-filter search: query text, faculty, course, specific skill.
// Results show student cards with profile links.

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_dimensions.dart';
import '../../../core/di/injection_container.dart';
import '../../../core/router/route_names.dart';
import '../../../data/local/dao/course_dao.dart';
import '../../../data/local/dao/faculty_dao.dart';
import '../../../data/local/dao/lecturer_student_rating_dao.dart';
import '../../../data/models/course_model.dart';
import '../../../data/models/faculty_model.dart';
import '../../../data/models/user_model.dart';
import '../../auth/bloc/auth_cubit.dart';
import '../bloc/lecturer_cubit.dart';

const _lecturerButtonGreen = AppColors.mustGreen;
const _lecturerBlueSoft = Color(0xFF60A5FA);
const _lecturerBlueDeep = Color(0xFF1D4ED8);
const _lecturerBlueGlow = Color(0xFF2563EB);

String _displaySkillLabel(String value) => value.replaceAll('_', ' ');

class AdvancedSearchScreen extends StatefulWidget {
  const AdvancedSearchScreen({super.key});

  @override
  State<AdvancedSearchScreen> createState() => _AdvancedSearchScreenState();
}

class _AdvancedSearchScreenState extends State<AdvancedSearchScreen> {
  final _queryCtrl = TextEditingController();
  final _facultyDao = sl<FacultyDao>();
  final _courseDao = sl<CourseDao>();

  String? _selectedFacultyId;
  String? _selectedCourseId;
  String? _selectedSkill;
  bool _hasSearched = false;

  List<FacultyModel> _faculties = const [];
  List<CourseModel> _courses = const [];

  @override
  void initState() {
    super.initState();
    _loadFaculties();
    _loadInitialStudents();
  }

  void _loadInitialStudents() {
    _hasSearched = true;
    context.read<LecturerCubit>().searchStudents(query: '');
  }

  Future<void> _loadFaculties() async {
    try {
      final faculties = await _facultyDao.getAllFaculties(activeOnly: true);
      if (!mounted) return;
      setState(() {
        _faculties = faculties;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to load faculties: $e')),
      );
    }
  }

  Future<void> _loadCoursesForFaculty(String facultyId) async {
    try {
      final courses =
          await _courseDao.getCoursesByFaculty(facultyId, activeOnly: true);
      if (!mounted) return;
      setState(() {
        _courses = courses;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to load courses: $e')),
      );
    }
  }

  FacultyModel? get _selectedFaculty {
    for (final faculty in _faculties) {
      if (faculty.id == _selectedFacultyId) {
        return faculty;
      }
    }
    return null;
  }

  CourseModel? get _selectedCourse {
    for (final course in _courses) {
      if (course.id == _selectedCourseId) {
        return course;
      }
    }
    return null;
  }

  void _doSearch() {
    final query = _queryCtrl.text.trim();
    setState(() => _hasSearched = true);

    context.read<LecturerCubit>().searchStudents(
          query: query,
          faculty: _selectedFaculty?.name,
          course: _selectedCourse?.name,
          skill: _selectedSkill,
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

  Future<void> _showRankSheet(UserModel user) async {
    final lecturer = sl<AuthCubit>().currentUser;
    if (lecturer == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please sign in again to rank students.')),
      );
      return;
    }

    final existing = await sl<LecturerStudentRatingDao>().getRating(
      lecturerId: lecturer.id,
      studentId: user.id,
    );
    if (!mounted) return;

    var stars = existing?.stars ?? 0;
    var noteText = existing?.note ?? '';
    final name = user.displayName?.trim().isNotEmpty == true
        ? user.displayName!.trim()
        : user.email;
    var saving = false;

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
                      'Rank Student Excellence',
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
                    Center(
                      child: Text(
                        stars == 0
                            ? 'Select 1 to 5 stars'
                            : '$stars star${stars == 1 ? '' : 's'} selected',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isDark
                              ? AppColors.textSecondaryDark
                              : AppColors.textSecondaryLight,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      initialValue: noteText,
                      enabled: !saving,
                      maxLines: 3,
                      onChanged: (value) => noteText = value,
                      decoration: InputDecoration(
                        hintText: 'Optional note for your follow-up list',
                        border: OutlineInputBorder(
                          borderRadius:
                              BorderRadius.circular(AppDimensions.radiusMd),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: (saving || stars == 0)
                            ? null
                            : () async {
                                setSheetState(() => saving = true);
                                // Capture before any async gap.
                                final messenger = ScaffoldMessenger.of(context);
                                final cubit = context.read<LecturerCubit>();
                                try {
                                  await cubit.rateStudent(
                                    lecturerId: lecturer.id,
                                    studentId: user.id,
                                    stars: stars,
                                    note: noteText,
                                  );
                                  if (!mounted || !ctx.mounted) return;
                                  Navigator.pop(ctx);
                                  messenger
                                    ..hideCurrentSnackBar()
                                    ..showSnackBar(SnackBar(
                                      content: Text(
                                        '$name rated $stars star${stars == 1 ? '' : 's'} — ranking updated.',
                                      ),
                                      backgroundColor: _lecturerButtonGreen,
                                      behavior: SnackBarBehavior.floating,
                                      duration: const Duration(seconds: 3),
                                    ));
                                } catch (_) {
                                  if (!mounted || !ctx.mounted) return;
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
                        label: Text(saving
                            ? 'Saving…'
                            : existing == null
                                ? 'Save Rank'
                                : 'Update Rank'),
                        style: FilledButton.styleFrom(
                          backgroundColor: _lecturerButtonGreen,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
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

  String _sortKeyForStudent(UserModel user) {
    final display = user.displayName?.trim() ?? '';
    if (display.isNotEmpty) return display.toLowerCase();
    return user.email.trim().toLowerCase();
  }

  List<UserModel> _sortedStudents(List<UserModel> results) {
    final sorted = List<UserModel>.from(results);
    sorted.sort((a, b) {
      final byName = _sortKeyForStudent(a).compareTo(_sortKeyForStudent(b));
      if (byName != 0) return byName;
      return a.email.toLowerCase().compareTo(b.email.toLowerCase());
    });
    return sorted;
  }

  String _buildResultMeta(List<UserModel> results) {
    final faculties = <String>{};
    final programs = <String>{};

    for (final user in results) {
      final faculty = user.profile?.faculty?.trim();
      if (faculty != null && faculty.isNotEmpty) {
        faculties.add(faculty);
      }

      final program = user.profile?.programName?.trim();
      if (program != null && program.isNotEmpty) {
        programs.add(program);
      }
    }

    return '${results.length} students • ${faculties.length} faculties • ${programs.length} programs';
  }

  @override
  void dispose() {
    _queryCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor:
          isDark ? AppColors.backgroundDark : const Color(0xFFEAF0FF),
      appBar: AppBar(
        backgroundColor: isDark ? AppColors.surfaceDark : Colors.white,
        foregroundColor:
            isDark ? AppColors.textPrimaryDark : AppColors.textPrimaryLight,
        elevation: 0,
        title: Text(
          'Rank Students',
          style: GoogleFonts.plusJakartaSans(
            fontWeight: FontWeight.w800,
            letterSpacing: 0.2,
          ),
        ),
      ),
      body: Column(
        children: [
          Container(
            color: isDark ? AppColors.surfaceDark : Colors.white,
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            child: Column(
              children: [
                TextField(
                  controller: _queryCtrl,
                  onSubmitted: (_) => _doSearch(),
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Search by name or skill...',
                    hintStyle: GoogleFonts.plusJakartaSans(
                      fontSize: 14,
                      color: isDark
                          ? AppColors.textSecondaryDark
                          : AppColors.textSecondaryLight,
                    ),
                    prefixIcon: Icon(Icons.search,
                        size: 20,
                        color: AppColors.primary.withValues(alpha: 0.7)),
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.tune,
                          size: 20, color: AppColors.primary),
                      onPressed: () => _showFilterSheet(context),
                    ),
                    filled: true,
                    fillColor: isDark ? AppColors.surfaceDark : Colors.white,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 14),
                    enabledBorder: OutlineInputBorder(
                      borderRadius:
                          BorderRadius.circular(AppDimensions.radiusMd),
                      borderSide: BorderSide(
                          color: AppColors.primary.withValues(alpha: 0.22)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius:
                          BorderRadius.circular(AppDimensions.radiusMd),
                      borderSide: const BorderSide(
                          color: AppColors.primary, width: 1.5),
                    ),
                    border: OutlineInputBorder(
                      borderRadius:
                          BorderRadius.circular(AppDimensions.radiusMd),
                    ),
                  ),
                ),
                if (_selectedFaculty != null ||
                    _selectedCourse != null ||
                    _selectedSkill != null) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (_selectedFaculty != null)
                        InputChip(
                          backgroundColor:
                              AppColors.primary.withValues(alpha: 0.08),
                          side: BorderSide(
                              color: AppColors.primary.withValues(alpha: 0.30)),
                          label: Text(
                            _selectedFaculty!.name,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          onDeleted: () {
                            setState(() {
                              _selectedFacultyId = null;
                              _selectedCourseId = null;
                              _courses = const [];
                            });
                            if (_hasSearched) _doSearch();
                          },
                          visualDensity: VisualDensity.compact,
                        ),
                      if (_selectedCourse != null)
                        InputChip(
                          backgroundColor:
                              AppColors.primary.withValues(alpha: 0.08),
                          side: BorderSide(
                              color: AppColors.primary.withValues(alpha: 0.30)),
                          label: Text(
                            _selectedCourse!.name,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          onDeleted: () {
                            setState(() => _selectedCourseId = null);
                            if (_hasSearched) _doSearch();
                          },
                          visualDensity: VisualDensity.compact,
                        ),
                      if (_selectedSkill != null)
                        InputChip(
                          backgroundColor:
                              AppColors.primary.withValues(alpha: 0.08),
                          side: BorderSide(
                              color: AppColors.primary.withValues(alpha: 0.30)),
                          label: Text(
                            _selectedSkill!,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          onDeleted: () {
                            setState(() => _selectedSkill = null);
                            if (_hasSearched) _doSearch();
                          },
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: BlocBuilder<LecturerCubit, LecturerState>(
              builder: (context, state) {
                if (state is LecturerLoading) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (state is LecturerError) {
                  return Center(child: Text(state.message));
                }
                if (state is StudentSearchLoaded) {
                  final sortedResults = _sortedStudents(state.results);

                  if (state.results.isEmpty) {
                    return Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.person_search_outlined,
                            size: 56,
                            color: AppColors.textSecondaryLight
                                .withValues(alpha: 0.5),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'No students found',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 14,
                              color: AppColors.textSecondaryLight,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Try adjusting your filters',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              color: AppColors.textHintLight,
                            ),
                          ),
                        ],
                      ),
                    );
                  }

                  return Column(
                    children: [
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                        decoration: BoxDecoration(
                          color: isDark ? AppColors.surfaceDark : Colors.white,
                          border: Border(
                            bottom: BorderSide(
                              color: AppColors.primary.withValues(alpha: 0.14),
                            ),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.analytics_outlined,
                              size: 14,
                              color: AppColors.primary,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                _buildResultMeta(sortedResults),
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: isDark
                                      ? AppColors.textSecondaryDark
                                      : AppColors.textSecondaryLight,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: ListView.builder(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          itemCount: sortedResults.length,
                          itemBuilder: (context, index) {
                            return _SearchResultCard(
                              user: sortedResults[index],
                              onViewPortfolio: () =>
                                  _openPortfolio(sortedResults[index]),
                              onAnalytics: () =>
                                  _openAnalytics(sortedResults[index]),
                              onRank: () =>
                                  _showRankSheet(sortedResults[index]),
                            );
                          },
                        ),
                      ),
                    ],
                  );
                }

                if (!_hasSearched) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.school_outlined,
                          size: 56,
                          color: AppColors.textSecondaryLight
                              .withValues(alpha: 0.5),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Find talented students',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondaryLight,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Search by name, skill, faculty, or course',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12,
                            color: AppColors.textHintLight,
                          ),
                        ),
                      ],
                    ),
                  );
                }

                return const SizedBox.shrink();
              },
            ),
          ),
        ],
      ),
    );
  }

  void _showFilterSheet(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final skillCtrl = TextEditingController(text: _selectedSkill ?? '');

    String? tempFacultyId = _selectedFacultyId;
    String? tempCourseId = _selectedCourseId;
    List<CourseModel> tempCourses = List<CourseModel>.from(_courses);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                20,
                16,
                MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Filters',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: isDark
                          ? AppColors.textPrimaryDark
                          : AppColors.textPrimaryLight,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Faculty',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    initialValue: tempFacultyId,
                    isExpanded: true,
                    hint: Text(
                      'All faculties',
                      style: GoogleFonts.plusJakartaSans(fontSize: 13),
                    ),
                    items: [
                      DropdownMenuItem<String>(
                        value: null,
                        child: Text(
                          'All faculties',
                          style: GoogleFonts.plusJakartaSans(fontSize: 13),
                        ),
                      ),
                      ..._faculties.map(
                        (f) => DropdownMenuItem<String>(
                          value: f.id,
                          child: Text(
                            f.name,
                            style: GoogleFonts.plusJakartaSans(fontSize: 13),
                          ),
                        ),
                      ),
                    ],
                    onChanged: (v) async {
                      setSheetState(() {
                        tempFacultyId = v;
                        tempCourseId = null;
                        tempCourses = const [];
                      });

                      if (v != null) {
                        final courses = await _courseDao.getCoursesByFaculty(v,
                            activeOnly: true);
                        setSheetState(() {
                          tempCourses = courses;
                        });
                      }
                    },
                    decoration: InputDecoration(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      border: OutlineInputBorder(
                        borderRadius:
                            BorderRadius.circular(AppDimensions.radiusMd),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Course',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    initialValue: tempCourseId,
                    isExpanded: true,
                    hint: Text(
                      tempFacultyId == null
                          ? 'Select faculty first'
                          : 'All courses',
                      style: GoogleFonts.plusJakartaSans(fontSize: 13),
                    ),
                    items: tempFacultyId == null
                        ? const []
                        : [
                            DropdownMenuItem<String>(
                              value: null,
                              child: Text(
                                'All courses',
                                style:
                                    GoogleFonts.plusJakartaSans(fontSize: 13),
                              ),
                            ),
                            ...tempCourses.map(
                              (c) => DropdownMenuItem<String>(
                                value: c.id,
                                child: Text(
                                  c.name,
                                  style:
                                      GoogleFonts.plusJakartaSans(fontSize: 13),
                                ),
                              ),
                            ),
                          ],
                    onChanged: tempFacultyId == null
                        ? null
                        : (v) {
                            setSheetState(() => tempCourseId = v);
                          },
                    decoration: InputDecoration(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      border: OutlineInputBorder(
                        borderRadius:
                            BorderRadius.circular(AppDimensions.radiusMd),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Skill',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: skillCtrl,
                    style: GoogleFonts.plusJakartaSans(fontSize: 13),
                    decoration: InputDecoration(
                      hintText: 'e.g. Flutter, Python, ML',
                      hintStyle: GoogleFonts.plusJakartaSans(
                        fontSize: 13,
                        color: AppColors.textHintLight,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      border: OutlineInputBorder(
                        borderRadius:
                            BorderRadius.circular(AppDimensions.radiusMd),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () async {
                        setState(() {
                          _selectedFacultyId = tempFacultyId;
                          _selectedCourseId = tempCourseId;
                          _selectedSkill = skillCtrl.text.trim().isNotEmpty
                              ? skillCtrl.text.trim()
                              : null;
                          _courses = tempCourses;
                        });

                        if (_selectedFacultyId != null && _courses.isEmpty) {
                          await _loadCoursesForFaculty(_selectedFacultyId!);
                        }

                        if (context.mounted) {
                          Navigator.pop(ctx);
                          _doSearch();
                        }
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: _lecturerButtonGreen,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      child: const Text('Apply Filters'),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _SearchResultCard extends StatelessWidget {
  final UserModel user;
  final VoidCallback onViewPortfolio;
  final VoidCallback onAnalytics;
  final VoidCallback onRank;

  const _SearchResultCard({
    required this.user,
    required this.onViewPortfolio,
    required this.onAnalytics,
    required this.onRank,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final profile = user.profile;
    final skills = profile?.skills ?? [];
    final textPrimary =
        isDark ? AppColors.textPrimaryDark : AppColors.textPrimaryLight;
    final textSecondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;
    final name = user.displayName?.trim().isNotEmpty == true
        ? user.displayName!.trim()
        : user.email;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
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
              backgroundColor: _lecturerBlueDeep,
              backgroundImage:
                  user.photoUrl != null && user.photoUrl!.trim().isNotEmpty
                      ? NetworkImage(user.photoUrl!.trim())
                      : null,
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
                color: textPrimary,
              ),
            ),
            subtitle: Text(
              profile?.faculty ?? profile?.programName ?? 'Student',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11,
                color: textSecondary,
              ),
            ),
            trailing:
                Icon(Icons.expand_more_rounded, size: 18, color: textSecondary),
            children: [
              const Divider(height: 1),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _StudentStatChip(
                    icon: Icons.article_outlined,
                    label: '${profile?.totalPosts ?? 0} posts',
                  ),
                  _StudentStatChip(
                    icon: Icons.groups_2_outlined,
                    label: '${profile?.totalCollabs ?? 0} collabs',
                  ),
                  _StudentStatChip(
                    icon: Icons.local_fire_department_outlined,
                    label: '${profile?.activityStreak ?? 0} streak',
                  ),
                  _StudentStatChip(
                    icon: Icons.people_alt_outlined,
                    label: '${profile?.totalFollowers ?? 0} followers',
                  ),
                ],
              ),
              if (skills.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 5,
                  runSpacing: 5,
                  children: skills
                      .take(5)
                      .map((s) => Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: AppColors.primary
                                  .withValues(alpha: isDark ? 0.20 : 0.08),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              _displaySkillLabel(s),
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 10,
                                color:
                                    isDark ? Colors.white : _lecturerBlueDeep,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ))
                      .toList(),
                ),
              ],
              const SizedBox(height: 10),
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
                      onPressed: onViewPortfolio,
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
                      onPressed: onRank,
                      icon: const Icon(Icons.task_alt_rounded, size: 15),
                      label: const Text('Rank'),
                      style: FilledButton.styleFrom(
                        backgroundColor: _lecturerButtonGreen,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        textStyle: GoogleFonts.plusJakartaSans(
                            fontSize: 12, fontWeight: FontWeight.w800),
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

class _StudentStatChip extends StatelessWidget {
  final IconData icon;
  final String label;

  const _StudentStatChip({
    required this.icon,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: _lecturerBlueGlow.withValues(alpha: isDark ? 0.22 : 0.10),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: _lecturerBlueSoft.withValues(alpha: isDark ? 0.50 : 0.34),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon,
              size: 13, color: isDark ? _lecturerBlueSoft : _lecturerBlueDeep),
          const SizedBox(width: 4),
          Text(
            label,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white : _lecturerBlueDeep,
            ),
          ),
        ],
      ),
    );
  }
}
