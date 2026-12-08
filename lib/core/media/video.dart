import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

abstract class VideoDownloader {
  /// 把链接里的视频存到 [target] 给出的文件，返回标题。
  Future<String> download(String url, File Function(String extension) target, void Function(double) onProgress);
}

class YoutubeDownloader implements VideoDownloader {
  @override
  Future<String> download(String url, File Function(String extension) target, void Function(double) onProgress) async {
    final youtube = YoutubeExplode();
    try {
      final video = await youtube.videos.get(url);
      final manifest = await youtube.videos.streams.getManifest(video.id);
      // 优先带画面的；有时只给得出声音
      final muxed = manifest.muxed.where((s) => s.container.name == 'mp4').toList();
      final StreamInfo stream = muxed.isNotEmpty
          ? muxed.withHighestBitrate()
          : manifest.audioOnly.where((s) => s.container.name == 'mp4').withHighestBitrate();
      final sink = target(muxed.isNotEmpty ? 'mp4' : 'm4a').openWrite();
      var received = 0;
      try {
        await for (final chunk in youtube.videos.streams.get(stream).timeout(const Duration(seconds: 60))) {
          sink.add(chunk);
          received += chunk.length;
          onProgress(received / stream.size.totalBytes);
        }
      } finally {
        await sink.close();
      }
      return video.title;
    } finally {
      youtube.close();
    }
  }
}

final videoDownloaderProvider = Provider<VideoDownloader>((ref) => YoutubeDownloader());

/// 字幕页用的播放器。
abstract class VideoPlayback {
  ValueListenable<Duration> get position;
  ValueListenable<bool> get playing;
  Future<void> open(File file);
  Widget view();
  Future<void> seek(Duration to);
  Future<void> toggle();
  Future<void> dispose();
}

class FileVideoPlayback implements VideoPlayback {
  VideoPlayerController? _controller;

  @override
  final ValueNotifier<Duration> position = ValueNotifier(Duration.zero);

  @override
  final ValueNotifier<bool> playing = ValueNotifier(false);

  @override
  Future<void> open(File file) async {
    final controller = VideoPlayerController.file(file);
    await controller.initialize();
    controller.addListener(() {
      position.value = controller.value.position;
      playing.value = controller.value.isPlaying;
    });
    _controller = controller;
  }

  @override
  Widget view() {
    final controller = _controller;
    // 只有声音的文件没有画面
    if (controller == null || controller.value.size.isEmpty) return const SizedBox.shrink();
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 240),
      child: AspectRatio(aspectRatio: controller.value.aspectRatio, child: VideoPlayer(controller)),
    );
  }

  @override
  Future<void> seek(Duration to) async {
    await _controller?.seekTo(to);
    await _controller?.play();
  }

  @override
  Future<void> toggle() async {
    final controller = _controller;
    if (controller == null) return;
    controller.value.isPlaying ? await controller.pause() : await controller.play();
  }

  @override
  Future<void> dispose() async => _controller?.dispose();
}

final videoPlaybackProvider = Provider<VideoPlayback Function()>((ref) => FileVideoPlayback.new);
