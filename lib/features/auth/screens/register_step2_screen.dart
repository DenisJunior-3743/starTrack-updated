// lib/features/auth/screens/register_step2_screen.dart
//
// MUST StarTrack â€” Registration Step 2: University Information
//
// Collects: registration number, admission year, faculty, program,
//           year of study, student email.
// Cross-validates reg number against email prefix.
// The most important validation step â€” data matches official MUST records.
//
// HCI: inline reg-number format hint, cross-field validation on submit,
//      error banner if inconsistency detected.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

class RegisterStep2Screen extends StatefulWidget {
  final Map<String, dynamic> step1Data;
  const RegisterStep2Screen({
    super.key,
    this.step1Data = const {},
  });

  @override
  State<RegisterStep2Screen> createState() => _RegisterStep2ScreenState();
}

class _RegisterStep2ScreenState extends State<RegisterStep2Screen> {
  final _formKey = GlobalKey<FormState>();
  final _regNumCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _regNumberFormatter = const _RegNumberFormatter();
  String? _lastAutoEmail;

  String? _admissionYear;
  String? _faculty;
  String? _selectedProgramCode;
  int? _yearOfStudy;
  String? _crossValidationError;

  // DB-backed faculty/program data
  bool _loadingFaculties = true;
  Map<String, List<_ProgramOption>> _facultyPrograms = {};

  @override
  void initState() {
    super.initState();
    _loadFacultyData();
  }

  Future<void> _loadFacultyData() async {
    try {
      final faculties = await sl<FacultyDao>().getAllFaculties();
      final courseDao = sl<CourseDao>();

      final loaded = <String, List<_ProgramOption>>{};
      for (final faculty in faculties) {
        final courses = await courseDao.getCoursesByFaculty(faculty.id);
        loaded[faculty.name] = courses
            .map((course) => _ProgramOption(code: course.code, name: course.name))
            .toList(growable: false);
      }

      if (!mounted) return;
      setState(() {
        _facultyPrograms = loaded;
        _loadingFaculties = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingFaculties = false;
      });
    }
  }

  List<String> get _faculties => _facultyPrograms.keys.toList(growable: false);
  List<_ProgramOption> get _programsForSelectedFaculty =>
      _faculty == null ? const [] : (_facultyPrograms[_faculty] ?? const []);
  _ProgramOption? get _selectedProgram {
    if (_selectedProgramCode == null) return null;
    for (final option in _programsForSelectedFaculty) {
      if (option.code == _selectedProgramCode) return option;
    }
    return null;
  }

  _ProgramSelection? _findProgramByCode(String code) {
    for (final entry in _facultyPrograms.entries) {
      for (final option in entry.value) {
        if (option.code == code) {
          return _ProgramSelection(
            faculty: entry.key,
            program: option,
          );
        }
      }
    }
    return null;
  }

  List<String> get _admissionYears => List.generate(
    6, (i) => (DateTime.now().year - i).toString(),
  );

  @override
  void dispose() {
    _regNumCtrl.dispose();
    _emailCtrl.dispose();
    super.dispose();
  }

  String get _normalizedRegNumber =>
      _RegNumberFormatter.extractValue(_regNumCtrl.text);

  void _validateCrossFields() {
    final regNumber = _normalizedRegNumber;
    final email = _emailCtrl.text.trim();
    final admissionYear = _admissionYear;
    final faculty = _faculty;
    final selectedProgramCode = _selectedProgramCode;

    setState(() {
      _crossValidationError = MustValidators.parseRegNumber(regNumber).fold(
        (err) => err,
        (parsedReg) {
          final emailError = MustValidators.validateStudentEmail(email);
          if (emailError != null) return emailError;

          if (admissionYear != null && parsedReg.year != admissionYear) {
            return 'Admission year must match your registration number year '
                '(${parsedReg.year}).';
          }

          if (selectedProgramCode != null &&
              parsedReg.programCode != selectedProgramCode) {
            return 'Program code in registration number '
                '(${parsedReg.programCode}) must match selected program '
                '($selectedProgramCode).';
          }

          if (faculty != null) {
            final allowedCodes =
                (_facultyPrograms[faculty] ?? const []).map((p) => p.code);
            if (!allowedCodes.contains(parsedReg.programCode)) {
              return 'Program code ${parsedReg.programCode} does not belong to '
                  'selected faculty $faculty.';
            }
          }

          final expectedEmail =
              '${parsedReg.expectedEmailPrefix.toLowerCase()}@std.must.ac.ug';
          if (email.toLowerCase() != expectedEmail) {
            return 'Institutional email must match registration number.\n'
              'Expected: $expectedEmail';
          }

          return null;
        },
      );
    });
  }

  void _autoFillFromRegNumber() {
    final parsed = MustValidators.parseRegNumber(_normalizedRegNumber);
    parsed.fold(
      (_) {},
      (reg) {
        final selection = _findProgramByCode(reg.programCode);
        final expectedEmail =
            '${reg.expectedEmailPrefix.toLowerCase()}@std.must.ac.ug';

        setState(() {
          _admissionYear = reg.year;
          if (selection != null) {
            _faculty = selection.faculty;
            _selectedProgramCode = selection.program.code;
          }
        });

        final canOverwriteEmail = _emailCtrl.text.trim().isEmpty ||
            _emailCtrl.text.trim().toLowerCase() ==
                (_lastAutoEmail ?? '').toLowerCase();
        if (canOverwriteEmail) {
          _emailCtrl.text = expectedEmail;
          _lastAutoEmail = expectedEmail;
        }
      },
    );
  }

  void _next(BuildContext context) {
    if (!_formKey.currentState!.validate()) return;
    _validateCrossFields();
    if (_crossValidationError != null) return;

    final selectedProgram = _selectedProgram;
    if (selectedProgram == null) return;

    final data = {
      ...widget.step1Data,
      'regNumber': _normalizedRegNumber,
      'admissionYear': _admissionYear,
      'faculty': _faculty,
      'programName': selectedProgram.name,
      'programCode': selectedProgram.code,
      'courseName': selectedProgram.name,
      'yearOfStudy': _yearOfStudy,
      'email': _emailCtrl.text.trim(),
    };

    context.read<AuthCubit>().advanceToStep3(data);
    context.pushNamed(RouteNames.registerStep3Name, extra: data);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return BlocProvider.value(
      value: sl<AuthCubit>(),
      child: Builder(builder: (ctx) {
        return Scaffold(
          appBar: AppBar(
            title: const Text(AppStrings.step2Title),
            leading: BackButton(onPressed: () => ctx.pop()),
          ),
          body: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: isDark
                    ? [colorScheme.surface, colorScheme.surface]
                    : [colorScheme.surface, colorScheme.surface],
              ),
            ),
            child: Stack(
              children: [
                Positioned(
                  top: -80,
                  right: -70,
                  child: _GlowBlob(
                    size: 220,
                    color: colorScheme.primary.withValues(alpha: isDark ? 0.18 : 0.20),
                  ),
                ),
                Positioned(
                  bottom: -90,
                  left: -85,
                  child: _GlowBlob(
                    size: 250,
                    color: colorScheme.secondary.withValues(alpha: isDark ? 0.13 : 0.14),
                  ),
                ),
                if (_loadingFaculties)
                  const Center(child: CircularProgressIndicator())
                else
                  Form(
            key: _formKey,
            child: Column(
              children: [
                const ProgressStepper(currentStep: 2),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Step hero
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [colorScheme.primary, colorScheme.secondary],
                            ),
                            borderRadius:
                                BorderRadius.circular(AppDimensions.radiusLg),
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
                                  color: colorScheme.onPrimary.withValues(alpha: 0.20),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(Icons.school_outlined,
                                    color: colorScheme.onPrimary, size: 24),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('University Information',
                                        style: GoogleFonts.spaceGrotesk(
                                            fontSize: 18,
                                            fontWeight: FontWeight.w800,
                                        color: colorScheme.onPrimary,
                                            letterSpacing: -0.3)),
                                    const SizedBox(height: 3),
                                    Text(
                                        'Match your official admission letter exactly.',
                                        style: GoogleFonts.plusJakartaSans(
                                            fontSize: 12.5,
                                          color: colorScheme.onPrimary
                                                .withValues(alpha: 0.80))),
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
                            color: colorScheme.surface,
                            borderRadius:
                                BorderRadius.circular(AppDimensions.radiusLg),
                            border: Border.all(
                                color: colorScheme.outline.withValues(alpha: 0.20)),
                            boxShadow: [
                              BoxShadow(
                                color: colorScheme.primary.withValues(alpha: isDark ? 0.14 : 0.08),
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
                                label: AppStrings.registrationNumber,
                                hint: '2023/BSE/164/PS',
                                controller: _regNumCtrl,
                                prefixIcon: const Icon(Icons.badge_outlined),
                                keyboardType: TextInputType.visiblePassword,
                                inputFormatters: [_regNumberFormatter],
                                helperText:
                                    'Format: YYYY/Code/Number/PS or GS — auto-fills year & program',
                                validator: (_) =>
                                    MustValidators.validateRegNumber(
                                        _normalizedRegNumber),
                                onChanged: (_) {
                                  _autoFillFromRegNumber();
                                  if (_crossValidationError != null) {
                                    _validateCrossFields();
                                  }
                                },
                              ),
                              const SizedBox(height: AppDimensions.spacingMd),
                              StDropdown<String>(
                                label: AppStrings.admissionYear,
                                value: _admissionYear,
                                hint: 'Select Year',
                                items: _admissionYears
                                    .map((y) =>
                                        DropdownMenuItem(value: y, child: Text(y)))
                                    .toList(),
                                onChanged: (_) {},
                                enabled: false,
                                helperText:
                                    'Auto-filled from your registration number.',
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
                                onChanged: (_) {},
                                enabled: false,
                                helperText:
                                    'Locked to program in your registration number.',
                              ),
                              const SizedBox(height: AppDimensions.spacingMd),
                              StDropdown<String>(
                                label: AppStrings.programName,
                                value: _selectedProgramCode,
                                hint: _faculty == null
                                    ? 'Select faculty first'
                                    : 'Select Program',
                                items: _programsForSelectedFaculty
                                    .map((p) => DropdownMenuItem<String>(
                                          value: p.code,
                                          child: Text(p.name,
                                              overflow: TextOverflow.ellipsis),
                                        ))
                                    .toList(),
                                onChanged: (_) {},
                                enabled: false,
                                helperText:
                                    'Locked to program in your registration number.',
                              ),
                              const SizedBox(height: AppDimensions.spacingMd),
                              StDropdown<int>(
                                label: AppStrings.yearOfStudy,
                                value: _yearOfStudy,
                                hint: 'Select Year',
                                items: List.generate(
                                    5,
                                    (i) => DropdownMenuItem(
                                        value: i + 1,
                                        child: Text('Year ${i + 1}'))).toList(),
                                onChanged: (v) =>
                                    setState(() => _yearOfStudy = v),
                                validator: (v) =>
                                    v == null ? 'Select your year of study.' : null,
                              ),
                              const SizedBox(height: AppDimensions.spacingMd),
                              StTextField(
                                label: 'Institutional Email',
                                hint: 'username@std.must.ac.ug',
                                controller: _emailCtrl,
                                keyboardType: TextInputType.emailAddress,
                                prefixIcon: const Icon(Icons.verified_outlined,
                                    color: AppColors.primary),
                                enabled: false,
                                helperText:
                                    'Auto-generated from the registration number.',
                              ),
                            ],
                          ),
                        ),

                        if (_crossValidationError != null) ...[
                          const SizedBox(height: 12),
                          InfoBanner.error(message: _crossValidationError!),
                        ],
                        const SizedBox(height: 12),
                        const InfoBanner.warning(
                          message:
                              'Ensure all university details match your official admission letter to avoid delays in profile verification.',
                        ),
                        const SizedBox(height: 100),
                      ],
                    ),
                  ),
                ),
              ],
            ),
                  ),
              ],
            ),
          ),

          bottomNavigationBar: _StepFooter(
            showBack: true,
            onBack: () => ctx.pop(),
            onNext: () => _next(ctx),
          ),
        );
      }),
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

class _ProgramOption {
  final String code;
  final String name;

  const _ProgramOption({required this.code, required this.name});
}

class _ProgramSelection {
  final String faculty;
  final _ProgramOption program;

  const _ProgramSelection({required this.faculty, required this.program});
}

class _RegNumberFormatter extends TextInputFormatter {
  const _RegNumberFormatter();

  static const List<int> _segmentLengths = [4, 3, 3, 2];
  static const String _mask = '----/---/---/--';

  static String extractValue(String value) =>
      value.replaceAll('-', '').trim();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final raw = _sanitize(newValue.text);

    final formatted = _format(raw);
    final rawCursor =
        _countAcceptedCharsBeforeCursor(newValue.text, newValue.selection.baseOffset);
    final selectionOffset =
        _formattedOffsetForRawIndex(rawCursor.clamp(0, raw.length), formatted);

    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: selectionOffset),
      composing: TextRange.empty,
    );
  }

  String _sanitize(String value) {
    final cleaned = value.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    final buffer = StringBuffer();
    var segmentIndex = 0;
    var segmentCharCount = 0;

    for (final char in cleaned.characters) {
      if (segmentIndex >= _segmentLengths.length) break;
      if (!_isAllowedForSegment(char, segmentIndex, segmentCharCount)) {
        continue;
      }

      buffer.write(char);
      segmentCharCount++;

      if (segmentCharCount == _segmentLengths[segmentIndex]) {
        segmentIndex++;
        segmentCharCount = 0;
      }
    }

    return buffer.toString();
  }

  bool _isAllowedForSegment(
    String char,
    int segmentIndex,
    int segmentCharCount,
  ) {
    final isDigit = RegExp(r'\d').hasMatch(char);
    final isLetter = RegExp(r'[A-Z]').hasMatch(char);
    return switch (segmentIndex) {
      0 || 2 => isDigit,
      1 => isLetter,
      3 => switch (segmentCharCount) {
          0 => char == 'P' || char == 'G',
          1 => char == 'S',
          _ => false,
        },
      _ => false,
    };
  }

  String _format(String raw) {
    final chars = _mask.split('');
    final rawChars = raw.characters.toList(growable: false);
    var rawIndex = 0;

    for (var i = 0; i < chars.length && rawIndex < rawChars.length; i++) {
      if (chars[i] == '-') {
        chars[i] = rawChars[rawIndex++];
      }
    }

    return chars.join();
  }

  int _countAcceptedCharsBeforeCursor(String value, int cursor) {
    if (cursor <= 0) return 0;
    final safeCursor = cursor.clamp(0, value.length);
    return _sanitize(value.substring(0, safeCursor)).length;
  }

  int _formattedOffsetForRawIndex(int rawIndex, String formatted) {
    if (rawIndex <= 0) return 0;
    var seen = 0;
    for (var i = 0; i < formatted.length; i++) {
      final char = formatted[i];
      if (RegExp(r'[A-Z0-9]').hasMatch(char)) {
        seen++;
        if (seen == rawIndex) {
          return i + 1;
        }
      }
    }
    return formatted.contains('-') ? formatted.indexOf('-') : formatted.length;
  }
}

class _StepFooter extends StatelessWidget {
  final bool showBack;
  final VoidCallback onBack;
  final VoidCallback onNext;

  const _StepFooter({
    required this.showBack,
    required this.onBack,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Row(
          children: [
            if (showBack)
              Expanded(
                child: StOutlinedButton(
                  label: AppStrings.previousStep,
                  leadingIcon: Icons.arrow_back_rounded,
                  buttonHeight: 48,
                  onPressed: onBack,
                ),
              ),
            if (showBack) const SizedBox(width: 12),
            Expanded(
              flex: showBack ? 2 : 1,
              child: SizedBox(
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: onNext,
                  iconAlignment: IconAlignment.end,
                  icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                  label: Text(
                    'Next Step',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Theme.of(context).colorScheme.onPrimary,
                    shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(AppDimensions.radiusMd),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

