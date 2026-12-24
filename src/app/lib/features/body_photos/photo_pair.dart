import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/body_assessment.dart';
import '../../domain/photo_comparison.dart';
import 'photo_dialogs.dart';
import 'photo_repository.dart';

class PhotoPair extends StatelessWidget {
  const PhotoPair({super.key, required this.pair, required this.view});
  final PhotoComparison pair;
  final BodyPhotoView view;

  @override
  Widget build(BuildContext context) {
    final old = pair.previous;
    final theme = Theme.of(context);
    final previousLabel = old == null
        ? '${pair.weeks}주 전 목표일'
        : '${pair.days == pair.weeks * 7 ? "" : "약 "}${pair.weeks}주 전';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _Frame(
                label: previousLabel,
                day: old == null ? pair.target : photoDay(old.assessedAt),
                path: old?.photos[view],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _Frame(
                label: '기준 사진',
                day: photoDay(pair.current.assessedAt),
                path: pair.current.photos[view],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          old == null
              ? '목표일 전후 7일 안에 찍은 ${view.label} 사진이 없어요.'
              : '두 촬영일 간격  ${pair.days}일  ·  사진을 눌러 확대',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 14),
        if (old != null) _Note(record: old, label: previousLabel),
        _Note(record: pair.current, label: '기준 사진'),
      ],
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.record, required this.label});
  final BodyAssessment record;
  final String label;
  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 8),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$label · ${photoDate(photoDay(record.assessedAt))}',
            style: Theme.of(context).textTheme.labelMedium,
          ),
          const SizedBox(height: 5),
          Text(
            record.isVisibleToMember
                ? record.trainerComment!
                : '비공개 · 설명을 작성해 주세요.',
          ),
        ],
      ),
    ),
  );
}

class _Frame extends ConsumerWidget {
  const _Frame({required this.label, required this.day, required this.path});
  final String label;
  final DateTime day;
  final String? path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final key = path;
    final title = '$label · ${photoDate(day)}';
    return Column(
      children: [
        Text(label, style: theme.textTheme.labelLarge),
        Text(photoDate(day), style: theme.textTheme.bodySmall),
        const SizedBox(height: 6),
        Container(
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(14),
          ),
          clipBehavior: Clip.antiAlias,
          // 가로로 돌려도 스크롤 한 번으로 두 전신을 함께 볼 수 있게 한다.
          constraints: BoxConstraints(
            maxHeight: (MediaQuery.sizeOf(context).height - 146).clamp(
              160.0,
              360.0,
            ),
          ),
          child: AspectRatio(
            aspectRatio: 0.68,
            child: key == null
                ? const Center(child: Text('사진 없음'))
                : ref
                      .watch(photoBytes(key))
                      .when(
                        loading: () =>
                            const Center(child: CircularProgressIndicator()),
                        error: (_, _) => Center(
                          child: TextButton(
                            onPressed: () => ref.invalidate(photoBytes(key)),
                            child: const Text('다시 불러오기'),
                          ),
                        ),
                        data: (data) => Semantics(
                          button: true,
                          label: '$label 확대',
                          child: InkWell(
                            onTap: () => showDialog<void>(
                              context: context,
                              builder: (ctx) => Dialog.fullscreen(
                                child: Scaffold(
                                  appBar: AppBar(
                                    title: Text(
                                      title,
                                      style: theme.textTheme.titleMedium,
                                    ),
                                  ),
                                  body: Center(
                                    child: InteractiveViewer(
                                      maxScale: 5,
                                      child: Image.memory(
                                        data,
                                        fit: BoxFit.contain,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            child: Image.memory(
                              data,
                              fit: BoxFit.contain,
                              excludeFromSemantics: true,
                              errorBuilder: (_, _, _) =>
                                  const Center(child: Text('사진 형식 오류')),
                            ),
                          ),
                        ),
                      ),
          ),
        ),
      ],
    );
  }
}
