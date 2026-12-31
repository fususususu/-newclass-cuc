import '../desktop/files.dart';

import 'package:url_launcher/url_launcher.dart';

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

class TaskShareData {
  const TaskShareData(this.subject, this.text, this.files, this.skipped);

  final String subject;
  final String text;
  final List<String> files;
  final bool skipped;
}

/// Native copies each selection to `Application Support/task_images/<UUID>.<ext>`.
/// Only the basename is persisted. Never follow links or traverse subdirectories.
class TaskImages {
  TaskImages({this.supportDirectory});

  final Directory? supportDirectory;
  final _drafts = <String>{};
  int _picking = 0;
  static const _channel = MethodChannel('newclass/native');
  static const filesChannel = MethodChannel('newclass/taskFiles');
  static const _uuid =
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\.';
  static final _image = RegExp(
    '$_uuid'
    r'(?:jpg|png|webp|gif|heic)$',
  );
  static final _document = RegExp(
    '$_uuid'
    r'(?:pdf|doc|docx)$',
  );

  bool get supported =>
      !kIsWeb &&
      (supportDirectory != null ||
          defaultTargetPlatform == TargetPlatform.windows ||
          Platform.isAndroid ||
          Platform.isIOS);
  static bool valid(String name) => _image.hasMatch(name);
  static bool validDocument(String name) => _document.hasMatch(name);
  static bool validAttachment(String name) =>
      valid(name) || validDocument(name);

  Future<Directory?> _directory() async {
    if (!supported) return null;
    final root = supportDirectory ?? await getApplicationSupportDirectory();
    final dir = Directory.fromUri(root.uri.resolve('task_images'));
    return await FileSystemEntity.type(dir.path, followLinks: false) ==
            FileSystemEntityType.directory
        ? dir
        : null;
  }

  Future<File?> _file(String name) async {
    if (!validAttachment(name)) return null;
    final dir = await _directory();
    if (dir == null) return null;
    final file = File.fromUri(dir.uri.resolve(name));
    return await FileSystemEntity.type(file.path, followLinks: false) ==
            FileSystemEntityType.file
        ? file
        : null;
  }

  Future<String> _checkPath(String path) async {
    final name = File(path).uri.pathSegments.last;
    final file = await _file(name);
    if (file == null || file.path != path) {
      throw const FormatException('附件路径无效');
    }
    return name;
  }

  Future<String?> pick({bool document = false}) async {
    _picking++;
    try {
      final path = defaultTargetPlatform == TargetPlatform.windows
          ? await pickAttachment(document)
          : document
          ? await filesChannel.invokeMethod<String>('pickDocument')
          : await _channel.invokeMethod<String>('pickTaskImage');
      if (path == null) return null;
      final name = await _checkPath(path);
      if (document != validDocument(name)) {
        throw const FormatException('附件类型无效');
      }
      _drafts.add(name);
      return name;
    } finally {
      _picking--;
    }
  }

  // Keep resume-time cleanup from racing native copies, including cold starts.
  Future<TaskShareData?> takeShare() async {
    _picking++;
    try {
      final data = await filesChannel.invokeMapMethod<String, dynamic>(
        'takeShare',
      );
      if (data == null) return null;
      final names = <String>[];
      for (final path in (data['files'] as List).cast<String>()) {
        names.add(await _checkPath(path));
      }
      _drafts.addAll(names);
      return TaskShareData(
        (data['subject'] as String? ?? '').trim(),
        (data['text'] as String? ?? '').trim(),
        names,
        data['skipped'] == true,
      );
    } finally {
      _picking--;
    }
  }

  Future<bool> openDocument(String name) async {
    try {
      if (!validDocument(name) || await _file(name) == null) return false;
      if (defaultTargetPlatform == TargetPlatform.windows) {
        return await launchUrl((await _file(name))!.uri);
      }
      return await filesChannel.invokeMethod<bool>('openDocument', name) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<Uint8List?> read(String name) async {
    try {
      final file = await _file(name);
      return await file?.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  void release(Iterable<String> names) => _drafts.removeAll(names);

  // Call under the same cache lock as task writes, with references from all
  // accounts and archives. A failed cleanup is retried on the next sync.
  Future<void> clean(Set<String> referenced) async {
    try {
      final dir = await _directory();
      if (dir == null) return;
      await for (final entry in dir.list(followLinks: false)) {
        if (entry is! File) continue;
        final name = entry.uri.pathSegments.last;
        if (!validAttachment(name) ||
            referenced.contains(name) ||
            _drafts.contains(name) ||
            _picking > 0) {
          continue;
        }
        await entry.delete();
      }
    } catch (_) {
      // Never surface a private path or roll back a successful task edit.
    }
  }
}
