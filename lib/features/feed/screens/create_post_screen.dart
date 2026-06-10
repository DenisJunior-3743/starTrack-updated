// lib/features/feed/screens/create_post_screen.dart
//
// MUST StarTrack â€” Create Post Screen (Phase 3)
//
// Matches create_project_post.html exactly:
//   â€¢ Title, description, category + faculty dropdowns
//   â€¢ Tag chip input (reuses SkillChipInput)
//   â€¢ Media upload area with upload progress indicator
//   â€¢ Visibility radio group (Public / Followers / Collaborators)
//   â€¢ Sticky bottom bar: Publish + save as draft
//
// HCI:
//   â€¢ Feedback: upload progress bar per file
//   â€¢ Constraints: publish blocked until title filled
//   â€¢ Affordance: dashed upload box signals droppable area
//   â€¢ Visibility of system status: compression % shown per file

import 'package:cached_network_image/cached_network_image.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart' hide PickedFile;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import 'dart:async';
import 'dart:io';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_dimensions.dart';
import '../../../core/constants/app_enums.dart';
import '../../../core/di/injection_container.dart';
import '../../../core/network/connectivity_service.dart';
import '../../../core/router/route_names.dart';
import '../../../core/router/route_guards.dart';
import '../../../core/utils/media_path_utils.dart';
import '../../../data/local/dao/post_dao.dart';
import '../../../data/local/dao/sync_queue_dao.dart';
import '../../../data/local/dao/user_dao.dart';
import '../../../data/models/post_model.dart';
import '../../../data/models/user_model.dart';
import '../../../data/remote/cloudinary_service.dart';
import '../../../data/remote/firestore_service.dart';
import '../../../data/remote/project_validation_service.dart';
import '../../../data/remote/sync_service.dart';
import '../../auth/bloc/auth_cubit.dart';
import '../../shared/hci_components/st_form_widgets.dart';
import '../../shared/media/startrack_image_editor.dart';
import '../bloc/feed_cubit.dart';
import 'my_projects_screen.dart';

class CreatePostScreen extends StatefulWidget {
  const CreatePostScreen({
    super.key,
    this.existingPost,
    this.groupId,
    this.groupName,
    this.groupAvatarUrl,
  });

  final PostModel? existingPost;
  final String? groupId;
  final String? groupName;
  final String? groupAvatarUrl;

  @override
  State<CreatePostScreen> createState() => _CreatePostScreenState();
}

class _CreatePostScreenState extends State<CreatePostScreen> {
  final _formKey = GlobalKey<FormState>();
  final _titleCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _qualificationsCtrl = TextEditingController();
  final _deadlineCtrl = TextEditingController();
  final _youtubeCtrl = TextEditingController();
  final _ownershipContributionCtrl = TextEditingController();
  final _ownershipEvidenceCtrl = TextEditingController();
  final _originalitySourcesCtrl = TextEditingController();
  final _contentValidationCtrl = TextEditingController();

  String _category = 'Innovation';
  String? _faculty = 'Computing and Informatics';
  List<String> _selectedFaculties = [];
  String _type = 'project';
  PostVisibility _visibility = PostVisibility.public;
  List<String> _tags = [];
  final List<_UploadItem> _uploads = [];
  final List<_EvidenceAttachment> _ownershipEvidenceFiles = [];
  List<_LinkItem> _linkItems = [];
  String _qualifications = '';
  DateTime? _deadline;
  bool _publishing = false;

  final _imagePicker = ImagePicker();
  final _uuid = const Uuid();

  bool get _isEditing => widget.existingPost != null;
  bool get _isLecturerAuthor => sl<AuthCubit>().currentUser?.isLecturer == true;
  bool get _isGroupProject =>
      (widget.groupId?.isNotEmpty ?? false) ||
      widget.existingPost?.groupId != null;

  static const int _maxFileSizeBytes = 50 * 1024 * 1024;
  static const int _maxImageSizeBytes = 1536 * 1024; // 1.5 MB
  static const String _ownershipContributionQuestion =
      'What did you personally build or contribute?';
  static const String _ownershipEvidenceQuestion =
      'What evidence proves this work belongs to you or your team?';
  static const String _ownershipEvidenceFilesQuestion =
      'Uploaded ownership evidence files (AI-readable links)';
  static const String _originalitySourcesQuestion =
      'Which sources, libraries, datasets, or tutorials did you use?';
  static const String _contentValidationQuestion =
      'How have you checked that this project is accurate, safe, and not copied?';
  static const _directPostSyncTimeout = Duration(seconds: 8);

  static const _categories = [
    'Innovation',
    'Research',
    'Software',
    'Design',
    'Hardware',
    'Data Analysis'
  ];
  static const _faculties = [
    'Computing and Informatics',
    'Applied Sciences and Technology',
    'Medicine',
    'Business and Management Sciences',
    'Science',
  ];
  static const _types = [
    ('project', 'Project', Icons.rocket_launch_rounded),
    ('opportunity', 'Opportunity', Icons.work_outline_rounded),
    ('advert', 'Advert', Icons.campaign_outlined),
  ];

  List<(String, String, IconData)> get _availableTypes => _isLecturerAuthor
      ? const [('opportunity', 'Opportunity', Icons.work_outline_rounded)]
      : _types;

  @override
  void initState() {
    super.initState();
    _qualificationsCtrl
        .addListener(() => _qualifications = _qualificationsCtrl.text);
    _seedFromExistingPost();
    if (!_isEditing && _isLecturerAuthor) {
      _type = 'opportunity';
    }
    if (_isGroupProject) {
      _type = _isLecturerAuthor ? 'opportunity' : 'project';
      _visibility = PostVisibility.public;
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    _qualificationsCtrl.dispose();
    _deadlineCtrl.dispose();
    _youtubeCtrl.dispose();
    _ownershipContributionCtrl.dispose();
    _ownershipEvidenceCtrl.dispose();
    _originalitySourcesCtrl.dispose();
    _contentValidationCtrl.dispose();
    super.dispose();
  }

  void _seedFromExistingPost() {
    final post = widget.existingPost;
    if (post == null) {
      return;
    }

    _titleCtrl.text = post.title;
    _descCtrl.text = post.description ?? '';
    _category =
        _categories.contains(post.category) ? post.category! : _category;
    _faculty = post.faculty;
    _type = post.type;
    _visibility = post.visibility;
    _tags = _normalizeSkillTokens(post.tags);
    _linkItems = post.externalLinks
        .map((m) =>
            _LinkItem(url: m['url'] ?? '', description: m['description'] ?? ''))
        .toList();
    _qualifications = post.areaOfExpertise ??
        (post.skillsUsed.isNotEmpty ? post.skillsUsed.join(', ') : '');
    _qualificationsCtrl.text = _qualifications;
    _ownershipContributionCtrl.text =
        post.ownershipAnswers[_ownershipContributionQuestion] ?? '';
    _ownershipEvidenceCtrl.text =
        post.ownershipAnswers[_ownershipEvidenceQuestion] ?? '';
    _ownershipEvidenceFiles.addAll(_evidenceAttachmentsFromAnswer(
      post.ownershipAnswers[_ownershipEvidenceFilesQuestion],
    ));
    _originalitySourcesCtrl.text =
        post.contentValidationAnswers[_originalitySourcesQuestion] ?? '';
    _contentValidationCtrl.text =
        post.contentValidationAnswers[_contentValidationQuestion] ?? '';
    _deadline = post.opportunityDeadline;
    // Seed multi-faculty selection for opportunities and adverts.
    if ((_type == 'opportunity' || _type == 'advert') && _faculty != null) {
      _selectedFaculties =
          _faculty!.split(', ').where((f) => f.isNotEmpty).toList();
    }
    _deadlineCtrl.text = _deadline != null
        ? '${_deadline!.year}-${_deadline!.month.toString().padLeft(2, '0')}-${_deadline!.day.toString().padLeft(2, '0')}'
        : '';
    _youtubeCtrl.text = post.youtubeUrl ?? '';
    _uploads.addAll(post.mediaUrls.map(_uploadItemFromSource));
  }

  List<String> _normalizeSkillTokens(Iterable<String> input) {
    final normalized = <String>[];
    final seen = <String>{};

    for (final raw in input) {
      final fragments = raw.split(RegExp(r'[,;|\n\r]+'));
      for (final fragment in fragments) {
        final token = fragment.trim().replaceAll(RegExp(r'\s+'), ' ');
        if (token.isEmpty) {
          continue;
        }
        final key = token.toLowerCase();
        if (seen.add(key)) {
          normalized.add(token);
        }
      }
    }

    return normalized;
  }

  List<String> _normalizeSkillTokensFromText(String input) {
    if (input.trim().isEmpty) {
      return const [];
    }
    return _normalizeSkillTokens([input]);
  }

  String? _normalizeExpertiseText(String input) {
    final tokens = _normalizeSkillTokensFromText(input);
    if (tokens.isEmpty) {
      return null;
    }
    return tokens.join(', ');
  }

  Map<String, String> _projectOwnershipAnswers({
    List<String>? evidenceAttachmentLines,
  }) {
    if (_type != 'project') return const {};
    final attachmentLines = evidenceAttachmentLines ??
        _ownershipEvidenceFiles.map(_evidenceLineForAttachment).toList();
    return {
      _ownershipContributionQuestion: _ownershipContributionCtrl.text.trim(),
      _ownershipEvidenceQuestion: _ownershipEvidenceCtrl.text.trim(),
      if (attachmentLines.isNotEmpty)
        _ownershipEvidenceFilesQuestion: attachmentLines.join('\n'),
    }..removeWhere((_, value) => value.isEmpty);
  }

  Map<String, String> _projectContentValidationAnswers() {
    if (_type != 'project') return const {};
    return {
      _originalitySourcesQuestion: _originalitySourcesCtrl.text.trim(),
      _contentValidationQuestion: _contentValidationCtrl.text.trim(),
    }..removeWhere((_, value) => value.isEmpty);
  }

  Future<void> _pickMedia() async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Select photos'),
              onTap: () {
                Navigator.of(ctx).pop();
                _pickPhotos();
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take photo'),
              onTap: () {
                Navigator.of(ctx).pop();
                _takePhoto();
              },
            ),
            ListTile(
              leading: const Icon(Icons.videocam_outlined),
              title: const Text('Select video'),
              onTap: () {
                Navigator.of(ctx).pop();
                _pickVideo();
              },
            ),
            ListTile(
              leading: const Icon(Icons.videocam_rounded),
              title: const Text('Record video'),
              onTap: () {
                Navigator.of(ctx).pop();
                _recordVideo();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickPhotos() async {
    try {
      final files = await _imagePicker.pickMultiImage(imageQuality: 80);
      if (files.isEmpty) return;
      await _addPickedImages(files);
    } on PlatformException {
      await _pickSinglePhotoFallback();
    }
  }

  Future<void> _takePhoto() async {
    try {
      final edited = await StarTrackImageEditor.pickAndEditImage(
        context,
        source: ImageSource.camera,
        picker: _imagePicker,
        maxWidth: 1600,
        folder: 'pending_uploads',
      );
      if (edited == null || !mounted) return;
      await _addPreparedImageFiles([edited]);
    } catch (error) {
      debugPrint('[CreatePost] Camera editor failed: $error');
      _showPickerMessage('Could not open camera editor.');
    }
  }

  Future<void> _pickVideo() async {
    try {
      final file = await _imagePicker.pickVideo(
        source: ImageSource.gallery,
        maxDuration: const Duration(minutes: 2),
      );
      if (file == null) return;
      await _addPickedFiles([file], isVideo: true);
    } on PlatformException {
      await _pickVideoWithImagePickerFallback();
    }
  }

  Future<void> _recordVideo() async {
    final file = await _imagePicker.pickVideo(
      source: ImageSource.camera,
      maxDuration: const Duration(minutes: 2),
    );
    if (file == null) return;
    await _addPickedFiles([file], isVideo: true);
  }

  Future<void> _pickSinglePhotoFallback() async {
    final file = await _imagePicker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 80,
    );
    if (file == null) return;

    await _addPickedImages([file]);
    _showPickerMessage(
      'Multi-photo selection is not supported on this device. Picked one photo instead.',
    );
  }

  Future<void> _addPickedImages(List<XFile> files) async {
    final supported = <XFile>[];
    final unsupported = <String>[];
    for (final file in files) {
      if (_isUnsupportedImageFormat(file.name)) {
        unsupported.add(file.name);
      } else {
        supported.add(file);
      }
    }

    if (unsupported.isNotEmpty && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${unsupported.length} image(s) use HEIC/HEIF, which this build cannot preview. Use JPG or PNG instead.',
          ),
          backgroundColor: AppColors.warning,
        ),
      );
    }

    final edited = await StarTrackImageEditor.editPickedImages(
      context,
      supported,
      folder: 'pending_uploads',
    );
    if (edited.isEmpty) return;
    await _addPreparedImageFiles(edited);
  }

  Future<void> _addPreparedImageFiles(List<File> files) async {
    final items = <_UploadItem>[];
    final rejected = <String>[];

    for (final local in files) {
      final fileName = local.path.split(Platform.pathSeparator).last;
      final fileSize = await local.length();
      if (fileSize > _maxImageSizeBytes) {
        rejected.add(fileName);
        continue;
      }
      items.add(_UploadItem(
        id: _uuid.v4(),
        file: local,
        source: local.path,
        name: fileName,
        progress: 0,
        isVideo: false,
      ));
    }

    if (!mounted) return;
    if (items.isNotEmpty) {
      setState(() => _uploads.addAll(items));
      unawaited(_startImmediateUploads(items));
    }
    if (rejected.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${rejected.length} edited image(s) exceeded 1.5MB and were skipped.',
          ),
          backgroundColor: AppColors.warning,
        ),
      );
    }
  }

  Future<void> _pickVideoWithImagePickerFallback() async {
    final file = await _imagePicker.pickVideo(
      source: ImageSource.gallery,
      maxDuration: const Duration(minutes: 2),
    );
    if (file == null) return;
    await _addPickedFiles([file], isVideo: true);
    _showPickerMessage('Using compatibility video picker for this device.');
  }

  void _showPickerMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: AppColors.info,
      ),
    );
  }

  Future<void> _addPickedFiles(
    List<XFile> files, {
    required bool isVideo,
  }) async {
    final items = <_UploadItem>[];
    final rejected = <String>[];
    final unsupported = <String>[];

    for (final picked in files) {
      if (!isVideo && _isUnsupportedImageFormat(picked.name)) {
        unsupported.add(picked.name);
        continue;
      }

      final local = await _persistPickedFile(picked);
      if (local == null) {
        rejected.add(picked.name);
        continue;
      }
      final fileSize = await local.length();
      final sizeLimit = isVideo ? _maxFileSizeBytes : _maxImageSizeBytes;
      if (fileSize > sizeLimit) {
        await local.delete().catchError((_) => local);
        rejected.add(picked.name);
        continue;
      }
      items.add(_UploadItem(
        id: _uuid.v4(),
        file: local,
        source: local.path,
        name: picked.name,
        progress: 0,
        isVideo: isVideo,
      ));
    }

    if (!mounted) return;
    if (items.isNotEmpty) {
      setState(() => _uploads.addAll(items));
      unawaited(_startImmediateUploads(items));
    }
    if (unsupported.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${unsupported.length} image(s) use HEIC/HEIF, which this build cannot preview. Use JPG or PNG instead.',
          ),
          backgroundColor: AppColors.warning,
        ),
      );
    }
    if (rejected.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${rejected.length} file(s) could not be prepared or exceeded 50MB and were skipped.',
          ),
          backgroundColor: AppColors.warning,
        ),
      );
    }
  }

  Future<void> _startImmediateUploads(List<_UploadItem> items) async {
    if (items.isEmpty || _type == 'opportunity') return;

    final wasOffline = await _isOffline();
    if (wasOffline || !sl<CloudinaryService>().isConfigured) {
      return;
    }

    final cloudinary = sl<CloudinaryService>();
    for (final item in items) {
      final localFile = item.file;
      if (localFile == null || !await localFile.exists()) {
        continue;
      }

      _setUploadState(item.id, isUploading: true, uploadFailed: false);
      try {
        final remoteUrl = await cloudinary.uploadFile(
          localFile,
          onProgress: (progress) => _setUploadProgress(item.id, progress),
        );
        _setUploadState(
          item.id,
          isUploading: false,
          uploadFailed: false,
          uploadedRemotely: true,
          progress: 1.0,
          source: remoteUrl,
        );
      } catch (error) {
        debugPrint(
            '[CreatePost] Immediate upload failed for ${item.name}: $error');
        _setUploadState(
          item.id,
          isUploading: false,
          uploadFailed: true,
          progress: 0.0,
        );
      }
    }
  }

  bool _isUnsupportedImageFormat(String fileName) {
    final lower = fileName.toLowerCase();
    return lower.endsWith('.heic') || lower.endsWith('.heif');
  }

  Future<File?> _persistPickedFile(XFile picked) async {
    try {
      final supportDir = await getApplicationSupportDirectory();
      final uploadDir = Directory('${supportDir.path}/pending_uploads');
      if (!await uploadDir.exists()) {
        await uploadDir.create(recursive: true);
      }

      final originalName = picked.name.isNotEmpty ? picked.name : _uuid.v4();
      final sanitizedName =
          originalName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final targetPath = '${uploadDir.path}/${_uuid.v4()}_$sanitizedName';
      final targetFile = File(targetPath);

      final sourcePath = picked.path;
      if (sourcePath.isNotEmpty) {
        final sourceFile = File(sourcePath);
        if (await sourceFile.exists()) {
          return sourceFile.copy(targetPath);
        }
      }

      final bytes = await picked.readAsBytes();
      if (bytes.isEmpty) {
        return null;
      }
      await targetFile.writeAsBytes(bytes, flush: true);
      return targetFile;
    } catch (_) {
      return null;
    }
  }

  Future<File?> _persistEvidenceFile(PlatformFile picked) async {
    try {
      final sourcePath = picked.path;
      if (sourcePath == null || sourcePath.isEmpty) {
        return null;
      }

      final supportDir = await getApplicationSupportDirectory();
      final uploadDir = Directory('${supportDir.path}/pending_evidence');
      if (!await uploadDir.exists()) {
        await uploadDir.create(recursive: true);
      }

      final originalName =
          picked.name.trim().isNotEmpty ? picked.name.trim() : _uuid.v4();
      final sanitizedName =
          originalName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final targetPath = '${uploadDir.path}/${_uuid.v4()}_$sanitizedName';

      final sourceFile = File(sourcePath);
      if (await sourceFile.exists()) {
        return sourceFile.copy(targetPath);
      }

      return null;
    } catch (_) {
      return null;
    }
  }

  Future<File?> _persistEvidenceXFile(XFile picked) async {
    try {
      final sourcePath = picked.path;
      if (sourcePath.isEmpty) {
        return null;
      }

      final supportDir = await getApplicationSupportDirectory();
      final uploadDir = Directory('${supportDir.path}/pending_evidence');
      if (!await uploadDir.exists()) {
        await uploadDir.create(recursive: true);
      }

      final originalName =
          picked.name.trim().isNotEmpty ? picked.name.trim() : _uuid.v4();
      final sanitizedName =
          originalName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final targetPath = '${uploadDir.path}/${_uuid.v4()}_$sanitizedName';

      final sourceFile = File(sourcePath);
      if (await sourceFile.exists()) {
        return sourceFile.copy(targetPath);
      }

      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _pickEvidenceImages() async {
    final picked = await _imagePicker.pickMultiImage(imageQuality: 88);
    if (picked.isEmpty) return;

    var rejectedCount = 0;
    final added = <_EvidenceAttachment>[];
    for (final image in picked) {
      final sourceFile = File(image.path);
      final size = await sourceFile.exists() ? await sourceFile.length() : 0;
      if (size <= 0 || size > _maxFileSizeBytes) {
        rejectedCount++;
        continue;
      }
      final file = await _persistEvidenceXFile(image);
      if (file == null || !await file.exists()) {
        rejectedCount++;
        continue;
      }
      added.add(_EvidenceAttachment(
        id: _uuid.v4(),
        file: file,
        source: file.path,
        name: image.name.trim().isNotEmpty
            ? image.name.trim()
            : _displayNameForMediaSource(file.path),
        progress: 0,
      ));
    }

    if (added.isNotEmpty && mounted) {
      setState(() => _ownershipEvidenceFiles.addAll(added));
    }
    if (rejectedCount > 0 && mounted) {
      _showEvidenceRejectedSnack(rejectedCount);
    }
  }

  Future<void> _pickEvidenceDocument() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        withData: false,
        type: FileType.custom,
        allowedExtensions: const [
          'pdf',
          'doc',
          'docx',
          'txt',
          'md',
          'csv',
          'xls',
          'xlsx',
          'ppt',
          'pptx',
        ],
      );
      if (result == null || result.files.isEmpty) return;

      var rejectedCount = 0;
      final added = <_EvidenceAttachment>[];
      for (final picked in result.files) {
        if (picked.size > _maxFileSizeBytes) {
          rejectedCount++;
          continue;
        }

        final file = await _persistEvidenceFile(picked);
        if (file == null || !await file.exists()) {
          rejectedCount++;
          continue;
        }

        added.add(_EvidenceAttachment(
          id: _uuid.v4(),
          file: file,
          source: file.path,
          name: picked.name.trim().isNotEmpty
              ? picked.name.trim()
              : _displayNameForMediaSource(file.path),
          progress: 0,
        ));
      }

      if (added.isNotEmpty && mounted) {
        setState(() => _ownershipEvidenceFiles.addAll(added));
      }
      if (rejectedCount > 0 && mounted) {
        _showEvidenceRejectedSnack(rejectedCount);
      }
    } on PlatformException catch (error) {
      debugPrint('[CreatePost] Evidence document picker failed: $error');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content:
                Text('Could not open document picker. Try an image or PDF.'),
            backgroundColor: AppColors.warning,
          ),
        );
      }
    } catch (error) {
      debugPrint('[CreatePost] Evidence document picker failed: $error');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not attach that document. Try another file.'),
            backgroundColor: AppColors.warning,
          ),
        );
      }
    }
  }

  void _showEvidenceRejectedSnack(int rejectedCount) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '$rejectedCount evidence file(s) could not be prepared or exceeded 50MB and were skipped.',
        ),
        backgroundColor: AppColors.warning,
      ),
    );
  }

  Future<List<_EvidenceAttachment>> _pickOwnershipEvidenceFiles() async {
    if (!mounted) {
      return List.unmodifiable(_ownershipEvidenceFiles);
    }

    Future<void> selectionFuture = Future.value();

    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.border(context),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Attach ownership evidence',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 14),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading:
                    const Icon(Icons.image_rounded, color: Color(0xFF2563EB)),
                title: Text(
                  'Photos or screenshots',
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: const Text('Use gallery images as visual proof'),
                onTap: () {
                  selectionFuture = _pickEvidenceImages();
                  Navigator.of(sheetContext).pop();
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.description_rounded,
                    color: Color(0xFF16A34A)),
                title: Text(
                  'PDF or document',
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: const Text('PDF, Word, text, spreadsheet, or slides'),
                onTap: () {
                  selectionFuture = _pickEvidenceDocument();
                  Navigator.of(sheetContext).pop();
                },
              ),
            ],
          ),
        ),
      ),
    );
    await selectionFuture;

    return List.unmodifiable(_ownershipEvidenceFiles);
  }

  List<_EvidenceAttachment> _removeOwnershipEvidenceFile(String id) {
    if (!mounted) return List.unmodifiable(_ownershipEvidenceFiles);
    setState(
        () => _ownershipEvidenceFiles.removeWhere((item) => item.id == id));
    return List.unmodifiable(_ownershipEvidenceFiles);
  }

  Future<UserModel?> _resolvePublishingUser() async {
    // Primary: global AuthCubit state (set after login / registration).
    final fromCubit = sl<AuthCubit>().currentUser;
    if (fromCubit != null) {
      final userDao = sl<UserDao>();
      final existing = await userDao.getUserById(fromCubit.id);
      if (existing != null) return existing;
      await userDao.insertUser(fromCubit);
      return fromCubit;
    }

    // Fallback: the user authenticated via a screen that still uses a local
    // AuthCubit (e.g. register steps 1-2). Guards always store the uid.
    final uid = sl<RouteGuards>().currentUserId;
    if (uid == null || uid.isEmpty) return null;
    return sl<UserDao>().getUserById(uid);
  }

  Future<bool> _isOffline() async {
    if (sl.isRegistered<ConnectivityService>()) {
      return !(await sl<ConnectivityService>().checkConnectivity());
    }

    final result = await Connectivity().checkConnectivity();
    return !result.any((item) =>
        item == ConnectivityResult.wifi ||
        item == ConnectivityResult.mobile ||
        item == ConnectivityResult.ethernet);
  }

  void _setUploadProgress(
    String id,
    double progress, {
    String? source,
    File? file,
  }) {
    if (!mounted) return;
    setState(() {
      final index = _uploads.indexWhere((upload) => upload.id == id);
      if (index < 0) return;
      final current = _uploads[index];
      _uploads[index] = current.copyWith(
        progress: progress.clamp(0.0, 1.0),
        source: source,
        file: file,
      );
    });
  }

  void _setUploadState(
    String id, {
    bool? isUploading,
    bool? uploadFailed,
    bool? uploadedRemotely,
    double? progress,
    String? source,
  }) {
    if (!mounted) return;
    setState(() {
      final index = _uploads.indexWhere((upload) => upload.id == id);
      if (index < 0) return;
      final current = _uploads[index];
      _uploads[index] = current.copyWith(
        isUploading: isUploading,
        uploadFailed: uploadFailed,
        uploadedRemotely: uploadedRemotely,
        progress: progress,
        source: source,
      );
    });
  }

  void _setEvidenceUploadProgress(
    String id,
    double progress, {
    String? source,
    File? file,
  }) {
    if (!mounted) return;
    setState(() {
      final index =
          _ownershipEvidenceFiles.indexWhere((upload) => upload.id == id);
      if (index < 0) return;
      final current = _ownershipEvidenceFiles[index];
      _ownershipEvidenceFiles[index] = current.copyWith(
        progress: progress.clamp(0.0, 1.0),
        source: source,
        file: file,
      );
    });
  }

  void _setEvidenceUploadState(
    String id, {
    bool? isUploading,
    bool? uploadFailed,
    bool? uploadedRemotely,
    double? progress,
    String? source,
  }) {
    if (!mounted) return;
    setState(() {
      final index =
          _ownershipEvidenceFiles.indexWhere((upload) => upload.id == id);
      if (index < 0) return;
      final current = _ownershipEvidenceFiles[index];
      _ownershipEvidenceFiles[index] = current.copyWith(
        isUploading: isUploading,
        uploadFailed: uploadFailed,
        uploadedRemotely: uploadedRemotely,
        progress: progress,
        source: source,
      );
    });
  }

  Future<List<String>> _resolveMediaUrlsForPublish({
    required bool wasOffline,
  }) async {
    final initialUrls = _uploads.map((upload) => upload.source).toList();
    if (_type == 'opportunity' || _uploads.isEmpty) {
      return initialUrls;
    }
    if (wasOffline || !sl<CloudinaryService>().isConfigured) {
      return initialUrls;
    }

    final cloudinary = sl<CloudinaryService>();
    final resolvedUrls = <String>[];

    for (final upload in _uploads) {
      if (upload.uploadedRemotely) {
        _setUploadProgress(upload.id, 1.0);
        resolvedUrls.add(upload.source);
        continue;
      }

      if (!upload.hasLocalFile) {
        _setUploadProgress(upload.id, 1.0);
        resolvedUrls.add(upload.source);
        continue;
      }

      final localPath = upload.file?.path ??
          (upload.source.startsWith('file://')
              ? Uri.parse(upload.source).toFilePath()
              : upload.source);
      final localFile = File(localPath);
      if (!await localFile.exists()) {
        resolvedUrls.add(upload.source);
        continue;
      }

      try {
        final remoteUrl = await cloudinary.uploadFile(
          localFile,
          onProgress: (progress) => _setUploadProgress(upload.id, progress),
        );
        _setUploadProgress(upload.id, 1.0, source: remoteUrl);
        resolvedUrls.add(remoteUrl);
      } catch (error) {
        debugPrint(
            '[CreatePost] Media upload failed for ${upload.name}: $error');
        _setUploadProgress(upload.id, 0.0);
        resolvedUrls.add(upload.source);
      }
    }

    return resolvedUrls;
  }

  Future<List<String>> _resolveEvidenceAttachmentsForPublish({
    required bool wasOffline,
  }) async {
    if (_type != 'project' || _ownershipEvidenceFiles.isEmpty) {
      return const [];
    }
    if (wasOffline || !sl<CloudinaryService>().isConfigured) {
      return _ownershipEvidenceFiles.map(_evidenceLineForAttachment).toList();
    }

    final cloudinary = sl<CloudinaryService>();
    final resolvedLines = <String>[];

    for (final attachment in _ownershipEvidenceFiles) {
      if (attachment.uploadedRemotely || !attachment.hasLocalFile) {
        _setEvidenceUploadProgress(attachment.id, 1.0);
        resolvedLines.add(_evidenceLineForAttachment(attachment));
        continue;
      }

      final localPath = attachment.file?.path ??
          (attachment.source.startsWith('file://')
              ? Uri.parse(attachment.source).toFilePath()
              : attachment.source);
      final localFile = File(localPath);
      if (!await localFile.exists()) {
        resolvedLines.add(_evidenceLineForAttachment(attachment));
        continue;
      }

      try {
        _setEvidenceUploadState(
          attachment.id,
          isUploading: true,
          uploadFailed: false,
        );
        final remoteUrl = await cloudinary.uploadFile(
          localFile,
          folder: 'startrack/ownership_evidence',
          onProgress: (progress) =>
              _setEvidenceUploadProgress(attachment.id, progress),
        );
        _setEvidenceUploadState(
          attachment.id,
          isUploading: false,
          uploadFailed: false,
          uploadedRemotely: true,
          progress: 1.0,
          source: remoteUrl,
        );
        resolvedLines.add('${attachment.name}: $remoteUrl');
      } catch (error) {
        debugPrint(
          '[CreatePost] Evidence upload failed for ${attachment.name}: $error',
        );
        _setEvidenceUploadState(
          attachment.id,
          isUploading: false,
          uploadFailed: true,
          progress: 0.0,
        );
        resolvedLines.add(_evidenceLineForAttachment(attachment));
      }
    }

    return resolvedLines;
  }

  // Intercepts publish for new student projects — shows the validation modal flow.
  // For edits, lecturers, or non-project types, goes straight to _publish().
  void _handlePublishTap() {
    if (_type != 'project' || _isEditing || _isLecturerAuthor) {
      _publish();
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    _showValidationInfoSheet();
  }

  void _showValidationInfoSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _ValidationInfoSheet(
        onContinue: () {
          Navigator.of(ctx).pop();
          _showValidationQuestionsSheet();
        },
      ),
    );
  }

  void _showValidationQuestionsSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _ValidationQuestionsSheet(
        contributionCtrl: _ownershipContributionCtrl,
        evidenceCtrl: _ownershipEvidenceCtrl,
        sourcesCtrl: _originalitySourcesCtrl,
        validationCtrl: _contentValidationCtrl,
        evidenceAttachments: _ownershipEvidenceFiles,
        onPickEvidenceFiles: _pickOwnershipEvidenceFiles,
        onRemoveEvidenceFile: _removeOwnershipEvidenceFile,
        onSubmit: () {
          Navigator.of(ctx).pop();
          _publish();
        },
      ),
    );
  }

  Future<void> _publish() async {
    if (!_formKey.currentState!.validate()) return;
    if (_isLecturerAuthor && _type != 'opportunity') {
      setState(() => _type = 'opportunity');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Lecturer accounts can publish opportunities only.'),
        ),
      );
      return;
    }
    final feedCubit = context.read<FeedCubit>();
    final messenger = ScaffoldMessenger.of(context);
    final publishingUser = await _resolvePublishingUser();
    if (!mounted) return;
    if (publishingUser == null) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Please sign in before publishing a post.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }

    if (_type == 'advert' && _selectedFaculties.isEmpty) {
      messenger.showSnackBar(
        const SnackBar(
          content:
              Text('Select at least one target faculty (or All Faculties).'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }
    if (_type == 'advert' && _deadline == null) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Please set an advert deadline.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }

    setState(() => _publishing = true);

    final wasOffline = await _isOffline();
    final mediaUrls = await _resolveMediaUrlsForPublish(wasOffline: wasOffline);
    final evidenceAttachmentLines =
        await _resolveEvidenceAttachmentsForPublish(wasOffline: wasOffline);
    final now = DateTime.now();
    final normalizedTags = _normalizeSkillTokens(_tags);
    final normalizedOpportunitySkills =
        _normalizeSkillTokensFromText(_qualificationsCtrl.text);
    final normalizedSkillsUsed = _type == 'project'
        ? normalizedTags
        : (_type == 'opportunity'
            ? normalizedOpportunitySkills
            : const <String>[]);
    final normalizedAreaOfExpertise = _type == 'opportunity'
        ? _normalizeExpertiseText(_qualificationsCtrl.text)
        : null;
    final selectedAudience = _selectedFaculties
            .contains(_FacultyMultiSelect.allFacultiesLabel)
        ? _FacultyMultiSelect.allFacultiesLabel
        : (_selectedFaculties.isEmpty ? null : _selectedFaculties.join(', '));
    final ownershipAnswers = _projectOwnershipAnswers(
      evidenceAttachmentLines: evidenceAttachmentLines,
    );
    final contentValidationAnswers = _projectContentValidationAnswers();
    // Only newly created project/advert posts by students need moderation.
    // For edits, preserve the previous moderation state so users see updates immediately.
    final requiresModeration = !_isEditing &&
        publishingUser.role == UserRole.student &&
        (_type == 'project' || _type == 'advert');
    final moderationStatus = _isEditing
        ? (widget.existingPost?.moderationStatus ?? ModerationStatus.approved)
        : (requiresModeration
            ? ModerationStatus.pending
            : ModerationStatus.approved);

    var post = widget.existingPost?.copyWith(
          authorId: publishingUser.id,
          authorName: publishingUser.displayName,
          authorPhotoUrl: publishingUser.photoUrl,
          authorRole: publishingUser.role.name,
          groupId: widget.groupId ?? widget.existingPost?.groupId,
          groupName: widget.groupName ?? widget.existingPost?.groupName,
          groupAvatarUrl:
              widget.groupAvatarUrl ?? widget.existingPost?.groupAvatarUrl,
          type: _type,
          title: _titleCtrl.text.trim(),
          description: _descCtrl.text.trim(),
          category: _type == 'project'
              ? _category
              : (_type == 'advert' ? 'advert' : null),
          faculty: _type == 'project' ? _faculty : selectedAudience,
          tags: _type == 'project' ? normalizedTags : [],
          skillsUsed: normalizedSkillsUsed,
          youtubeUrl: _youtubeCtrl.text.trim().isNotEmpty
              ? _youtubeCtrl.text.trim()
              : null,
          visibility: _visibility,
          moderationStatus: moderationStatus,
          mediaUrls: _type == 'opportunity' ? [] : mediaUrls,
          externalLinks: _linkItems
              .map((l) => {'url': l.url, 'description': l.description})
              .toList(),
          ownershipAnswers: ownershipAnswers,
          contentValidationAnswers: contentValidationAnswers,
          areaOfExpertise: normalizedAreaOfExpertise,
          opportunityDeadline:
              (_type == 'opportunity' || _type == 'advert') ? _deadline : null,
          updatedAt: now,
        ) ??
        PostModel(
          id: _uuid.v4(),
          authorId: publishingUser.id,
          authorName: publishingUser.displayName,
          authorPhotoUrl: publishingUser.photoUrl,
          authorRole: publishingUser.role.name,
          groupId: widget.groupId,
          groupName: widget.groupName,
          groupAvatarUrl: widget.groupAvatarUrl,
          type: _type,
          title: _titleCtrl.text.trim(),
          description: _descCtrl.text.trim(),
          category: _type == 'project'
              ? _category
              : (_type == 'advert' ? 'advert' : null),
          faculty: _type == 'project' ? _faculty : selectedAudience,
          tags: _type == 'project' ? normalizedTags : [],
          skillsUsed: normalizedSkillsUsed,
          youtubeUrl: _youtubeCtrl.text.trim().isNotEmpty
              ? _youtubeCtrl.text.trim()
              : null,
          visibility: _visibility,
          moderationStatus: moderationStatus,
          mediaUrls: _type == 'opportunity' ? [] : mediaUrls,
          externalLinks: _linkItems
              .map((l) => {'url': l.url, 'description': l.description})
              .toList(),
          ownershipAnswers: ownershipAnswers,
          contentValidationAnswers: contentValidationAnswers,
          areaOfExpertise: normalizedAreaOfExpertise,
          opportunityDeadline:
              (_type == 'opportunity' || _type == 'advert') ? _deadline : null,
          createdAt: now,
          updatedAt: now,
        );

    if (!_isEditing && requiresModeration && _type == 'project') {
      post = await _applyProjectValidation(post);
    }

    await _cacheUploadedImages(mediaUrls);

    final result = _isEditing
        ? await _updateExistingPost(post, wasOffline: wasOffline)
        : await feedCubit.publishPost(post);
    if (!mounted) return;

    setState(() => _publishing = false);

    messenger.showSnackBar(
      SnackBar(
        content: Text(_publishMessageFor(post, result, wasOffline)),
        backgroundColor:
            result.syncedRemotely ? AppColors.success : AppColors.warning,
      ),
    );

    if (result.savedLocally) {
      MyProjectsScreen.invalidateCache();
      context.pop(true);
    }
  }

  String _publishMessageFor(
    PostModel post,
    PublishPostResult result,
    bool wasOffline,
  ) {
    if (wasOffline && _uploads.any((upload) => upload.hasLocalFile)) {
      return 'You are offline. Your post is saved on this device and will upload automatically when network returns.';
    }
    if (post.type == 'project' && !_isEditing) {
      switch (post.moderationStatus) {
        case ModerationStatus.approved:
          return result.syncedRemotely
              ? 'AI validated this project and published it.'
              : 'AI validated this project locally. Remote sync will finish when available.';
        case ModerationStatus.rejected:
          return 'AI rejected this project. Admins can still review it from moderation.';
        case ModerationStatus.pending:
          return 'Project submitted for human review. AI notes were saved for the admin.';
      }
    }
    return result.message;
  }

  Future<PostModel> _applyProjectValidation(PostModel post) {
    return sl<ProjectValidationService>().reviewPendingPost(post);
  }

  Future<PublishPostResult> _updateExistingPost(
    PostModel post, {
    required bool wasOffline,
  }) async {
    try {
      await sl<PostDao>().updatePost(post);
      await sl<SyncQueueDao>().enqueue(
        operation: 'update',
        entity: 'posts',
        entityId: post.id,
        payload: post.toMap(),
      );

      var syncedThisPostRemotely = false;
      Object? directSyncError;

      // Best-effort immediate push for this edited post so user sees true cloud status.
      if (!wasOffline) {
        try {
          await sl<FirestoreService>()
              .setPost(post)
              .timeout(_directPostSyncTimeout);
          syncedThisPostRemotely = true;
        } catch (error) {
          directSyncError = error;
          debugPrint('[CreatePost] direct post sync failed: $error');
        }
      }

      if (syncedThisPostRemotely) {
        unawaited(sl<SyncService>().processPendingSync());
        return const PublishPostResult(
          savedLocally: true,
          syncedRemotely: true,
          message:
              'Post updated successfully. Your changes are visible immediately.',
        );
      }

      final syncResult = await sl<SyncService>().processPendingSync();
      if (syncResult.failed == 0 && syncResult.remaining == 0) {
        return const PublishPostResult(
          savedLocally: true,
          syncedRemotely: true,
          message:
              'Post updated successfully. Your changes are visible immediately.',
        );
      }

      if (directSyncError != null) {
        final text = directSyncError.toString().toLowerCase();
        if (text.contains('permission-denied') ||
            text.contains('permission denied')) {
          return const PublishPostResult(
            savedLocally: true,
            syncedRemotely: false,
            message:
                'Changes saved locally. Cloud sync was denied by permissions; please sign in again and retry.',
          );
        }
        if (text.contains('unauthenticated') ||
            FirebaseAuth.instance.currentUser == null) {
          return const PublishPostResult(
            savedLocally: true,
            syncedRemotely: false,
            message:
                'Changes saved locally. You are not authenticated for cloud sync right now; sign in again to sync.',
          );
        }
      }

      return PublishPostResult(
        savedLocally: true,
        syncedRemotely: false,
        message: wasOffline
            ? 'Changes saved locally. Your edits are visible now and will sync when you are back online.'
            : 'Post updated. Your edits are visible now and will sync to the server shortly.',
      );
    } catch (error) {
      debugPrint('Update post error: $error');
      return const PublishPostResult(
        savedLocally: false,
        syncedRemotely: false,
        message: 'Could not update your post right now. Please try again.',
      );
    }
  }

  Future<void> _cacheUploadedImages(List<String> mediaUrls) async {
    if (!mounted || mediaUrls.isEmpty) {
      return;
    }

    for (final url in mediaUrls.where((url) => !isVideoMediaPath(url))) {
      try {
        if (isLocalMediaPath(url)) {
          await precacheImage(FileImage(File(url)), context);
        } else {
          await precacheImage(CachedNetworkImageProvider(url), context);
        }
      } catch (error) {
        debugPrint('[CreatePost] Failed to cache image $url: $error');
      }
    }
  }

  void _handleClose() {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      context.pop();
      return;
    }
    context.go(RouteNames.home);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final appBarTitle = _isEditing
        ? (_isGroupProject
            ? 'Edit Group Project'
            : (_type == 'project'
                ? 'Edit Project'
                : (_type == 'opportunity'
                    ? 'Edit Opportunity'
                    : 'Edit Advert')))
        : (_isGroupProject
            ? 'New Group Project'
            : (_type == 'project'
                ? 'New Project'
                : (_type == 'opportunity' ? 'New Opportunity' : 'New Advert')));

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        flexibleSpace: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? [const Color(0xFF0B1222), const Color(0xFF111D36)]
                  : [const Color(0xFFEEF4FF), const Color(0xFFE0EAFF)],
            ),
            border: Border(
              bottom: BorderSide(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.06)
                    : AppColors.primary.withValues(alpha: 0.10),
              ),
            ),
          ),
        ),
        leading: IconButton(
          icon: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : AppColors.primary.withValues(alpha: 0.09),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              Icons.close_rounded,
              size: 18,
              color: isDark ? Colors.white : AppColors.primary,
            ),
          ),
          onPressed: _handleClose,
          tooltip: 'Discard',
        ),
        title: Text(
          appBarTitle,
          style: GoogleFonts.spaceGrotesk(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.3,
            color:
                isDark ? AppColors.textPrimaryDark : AppColors.textPrimaryLight,
          ),
        ),
        actions: const [],
      ),
      body: Form(
        key: _formKey,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 100),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_isGroupProject)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppColors.primaryTint10,
                      borderRadius:
                          BorderRadius.circular(AppDimensions.radiusLg),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.groupName ??
                              widget.existingPost?.groupName ??
                              'Group Project',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppColors.primary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'This project will be published under the group identity and remain visible in the home feed.',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12,
                            color: AppColors.textSecondaryLight,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              // Type selector
              if (!_isGroupProject) ...[
                const _SectionHeader('What are you creating?'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: _availableTypes.asMap().entries.map((entry) {
                      final index = entry.key;
                      final (value, label, icon) = entry.value;
                      final active = _type == value;
                      return Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(
                            right: index < _availableTypes.length - 1 ? 8 : 0,
                          ),
                          child: GestureDetector(
                            onTap: () => setState(() => _type = value),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 220),
                              curve: Curves.easeOut,
                              padding: const EdgeInsets.symmetric(vertical: 18),
                              decoration: BoxDecoration(
                                gradient: active
                                    ? const LinearGradient(
                                        colors: [
                                          Color(0xFF1152D4),
                                          Color(0xFF3B82F6),
                                        ],
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                      )
                                    : null,
                                color:
                                    active ? null : Theme.of(context).cardColor,
                                borderRadius: BorderRadius.circular(
                                    AppDimensions.radiusMd),
                                border: Border.all(
                                  color: active
                                      ? Colors.transparent
                                      : AppColors.border(context),
                                ),
                                boxShadow: active
                                    ? [
                                        BoxShadow(
                                          color: const Color(0xFF1152D4)
                                              .withValues(alpha: 0.30),
                                          blurRadius: 16,
                                          offset: const Offset(0, 6),
                                        ),
                                      ]
                                    : [],
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 40,
                                    height: 40,
                                    decoration: BoxDecoration(
                                      color: active
                                          ? Colors.white.withValues(alpha: 0.20)
                                          : AppColors.primary
                                              .withValues(alpha: 0.09),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Icon(
                                      icon,
                                      size: 20,
                                      color: active
                                          ? Colors.white
                                          : AppColors.primary,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: active
                                          ? Colors.white
                                          : AppColors.textSecondaryLight,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],

              // â”€â”€ Details â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
              const _SectionHeader('Details'),

              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.surface(context),
                    borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
                    border: Border.all(color: AppColors.border(context)),
                  ),
                  child: Column(
                    children: [
                      StTextField(
                        label: _type == 'project'
                            ? 'Project Title'
                            : (_type == 'opportunity'
                                ? 'Project Name'
                                : 'Advert Title'),
                        hint: _type == 'project'
                            ? 'Enter a catchy name for your project'
                            : (_type == 'opportunity'
                                ? 'Name of the project needing help'
                                : 'Enter the advert title'),
                        controller: _titleCtrl,
                        textInputAction: TextInputAction.next,
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Title is required.'
                            : null,
                      ),
                      const SizedBox(height: AppDimensions.spacingMd),
                      StTextField(
                        label: 'Description',
                        hint:
                            'What are you building? Explain the goals and impact...',
                        controller: _descCtrl,
                        maxLines: 5,
                        textInputAction: TextInputAction.newline,
                      ),
                      const SizedBox(height: AppDimensions.spacingMd),
                      if (_type == 'project') ...[
                        // Category + Faculty row
                        Row(
                          children: [
                            Expanded(
                              child: StDropdown<String>(
                                label: 'Category',
                                value: _category,
                                items: _categories
                                    .map((c) => DropdownMenuItem(
                                        value: c,
                                        child: Text(c,
                                            overflow: TextOverflow.ellipsis)))
                                    .toList(),
                                onChanged: (v) =>
                                    setState(() => _category = v ?? _category),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: StDropdown<String>(
                                label: 'Faculty',
                                value: _faculty,
                                items: _faculties
                                    .map((f) => DropdownMenuItem(
                                        value: f,
                                        child: Text(f,
                                            overflow: TextOverflow.ellipsis)))
                                    .toList(),
                                onChanged: (v) =>
                                    setState(() => _faculty = v ?? _faculty),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppDimensions.spacingMd),

                        // Tags
                        SkillChipInput(
                          label: 'Tags',
                          initialSkills: _tags,
                          onChanged: (t) => setState(() => _tags = t),
                        ),
                      ] else ...[
                        // Qualifications
                        if (_type == 'opportunity') ...[
                          StTextField(
                            label: 'Qualifications',
                            hint: 'Required skills or experience',
                            controller: _qualificationsCtrl,
                            maxLines: 3,
                            textInputAction: TextInputAction.next,
                          ),
                          const SizedBox(height: AppDimensions.spacingMd),
                        ],

                        // Faculty audience — multi-select for opportunities/adverts
                        _FacultyMultiSelect(
                          selectedFaculties: _selectedFaculties,
                          includeAllOption: _type == 'advert',
                          helperText: _type == 'advert'
                              ? 'Choose the faculties this advert should target, or select All Faculties.'
                              : 'Select one or more faculties this opportunity applies to.',
                          onChanged: (faculties) =>
                              setState(() => _selectedFaculties = faculties),
                        ),
                        const SizedBox(height: AppDimensions.spacingMd),

                        // Deadline
                        GestureDetector(
                          onTap: () async {
                            final date = await showDatePicker(
                              context: context,
                              initialDate: _deadline ??
                                  DateTime.now().add(const Duration(days: 30)),
                              firstDate: DateTime.now(),
                              lastDate:
                                  DateTime.now().add(const Duration(days: 365)),
                            );
                            if (date != null) {
                              setState(() {
                                _deadline = date;
                                _deadlineCtrl.text =
                                    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
                              });
                            }
                          },
                          child: AbsorbPointer(
                            child: StTextField(
                              label: _type == 'advert'
                                  ? 'Advert Deadline'
                                  : 'Deadline',
                              hint: 'Select deadline date',
                              controller: _deadlineCtrl,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              // â”€â”€ Media upload â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
              if (_type != 'opportunity') ...[
                _SectionHeader(
                    _type == 'advert' ? 'Advert Media' : 'Project Media'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: _UploadArea(
                    onTap: _pickMedia,
                    items: _uploads,
                    onRemove: (id) =>
                        setState(() => _uploads.removeWhere((u) => u.id == id)),
                  ),
                ),
              ],

              // â”€â”€ Links â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
              const _SectionHeader('Links'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: _LinksArea(
                  onAdd: () => setState(() => _linkItems.add(_LinkItem())),
                  items: _linkItems,
                  onRemove: (id) =>
                      setState(() => _linkItems.removeWhere((l) => l.id == id)),
                ),
              ),

              // â”€â”€ YouTube URL â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: StTextField(
                  controller: _youtubeCtrl,
                  label: 'YouTube Video URL (optional)',
                  hint: 'https://youtube.com/watch?v=...',
                  prefixIcon: const Icon(Icons.play_circle_outline_rounded),
                ),
              ),

              // â”€â”€ Visibility â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
              if (!_isGroupProject) ...[
                const _SectionHeader('Privacy & Visibility'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: _VisibilityPicker(
                    value: _visibility,
                    onChanged: (v) => setState(() => _visibility = v),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),

      // â”€â”€ Sticky publish button â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
      bottomNavigationBar: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        decoration: BoxDecoration(
          color: isDark
              ? const Color(0xFF0B1222).withValues(alpha: 0.97)
              : Colors.white.withValues(alpha: 0.97),
          border: Border(
            top: BorderSide(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.07)
                  : AppColors.primary.withValues(alpha: 0.08),
            ),
          ),
          boxShadow: [
            BoxShadow(
              color: isDark
                  ? Colors.black.withValues(alpha: 0.35)
                  : const Color(0xFF1152D4).withValues(alpha: 0.10),
              blurRadius: 24,
              offset: const Offset(0, -6),
            ),
          ],
        ),
        child: SafeArea(
          top: false,
          child: _publishing
              ? Container(
                  height: 52,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF16A34A), Color(0xFF22C55E)],
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                    ),
                    borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
                  ),
                  child: const Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                          strokeWidth: 2.5, color: Colors.white),
                    ),
                  ),
                )
              : GestureDetector(
                  onTap: _handlePublishTap,
                  child: Container(
                    height: 52,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF16A34A), Color(0xFF22C55E)],
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                      ),
                      borderRadius:
                          BorderRadius.circular(AppDimensions.radiusMd),
                      boxShadow: [
                        BoxShadow(
                          color:
                              const Color(0xFF16A34A).withValues(alpha: 0.38),
                          blurRadius: 18,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.rocket_launch_rounded,
                            color: Colors.white, size: 18),
                        const SizedBox(width: 10),
                        Text(
                          _isEditing
                              ? (_isGroupProject
                                  ? 'Save Group Project'
                                  : (_type == 'project'
                                      ? 'Save Project Changes'
                                      : (_type == 'advert'
                                          ? 'Save Advert Changes'
                                          : 'Save Opportunity Changes')))
                              : (_isGroupProject
                                  ? 'Publish Group Project'
                                  : (_type == 'project'
                                      ? 'Publish Project'
                                      : (_type == 'advert'
                                          ? 'Publish Advert'
                                          : 'Publish Opportunity'))),
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                            letterSpacing: 0.2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
// Section header
// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

class _SectionHeader extends StatelessWidget {
  final String title;
  const _SectionHeader(this.title);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 28, 16, 12),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 16,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF1152D4), Color(0xFF60A5FA)],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
              ),
              borderRadius: BorderRadius.circular(999),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            title.toUpperCase(),
            style: GoogleFonts.plusJakartaSans(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.8,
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

// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
// Upload area
// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

class _UploadItem {
  final String id;
  final File? file;
  final String source;
  final String name;
  final double progress; // 0.0 â†’ 1.0
  final bool isVideo;
  final bool isUploading;
  final bool uploadFailed;
  final bool uploadedRemotely;

  const _UploadItem({
    required this.id,
    required this.file,
    required this.source,
    required this.name,
    required this.progress,
    required this.isVideo,
    this.isUploading = false,
    this.uploadFailed = false,
    this.uploadedRemotely = false,
  });

  bool get hasLocalFile => file != null || isLocalMediaPath(source);

  _UploadItem copyWith({
    String? id,
    File? file,
    String? source,
    String? name,
    double? progress,
    bool? isVideo,
    bool? isUploading,
    bool? uploadFailed,
    bool? uploadedRemotely,
  }) {
    return _UploadItem(
      id: id ?? this.id,
      file: file ?? this.file,
      source: source ?? this.source,
      name: name ?? this.name,
      progress: progress ?? this.progress,
      isVideo: isVideo ?? this.isVideo,
      isUploading: isUploading ?? this.isUploading,
      uploadFailed: uploadFailed ?? this.uploadFailed,
      uploadedRemotely: uploadedRemotely ?? this.uploadedRemotely,
    );
  }
}

_UploadItem _uploadItemFromSource(String source) {
  final localPath =
      source.startsWith('file://') ? Uri.parse(source).toFilePath() : source;
  final localFile = isLocalMediaPath(source) ? File(localPath) : null;
  return _UploadItem(
    id: const Uuid().v4(),
    file: localFile,
    source: source,
    name: _displayNameForMediaSource(source),
    progress: isLocalMediaPath(source) ? 0 : 1,
    isVideo: isVideoMediaPath(source),
    uploadedRemotely: !isLocalMediaPath(source),
  );
}

String _displayNameForMediaSource(String source) {
  final uri = Uri.tryParse(source);
  if (uri != null && uri.pathSegments.isNotEmpty) {
    return uri.pathSegments.last;
  }

  final segments = source.split(RegExp(r'[\\/]'));
  return segments.isNotEmpty ? segments.last : source;
}

class _EvidenceAttachment {
  final String id;
  final File? file;
  final String source;
  final String name;
  final double progress;
  final bool isUploading;
  final bool uploadFailed;
  final bool uploadedRemotely;

  const _EvidenceAttachment({
    required this.id,
    required this.file,
    required this.source,
    required this.name,
    required this.progress,
    this.isUploading = false,
    this.uploadFailed = false,
    this.uploadedRemotely = false,
  });

  bool get hasLocalFile => file != null || isLocalMediaPath(source);

  _EvidenceAttachment copyWith({
    String? id,
    File? file,
    String? source,
    String? name,
    double? progress,
    bool? isUploading,
    bool? uploadFailed,
    bool? uploadedRemotely,
  }) {
    return _EvidenceAttachment(
      id: id ?? this.id,
      file: file ?? this.file,
      source: source ?? this.source,
      name: name ?? this.name,
      progress: progress ?? this.progress,
      isUploading: isUploading ?? this.isUploading,
      uploadFailed: uploadFailed ?? this.uploadFailed,
      uploadedRemotely: uploadedRemotely ?? this.uploadedRemotely,
    );
  }
}

List<_EvidenceAttachment> _evidenceAttachmentsFromAnswer(String? answer) {
  final text = answer?.trim();
  if (text == null || text.isEmpty) return const [];

  return text
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .map((line) {
    final separator = line.indexOf(': ');
    final name = separator > 0
        ? line.substring(0, separator).trim()
        : _displayNameForMediaSource(line);
    final source = separator > 0 ? line.substring(separator + 2).trim() : line;
    final localPath =
        source.startsWith('file://') ? Uri.parse(source).toFilePath() : source;
    final localFile = isLocalMediaPath(source) ? File(localPath) : null;
    return _EvidenceAttachment(
      id: const Uuid().v4(),
      file: localFile,
      source: source,
      name: name.isEmpty ? _displayNameForMediaSource(source) : name,
      progress: isLocalMediaPath(source) ? 0 : 1,
      uploadedRemotely: !isLocalMediaPath(source),
    );
  }).toList(growable: false);
}

String _evidenceLineForAttachment(_EvidenceAttachment attachment) {
  return '${attachment.name}: ${attachment.source}';
}

class _LinkItem {
  final String id;
  String url;
  String description;

  _LinkItem({String? id, this.url = '', this.description = ''})
      : id = id ?? const Uuid().v4();
}

class _UploadArea extends StatelessWidget {
  final VoidCallback onTap;
  final List<_UploadItem> items;
  final ValueChanged<String> onRemove;

  const _UploadArea({
    required this.onTap,
    required this.items,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Drop zone — modern card with subtle gradient accent
        GestureDetector(
          onTap: onTap,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
            decoration: BoxDecoration(
              color: AppColors.primaryTint10,
              border: Border.all(
                color: AppColors.primary.withValues(alpha: 0.35),
                width: 1.5,
              ),
              borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
            ),
            child: Column(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: AppColors.primary,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.primary.withValues(alpha: 0.35),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.cloud_upload_rounded,
                    size: 28,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Tap to upload photos or videos',
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: AppColors.primary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'JPG, PNG, MP4 · Max 50 MB per file',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    color: AppColors.textSecondaryLight,
                  ),
                ),
              ],
            ),
          ),
        ),

        // Upload items
        if (items.isNotEmpty) ...[
          const SizedBox(height: 12),
          ...items.map((item) => _UploadRow(item: item, onRemove: onRemove)),
        ],
      ],
    );
  }
}

class _UploadRow extends StatelessWidget {
  final _UploadItem item;
  final ValueChanged<String> onRemove;

  const _UploadRow({required this.item, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final isDone = item.uploadedRemotely || item.progress >= 1.0;
    final previewPath = item.file?.path ??
        (item.source.startsWith('file://')
            ? Uri.parse(item.source).toFilePath()
            : item.source);
    final statusLabel = item.isUploading
        ? 'Uploading...'
        : item.uploadFailed
            ? 'Upload paused'
            : isDone
                ? 'Uploaded'
                : item.hasLocalFile
                    ? 'Ready to upload'
                    : 'Attached';
    final statusColor = item.isUploading
        ? AppColors.warning
        : item.uploadFailed
            ? AppColors.danger
            : isDone
                ? AppColors.success
                : item.hasLocalFile
                    ? AppColors.info
                    : AppColors.primary;
    final progressValue = item.isUploading
        ? item.progress.clamp(0.0, 1.0)
        : isDone
            ? 1.0
            : 0.0;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        border: Border.all(color: AppColors.borderLight),
        borderRadius: BorderRadius.circular(AppDimensions.radiusSm),
      ),
      child: Row(
        children: [
          // Thumbnail
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 56,
              height: 56,
              child: item.isVideo
                  ? Container(
                      color: AppColors.primaryTint10,
                      child: const Center(
                        child: Icon(Icons.videocam_rounded,
                            size: 28, color: AppColors.primary),
                      ),
                    )
                  : item.hasLocalFile
                      ? Image.file(File(previewPath), fit: BoxFit.cover)
                      : Image.network(item.source, fit: BoxFit.cover),
            ),
          ),
          const SizedBox(width: 12),

          // Name + progress
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(item.name,
                          style: GoogleFonts.plusJakartaSans(
                              fontSize: 12, fontWeight: FontWeight.w500),
                          overflow: TextOverflow.ellipsis),
                    ),
                    Text(
                      statusLabel,
                      style: GoogleFonts.plusJakartaSans(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: statusColor),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppDimensions.radiusFull),
                  child: LinearProgressIndicator(
                    value: progressValue,
                    minHeight: 4,
                    backgroundColor: AppColors.borderLight,
                    valueColor: AlwaysStoppedAnimation(item.uploadFailed
                        ? AppColors.danger
                        : isDone
                            ? AppColors.success
                            : AppColors.warning),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            icon: Icon(
                isDone ? Icons.delete_outline_rounded : Icons.close_rounded,
                color: AppColors.textSecondaryLight),
            onPressed: () => onRemove(item.id),
          ),
        ],
      ),
    );
  }
}

// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
// Links area
// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

class _LinksArea extends StatelessWidget {
  final VoidCallback onAdd;
  final List<_LinkItem> items;
  final ValueChanged<String> onRemove;

  const _LinksArea({
    required this.onAdd,
    required this.items,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ...items.map((item) => _LinkRow(item: item, onRemove: onRemove)),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: onAdd,
          icon: const Icon(Icons.add_link),
          label: const Text('Add Link'),
        ),
      ],
    );
  }
}

class _LinkRow extends StatelessWidget {
  final _LinkItem item;
  final ValueChanged<String> onRemove;

  const _LinkRow({required this.item, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        border: Border.all(color: AppColors.borderLight),
        borderRadius: BorderRadius.circular(AppDimensions.radiusSm),
      ),
      child: Column(
        children: [
          TextField(
            decoration: const InputDecoration(labelText: 'URL'),
            onChanged: (v) => item.url = v,
            controller: TextEditingController(text: item.url),
          ),
          const SizedBox(height: 8),
          TextField(
            decoration: const InputDecoration(labelText: 'Description'),
            onChanged: (v) => item.description = v,
            controller: TextEditingController(text: item.description),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: IconButton(
              icon: const Icon(Icons.close_rounded,
                  color: AppColors.textSecondaryLight),
              onPressed: () => onRemove(item.id),
            ),
          ),
        ],
      ),
    );
  }
}

// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
// Visibility picker
// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

// ─────────────────────────────────────────────────────────────────────────────
// Faculty multi-select (for opportunities)
// ─────────────────────────────────────────────────────────────────────────────

class _FacultyMultiSelect extends StatelessWidget {
  final List<String> selectedFaculties;
  final ValueChanged<List<String>> onChanged;
  final bool includeAllOption;
  final String helperText;

  const _FacultyMultiSelect({
    required this.selectedFaculties,
    required this.onChanged,
    this.includeAllOption = false,
    this.helperText =
        'Select one or more faculties this opportunity applies to.',
  });

  static const String allFacultiesLabel = 'All Faculties';

  static const _faculties = [
    'Computing and Informatics',
    'Applied Sciences and Technology',
    'Medicine',
    'Business and Management Sciences',
    'Science',
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Target Faculties',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          helperText,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 11,
            color: AppColors.textSecondaryLight,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (includeAllOption) allFacultiesLabel,
            ..._faculties,
          ].map((faculty) {
            final selected = selectedFaculties.contains(faculty);
            return FilterChip(
              label: Text(
                faculty,
                style: GoogleFonts.plusJakartaSans(fontSize: 12),
              ),
              selected: selected,
              selectedColor: AppColors.primaryTint10,
              checkmarkColor: AppColors.primary,
              side: BorderSide(
                color: selected ? AppColors.primary : AppColors.borderLight,
              ),
              onSelected: (checked) {
                final updated = List<String>.from(selectedFaculties);
                if (checked) {
                  if (faculty == allFacultiesLabel) {
                    updated
                      ..clear()
                      ..add(allFacultiesLabel);
                  } else {
                    updated.remove(allFacultiesLabel);
                    updated.add(faculty);
                  }
                } else {
                  updated.remove(faculty);
                }
                onChanged(updated);
              },
            );
          }).toList(),
        ),
      ],
    );
  }
}

class _VisibilityPicker extends StatelessWidget {
  final PostVisibility value;
  final ValueChanged<PostVisibility> onChanged;

  const _VisibilityPicker({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final options = [
      (
        PostVisibility.public,
        'Public',
        'Visible to everyone in StarTrack',
        Icons.public_rounded
      ),
      (
        PostVisibility.followers,
        'Followers Only',
        'Only people following you can view',
        Icons.group_rounded
      ),
      (
        PostVisibility.collaborators,
        'Collaborators Only',
        'Invite-only project dashboard',
        Icons.handshake_rounded
      ),
    ];

    return Column(
      children: options.map((opt) {
        final (vis, label, desc, icon) = opt;
        final isSelected = value == vis;

        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: InkWell(
            onTap: () => onChanged(vis),
            borderRadius: BorderRadius.circular(AppDimensions.radiusSm),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Theme.of(context).cardColor,
                border: Border.all(
                  color: isSelected ? AppColors.primary : AppColors.borderLight,
                  width: isSelected ? 1.5 : 0.8,
                ),
                borderRadius: BorderRadius.circular(AppDimensions.radiusSm),
              ),
              child: Row(
                children: [
                  Icon(icon,
                      color: isSelected
                          ? AppColors.primary
                          : AppColors.textSecondaryLight),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(label,
                            style: GoogleFonts.plusJakartaSans(
                                fontSize: 14, fontWeight: FontWeight.w600)),
                        Text(desc,
                            style: GoogleFonts.plusJakartaSans(
                                fontSize: 11,
                                color: AppColors.textSecondaryLight)),
                      ],
                    ),
                  ),
                  Radio<PostVisibility>(
                    value: vis,
                    // ignore: deprecated_member_use
                    groupValue: value,
                    // ignore: deprecated_member_use
                    onChanged: (v) => onChanged(v!),
                    activeColor: AppColors.primary,
                  ),
                ],
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Validation info sheet — shown first when student publishes a project
// ─────────────────────────────────────────────────────────────────────────────

class _ValidationInfoSheet extends StatelessWidget {
  final VoidCallback onContinue;
  const _ValidationInfoSheet({required this.onContinue});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF0F1A2E) : Colors.white;
    final titleColor =
        isDark ? AppColors.textPrimaryDark : AppColors.textPrimaryLight;
    final subtitleColor =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;

    final checks = [
      (Icons.edit_note_rounded, 'Your personal contribution to the project'),
      (Icons.verified_rounded, 'Proof of ownership or authorship'),
      (Icons.link_rounded, 'Sources, libraries, or references used'),
      (Icons.fact_check_rounded, 'How you verified accuracy and originality'),
    ];

    return Container(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // drag handle
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.18)
                    : Colors.black.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
          const SizedBox(height: 28),
          // icon
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF16A34A), Color(0xFF22C55E)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(22),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF16A34A).withValues(alpha: 0.35),
                  blurRadius: 20,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child:
                const Icon(Icons.shield_rounded, color: Colors.white, size: 36),
          ),
          const SizedBox(height: 20),
          Text(
            'One more step',
            style: GoogleFonts.spaceGrotesk(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: titleColor,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Before your project goes live, we verify ownership and authenticity — keeping StarTrack a trusted space for real student work.',
            textAlign: TextAlign.center,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 13,
              height: 1.5,
              color: subtitleColor,
            ),
          ),
          const SizedBox(height: 24),
          // checklist
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF16A34A).withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                  color: const Color(0xFF16A34A).withValues(alpha: 0.18)),
            ),
            child: Column(
              children: checks.map((item) {
                final (icon, label) = item;
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Icon(icon, size: 18, color: const Color(0xFF16A34A)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          label,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: titleColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 28),
          GestureDetector(
            onTap: onContinue,
            child: Container(
              height: 52,
              width: double.infinity,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF16A34A), Color(0xFF22C55E)],
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                ),
                borderRadius: BorderRadius.circular(14),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF16A34A).withValues(alpha: 0.35),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    'Continue',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Icon(Icons.arrow_forward_rounded,
                      color: Colors.white, size: 18),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Validation questions sheet — shown second; collects answers then publishes
// ─────────────────────────────────────────────────────────────────────────────

class _ValidationQuestionsSheet extends StatefulWidget {
  final TextEditingController contributionCtrl;
  final TextEditingController evidenceCtrl;
  final TextEditingController sourcesCtrl;
  final TextEditingController validationCtrl;
  final List<_EvidenceAttachment> evidenceAttachments;
  final Future<List<_EvidenceAttachment>> Function() onPickEvidenceFiles;
  final List<_EvidenceAttachment> Function(String id) onRemoveEvidenceFile;
  final VoidCallback onSubmit;

  const _ValidationQuestionsSheet({
    required this.contributionCtrl,
    required this.evidenceCtrl,
    required this.sourcesCtrl,
    required this.validationCtrl,
    required this.evidenceAttachments,
    required this.onPickEvidenceFiles,
    required this.onRemoveEvidenceFile,
    required this.onSubmit,
  });

  @override
  State<_ValidationQuestionsSheet> createState() =>
      _ValidationQuestionsSheetState();
}

class _ValidationQuestionsSheetState extends State<_ValidationQuestionsSheet> {
  final _formKey = GlobalKey<FormState>();
  late List<_EvidenceAttachment> _attachments;
  bool _pickingEvidence = false;

  @override
  void initState() {
    super.initState();
    _attachments = List<_EvidenceAttachment>.from(widget.evidenceAttachments);
  }

  Future<void> _pickEvidenceFiles() async {
    if (_pickingEvidence) return;
    setState(() => _pickingEvidence = true);
    try {
      final updated = await widget.onPickEvidenceFiles();
      if (!mounted) return;
      setState(() {
        _attachments = List<_EvidenceAttachment>.from(updated);
      });
    } finally {
      if (mounted) {
        setState(() => _pickingEvidence = false);
      }
    }
  }

  void _removeEvidenceFile(String id) {
    final updated = widget.onRemoveEvidenceFile(id);
    setState(() => _attachments = List<_EvidenceAttachment>.from(updated));
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF0F1A2E) : Colors.white;
    final titleColor =
        isDark ? AppColors.textPrimaryDark : AppColors.textPrimaryLight;
    final subtitleColor =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;

    return Container(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
        left: 24,
        right: 24,
        top: 12,
      ),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // drag handle
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.18)
                        : Colors.black.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 22),
              // header
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: const Color(0xFF16A34A).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.fact_check_rounded,
                        color: Color(0xFF16A34A), size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Verification Questions',
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: titleColor,
                            letterSpacing: -0.2,
                          ),
                        ),
                        Text(
                          'Honest answers help admins approve your project faster.',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 11,
                            color: subtitleColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),

              // Q1 — required
              _QuestionField(
                number: '01',
                label: 'Your Contribution',
                hint:
                    'Describe what you personally built, designed, researched, or tested.',
                controller: widget.contributionCtrl,
                required: true,
                validator: (v) {
                  final t = v?.trim() ?? '';
                  return t.length < 24
                      ? 'Explain your contribution (at least 24 characters).'
                      : null;
                },
              ),
              const SizedBox(height: 16),

              // Q2 — required
              _QuestionField(
                number: '02',
                label: 'Ownership Evidence',
                hint:
                    'Mention repo links, screenshots, lab records, team names, or other proof.',
                controller: widget.evidenceCtrl,
                required: true,
                validator: (v) {
                  final t = v?.trim() ?? '';
                  return t.length < 24
                      ? 'Add ownership evidence (at least 24 characters).'
                      : null;
                },
              ),
              const SizedBox(height: 16),

              // Evidence files — optional
              _EvidenceAttachmentPicker(
                attachments: _attachments,
                isPicking: _pickingEvidence,
                onPick: _pickEvidenceFiles,
                onRemove: _removeEvidenceFile,
              ),
              const SizedBox(height: 16),

              // Q3 — optional
              _QuestionField(
                number: '03',
                label: 'Sources & Reuse',
                hint:
                    'List libraries, datasets, tutorials, or AI tools used — write "original" if none.',
                controller: widget.sourcesCtrl,
                required: false,
              ),
              const SizedBox(height: 16),

              // Q4 — optional
              _QuestionField(
                number: '04',
                label: 'Validation Check',
                hint:
                    'How did you verify the safety, accuracy, and originality of this project?',
                controller: widget.validationCtrl,
                required: false,
              ),
              const SizedBox(height: 28),

              // submit button
              GestureDetector(
                onTap: () {
                  if (_formKey.currentState!.validate()) {
                    widget.onSubmit();
                  }
                },
                child: Container(
                  height: 52,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF16A34A), Color(0xFF22C55E)],
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                    ),
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF16A34A).withValues(alpha: 0.35),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.rocket_launch_rounded,
                          color: Colors.white, size: 18),
                      const SizedBox(width: 10),
                      Text(
                        'Submit & Publish Project',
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
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Evidence attachment picker used inside _ValidationQuestionsSheet
// ─────────────────────────────────────────────────────────────────────────────

class _EvidenceAttachmentPicker extends StatelessWidget {
  final List<_EvidenceAttachment> attachments;
  final bool isPicking;
  final VoidCallback onPick;
  final ValueChanged<String> onRemove;

  const _EvidenceAttachmentPicker({
    required this.attachments,
    required this.isPicking,
    required this.onPick,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor =
        isDark ? AppColors.textPrimaryDark : AppColors.textPrimaryLight;
    final subtitleColor =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.10);
    final fillColor =
        isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF8FAFC);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: fillColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: const Color(0xFF16A34A).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.attach_file_rounded,
                  color: Color(0xFF16A34A),
                  size: 18,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Upload evidence for AI review',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: titleColor,
                      ),
                    ),
                    Text(
                      'PDFs, docs, images, notes, screenshots, or any readable proof.',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 11,
                        height: 1.35,
                        color: subtitleColor,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              IconButton.filledTonal(
                tooltip: 'Attach evidence file',
                onPressed: isPicking ? null : onPick,
                icon: isPicking
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.add_rounded),
              ),
            ],
          ),
          if (attachments.isNotEmpty) ...[
            const SizedBox(height: 12),
            ...attachments.map((attachment) {
              final statusColor = attachment.uploadFailed
                  ? AppColors.danger
                  : attachment.uploadedRemotely
                      ? AppColors.success
                      : AppColors.primary;
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.05)
                      : Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: borderColor),
                ),
                child: Row(
                  children: [
                    Icon(_evidenceIconForName(attachment.name),
                        size: 18, color: statusColor),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            attachment.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: titleColor,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            attachment.uploadFailed
                                ? 'Will retry when publishing or syncing'
                                : attachment.uploadedRemotely
                                    ? 'Uploaded for AI review'
                                    : attachment.isUploading
                                        ? 'Uploading ${(attachment.progress * 100).round()}%'
                                        : 'Ready to upload',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 10,
                              color: subtitleColor,
                            ),
                          ),
                          if (attachment.isUploading)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: LinearProgressIndicator(
                                value: attachment.progress.clamp(0.0, 1.0),
                                minHeight: 3,
                                backgroundColor:
                                    statusColor.withValues(alpha: 0.14),
                                color: statusColor,
                              ),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Remove evidence file',
                      onPressed: () => onRemove(attachment.id),
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }
}

IconData _evidenceIconForName(String fileName) {
  final lower = fileName.toLowerCase();
  if (lower.endsWith('.pdf')) return Icons.picture_as_pdf_rounded;
  if (lower.endsWith('.jpg') ||
      lower.endsWith('.jpeg') ||
      lower.endsWith('.png') ||
      lower.endsWith('.webp') ||
      lower.endsWith('.gif')) {
    return Icons.image_rounded;
  }
  if (lower.endsWith('.mp4') ||
      lower.endsWith('.mov') ||
      lower.endsWith('.mkv') ||
      lower.endsWith('.webm')) {
    return Icons.movie_creation_outlined;
  }
  if (lower.endsWith('.doc') ||
      lower.endsWith('.docx') ||
      lower.endsWith('.txt') ||
      lower.endsWith('.md')) {
    return Icons.description_rounded;
  }
  return Icons.insert_drive_file_rounded;
}

class _QuestionField extends StatelessWidget {
  final String number;
  final String label;
  final String hint;
  final TextEditingController controller;
  final bool required;
  final String? Function(String?)? validator;

  const _QuestionField({
    required this.number,
    required this.label,
    required this.hint,
    required this.controller,
    required this.required,
    this.validator,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final labelColor =
        isDark ? AppColors.textPrimaryDark : AppColors.textPrimaryLight;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.10);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFF16A34A).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                number,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFF16A34A),
                  letterSpacing: 0.5,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: labelColor,
              ),
            ),
            if (required) ...[
              const SizedBox(width: 4),
              const Text('*',
                  style: TextStyle(
                      color: Color(0xFF16A34A),
                      fontWeight: FontWeight.w800,
                      fontSize: 13)),
            ],
          ],
        ),
        const SizedBox(height: 8),
        TextFormField(
          controller: controller,
          maxLines: 3,
          validator: validator,
          style: GoogleFonts.plusJakartaSans(fontSize: 13),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              color: isDark
                  ? Colors.white.withValues(alpha: 0.35)
                  : Colors.black.withValues(alpha: 0.35),
            ),
            filled: true,
            fillColor: isDark
                ? Colors.white.withValues(alpha: 0.05)
                : Colors.black.withValues(alpha: 0.025),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: borderColor),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: borderColor),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide:
                  const BorderSide(color: Color(0xFF16A34A), width: 1.5),
            ),
            errorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: AppColors.danger, width: 1.2),
            ),
            focusedErrorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: AppColors.danger, width: 1.5),
            ),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          ),
        ),
      ],
    );
  }
}
