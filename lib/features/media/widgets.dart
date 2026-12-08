import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

import '../../core/theme.dart';
import '../import/import_controller.dart';
import '../study/study_page.dart';

/// 播客封面。没有地址或加载失败时显示图标。
class PodcastCover extends StatelessWidget {
  const PodcastCover(this.url, {super.key, required this.size});

  final String url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      width: size,
      height: size,
      color: AppColors.chip,
      child: Icon(Icons.podcasts_rounded, size: size * 0.4, color: AppColors.accent),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: url.isEmpty
          ? placeholder
          : Image.network(
              url,
              width: size,
              height: size,
              fit: BoxFit.cover,
              // 原图常有几千像素，按显示大小解码
              cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
              errorBuilder: (_, _, _) => placeholder,
            ),
    );
  }
}

/// 导入的进度和失败原因。
class ImportProgress extends ConsumerWidget {
  const ImportProgress({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(importProvider);
    if (state.step == null && state.error == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (state.step != null) ...[
            shad.LinearProgressIndicator(value: state.progress),
            const SizedBox(height: 8),
            Text(state.step!, style: const TextStyle(color: AppColors.hint)),
          ],
          if (state.error != null) Text(state.error!, style: const TextStyle(color: AppColors.errorText)),
        ],
      ),
    );
  }
}

/// 把视频链接生成字幕。
class GenerateButton extends ConsumerWidget {
  const GenerateButton({super.key, required this.url});

  final TextEditingController url;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final busy = ref.watch(importProvider.select((state) => state.step != null));
    return shad.PrimaryButton(
      alignment: Alignment.center,
      onPressed: busy
          ? null
          : () async {
              final navigator = Navigator.of(context);
              final id = await ref.read(importProvider.notifier).import(url.text.trim());
              if (id != null && context.mounted) {
                await navigator.push(MaterialPageRoute<void>(builder: (_) => StudyPage(recordId: id)));
              }
            },
      child: const Text('生成字幕'),
    );
  }
}

/// 加载中、失败、空列表和结果。
class Loaded<T> extends StatelessWidget {
  const Loaded({super.key, required this.future, required this.empty, required this.builder, this.retry});

  final Future<List<T>> future;
  final String empty;
  final Widget Function(List<T>) builder;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: future,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: shad.CircularProgressIndicator());
      }
      final items = snapshot.data;
      if (items != null && items.isNotEmpty) return builder(items);
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(items == null ? '加载失败，请检查网络' : empty, style: const TextStyle(color: AppColors.hint)),
            if (items == null && retry != null) ...[
              const SizedBox(height: 8),
              shad.OutlineButton(onPressed: retry, child: const Text('重试')),
            ],
          ],
        ),
      );
    },
  );
}
