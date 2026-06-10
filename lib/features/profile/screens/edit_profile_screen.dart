// lib/features/profile/screens/edit_profile_screen.dart
//
// MUST StarTrack — Edit Profile Screen (Phase 5 — Glow Redesign)
// Light: #F8FBFF -> #ECF3FF  |  Dark: #061845 -> #030D27
// PlusJakartaSans, pill buttons, frosted-glass form cards, glow blobs

import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:cached_network_image/cached_network_image.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_dimensions.dart';
import '../../../core/di/injection_container.dart';
import '../../../core/router/route_guards.dart' show UserRole;
import '../../../data/local/dao/course_dao.dart';
import '../../../data/local/dao/faculty_dao.dart';
import '../../../data/local/dao/profile_event_dao.dart';
import '../../../data/models/course_model.dart';
import '../../../data/models/faculty_model.dart';
import '../../../data/models/profile_event_model.dart';
import '../../../data/remote/cloudinary_service.dart';
import '../../auth/bloc/auth_cubit.dart';
import '../bloc/profile_cubit.dart';
import '../../shared/hci_components/st_form_widgets.dart';
import '../../shared/media/startrack_image_editor.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Glow blob helper
// ─────────────────────────────────────────────────────────────────────────────

class _GlowBlob extends StatelessWidget {
  const _GlowBlob({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: 220,
        height: 220,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(color: color, blurRadius: 80, spreadRadius: 24),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Screen
// ─────────────────────────────────────────────────────────────────────────────

class EditProfileScreen extends StatefulWidget {
  final String? targetUserId;

  const EditProfileScreen({super.key, this.targetUserId});

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _bioCtrl = TextEditingController();
  final _departmentCtrl = TextEditingController();
  final _githubCtrl = TextEditingController();
  final _linkedinCtrl = TextEditingController();

  String _faculty = 'Computing and Informatics';
  String _programme = 'B.Sc. Computer Science';
  int _year = 1;
  List<String> _skills = [];
  String _visibility = 'public';
  UserRole _profileRole = UserRole.student;

  File? _newPhoto;
  String? _existingPhotoUrl;
  bool _saving = false;
  bool _dirty = false;
  bool _seeded = false;
  bool _avatarPressed = false;

  final _picker = ImagePicker();
  final _facultyDao = sl<FacultyDao>();
  final _courseDao = sl<CourseDao>();

  List<FacultyModel> _faculties = const [];
  List<CourseModel> _courses = const [];
  bool _loadingAcademicData = true;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
    _loadAcademicData();
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _bioCtrl.dispose();
    _departmentCtrl.dispose();
    _githubCtrl.dispose();
    _linkedinCtrl.dispose();
    super.dispose();
  }

  bool get _isAdminEditor =>
      sl<AuthCubit>().isAdmin &&
      widget.targetUserId != null &&
      widget.targetUserId!.isNotEmpty;

  Future<void> _loadAcademicData() async {
    try {
      final faculties = await _facultyDao.getAllFaculties(activeOnly: true);
      if (!mounted) return;
      setState(() {
        _faculties = faculties;
        _loadingAcademicData = false;
      });
      await _loadCoursesForFacultyName(_faculty, preferredCourse: _programme);
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingAcademicData = false);
    }
  }

  Future<void> _loadCoursesForFacultyName(
    String facultyName, {
    String? preferredCourse,
  }) async {
    final faculty = _faculties.cast<FacultyModel?>().firstWhere(
          (item) => item?.name == facultyName,
          orElse: () => null,
        );
    if (faculty == null) {
      if (!mounted) return;
      setState(() => _courses = const []);
      return;
    }

    final courses = await _courseDao.getCoursesByFaculty(
      faculty.id,
      activeOnly: true,
    );
    if (!mounted) return;
    setState(() {
      _courses = courses;
      if (preferredCourse != null &&
          courses.any((course) => course.name == preferredCourse)) {
        _programme = preferredCourse;
      } else if (!courses.any((course) => course.name == _programme) &&
          courses.isNotEmpty) {
        _programme = courses.first.name;
      }
    });
  }

  void _seedFromState(ProfileLoaded loaded) {
    if (_seeded) return;
    _seeded = true;
    final user = loaded.user;
    final profile = user.profile;
    _profileRole = user.role;

    String displayName = user.displayName ?? '';
    if (displayName.isEmpty && user.email.isNotEmpty) {
      displayName = user.email.split('@').first;
    }
    _nameCtrl.text = displayName;
    _emailCtrl.text = user.email;
    _bioCtrl.text = profile?.bio ?? '';
    _departmentCtrl.text = _isLecturerProfile
        ? _formatDepartmentLabel(
            profile?.department ?? profile?.programName ?? '',
          )
        : (profile?.department ?? '');
    _existingPhotoUrl = user.photoUrl;

    final links = profile?.portfolioLinks ?? {};
    _githubCtrl.text = links['github'] ?? '';
    _linkedinCtrl.text = links['linkedin'] ?? '';

    if (profile != null) {
      if (profile.faculty != null && profile.faculty!.isNotEmpty) {
        _faculty = profile.faculty!;
      }
      if (profile.programName != null && profile.programName!.isNotEmpty) {
        _programme = profile.programName!;
      }
      if (profile.yearOfStudy != null) {
        _year = profile.yearOfStudy!;
      }
      _skills = List<String>.from(profile.skills);
      _visibility = profile.profileVisibility;
    }

    unawaited(_loadCoursesForFacultyName(
      _faculty,
      preferredCourse: _programme,
    ));
  }

  void _markDirty() => setState(() => _dirty = true);

  bool get _isLecturerProfile => _profileRole == UserRole.lecturer;

  bool get _isAdminProfile =>
      _profileRole == UserRole.admin || _profileRole == UserRole.superAdmin;

  bool get _isStudentProfile => _profileRole == UserRole.student;

  bool get _canEditStaffAdminIdentity =>
      _isAdminEditor &&
      (_profileRole == UserRole.lecturer || _profileRole == UserRole.admin);

  String get _profileRoleTitle {
    if (_profileRole == UserRole.superAdmin) return 'Super Admin';
    if (_isAdminProfile) return 'Admin';
    if (_isLecturerProfile) return 'Staff';
    return 'Student';
  }

  Future<void> _pickPhoto() async {
    debugPrint('[EditProfile] Avatar tapped - opening photo picker');
    try {
      final choice = await showModalBottomSheet<ImageSource>(
        context: context,
        backgroundColor: Colors.transparent,
        builder: (_) => _PhotoSourceSheet(),
      );
      if (choice == null || !mounted) return;

      final edited = await StarTrackImageEditor.pickAndEditImage(
        context,
        source: choice,
        picker: _picker,
        imageQuality: 92,
        maxWidth: 1200,
        folder: 'profile_photos',
      );
      if (edited != null && mounted) {
        setState(() {
          _newPhoto = edited;
          _dirty = true;
        });
      }
    } catch (e) {
      debugPrint('Error picking/cropping photo: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Failed to select photo. Please try again.')),
        );
      }
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _saving = true);

    final links = <String, String>{};
    if (_githubCtrl.text.trim().isNotEmpty) {
      links['github'] = _githubCtrl.text.trim();
    }
    if (_linkedinCtrl.text.trim().isNotEmpty) {
      links['linkedin'] = _linkedinCtrl.text.trim();
    }

    final cubit = context.read<ProfileCubit>();
    await cubit.updateProfile(
      displayName: _nameCtrl.text.trim(),
      email: _canEditStaffAdminIdentity ? _emailCtrl.text.trim() : null,
      role: _canEditStaffAdminIdentity ? _profileRole : null,
      bio: _isStudentProfile
          ? (_bioCtrl.text.trim().isEmpty ? null : _bioCtrl.text.trim())
          : null,
      faculty: _isAdminProfile ? null : _faculty,
      programme: _isStudentProfile ? _programme : null,
      department: _isLecturerProfile
          ? _formatDepartmentLabel(_departmentCtrl.text)
          : null,
      yearOfStudy: _isStudentProfile ? _year : null,
      skills: _isStudentProfile ? _skills : const [],
      portfolioLinks: links,
      visibility: _visibility,
      photo: _newPhoto,
    );

    if (!mounted) return;
    setState(() => _saving = false);

    final newState = cubit.state;
    if (newState is ProfileLoaded) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Profile saved!')));
      context.pop(true);
    } else if (newState is ProfileError) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(newState.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgTop = isDark ? const Color(0xFF061845) : const Color(0xFFF8FBFF);
    final bgBottom = isDark ? const Color(0xFF030D27) : const Color(0xFFECF3FF);
    final fgPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final pillBg = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.white.withValues(alpha: 0.80);
    final pillBorder =
        isDark ? Colors.white.withValues(alpha: 0.12) : const Color(0xFFE2E8F0);

    final gradient = BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [bgTop, bgBottom],
      ),
    );

    final lecturerDepartments = _courses
        .map((course) => _formatDepartmentLabel(course.name))
        .where((name) => name.isNotEmpty)
        .toSet()
        .toList(growable: false);

    final lecturerDepartmentValue = lecturerDepartments.contains(
      _departmentCtrl.text.trim(),
    )
        ? _departmentCtrl.text.trim()
        : null;

    return BlocConsumer<ProfileCubit, ProfileState>(
      listener: (context, state) {
        if (state is ProfileLoaded && !_seeded) {
          setState(() => _seedFromState(state));
        }
      },
      builder: (context, state) {
        if (state is ProfileLoading || state is ProfileInitial) {
          return Scaffold(
            backgroundColor: Colors.transparent,
            body: Stack(
              children: [
                Positioned.fill(child: DecoratedBox(decoration: gradient)),
                const Center(child: CircularProgressIndicator()),
              ],
            ),
          );
        }

        if (state is ProfileLoaded && !_seeded) {
          _seedFromState(state);
        }

        final regNumber = state is ProfileLoaded
            ? state.user.profile?.regNumber?.trim()
            : null;
        final editingUserId = state is ProfileLoaded
            ? state.user.id
            : (widget.targetUserId ?? sl<AuthCubit>().currentUser?.id ?? '');

        return Scaffold(
          backgroundColor: Colors.transparent,
          extendBodyBehindAppBar: true,
          appBar: AppBar(
            backgroundColor: pillBg,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            leading: IconButton(
              icon: Icon(Icons.close_rounded, color: fgPrimary),
              onPressed: () => _dirty ? _confirmDiscard() : context.pop(),
            ),
            title: Text(
              _isAdminEditor
                  ? 'Edit $_profileRoleTitle Profile'
                  : 'Edit Profile',
              style: GoogleFonts.plusJakartaSans(
                  fontWeight: FontWeight.w700, color: fgPrimary),
            ),
            centerTitle: true,
            bottom: TabBar(
              controller: _tabCtrl,
              indicatorColor: AppColors.primary,
              labelColor: AppColors.primary,
              unselectedLabelColor:
                  isDark ? Colors.white54 : const Color(0xFF94A3B8),
              indicatorWeight: 2.5,
              dividerColor: pillBorder,
              labelStyle: GoogleFonts.plusJakartaSans(
                  fontSize: 13, fontWeight: FontWeight.w700),
              unselectedLabelStyle: GoogleFonts.plusJakartaSans(
                  fontSize: 13, fontWeight: FontWeight.w500),
              tabs: const [
                Tab(
                    text: 'Profile',
                    icon: Icon(Icons.person_outline_rounded, size: 18)),
                Tab(
                    text: 'Add Event',
                    icon: Icon(Icons.add_photo_alternate_outlined, size: 18)),
              ],
            ),
          ),
          body: Stack(
            children: [
              Positioned.fill(child: DecoratedBox(decoration: gradient)),
              const Positioned(
                  top: -60,
                  right: -50,
                  child: _GlowBlob(color: Color(0x332563EB))),
              const Positioned(
                  bottom: 200,
                  left: -80,
                  child: _GlowBlob(color: Color(0x221152D4))),
              SafeArea(
                child: TabBarView(
                  controller: _tabCtrl,
                  children: [
                    // ── Tab 1: Edit Profile ───────────────────────────────
                    Form(
                      key: _formKey,
                      onChanged: _markDirty,
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.only(bottom: 120),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // ── Avatar ────────────────────────────────────────
                            const SizedBox(height: 28),
                            Center(
                              child: Column(
                                children: [
                                  Semantics(
                                    label: 'Change profile photo',
                                    button: true,
                                    child: AnimatedScale(
                                      scale: _avatarPressed ? 1.08 : 1.0,
                                      duration:
                                          const Duration(milliseconds: 150),
                                      curve: Curves.easeOut,
                                      child: Stack(
                                        clipBehavior: Clip.none,
                                        alignment: Alignment.bottomRight,
                                        children: [
                                          // Glow ring
                                          Container(
                                            width: 116,
                                            height: 116,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              boxShadow: [
                                                BoxShadow(
                                                  color: AppColors.primary
                                                      .withValues(alpha: 0.28),
                                                  blurRadius: 24,
                                                  spreadRadius: 4,
                                                ),
                                              ],
                                              border: Border.all(
                                                color: AppColors.primary
                                                    .withValues(alpha: 0.50),
                                                width: 2.5,
                                              ),
                                            ),
                                            child: Material(
                                              shape: const CircleBorder(),
                                              clipBehavior: Clip.antiAlias,
                                              color: AppColors.primaryTint10,
                                              child: Ink(
                                                decoration: BoxDecoration(
                                                  shape: BoxShape.circle,
                                                  image: _newPhoto != null
                                                      ? DecorationImage(
                                                          image: FileImage(
                                                              _newPhoto!),
                                                          fit: BoxFit.cover,
                                                        )
                                                      : _existingPhotoUrl !=
                                                              null
                                                          ? DecorationImage(
                                                              image: CachedNetworkImageProvider(
                                                                  _existingPhotoUrl!),
                                                              fit: BoxFit.cover,
                                                            )
                                                          : null,
                                                ),
                                                child: InkWell(
                                                  onTap: _pickPhoto,
                                                  onTapDown: (_) => setState(
                                                      () => _avatarPressed =
                                                          true),
                                                  onTapUp: (_) => setState(() =>
                                                      _avatarPressed = false),
                                                  onTapCancel: () => setState(
                                                      () => _avatarPressed =
                                                          false),
                                                  splashColor: AppColors.primary
                                                      .withValues(alpha: 0.25),
                                                  child: Stack(
                                                    fit: StackFit.expand,
                                                    children: [
                                                      if (_newPhoto == null &&
                                                          _existingPhotoUrl ==
                                                              null)
                                                        const Icon(
                                                            Icons
                                                                .person_rounded,
                                                            size: 52,
                                                            color: AppColors
                                                                .primary),
                                                      Positioned(
                                                        left: 0,
                                                        right: 0,
                                                        bottom: 0,
                                                        child: Container(
                                                          height: 36,
                                                          decoration:
                                                              BoxDecoration(
                                                            gradient:
                                                                LinearGradient(
                                                              begin: Alignment
                                                                  .topCenter,
                                                              end: Alignment
                                                                  .bottomCenter,
                                                              colors: [
                                                                Colors
                                                                    .transparent,
                                                                Colors.black
                                                                    .withValues(
                                                                        alpha:
                                                                            0.62),
                                                              ],
                                                            ),
                                                          ),
                                                          alignment:
                                                              Alignment.center,
                                                          child: const Text(
                                                            'EDIT',
                                                            style: TextStyle(
                                                              color:
                                                                  Colors.white,
                                                              fontSize: 10,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w800,
                                                              letterSpacing:
                                                                  1.2,
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                          // Edit badge
                                          Positioned(
                                            bottom: 2,
                                            right: 2,
                                            child: IgnorePointer(
                                              child: Container(
                                                width: 30,
                                                height: 30,
                                                decoration: BoxDecoration(
                                                  gradient:
                                                      const LinearGradient(
                                                    colors: [
                                                      Color(0xFF2563EB),
                                                      Color(0xFF1152D4)
                                                    ],
                                                  ),
                                                  shape: BoxShape.circle,
                                                  border: Border.all(
                                                      color: isDark
                                                          ? const Color(
                                                              0xFF061845)
                                                          : Colors.white,
                                                      width: 2),
                                                ),
                                                child: const Icon(
                                                    Icons.camera_alt_rounded,
                                                    size: 15,
                                                    color: Colors.white),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    'Tap photo to change',
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 12,
                                      color: isDark
                                          ? Colors.white54
                                          : const Color(0xFF64748B),
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  if (regNumber != null &&
                                      regNumber.isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.primary
                                            .withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(
                                          AppDimensions.radiusFull,
                                        ),
                                      ),
                                      child: Text(
                                        regNumber,
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.primary,
                                          letterSpacing: 0.2,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),

                            // ── Personal Info ─────────────────────────────────
                            const SizedBox(height: 8),
                            _SectionHeader('Personal Info',
                                isDark: isDark,
                                pillBg: pillBg,
                                pillBorder: pillBorder),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              child: Column(
                                children: [
                                  StTextField(
                                    label: 'Display Name',
                                    controller: _nameCtrl,
                                    validator: (v) =>
                                        v == null || v.trim().isEmpty
                                            ? 'Name is required.'
                                            : null,
                                  ),
                                  if (_canEditStaffAdminIdentity) ...[
                                    const SizedBox(
                                        height: AppDimensions.spacingMd),
                                    StTextField(
                                      label: 'Email',
                                      controller: _emailCtrl,
                                      keyboardType: TextInputType.emailAddress,
                                      validator: (value) {
                                        final email = value?.trim() ?? '';
                                        if (email.isEmpty) {
                                          return 'Email is required.';
                                        }
                                        if (!email.contains('@')) {
                                          return 'Enter a valid email address.';
                                        }
                                        return null;
                                      },
                                    ),
                                    const SizedBox(
                                        height: AppDimensions.spacingMd),
                                    DropdownButtonFormField<UserRole>(
                                      initialValue: _profileRole,
                                      decoration: const InputDecoration(
                                        labelText: 'Role',
                                        border: OutlineInputBorder(),
                                      ),
                                      items: const [
                                        DropdownMenuItem(
                                          value: UserRole.lecturer,
                                          child: Text('Staff'),
                                        ),
                                        DropdownMenuItem(
                                          value: UserRole.admin,
                                          child: Text('Admin'),
                                        ),
                                      ],
                                      onChanged: (value) {
                                        if (value == null) return;
                                        setState(() {
                                          _profileRole = value;
                                          _dirty = true;
                                        });
                                      },
                                    ),
                                  ] else if (_isAdminProfile) ...[
                                    const SizedBox(
                                        height: AppDimensions.spacingMd),
                                    StTextField(
                                      label: 'Role',
                                      initialValue: _profileRoleTitle,
                                      enabled: false,
                                    ),
                                  ],
                                  if (_isStudentProfile) ...[
                                    const SizedBox(
                                        height: AppDimensions.spacingMd),
                                    StTextField(
                                      label: 'Bio',
                                      hint:
                                          'Tell the community about yourself...',
                                      controller: _bioCtrl,
                                      maxLines: 4,
                                    ),
                                  ],
                                ],
                              ),
                            ),

                            // ── Academic Info ─────────────────────────────────
                            if (!_isAdminProfile) ...[
                              _SectionHeader(
                                  _isLecturerProfile
                                      ? 'Staff Assignment'
                                      : 'Academic Info',
                                  isDark: isDark,
                                  pillBg: pillBg,
                                  pillBorder: pillBorder),
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 16),
                                child: Column(
                                  children: [
                                    if (_isLecturerProfile || _isAdminEditor)
                                      DropdownButtonFormField<String>(
                                        isExpanded: true,
                                        initialValue: _faculties
                                                .any((f) => f.name == _faculty)
                                            ? _faculty
                                            : null,
                                        decoration: const InputDecoration(
                                          labelText: 'Faculty',
                                          border: OutlineInputBorder(),
                                        ),
                                        items: _faculties
                                            .map(
                                                (f) => DropdownMenuItem<String>(
                                                      value: f.name,
                                                      child: Text(
                                                        f.name,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                      ),
                                                    ))
                                            .toList(growable: false),
                                        onChanged: _loadingAcademicData
                                            ? null
                                            : (value) async {
                                                if (value == null ||
                                                    value == _faculty) {
                                                  return;
                                                }
                                                setState(() {
                                                  _faculty = value;
                                                  _dirty = true;
                                                  if (_isStudentProfile) {
                                                    _programme = '';
                                                  }
                                                });
                                                if (_isStudentProfile) {
                                                  await _loadCoursesForFacultyName(
                                                      value);
                                                }
                                              },
                                      )
                                    else
                                      StTextField(
                                        label: 'Faculty',
                                        initialValue: _faculty,
                                        enabled: false,
                                        helperText:
                                            'University information cannot be changed.',
                                      ),
                                    const SizedBox(
                                        height: AppDimensions.spacingMd),
                                    if (_isLecturerProfile)
                                      DropdownButtonFormField<String>(
                                        isExpanded: true,
                                        initialValue: lecturerDepartmentValue,
                                        decoration: const InputDecoration(
                                          labelText: 'Department',
                                          border: OutlineInputBorder(),
                                        ),
                                        hint: const Text('Select Department'),
                                        items: lecturerDepartments
                                            .map(
                                              (name) =>
                                                  DropdownMenuItem<String>(
                                                value: name,
                                                child: Text(
                                                  name,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                            )
                                            .toList(growable: false),
                                        onChanged: _loadingAcademicData ||
                                                lecturerDepartments.isEmpty
                                            ? null
                                            : (value) {
                                                setState(() {
                                                  _departmentCtrl.text =
                                                      value ?? '';
                                                  _dirty = true;
                                                });
                                              },
                                        validator: (value) {
                                          if ((value ?? '').trim().isEmpty) {
                                            return 'Department is required.';
                                          }
                                          return null;
                                        },
                                      )
                                    else ...[
                                      if (_isAdminEditor)
                                        DropdownButtonFormField<String>(
                                          isExpanded: true,
                                          initialValue: _courses.any(
                                                  (c) => c.name == _programme)
                                              ? _programme
                                              : null,
                                          decoration: const InputDecoration(
                                            labelText: 'Programme',
                                            border: OutlineInputBorder(),
                                          ),
                                          items: _courses
                                              .map((c) =>
                                                  DropdownMenuItem<String>(
                                                    value: c.name,
                                                    child: Text(
                                                      c.name,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                    ),
                                                  ))
                                              .toList(growable: false),
                                          onChanged: _loadingAcademicData ||
                                                  _courses.isEmpty
                                              ? null
                                              : (value) {
                                                  if (value == null) return;
                                                  setState(() {
                                                    _programme = value;
                                                    _dirty = true;
                                                  });
                                                },
                                        )
                                      else
                                        StTextField(
                                          label: 'Programme',
                                          initialValue: _programme,
                                          enabled: false,
                                        ),
                                      const SizedBox(
                                          height: AppDimensions.spacingMd),
                                      if (_isAdminEditor)
                                        DropdownButtonFormField<int>(
                                          initialValue: _year,
                                          decoration: const InputDecoration(
                                            labelText: 'Year of Study',
                                            border: OutlineInputBorder(),
                                          ),
                                          items: List.generate(
                                              5,
                                              (i) => DropdownMenuItem<int>(
                                                    value: i + 1,
                                                    child:
                                                        Text('Year ${i + 1}'),
                                                  )),
                                          onChanged: (value) {
                                            if (value == null) {
                                              return;
                                            }
                                            setState(() {
                                              _year = value;
                                              _dirty = true;
                                            });
                                          },
                                        )
                                      else
                                        StTextField(
                                          label: 'Year of Study',
                                          initialValue: 'Year $_year',
                                          enabled: false,
                                        ),
                                    ],
                                  ],
                                ),
                              ),
                            ],

                            // ── Skills ────────────────────────────────────────
                            if (_isStudentProfile) ...[
                              _SectionHeader('Skills',
                                  isDark: isDark,
                                  pillBg: pillBg,
                                  pillBorder: pillBorder),
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 16),
                                child: SkillChipInput(
                                  label: '',
                                  initialSkills: _skills,
                                  onChanged: (s) => setState(() {
                                    _skills = s;
                                    _dirty = true;
                                  }),
                                ),
                              ),
                            ],

                            // ── Portfolio Links ───────────────────────────────
                            _SectionHeader('Portfolio Links',
                                isDark: isDark,
                                pillBg: pillBg,
                                pillBorder: pillBorder),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              child: Column(
                                children: [
                                  StTextField(
                                    label: 'GitHub URL',
                                    hint: 'https://github.com/username',
                                    controller: _githubCtrl,
                                    textInputAction: TextInputAction.next,
                                    prefixIcon: const Icon(Icons.code_rounded),
                                  ),
                                  const SizedBox(
                                      height: AppDimensions.spacingMd),
                                  StTextField(
                                    label: 'LinkedIn URL',
                                    hint: 'https://linkedin.com/in/username',
                                    controller: _linkedinCtrl,
                                    prefixIcon: const Icon(Icons.link_rounded),
                                  ),
                                ],
                              ),
                            ),

                            // ── Privacy ───────────────────────────────────────
                            _SectionHeader('Privacy',
                                isDark: isDark,
                                pillBg: pillBg,
                                pillBorder: pillBorder),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              child: Column(
                                children: [
                                  _VisibilityOption(
                                    icon: Icons.public_rounded,
                                    label: 'Public',
                                    desc: 'Anyone can view your profile',
                                    value: 'public',
                                    groupValue: _visibility,
                                    isDark: isDark,
                                    pillBg: pillBg,
                                    pillBorder: pillBorder,
                                    onChanged: (v) => setState(() {
                                      _visibility = v!;
                                      _dirty = true;
                                    }),
                                  ),
                                  _VisibilityOption(
                                    icon: Icons.group_rounded,
                                    label: 'Followers Only',
                                    desc: 'Only your followers can view',
                                    value: 'followers',
                                    groupValue: _visibility,
                                    isDark: isDark,
                                    pillBg: pillBg,
                                    pillBorder: pillBorder,
                                    onChanged: (v) => setState(() {
                                      _visibility = v!;
                                      _dirty = true;
                                    }),
                                  ),
                                  _VisibilityOption(
                                    icon: Icons.lock_outline_rounded,
                                    label: 'Private',
                                    desc: 'Only you can view',
                                    value: 'private',
                                    groupValue: _visibility,
                                    isDark: isDark,
                                    pillBg: pillBg,
                                    pillBorder: pillBorder,
                                    onChanged: (v) => setState(() {
                                      _visibility = v!;
                                      _dirty = true;
                                    }),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),
                          ],
                        ),
                      ),
                    ),
                    // ── Tab 2: Add Event ──────────────────────────────────
                    _AddEventTab(
                      userId: editingUserId,
                      isDark: isDark,
                      pillBg: pillBg,
                      pillBorder: pillBorder,
                      fgPrimary: fgPrimary,
                    ),
                  ],
                ),
              ),
            ],
          ),
          bottomNavigationBar: AnimatedBuilder(
            animation: _tabCtrl,
            builder: (context, _) {
              if (_tabCtrl.index == 1) return const SizedBox.shrink();
              return Container(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                decoration: BoxDecoration(
                  color: pillBg,
                  border: Border(top: BorderSide(color: pillBorder)),
                ),
                child: SafeArea(
                  top: false,
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed:
                          (_dirty && !_saving && state is! ProfileUpdating)
                              ? _save
                              : null,
                      icon: (_saving || state is ProfileUpdating)
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.check_rounded, size: 18),
                      label: Text(
                        _saving || state is ProfileUpdating
                            ? 'Saving...'
                            : 'Save',
                        style: GoogleFonts.plusJakartaSans(
                            fontWeight: FontWeight.w700, fontSize: 14),
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.mustGreen,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius:
                              BorderRadius.circular(AppDimensions.radiusFull),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Future<void> _confirmDiscard() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('Discard changes?',
            style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700)),
        content: Text('Your unsaved changes will be lost.',
            style: GoogleFonts.plusJakartaSans()),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child:
                  Text('Keep Editing', style: GoogleFonts.plusJakartaSans())),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text('Discard',
                  style: GoogleFonts.plusJakartaSans(
                      fontWeight: FontWeight.w700))),
        ],
      ),
    );
    if (confirmed == true && mounted) context.pop();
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
}

// ─────────────────────────────────────────────────────────────────────────────
// Add Event Tab
// ─────────────────────────────────────────────────────────────────────────────

class _AddEventTab extends StatefulWidget {
  final String userId;
  final bool isDark;
  final Color pillBg;
  final Color pillBorder;
  final Color fgPrimary;

  const _AddEventTab({
    required this.userId,
    required this.isDark,
    required this.pillBg,
    required this.pillBorder,
    required this.fgPrimary,
  });

  @override
  State<_AddEventTab> createState() => _AddEventTabState();
}

class _AddEventTabState extends State<_AddEventTab> {
  final _titleCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _picker = ImagePicker();

  final List<File> _mediaFiles = [];
  final List<String> _mediaTypes = [];
  bool _saving = false;

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickMedia(String type) async {
    try {
      XFile? picked;
      if (type == 'image') {
        final source = await _chooseMediaSource();
        if (source == null || !mounted) return;
        final edited = await StarTrackImageEditor.pickAndEditImage(
          context,
          source: source,
          picker: _picker,
          imageQuality: 90,
          maxWidth: 1600,
          folder: 'profile_events',
        );
        if (edited == null || !mounted) return;
        setState(() {
          _mediaFiles.add(edited);
          _mediaTypes.add(type);
        });
        return;
      } else {
        final source = await _chooseMediaSource();
        if (source == null || !mounted) return;
        picked = await _picker.pickVideo(source: source);
      }
      if (picked == null || !mounted) return;
      setState(() {
        _mediaFiles.add(File(picked!.path));
        _mediaTypes.add(type);
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not pick $type: $e')),
        );
      }
    }
  }

  Future<ImageSource?> _chooseMediaSource() {
    return showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => _PhotoSourceSheet(),
    );
  }

  Future<void> _save() async {
    final title = _titleCtrl.text.trim();
    final desc = _descCtrl.text.trim();
    if (desc.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a description.')),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final userId = widget.userId.trim();
      if (userId.isEmpty) throw Exception('Not authenticated');

      final cloudinary = sl<CloudinaryService>();
      final uploadedUrls = <String>[];

      for (final file in _mediaFiles) {
        final url = await cloudinary.uploadFile(file, folder: 'profile_events');
        uploadedUrls.add(url);
      }

      final dao = sl<ProfileEventDao>();
      final now = DateTime.now();
      final event = ProfileEventModel(
        id: dao.generateId(),
        userId: userId,
        title: title,
        description: desc,
        mediaUrls: uploadedUrls,
        mediaTypes: List<String>.from(_mediaTypes),
        createdAt: now,
        updatedAt: now,
      );
      await dao.insertEvent(event);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Event saved!')),
      );
      _titleCtrl.clear();
      _descCtrl.clear();
      setState(() {
        _mediaFiles.clear();
        _mediaTypes.clear();
      });
      context.pop(true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save event: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fgSecondary =
        widget.isDark ? Colors.white60 : const Color(0xFF64748B);
    final cardBg = widget.isDark
        ? Colors.white.withValues(alpha: 0.05)
        : Colors.white.withValues(alpha: 0.75);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 100),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Add a Story Event',
            style: GoogleFonts.spaceGrotesk(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: widget.fgPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Capture a pitch, competition, launch, or milestone.',
            style: GoogleFonts.plusJakartaSans(
                fontSize: 13, color: fgSecondary, height: 1.5),
          ),
          const SizedBox(height: 24),

          // Title
          Container(
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
              border: Border.all(color: widget.pillBorder),
            ),
            child: TextField(
              controller: _titleCtrl,
              style: GoogleFonts.plusJakartaSans(
                  fontSize: 14, color: widget.fgPrimary),
              decoration: InputDecoration(
                hintText: 'Event title (optional)',
                hintStyle: GoogleFonts.plusJakartaSans(
                    fontSize: 14, color: fgSecondary),
                border: InputBorder.none,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Description — multiple entries support via the same field
          Container(
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
              border: Border.all(color: widget.pillBorder),
            ),
            child: TextField(
              controller: _descCtrl,
              minLines: 4,
              maxLines: 8,
              style: GoogleFonts.plusJakartaSans(
                  fontSize: 14, color: widget.fgPrimary),
              decoration: InputDecoration(
                hintText: 'Describe what happened…',
                hintStyle: GoogleFonts.plusJakartaSans(
                    fontSize: 14, color: fgSecondary),
                border: InputBorder.none,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              ),
            ),
          ),
          const SizedBox(height: 20),

          // Media picker buttons
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _pickMedia('image'),
                  icon: const Icon(Icons.image_outlined, size: 18),
                  label: Text('Add Photo',
                      style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w600, fontSize: 13)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.primary,
                    side: BorderSide(
                        color: AppColors.primary.withValues(alpha: 0.5)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(AppDimensions.radiusFull)),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _pickMedia('video'),
                  icon: const Icon(Icons.videocam_outlined, size: 18),
                  label: Text('Add Video',
                      style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w600, fontSize: 13)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.primary,
                    side: BorderSide(
                        color: AppColors.primary.withValues(alpha: 0.5)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(AppDimensions.radiusFull)),
                  ),
                ),
              ),
            ],
          ),

          // Media previews — all items visible in a wrap grid
          if (_mediaFiles.isNotEmpty) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                const Icon(Icons.perm_media_outlined,
                    size: 15, color: AppColors.primary),
                const SizedBox(width: 6),
                Text(
                  '${_mediaFiles.length} file${_mediaFiles.length == 1 ? '' : 's'} attached',
                  style: GoogleFonts.plusJakartaSans(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.primary),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: List.generate(_mediaFiles.length, (i) {
                final isVideo = _mediaTypes[i] == 'video';
                return SizedBox(
                  width: 106,
                  height: 106,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ClipRRect(
                        borderRadius:
                            BorderRadius.circular(AppDimensions.radiusMd),
                        child: isVideo
                            ? Container(
                                decoration: const BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      Color(0xFF102A43),
                                      Color(0xFF2563EB)
                                    ],
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                  ),
                                ),
                                child: const Icon(
                                    Icons.play_circle_filled_rounded,
                                    size: 40,
                                    color: Colors.white),
                              )
                            : Image.file(_mediaFiles[i], fit: BoxFit.cover),
                      ),
                      // type badge
                      Positioned(
                        left: 6,
                        bottom: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.55),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            isVideo ? 'Video' : 'Photo',
                            style: GoogleFonts.plusJakartaSans(
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                color: Colors.white),
                          ),
                        ),
                      ),
                      // remove button
                      Positioned(
                        top: 5,
                        right: 5,
                        child: GestureDetector(
                          onTap: () => setState(() {
                            _mediaFiles.removeAt(i);
                            _mediaTypes.removeAt(i);
                          }),
                          child: Container(
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.65),
                              shape: BoxShape.circle,
                              border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.5),
                                  width: 1),
                            ),
                            child: const Icon(Icons.close_rounded,
                                size: 14, color: Colors.white),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ),
          ],

          const SizedBox(height: 28),

          // Save button
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.check_circle_outline_rounded, size: 18),
              label: Text(
                _saving ? 'Saving…' : 'Save Event',
                style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w700, fontSize: 14),
              ),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.mustGreen,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                    borderRadius:
                        BorderRadius.circular(AppDimensions.radiusFull)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Section header with frosted pill
// ─────────────────────────────────────────────────────────────────────────────

class _SectionHeader extends StatelessWidget {
  final String title;
  final bool isDark;
  final Color pillBg;
  final Color pillBorder;

  const _SectionHeader(
    this.title, {
    required this.isDark,
    required this.pillBg,
    required this.pillBorder,
  });

  @override
  Widget build(BuildContext context) {
    final fgSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 28, 16, 10),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 16,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFF2563EB), Color(0xFF1152D4)],
              ),
              borderRadius: BorderRadius.circular(99),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            title.toUpperCase(),
            style: GoogleFonts.plusJakartaSans(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: fgSecondary,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Container(
              height: 1,
              color: pillBorder,
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Visibility option card
// ─────────────────────────────────────────────────────────────────────────────

class _VisibilityOption extends StatelessWidget {
  final IconData icon;
  final String label;
  final String desc;
  final String value;
  final String groupValue;
  final ValueChanged<String?> onChanged;
  final bool isDark;
  final Color pillBg;
  final Color pillBorder;

  const _VisibilityOption({
    required this.icon,
    required this.label,
    required this.desc,
    required this.value,
    required this.groupValue,
    required this.onChanged,
    required this.isDark,
    required this.pillBg,
    required this.pillBorder,
  });

  @override
  Widget build(BuildContext context) {
    final active = groupValue == value;
    final fgPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final fgSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);

    return GestureDetector(
      onTap: () => onChanged(value),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: active ? AppColors.primary.withValues(alpha: 0.08) : pillBg,
          borderRadius: BorderRadius.circular(AppDimensions.radiusSm),
          border: Border.all(
            color: active ? AppColors.primary : pillBorder,
            width: active ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: active
                    ? AppColors.primary.withValues(alpha: 0.15)
                    : (isDark
                        ? Colors.white.withValues(alpha: 0.06)
                        : const Color(0xFFEFF4FF)),
                shape: BoxShape.circle,
              ),
              child: Icon(icon,
                  size: 18, color: active ? AppColors.primary : fgSecondary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      style: GoogleFonts.plusJakartaSans(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: active ? AppColors.primary : fgPrimary)),
                  const SizedBox(height: 2),
                  Text(desc,
                      style: GoogleFonts.plusJakartaSans(
                          fontSize: 11, color: fgSecondary)),
                ],
              ),
            ),
            Icon(
              active
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_unchecked_rounded,
              color: active ? AppColors.primary : fgSecondary,
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Photo source bottom sheet
// ─────────────────────────────────────────────────────────────────────────────

class _PhotoSourceSheet extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sheetBg = isDark ? const Color(0xFF0C1E54) : Colors.white;
    final fgPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final divColor =
        isDark ? Colors.white.withValues(alpha: 0.10) : const Color(0xFFE2E8F0);

    return Container(
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Drag handle
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.20)
                        : Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(2)),
              ),
              const SizedBox(height: 20),
              Text('Choose Photo',
                  style: GoogleFonts.plusJakartaSans(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: fgPrimary)),
              const SizedBox(height: 16),
              Divider(height: 1, color: divColor),
              ListTile(
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.camera_alt_rounded,
                      color: AppColors.primary, size: 20),
                ),
                title: Text('Take Photo',
                    style: GoogleFonts.plusJakartaSans(
                        fontWeight: FontWeight.w600, color: fgPrimary)),
                onTap: () => Navigator.pop(context, ImageSource.camera),
              ),
              Divider(height: 1, color: divColor, indent: 16, endIndent: 16),
              ListTile(
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.photo_library_rounded,
                      color: AppColors.primary, size: 20),
                ),
                title: Text('Choose from Gallery',
                    style: GoogleFonts.plusJakartaSans(
                        fontWeight: FontWeight.w600, color: fgPrimary)),
                onTap: () => Navigator.pop(context, ImageSource.gallery),
              ),
              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
    );
  }
}
