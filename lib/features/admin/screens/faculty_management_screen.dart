// lib/features/admin/screens/faculty_management_screen.dart
//
// MUST StarTrack — Faculty Management Screen
//
// Admin interface to create, edit, archive, and view faculties.
// Part of the expanded admin dashboard.

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/constants/app_colors.dart';
import '../../../data/models/faculty_model.dart';
import '../bloc/faculty_management_cubit.dart';

class FacultyManagementScreen extends StatefulWidget {
  final bool embedded;

  const FacultyManagementScreen({super.key, this.embedded = false});

  @override
  State<FacultyManagementScreen> createState() => _FacultyManagementScreenState();
}

class _FacultyManagementScreenState extends State<FacultyManagementScreen> {
  bool _showArchived = false;

  @override
  void initState() {
    super.initState();
    _loadFaculties();
  }

  void _loadFaculties() {
    context.read<FacultyManagementCubit>().loadFaculties(
          activeOnly: !_showArchived,
        );
  }

  void _toggleArchivedView() {
    setState(() => _showArchived = !_showArchived);
    _loadFaculties();
  }

  void _showFacultyDialog({FacultyModel? existing}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final codeCtrl = TextEditingController(text: existing?.code ?? '');
    final descCtrl = TextEditingController(text: existing?.description ?? '');
    final emailCtrl = TextEditingController(text: existing?.contactEmail ?? '');
    final headCtrl = TextEditingController(text: existing?.headOfFaculty ?? '');

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor:
            isDark ? AppColors.surfaceDark : AppColors.backgroundLight,
        title: Text(
          existing != null ? 'Edit Faculty' : 'Add Faculty',
          style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildTextField('Faculty Name', nameCtrl, isDark),
              const SizedBox(height: 12),
              _buildTextField('Code (e.g., CSI)', codeCtrl, isDark),
              const SizedBox(height: 12),
              _buildTextField('Description', descCtrl, isDark, maxLines: 3),
              const SizedBox(height: 12),
              _buildTextField('Contact Email', emailCtrl, isDark),
              const SizedBox(height: 12),
              _buildTextField('Head of Faculty', headCtrl, isDark),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              final cubit = context.read<FacultyManagementCubit>();
              if (existing != null) {
                cubit.updateFaculty(
                  id: existing.id,
                  name: nameCtrl.text.trim(),
                  code: codeCtrl.text.trim(),
                  description: descCtrl.text.trim().isEmpty
                      ? null
                      : descCtrl.text.trim(),
                  contactEmail: emailCtrl.text.trim().isEmpty
                      ? null
                      : emailCtrl.text.trim(),
                  headOfFaculty: headCtrl.text.trim().isEmpty
                      ? null
                      : headCtrl.text.trim(),
                  activeOnly: !_showArchived,
                );
              } else {
                cubit.createFaculty(
                  name: nameCtrl.text.trim(),
                  code: codeCtrl.text.trim(),
                  description: descCtrl.text.trim().isEmpty
                      ? null
                      : descCtrl.text.trim(),
                  contactEmail: emailCtrl.text.trim().isEmpty
                      ? null
                      : emailCtrl.text.trim(),
                  headOfFaculty: headCtrl.text.trim().isEmpty
                      ? null
                      : headCtrl.text.trim(),
                    activeOnly: !_showArchived,
                );
              }
              Navigator.pop(ctx);
            },
            child: Text(existing != null ? 'Update' : 'Create'),
          ),
        ],
      ),
    );
  }

  Widget _buildTextField(
    String label,
    TextEditingController controller,
    bool isDark, {
    int maxLines = 1,
  }) {
    return TextField(
      controller: controller,
      maxLines: maxLines,
      style: GoogleFonts.plusJakartaSans(fontSize: 14),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: GoogleFonts.plusJakartaSans(fontSize: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final body = BlocBuilder<FacultyManagementCubit, FacultyManagementState>(
        builder: (context, state) {
          if (state is FacultyManagementLoading) {
            return const Center(child: CircularProgressIndicator());
          }

          if (state is FacultyManagementError) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    state.message,
                    style: GoogleFonts.plusJakartaSans(color: AppColors.danger),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton(
                    onPressed: _loadFaculties,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            );
          }

          if (state is FacultiesLoaded) {
            final visibleFaculties = _showArchived
                ? state.faculties
                    .where((faculty) => !faculty.isActive)
                    .toList(growable: false)
                : state.faculties;

            if (visibleFaculties.isEmpty) {
              return Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.school_outlined,
                      size: 48,
                      color: AppColors.textHintLight,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _showArchived
                          ? 'No archived faculties yet'
                          : 'No faculties yet',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 14,
                        color: AppColors.textHintLight,
                      ),
                    ),
                  ],
                ),
              );
            }

            return ListView(
              padding: const EdgeInsets.all(16),
              children: visibleFaculties
                  .map(
                    (faculty) => FacultyCard(
                      faculty: faculty,
                      onEdit: () => _showFacultyDialog(existing: faculty),
                      onArchive: () => faculty.isActive
                          ? _showArchiveDialog(faculty)
                          : _showUnarchiveDialog(faculty),
                    ),
                  )
                  .toList(growable: false),
            );
          }

          return const SizedBox.shrink();
        },
      );

    if (widget.embedded) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              children: [
                Text(
                  'Faculties',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                OutlinedButton.icon(
                  onPressed: _toggleArchivedView,
                  icon: Icon(
                    _showArchived
                        ? Icons.visibility_outlined
                        : Icons.archive_outlined,
                    size: 15,
                  ),
                  label: Text(_showArchived ? 'Show Active' : 'Archived'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    textStyle: GoogleFonts.plusJakartaSans(fontSize: 12, fontWeight: FontWeight.w600),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                FilledButton.icon(
                  onPressed: () => _showFacultyDialog(),
                  icon: const Icon(Icons.add, size: 15),
                  label: const Text('Add Faculty'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    textStyle: GoogleFonts.plusJakartaSans(fontSize: 12, fontWeight: FontWeight.w600),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(child: body),
        ],
      );
    }

    return Scaffold(
      backgroundColor:
          isDark ? AppColors.backgroundDark : AppColors.backgroundLight,
      appBar: AppBar(
        title: Text(
          'Faculties',
          style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            onPressed: _toggleArchivedView,
            tooltip: _showArchived ? 'Show active faculties' : 'Show archived faculties',
            icon: Icon(
              _showArchived
                  ? Icons.visibility_outlined
                  : Icons.archive_outlined,
            ),
          ),
        ],
        elevation: 0,
      ),
      body: body,
      floatingActionButton: FloatingActionButton(
        onPressed: () => _showFacultyDialog(),
        tooltip: 'Add Faculty',
        child: const Icon(Icons.add),
      ),
    );
  }

  void _showArchiveDialog(FacultyModel faculty) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Archive Faculty?'),
        content: Text(
          'Faculty will be removed from active listings but kept in records.',
          style: GoogleFonts.plusJakartaSans(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              context.read<FacultyManagementCubit>().archiveFaculty(
                    faculty.id,
                    activeOnly: !_showArchived,
                  );
              Navigator.pop(ctx);
            },
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            child: const Text('Archive'),
          ),
        ],
      ),
    );
  }

  void _showUnarchiveDialog(FacultyModel faculty) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Unarchive Faculty?'),
        content: Text(
          'Faculty will be moved back to active listings.',
          style: GoogleFonts.plusJakartaSans(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              context.read<FacultyManagementCubit>().unarchiveFaculty(
                    faculty.id,
                    activeOnly: !_showArchived,
                  );
              Navigator.pop(ctx);
            },
            child: const Text('Unarchive'),
          ),
        ],
      ),
    );
  }
}

// ── Faculty Card Widget ────────────────────────────────────────────────────

class FacultyCard extends StatelessWidget {
  final FacultyModel faculty;
  final VoidCallback onEdit;
  final VoidCallback onArchive;

  const FacultyCard({
    required this.faculty,
    required this.onEdit,
    required this.onArchive,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final description = (faculty.description ?? '').trim();
    final contactEmail = (faculty.contactEmail ?? '').trim();
    final headOfFaculty = (faculty.headOfFaculty ?? '').trim();

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: isDark ? AppColors.surfaceDark : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark
              ? AppColors.borderDark
              : const Color(0xFFE8EDF5),
        ),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.09),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.school_outlined,
                      size: 16, color: AppColors.primary),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        faculty.name,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          faculty.code,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppColors.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (!faculty.isActive)
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.grey.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                          color: Colors.grey.withValues(alpha: 0.30)),
                    ),
                    child: Text(
                      'Archived',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: isDark
                            ? Colors.grey.shade400
                            : Colors.grey.shade600,
                      ),
                    ),
                  ),
              ],
            ),
            if (description.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                description,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  color: isDark
                      ? AppColors.textSecondaryDark
                      : AppColors.textSecondaryLight,
                  height: 1.4,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (headOfFaculty.isNotEmpty || contactEmail.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  if (headOfFaculty.isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.person_outline_rounded,
                            size: 13,
                            color: isDark
                                ? AppColors.textSecondaryDark
                                : AppColors.textSecondaryLight),
                        const SizedBox(width: 4),
                        Text(
                          headOfFaculty,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12,
                            color: isDark
                                ? AppColors.textSecondaryDark
                                : AppColors.textSecondaryLight,
                          ),
                        ),
                      ],
                    ),
                  if (contactEmail.isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.mail_outline_rounded,
                            size: 13,
                            color: isDark
                                ? AppColors.textSecondaryDark
                                : AppColors.textSecondaryLight),
                        const SizedBox(width: 4),
                        Text(
                          contactEmail,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12,
                            color: isDark
                                ? AppColors.textSecondaryDark
                                : AppColors.textSecondaryLight,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton.icon(
                  onPressed: onEdit,
                  icon: const Icon(Icons.edit_outlined, size: 14),
                  label: const Text('Edit'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 7),
                    textStyle: GoogleFonts.plusJakartaSans(
                        fontSize: 12, fontWeight: FontWeight.w600),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: onArchive,
                  icon: Icon(
                    faculty.isActive
                        ? Icons.archive_outlined
                        : Icons.unarchive_outlined,
                    size: 14,
                  ),
                  label: Text(faculty.isActive ? 'Archive' : 'Unarchive'),
                  style: FilledButton.styleFrom(
                    backgroundColor: faculty.isActive
                        ? AppColors.warning
                        : AppColors.success,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 7),
                    textStyle: GoogleFonts.plusJakartaSans(
                        fontSize: 12, fontWeight: FontWeight.w600),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
