import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

/// 每场会议的原始声音（16kHz 单声道 16bit PCM，约每小时 115MB）。
abstract class AudioStore {
  Future<void> append(String id, Uint8List chunk);

  /// 已经保存了多少字节，没有录音时为 0。
  Future<int> length(String id);

  /// 读 [from] 到 [to]（不含）字节，超出文件的部分忽略。
  Future<Uint8List> read(String id, int from, int to);
  Future<void> delete(String id);
}

/// 每条记录一个文件，只存在本设备上。
class FileAudioStore implements AudioStore {
  FileAudioStore(this._directory);

  final Future<Directory> Function() _directory;

  /// 读写删按调用顺序执行。
  Future<void> _queue = Future.value();

  Future<T> _run<T>(String id, Future<T> Function(File file) action) {
    final result = _queue.then((_) async => action(File('${(await _directory()).path}/$id.pcm')));
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  @override
  Future<void> append(String id, Uint8List chunk) => _run(id, (file) async {
    await file.parent.create(recursive: true);
    await file.writeAsBytes(chunk, mode: FileMode.append);
  });

  @override
  Future<int> length(String id) => _run(id, (file) async => await file.exists() ? await file.length() : 0);

  @override
  Future<Uint8List> read(String id, int from, int to) => _run(id, (file) async {
    if (!await file.exists()) return Uint8List(0);
    final reader = await file.open();
    try {
      final end = min(to, await reader.length());
      if (end <= from) return Uint8List(0);
      await reader.setPosition(from);
      return await reader.read(end - from);
    } finally {
      await reader.close();
    }
  });

  @override
  Future<void> delete(String id) => _run(id, (file) async {
    if (await file.exists()) await file.delete();
  });
}

final audioStoreProvider = Provider<AudioStore>(
  (ref) => FileAudioStore(() async => Directory('${(await getApplicationDocumentsDirectory()).path}/audio')),
);
