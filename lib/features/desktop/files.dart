import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:path_provider/path_provider.dart';

Future<bool> saveDesktop(String name, Uint8List bytes) async {
  final output = await getSaveLocation(
    suggestedName: name,
    acceptedTypeGroups: [
      XTypeGroup(
        label: name.split('.').last,
        extensions: [name.split('.').last],
      ),
    ],
  );
  if (output == null) return false;
  await XFile.fromData(bytes).saveTo(output.path);
  return true;
}

Future<XFile?> selectLocal(List<String> extensions) async {
  final file = await openFile(
    acceptedTypeGroups: [XTypeGroup(label: '文件', extensions: extensions)],
  );
  if (file != null &&
      (!extensions.contains(file.name.split('.').last.toLowerCase()) ||
          await file.length() > 32 * 1024 * 1024)) {
    throw const FormatException('文件格式不匹配或超过 32 MB');
  }
  return file;
}

String newId() {
  final rand = Random.secure();
  final b = List.generate(16, (_) => rand.nextInt(256));
  b[6] = (b[6] & 15) | 64;
  b[8] = (b[8] & 63) | 128;
  final t = b.map((e) => e.toRadixString(16).padLeft(2, '0')).join();
  return '${t.substring(0, 8)}-${t.substring(8, 12)}-${t.substring(12, 16)}-${t.substring(16, 20)}-${t.substring(20)}';
}

Future<File> appFile(String folder, String name) async {
  if (!RegExp(r'^[a-z0-9-]+\.[a-z0-9]+$').hasMatch(name)) {
    throw const FormatException();
  }
  final dir = Directory.fromUri(
    (await getApplicationSupportDirectory()).uri.resolve('$folder/'),
  );
  await dir.create(recursive: true);
  return File.fromUri(dir.uri.resolve(name));
}

Future<String?> pickAttachment(bool document) async {
  final file = await selectLocal(
    document ? ['pdf', 'doc', 'docx'] : ['jpg', 'jpeg', 'png', 'webp', 'gif'],
  );
  if (file == null) return null;
  final ext = file.name.split('.').last.toLowerCase();
  final target = await appFile(
    'task_images',
    '${newId()}.${ext == 'jpeg' ? 'jpg' : ext}',
  );
  await file.saveTo(target.path);
  return target.path;
}

Future<T?> wallpaper<T>(String action, [Object? arg]) async {
  if (action == 'pick') {
    return await (await selectLocal(['jpg', 'jpeg', 'png', 'webp']))
            ?.readAsBytes()
        as T?;
  }
  if (action == 'store') {
    final name = '${newId()}.jpg';
    await (await appFile('wallpaper', name)).writeAsBytes(arg as Uint8List);
    return name as T;
  }
  final file = await appFile('wallpaper', arg as String);
  if (action == 'read') return await file.readAsBytes() as T;
  if (action == 'delete' && await file.exists()) await file.delete();
  return null;
}
