import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

typedef FileSharer = Future<void> Function(String fileName, Uint8List bytes, String mimeType);

/// 调起系统分享面板，把内容作为文件发出去。
Future<void> shareFile(String fileName, Uint8List bytes, String mimeType) => SharePlus.instance.share(ShareParams(
      files: [XFile.fromData(bytes, mimeType: mimeType)],
      fileNameOverrides: [fileName],
    ));

final fileSharerProvider = Provider<FileSharer>((ref) => shareFile);

/// 例如 `会议纪要-2026-12-05.pdf`。
String exportFileName(String title, DateTime date, String extension) =>
    '$title-${date.toIso8601String().substring(0, 10)}.$extension';
