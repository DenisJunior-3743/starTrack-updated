import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/di/injection_container.dart';
import '../../../data/local/dao/sync_queue_dao.dart';
import '../../../data/remote/sync_service.dart';

class SyncQueueDetailsScreen extends StatefulWidget {
  const SyncQueueDetailsScreen({super.key});

  @override
  State<SyncQueueDetailsScreen> createState() =>
      _SyncQueueDetailsScreenState();
}

class _SyncQueueDetailsScreenState extends State<SyncQueueDetailsScreen> {
  final _syncQueueDao = sl<SyncQueueDao>();
  final _syncService = sl<SyncService>();

  bool _loading = true;
  List<Map<String, dynamic>> _pendingJobs = [];
  List<Map<String, dynamic>> _deadLetterJobs = [];
  int _totalPending = 0;
  int _totalDeadLetters = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final pending = await _syncQueueDao.getReadyJobs(limit: 50);
      final allItems = await _syncQueueDao.getPendingItems();
      final totalPending = await _syncQueueDao.getPendingCount();
      final totalDeadLetters = await _syncQueueDao.getDeadLetterCount();

      if (!mounted) return;
      setState(() {
        _pendingJobs = pending.map((e) => e.toMap()).toList();
        _deadLetterJobs = allItems.map((e) => e.toMap()).toList();
        _totalPending = totalPending;
        _totalDeadLetters = totalDeadLetters;
      });
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _retryJob(String jobId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Retry Job?'),
        content: const Text('This will attempt to resync this job.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Retry')),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      await _syncQueueDao.markSynced(jobId);
      await _syncService.processPendingSync();
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Job retry initiated')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to retry: $e')),
      );
    }
  }

  Future<void> _deleteJob(String jobId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Job?'),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      await _syncQueueDao.deleteJob(jobId);
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Job deleted')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to delete: $e')),
      );
    }
  }

  Future<void> _clearAllDead() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear Dead Letters?'),
        content: Text('This will delete $_totalDeadLetters failed job(s).'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Clear')),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      await _syncQueueDao.clearFailed();
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Dead letters cleared')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to clear: $e')),
      );
    }
  }

  Widget _jobCard({
    required Map<String, dynamic> job,
    required bool isDead,
  }) {
    final operation = job['operation'] as String? ?? 'unknown';
    final entity = job['entity'] as String? ?? 'unknown';
    final createdAt = job['created_at'] as String? ?? '';
    final retries = job['retries'] as int? ?? 0;
    final error = job['error'] as String? ?? '';
    final jobId = job['id']?.toString() ?? '';
    final jobIdShort =
        jobId.length > 12 ? jobId.substring(0, 12) : jobId;

    final accentColor = isDead ? AppColors.danger : AppColors.warning;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: Theme.of(context).brightness == Brightness.dark
            ? AppColors.surfaceDark
            : Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: accentColor.withValues(alpha: 0.25),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        leading: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: accentColor.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Icon(
            isDead
                ? Icons.error_outline_rounded
                : Icons.pending_actions_rounded,
            size: 16,
            color: accentColor,
          ),
        ),
        title: Text(
          '$operation $entity',
          style: GoogleFonts.plusJakartaSans(
              fontWeight: FontWeight.w700, fontSize: 13),
        ),
        subtitle: createdAt.isNotEmpty
            ? Text(
                createdAt,
                style: GoogleFonts.plusJakartaSans(
                    fontSize: 10,
                    color: AppColors.textSecondaryLight),
              )
            : null,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Divider(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _infoCell('Job ID', jobIdShort.isEmpty ? 'N/A' : '$jobIdShort…'),
                    ),
                    Expanded(
                      child: _infoCell('Retries', '$retries'),
                    ),
                    Expanded(
                      child: _infoCell(
                          'Status', isDead ? 'Dead' : 'Pending',
                          valueColor: accentColor),
                    ),
                  ],
                ),
                if (error.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppColors.danger.withValues(alpha: 0.07),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                          color: AppColors.danger.withValues(alpha: 0.20)),
                    ),
                    child: Text(
                      error,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 10,
                        color: AppColors.danger,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (!isDead) ...[
                      OutlinedButton.icon(
                        onPressed: () => _retryJob(jobId),
                        icon: const Icon(Icons.refresh_rounded, size: 14),
                        label: const Text('Retry'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 7),
                          textStyle: GoogleFonts.plusJakartaSans(
                              fontSize: 12, fontWeight: FontWeight.w600),
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    FilledButton.icon(
                      onPressed: () => _deleteJob(jobId),
                      icon: const Icon(Icons.delete_outline_rounded, size: 14),
                      label: const Text('Delete'),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.danger,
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
        ],
      ),
    );
  }

  Widget _infoCell(String label, String value, {Color? valueColor}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 10,
            color: AppColors.textSecondaryLight,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: valueColor,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sync Queue Monitor'),
        actions: [
          if (_totalDeadLetters > 0)
            IconButton(
              icon: const Icon(Icons.delete_sweep_rounded),
              tooltip: 'Clear dead letters',
              onPressed: _clearAllDead,
            ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh',
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: AppColors.primary.withValues(alpha: 0.07),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                                color:
                                    AppColors.primary.withValues(alpha: 0.18)),
                          ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  color:
                                      AppColors.primary.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Icon(Icons.pending_actions_rounded,
                                    size: 15, color: AppColors.primary),
                              ),
                              const SizedBox(width: 10),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Pending',
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 10,
                                      color: AppColors.primary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    '$_totalPending',
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.primary,
                                      height: 1.1,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: AppColors.danger.withValues(alpha: 0.07),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                                color:
                                    AppColors.danger.withValues(alpha: 0.18)),
                          ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  color:
                                      AppColors.danger.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Icon(Icons.error_outline_rounded,
                                    size: 15, color: AppColors.danger),
                              ),
                              const SizedBox(width: 10),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Dead Letters',
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 10,
                                      color: AppColors.danger,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    '$_totalDeadLetters',
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.danger,
                                      height: 1.1,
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
                  const SizedBox(height: 16),
                  if (_pendingJobs.isEmpty && _totalPending == 0)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('✓ No pending jobs'),
                      ),
                    ),
                  if (_pendingJobs.isNotEmpty) ...[
                    Text(
                      'Pending Jobs (${_pendingJobs.length})',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textSecondaryLight,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ..._pendingJobs
                      .map((job) => _jobCard(job: job, isDead: false)),
                  ],
                  if (_deadLetterJobs.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text(
                      'Dead Letter Jobs (${_deadLetterJobs.length})',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.danger,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ..._deadLetterJobs
                      .map((job) => _jobCard(job: job, isDead: true)),
                  ],
                  if (_deadLetterJobs.isEmpty && _totalDeadLetters == 0)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('✓ No dead letters'),
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}
