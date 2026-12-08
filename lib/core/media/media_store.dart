import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

/// 导入视频的本机文件。记录里只存文件名，应用目录换了位置也找得到。
abstract class MediaStore {
  Future<File> file(String name);
  Future<void> delete(String name);

  /// 本机存着的文件名和字节数。
  Future<Map<String, int>> list();
}

class FileMediaStore implements MediaStore {
  @override
  Future<File> file(String name) async {
    final directory = Directory('${(await getApplicationDocumentsDirectory()).path}/media');
    await directory.create(recursive: true);
    return File('${directory.path}/$name');
  }

  @override
  Future<void> delete(String name) async {
    final target = await file(name);
    if (await target.exists()) await target.delete();
  }

  @override
  Future<Map<String, int>> list() async {
    final directory = (await file('x')).parent;
    return {
      await for (final entry in directory.list())
        if (entry is File) entry.uri.pathSegments.last: await entry.length(),
    };
  }
}

final mediaStoreProvider = Provider<MediaStore>((ref) => FileMediaStore());
