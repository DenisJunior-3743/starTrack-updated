// lib/features/auth/screens/lecturer_register_screen.dart
//
// MUST StarTrack â€” Lecturer / Staff Registration Screen
//
// Single-step form for staff accounts.
// Validates institutional email domains (@must, @staff.must, @std.must).
// HCI: clear role context, same field components as student registration.

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_dimensions.dart';
import '../../../core/constants/app_strings.dart';
import '../../../core/constants/must_validators.dart';
import '../../../core/di/injection_container.dart';
import '../../../core/router/route_names.dart';
import '../../../data/local/dao/faculty_dao.dart';
import '../../../data/local/dao/course_dao.dart';
import '../../shared/hci_components/st_form_widgets.dart';
import '../bloc/auth_cubit.dart';

class LecturerRegisterScreen extends StatefulWidget {
  const LecturerRegisterScreen({super.key});

  @override
  State<LecturerRegisterScreen> createState() => _LecturerRegisterScreenState();
}

class _LecturerRegisterScreenState extends State<LecturerRegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();

  bool _obscurePassword = true;
  String? _faculty;
  String? _department;

  // DB-backed faculty and department data
  bool _loadingFaculties = true;
  List<String> _faculties = [];
  Map<String, List<String>> _departments = {};

  static const _fallbackFaculties = [
    'Faculty of Computing and Informatics',
    'Faculty of Applied Sciences and Technology',
    'Faculty of Medicine',
    'Faculty of Business and Management Sciences',
  ];

  static const _fallbackDepartments = {
    'Faculty of Computing and Informatics': ['Computer Science', 'Information Technology', 'Software Engineering'],
    'Faculty of Applied Sciences and Technology': ['Civil Engineering', 'Electrical Engineering', 'Mechanical Engineering'],
    'Faculty of Medicine': ['Clinical Medicine', 'Nursing', 'Public Health'],
    'Faculty of Business and Management Sciences': ['Accounting', 'Management', 'Marketing'],
  };

  @override
  void initState() {
    super.initState();
    _loadFacultyData();
  }

  Future<void> _loadFacultyData() async {
    try {
      final faculties = await sl<FacultyDao>().getAllFaculties();
      final courseDao = sl<CourseDao>();
      final facultyNames = <String>[];
      final deptMap = <String, List<String>>{};

      for (final faculty in faculties) {
        facultyNames.add(faculty.name);
        final courses = await courseDao.getCoursesByFaculty(faculty.id);
        deptMap[faculty.name] = courses.map((c) => c.name).toList();
      }

      if (mounted) {
        setState(() {
          _faculties = facultyNames.isNotEmpty ? facultyNames : _fallbackFaculties;
          _departments = deptMap.isNotEmpty ? deptMap : Map.from(_fallbackDepartments);
          _loadingFaculties = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _faculties = _fallbackFaculties;
          _departments = Map.from(_fallbackDepartments);
          _loadingFaculties = false;
        });
      }
    }
  }

  List<String> get _currentDepts =>
      _faculty != null ? (_departments[_faculty] ?? []) : [];

    List<String> get _departmentOptions => _currentDepts
      .map(_formatDepartmentLabel)
      .where((value) => value.isNotEmpty)
      .toSet()
      .toList(growable: false);

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  void _submit(BuildContext ctx) {
    if (!_formKey.currentState!.validate()) return;
    ctx.read<AuthCubit>().registerLecturer(
      formData: {
        'displayName': _nameCtrl.text.trim(),
        'email': _emailCtrl.text.trim(),
        'faculty': _faculty,
        'department': _formatDepartmentLabel(_department ?? ''),
        'password': _passwordCtrl.text,
        'role': 'lecturer',
      },
    );
  }

  String _formatDepartmentLabel(String input) {
    final value = input.trim();
    if (value.isEmpty) return '';

    final lower = value.toLowerCase();
    if (lower.startsWith('department of ')) {
      return value;
    }
    if (lower.startsWith('bachelor of ')) {
      final core = value.substring('Bachelor of '.length).trim();
      return core.isEmpty ? 'Department' : 'Department of $core';
    }
    return 'Department of $value';
  }

  @override
  Widget build(BuildContext context) {
    String? sanitizedFrom(String? candidate) {
      if (candidate == null || candidate.isEmpty) return null;
      if (!candidate.startsWith('/')) return null;
      return candidate;
    }

    sanitizedFrom(
      GoRouterState.of(context).uri.queryParameters['from'],
    );

    return BlocProvider.value(
      // Use the global singleton so sl<AuthCubit>().currentUser is set
      // everywhere (e.g. create_post_screen) after lecturer registration.
      value: sl<AuthCubit>(),
      child: BlocConsumer<AuthCubit, AuthState>(
        listener: (ctx, state) {
          if (state is AuthEmailVerificationSent) {
            ctx.go(RouteNames.passwordResetSent);
          } else if (state is AuthAuthenticated) {
            // Lecturers always land on their dashboard after registration.
            ctx.go(RouteNames.lecturerDashboard);
          } else if (state is AuthError) {
            ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
              content: Text(state.message),
              backgroundColor: AppColors.danger,
            ));
          }
        },
        builder: (ctx, state) {
          final loading = state is AuthLoading;

          return Scaffold(
            appBar: AppBar(
              title: const Text('Staff Registration'),
              leading: BackButton(onPressed: () => ctx.pop()),
            ),
            body: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFFF8FBFF), Color(0xFFECF3FF)],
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
                    child: _GlowBlob(size: 250, color: Color(0x221152D4)),
                  ),
                  _loadingFaculties
                      ? const Center(child: CircularProgressIndicator())
                      : SingleChildScrollView(
                          padding: const EdgeInsets.all(AppDimensions.spacingMd),
                          child: Form(
                            key: _formKey,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const SizedBox(height: 8),

                                // Step hero card
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(18),
                                  decoration: BoxDecoration(
                                    gradient: const LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [Color(0xFF1152D4), Color(0xFF3B82F6)],
                                    ),
                                    borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
                                    boxShadow: [
                                      BoxShadow(
                                        color: AppColors.primary.withValues(alpha: 0.26),
                                        blurRadius: 18,
                                        offset: const Offset(0, 6),
                                      ),
                                    ],
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 46,
                                        height: 46,
                                        decoration: BoxDecoration(
                                          color: Colors.white.withValues(alpha: 0.20),
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                        child: const Icon(Icons.badge_outlined,
                                            color: Colors.white, size: 24),
                                      ),
                                      const SizedBox(width: 14),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text('Staff Registration',
                                                style: GoogleFonts.spaceGrotesk(
                                                    fontSize: 18,
                                                    fontWeight: FontWeight.w800,
                                                    color: Colors.white,
                                                    letterSpacing: -0.3)),
                                            const SizedBox(height: 3),
                                            Text('Create your academic management account',
                                                style: GoogleFonts.plusJakartaSans(
                                                    fontSize: 12.5,
                                                    color: Colors.white.withValues(alpha: 0.80))),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 20),

                                // Fields card
                                Container(
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
                                    border: Border.all(
                                        color: AppColors.primary.withValues(alpha: 0.10)),
                                    boxShadow: [
                                      BoxShadow(
                                        color: AppColors.primary.withValues(alpha: 0.05),
                                        blurRadius: 16,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  padding: const EdgeInsets.all(18),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      StTextField(
                                        label: AppStrings.fullName,
                                        hint: 'e.g. Dr. John Doe',
                                        controller: _nameCtrl,
                                        prefixIcon: const Icon(Icons.person_outline_rounded),
                                        textInputAction: TextInputAction.next,
                                        validator: (v) =>
                                            MustValidators.validateRequired(v, 'Full Name'),
                                      ),
                                      const SizedBox(height: AppDimensions.spacingMd),
                                      StTextField(
                                        label: 'Staff Email',
                                        hint: 'username@staff.must.ac.ug',
                                        controller: _emailCtrl,
                                        keyboardType: TextInputType.emailAddress,
                                        prefixIcon: const Icon(Icons.mail_outline_rounded),
                                        helperText:
                                            'Allowed domains: @must.ac.ug and @staff.must.ac.ug',
                                        textInputAction: TextInputAction.next,
                                        validator: MustValidators.validateStaffEmail,
                                      ),
                                      const SizedBox(height: AppDimensions.spacingMd),
                                      StDropdown<String>(
                                        label: AppStrings.faculty,
                                        value: _faculty,
                                        hint: 'Select Faculty',
                                        items: _faculties
                                            .map((f) => DropdownMenuItem(
                                                value: f,
                                                child: Text(f,
                                                    overflow: TextOverflow.ellipsis)))
                                            .toList(),
                                        onChanged: (v) => setState(() {
                                          _faculty = v;
                                          _department = null;
                                        }),
                                        validator: (v) =>
                                            v == null ? 'Select your faculty.' : null,
                                      ),
                                      const SizedBox(height: AppDimensions.spacingMd),
                                      if (_currentDepts.isNotEmpty) ...[
                                        StDropdown<String>(
                                          label: AppStrings.department,
                                          value: _department,
                                          hint: 'Select Department',
                                          items: _departmentOptions
                                              .map((d) => DropdownMenuItem(
                                                  value: d, child: Text(d)))
                                              .toList(),
                                          onChanged: (v) =>
                                              setState(() => _department = v),
                                        ),
                                        const SizedBox(height: AppDimensions.spacingMd),
                                      ],
                                      StTextField(
                                        label: AppStrings.password,
                                        hint: 'Create a strong password',
                                        controller: _passwordCtrl,
                                        obscureText: _obscurePassword,
                                        prefixIcon: const Icon(Icons.lock_outline_rounded),
                                        suffixIcon: IconButton(
                                          tooltip: _obscurePassword
                                              ? 'Show password'
                                              : 'Hide password',
                                          style: IconButton.styleFrom(
                                            backgroundColor:
                                                AppColors.primary.withValues(alpha: 0.10),
                                            foregroundColor: AppColors.primary,
                                            shape: RoundedRectangleBorder(
                                              borderRadius: BorderRadius.circular(12),
                                            ),
                                            minimumSize: const Size(40, 40),
                                          ),
                                          icon: AnimatedSwitcher(
                                            duration: const Duration(milliseconds: 180),
                                            transitionBuilder: (child, animation) =>
                                                ScaleTransition(scale: animation, child: child),
                                            child: Icon(
                                              _obscurePassword
                                                  ? Icons.visibility_rounded
                                                  : Icons.visibility_off_rounded,
                                              key: ValueKey(_obscurePassword),
                                            ),
                                          ),
                                          onPressed: () => setState(
                                              () => _obscurePassword = !_obscurePassword),
                                        ),
                                        textInputAction: TextInputAction.done,
                                        onChanged: (_) => setState(() {}),
                                        validator: MustValidators.validatePassword,
                                      ),
                                      ValueListenableBuilder(
                                        valueListenable: _passwordCtrl,
                                        builder: (_, v, __) =>
                                            PasswordStrengthBar(password: v.text),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 24),

                                // Create account button
                                GestureDetector(
                                  onTap: loading ? null : () => _submit(ctx),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 150),
                                    width: double.infinity,
                                    height: 52,
                                    decoration: BoxDecoration(
                                      gradient: loading
                                          ? null
                                          : const LinearGradient(
                                              colors: [Color(0xFF1152D4), Color(0xFF3B82F6)],
                                            ),
                                      color: loading
                                          ? const Color(0xFF1152D4).withValues(alpha: 0.45)
                                          : null,
                                      borderRadius:
                                          BorderRadius.circular(AppDimensions.radiusMd),
                                      boxShadow: loading
                                          ? []
                                          : [
                                              BoxShadow(
                                                color: AppColors.primary.withValues(alpha: 0.36),
                                                blurRadius: 18,
                                                offset: const Offset(0, 6),
                                              ),
                                            ],
                                    ),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: loading
                                          ? [
                                              const SizedBox(
                                                width: 22,
                                                height: 22,
                                                child: CircularProgressIndicator(
                                                  strokeWidth: 2.5,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ]
                                          : [
                                              const Icon(Icons.person_add_rounded,
                                                  color: Colors.white, size: 20),
                                              const SizedBox(width: 10),
                                              Text(
                                                'Create Staff Account',
                                                style: GoogleFonts.plusJakartaSans(
                                                  fontSize: 15,
                                                  fontWeight: FontWeight.w700,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: AppDimensions.spacingMd),

                                // Login link
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(AppStrings.haveAccount,
                                        style: GoogleFonts.plusJakartaSans(
                                            fontSize: 13,
                                            color: AppColors.textSecondaryLight)),
                                    TextButton(
                                      onPressed: () => ctx.go(RouteNames.login),
                                      child: Text('Back to Login',
                                          style: GoogleFonts.plusJakartaSans(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                              color: AppColors.primary)),
                                    ),
                                  ],
                                ),

                                // Footer branding
                                const SizedBox(height: 24),
                                Center(
                                  child: Opacity(
                                    opacity: 0.4,
                                    child: Column(
                                      children: [
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Container(
                                              width: 32,
                                              height: 32,
                                              decoration: BoxDecoration(
                                                color: AppColors.primary,
                                                borderRadius: BorderRadius.circular(8),
                                              ),
                                              child: const Icon(Icons.star_rounded,
                                                  color: Colors.white, size: 20),
                                            ),
                                            const SizedBox(width: 8),
                                            Text(AppStrings.appFullName,
                                                style: GoogleFonts.plusJakartaSans(
                                                    fontWeight: FontWeight.w700)),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Text(AppStrings.university,
                                            style: GoogleFonts.plusJakartaSans(
                                                fontSize: 11,
                                                color: AppColors.textSecondaryLight)),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 32),
                              ],
                            ),
                          ),
                        ),
                ],
              ),
            ),
          );
        },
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

