import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_enums.dart';
import '../../../core/di/injection_container.dart';
import '../../../core/utils/media_path_utils.dart';
import '../../../data/local/dao/post_dao.dart';
import '../../../data/local/dao/sync_queue_dao.dart';
import '../../../data/models/post_model.dart';
import '../../../data/remote/sync_service.dart';
import '../../shared/screens/offline_video_player_screen.dart';

class PostModerationReviewScreen extends StatefulWidget {
  const PostModerationReviewScreen({
    super.key,
    required this.postId,
  });

  final String postId;

  @override
  State<PostModerationReviewScreen> createState() =>
      _PostModerationReviewScreenState();
}

class _PostModerationReviewScreenState
    extends State<PostModerationReviewScreen> {
  final _postDao = sl<PostDao>();
  final _syncQueueDao = sl<SyncQueueDao>();
  final _syncService = sl<SyncService>();

  PostModel? _post;
  bool _loading = true;
  bool _processing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final post = await _postDao.getPostById(widget.postId);
    if (!mounted) return;
    setState(() {
      _post = post;
      _loading = false;
    });
  }

  Future<void> _setModerationStatus(ModerationStatus status) async {
    final post = _post;
    if (post == null) return;

    setState(() => _processing = true);
    await _postDao.updateModerationStatus(postId: post.id, status: status);

    final updated = await _postDao.getPostById(post.id);
    if (updated != null) {
      await _syncQueueDao.enqueue(
        operation: 'update',
        entity: 'posts',
        entityId: updated.id,
        payload: updated
            .copyWith(
              moderationStatus: status,
              updatedAt: DateTime.now(),
            )
            .toMap(),
      );
      await _syncService.processPendingSync();
    }

    if (!mounted) return;
    setState(() => _processing = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          status == ModerationStatus.approved
              ? 'Post approved and published.'
              : 'Post rejected.',
        ),
      ),
    );
    Navigator.of(context).pop(true);
  }

  Widget _metaChip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }

  Color _aiDecisionColor(String? decision) {
    switch (decision) {
      case 'approve':
        return AppColors.success;
      case 'reject':
        return AppColors.danger;
      case 'needs_human':
        return AppColors.warning;
      default:
        return AppColors.textSecondaryLight;
    }
  }

  String _aiDecisionLabel(String? decision) {
    switch (decision) {
      case 'approve':
        return 'AI suggests approval';
      case 'reject':
        return 'AI suggests rejection';
      case 'needs_human':
        return 'AI needs human review';
      default:
        return 'AI review not available';
    }
  }

  Widget _buildAiReviewCard(PostModel post) {
    final color = _aiDecisionColor(post.aiDecision);
    final confidence = ((post.aiConfidence ?? 0) * 100).round();
    final scores = post.aiScores.entries.toList(growable: false);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
        color: color.withValues(alpha: 0.06),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _aiDecisionLabel(post.aiDecision),
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              _metaChip('$confidence% confidence', color),
            ],
          ),
          if ((post.aiFinalTake ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              post.aiFinalTake!.trim(),
              style: GoogleFonts.plusJakartaSans(fontSize: 13, height: 1.45),
            ),
          ],
          if (scores.isNotEmpty) ...[
            const SizedBox(height: 12),
            ...scores.map((entry) {
              final label = entry.key.replaceAll('_', ' ');
              final value = entry.value.clamp(0, 100);
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    SizedBox(
                      width: 148,
                      child: Text(
                        label,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: LinearProgressIndicator(
                          value: value / 100,
                          minHeight: 8,
                          color: color,
                          backgroundColor: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 34,
                      child: Text(
                        '$value',
                        textAlign: TextAlign.end,
                        style: GoogleFonts.plusJakartaSans(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
          if (post.aiFindings.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'AI Findings',
              style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            ...post.aiFindings.map(
              (finding) => Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '- $finding',
                  style: GoogleFonts.plusJakartaSans(fontSize: 12),
                ),
              ),
            ),
          ],
          if (post.aiEvidence.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Evidence Checked',
              style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            ...post.aiEvidence.map(
              (item) => Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '- $item',
                  style: GoogleFonts.plusJakartaSans(fontSize: 12),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildValidationAnswersCard(PostModel post) {
    Widget section(String title, Map<String, String> answers) {
      if (answers.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          ...answers.entries.map(
            (entry) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.key,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textSecondaryLight,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    entry.value,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    if (post.ownershipAnswers.isEmpty &&
        post.contentValidationAnswers.isEmpty) {
      return const SizedBox.shrink();
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          section('Project Ownership Answers', post.ownershipAnswers),
          if (post.ownershipAnswers.isNotEmpty &&
              post.contentValidationAnswers.isNotEmpty)
            const SizedBox(height: 8),
          section('Content Validation Answers', post.contentValidationAnswers),
        ],
      ),
    );
  }

  Future<void> _openExternalUrl(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  bool _isVideoUrl(String url) {
    if (isVideoMediaPath(url)) return true;
    final lower = url.toLowerCase();
    return RegExp(r'\.(mp4|mov|m4v|3gp|webm|mkv)(\?|$)').hasMatch(lower) ||
        _isExternalWebVideo(url);
  }

  Widget _buildMediaPreview(String url, PostModel post) {
    if (_isVideoUrl(url)) {
      final isExternal = _isExternalWebVideo(url);
      return InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          if (isExternal) {
            _openExternalUrl(url);
            return;
          }
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => OfflineVideoPlayerScreen(
                source: url,
                title: post.title,
              ),
            ),
          );
        },
        child: AspectRatio(
          aspectRatio: 16 / 9,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Stack(
              fit: StackFit.expand,
              children: [
                _ModerationVideoThumbnail(
                  source: url,
                  label: isExternal ? 'Web video' : 'Video',
                ),
                Positioned(
                  right: 10,
                  bottom: 10,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      isExternal ? 'Open' : 'Play',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final image = isLocalMediaPath(url)
        ? Image.file(
            File(url),
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => Container(
              color: AppColors.primaryTint10,
              alignment: Alignment.center,
              child: const Icon(
                Icons.image_not_supported_outlined,
                size: 36,
                color: AppColors.primary,
              ),
            ),
          )
        : CachedNetworkImage(
            imageUrl: url,
            fit: BoxFit.cover,
            placeholder: (_, __) => Container(color: AppColors.primaryTint10),
            errorWidget: (_, __, ___) => Container(
              color: AppColors.primaryTint10,
              alignment: Alignment.center,
              child: const Icon(
                Icons.image_not_supported_outlined,
                size: 36,
                color: AppColors.primary,
              ),
            ),
          );

    return AspectRatio(
      aspectRatio: 16 / 9,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: image,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final post = _post;
    if (post == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Moderation Review')),
        body: const Center(child: Text('Post not found.')),
      );
    }

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () {
            final navigator = Navigator.of(context);
            if (navigator.canPop()) {
              navigator.pop();
              return;
            }
            Navigator.of(context, rootNavigator: true).maybePop();
          },
        ),
        title: const Text('Moderation Review'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
        children: [
          Text(
            post.title,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _metaChip(
                  'By ${post.authorName ?? post.authorId}', AppColors.primary),
              _metaChip(post.type.toUpperCase(), AppColors.warning),
              _metaChip(post.moderationStatus.name.toUpperCase(),
                  AppColors.textSecondaryLight),
            ],
          ),
          const SizedBox(height: 14),
          _buildAiReviewCard(post),
          const SizedBox(height: 14),
          _buildValidationAnswersCard(post),
          const SizedBox(height: 14),
          if ((post.description ?? '').trim().isNotEmpty)
            Text(
              post.description!.trim(),
              style: GoogleFonts.plusJakartaSans(fontSize: 14, height: 1.45),
            ),
          if (post.skillsUsed.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              'Skills',
              style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: post.skillsUsed
                  .map((skill) => _metaChip(skill, AppColors.success))
                  .toList(growable: false),
            ),
          ],
          if (post.externalLinks.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              'External Links',
              style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            ...post.externalLinks.map(
              (link) {
                final label = (link['label'] ?? '').trim();
                final url = (link['url'] ?? '').trim();
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: url.isEmpty ? null : () => _openExternalUrl(url),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppColors.borderLight),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.link_rounded,
                                size: 18,
                                color: AppColors.textSecondaryLight,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  label.isNotEmpty ? label : 'External Link',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              if (url.isNotEmpty)
                                const Icon(
                                  Icons.open_in_new_rounded,
                                  size: 16,
                                  color: AppColors.textSecondaryLight,
                                ),
                            ],
                          ),
                          if (url.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            SelectableText(
                              url,
                              style: GoogleFonts.plusJakartaSans(
                                color: AppColors.primary,
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
          if (post.youtubeUrl != null &&
              post.youtubeUrl!.trim().isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              'YouTube',
              style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            _buildMediaPreview(post.youtubeUrl!.trim(), post),
            const SizedBox(height: 8),
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => _openExternalUrl(post.youtubeUrl!.trim()),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.borderLight),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.ondemand_video_rounded, color: Colors.red),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SelectableText(
                        post.youtubeUrl!.trim(),
                        style: GoogleFonts.plusJakartaSans(
                          color: AppColors.primary,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (post.mediaUrls.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              'Media',
              style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            ...post.mediaUrls.map(
              (url) {
                final cleanUrl = url.trim();
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildMediaPreview(cleanUrl, post),
                      const SizedBox(height: 6),
                      SelectableText(
                        cleanUrl,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          color: AppColors.textSecondaryLight,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _processing
                      ? null
                      : () => _setModerationStatus(ModerationStatus.approved),
                  icon: const Icon(Icons.check_circle_rounded),
                  label: const Text('Approve'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.success,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _processing
                      ? null
                      : () => _setModerationStatus(ModerationStatus.rejected),
                  icon: const Icon(Icons.cancel_rounded),
                  label: const Text('Reject'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.danger,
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

class _ModerationVideoThumbnail extends StatefulWidget {
  const _ModerationVideoThumbnail({
    required this.source,
    required this.label,
  });

  final String source;
  final String label;

  @override
  State<_ModerationVideoThumbnail> createState() =>
      _ModerationVideoThumbnailState();
}

class _ModerationVideoThumbnailState extends State<_ModerationVideoThumbnail> {
  VideoPlayerController? _controller;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void didUpdateWidget(covariant _ModerationVideoThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) {
      _controller?.dispose();
      _controller = null;
      _loading = true;
      _prepare();
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _prepare() async {
    if (_isExternalWebVideo(widget.source)) {
      if (mounted) setState(() => _loading = false);
      return;
    }

    try {
      final source = widget.source;
      final controller = isLocalMediaPath(source)
          ? VideoPlayerController.file(File(_toFilePath(source)))
          : VideoPlayerController.networkUrl(Uri.parse(source));
      await controller.initialize();
      await controller.setVolume(0);
      await controller.seekTo(Duration.zero);
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final poster = _webVideoPosterUrl(widget.source);

    return Stack(
      fit: StackFit.expand,
      children: [
        if (controller != null && controller.value.isInitialized)
          FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: controller.value.size.width,
              height: controller.value.size.height,
              child: VideoPlayer(controller),
            ),
          )
        else if (poster != null)
          Image.network(
            poster,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => const _ModerationVideoFallback(),
          )
        else
          const _ModerationVideoFallback(),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.black.withValues(alpha: 0.02),
                Colors.black.withValues(alpha: 0.18),
                Colors.black.withValues(alpha: 0.55),
              ],
            ),
          ),
        ),
        Center(
          child: Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.56),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white70),
            ),
            child: const Icon(
              Icons.play_arrow_rounded,
              color: Colors.white,
              size: 36,
            ),
          ),
        ),
        Positioned(
          left: 10,
          bottom: 10,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.62),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              _loading ? 'Loading preview' : widget.label,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ModerationVideoFallback extends StatelessWidget {
  const _ModerationVideoFallback();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.primaryTint10,
      alignment: Alignment.center,
      child: const Icon(
        Icons.video_library_outlined,
        size: 44,
        color: AppColors.primary,
      ),
    );
  }
}

bool _isExternalWebVideo(String url) {
  final lower = url.toLowerCase();
  return lower.contains('youtube.com') ||
      lower.contains('youtu.be') ||
      lower.contains('vimeo.com');
}

String? _webVideoPosterUrl(String url) {
  final youtubeId = _youtubeVideoId(url);
  if (youtubeId != null && youtubeId.isNotEmpty) {
    return 'https://img.youtube.com/vi/$youtubeId/hqdefault.jpg';
  }
  return null;
}

String? _youtubeVideoId(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return null;

  final host = uri.host.toLowerCase();
  if (host.contains('youtu.be')) {
    final id = uri.pathSegments.isNotEmpty ? uri.pathSegments.first : '';
    return id.isEmpty ? null : id;
  }
  if (host.contains('youtube.com')) {
    final byQuery = uri.queryParameters['v'];
    if (byQuery != null && byQuery.isNotEmpty) return byQuery;
    final segments = uri.pathSegments;
    final embedIndex = segments.indexOf('embed');
    if (embedIndex >= 0 && embedIndex + 1 < segments.length) {
      return segments[embedIndex + 1];
    }
    final shortsIndex = segments.indexOf('shorts');
    if (shortsIndex >= 0 && shortsIndex + 1 < segments.length) {
      return segments[shortsIndex + 1];
    }
  }
  return null;
}

String _toFilePath(String source) {
  if (source.startsWith('file://')) return Uri.parse(source).toFilePath();
  return source;
}
