import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pro_image_editor/pro_image_editor.dart';
import 'package:uuid/uuid.dart';

class StarTrackImageEditor {
  StarTrackImageEditor._();

  static const _uuid = Uuid();

  static Future<File?> pickAndEditImage(
    BuildContext context, {
    required ImageSource source,
    ImagePicker? picker,
    int imageQuality = 92,
    double? maxWidth,
    String folder = 'edited_media',
  }) async {
    final selected = await (picker ?? ImagePicker()).pickImage(
      source: source,
      imageQuality: imageQuality,
      maxWidth: maxWidth,
    );
    if (selected == null || !context.mounted) return null;
    return editImageFile(
      context,
      File(selected.path),
      originalName: selected.name,
      folder: folder,
    );
  }

  static Future<List<File>> editPickedImages(
    BuildContext context,
    List<XFile> files, {
    String folder = 'edited_media',
  }) async {
    final edited = <File>[];
    for (final file in files) {
      if (!context.mounted) break;
      final result = await editImageFile(
        context,
        File(file.path),
        originalName: file.name,
        folder: folder,
      );
      if (result != null) {
        edited.add(result);
      }
    }
    return edited;
  }

  static Future<File?> editImageFile(
    BuildContext context,
    File file, {
    String? originalName,
    String folder = 'edited_media',
  }) async {
    if (!await file.exists() || !context.mounted) return null;

    return Navigator.of(context).push<File?>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (editorContext) {
          return ProImageEditor.file(
            file,
            callbacks: ProImageEditorCallbacks(
              onImageEditingComplete: (Uint8List bytes) async {
                final saved = await _saveEditedBytes(
                  bytes,
                  originalName: originalName ??
                      file.path.split(Platform.pathSeparator).last,
                  folder: folder,
                );
                if (editorContext.mounted) {
                  Navigator.of(editorContext).pop(saved);
                }
              },
              onCloseEditor: () {
                if (editorContext.mounted) {
                  Navigator.of(editorContext).pop();
                }
              },
            ),
          );
        },
      ),
    );
  }

  static Future<File> _saveEditedBytes(
    Uint8List bytes, {
    required String originalName,
    required String folder,
  }) async {
    final supportDir = await getApplicationSupportDirectory();
    final editDir = Directory('${supportDir.path}/$folder');
    if (!await editDir.exists()) {
      await editDir.create(recursive: true);
    }
    final cleanName = originalName
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')
        .replaceAll(RegExp(r'\.(heic|heif)$', caseSensitive: false), '.png');
    final hasImageExtension =
        RegExp(r'\.(jpg|jpeg|png|webp)$', caseSensitive: false)
            .hasMatch(cleanName);
    final fileName = hasImageExtension ? cleanName : '$cleanName.png';
    final output = File('${editDir.path}/${_uuid.v4()}_$fileName');
    await output.writeAsBytes(bytes, flush: true);
    return output;
  }
}
