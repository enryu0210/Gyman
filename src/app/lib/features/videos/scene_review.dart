import 'dart:convert';
import 'package:flutter/material.dart';
import '../../domain/models/class_video_mark.dart';
import 'scene_source.dart';

// 음수는 영상 시각과 겹치지 않는 웹 분석 요청 코드다.
enum VideoExercise {
  front(-1, '스쿼트 정면 · 무릎과 골반'),
  side(-2, '스쿼트 측면 · 깊이와 각도'),
  deadlift(-3, '데드리프트 측면 · 시작과 일어서기'),
  lunge(-4, '런지 측면 · 앞다리와 뒷다리'),
  bench(-5, '벤치프레스 측면 · 팔꿈치와 손목');

  const VideoExercise(this.code, this.title);
  final int code;
  final String title;
}

class SceneCandidate {
  final int time;
  final String kind, thumb;
  final String? guidance, detail, trend, draft, target;
  SceneCandidate(Map<String, dynamic> row)
    : time = row['time'] as int,
      kind = row['kind'] as String,
      guidance = row['guidance'] as String?,
      target = row['target'] as String?,
      detail = row['detail'] as String?,
      trend = row['trend'] as String?,
      draft = row['draft'] as String?,
      thumb = row['thumb'] as String;
  String get label => switch (kind) {
    'knees' => '무릎 모임 확인',
    'balance' => '골반 기울기 확인',
    'deadlift' => '데드리프트 시작',
    'lunge' => '런지 최저점',
    'bench' => '벤치프레스 하단',
    _ => '스쿼트 최저점',
  };
  String? get part => switch (kind) {
    'knees' => 'knee',
    'balance' => 'hip',
    _ => null,
  };
  // 보류 사유는 트레이너만 확인하고 회원용 초안에는 넣지 않는다.
  String? get suggestion => guidance == null ? draft : null;
}

// 공개 버튼이 보이는 화면에는 서버로 보낼 사진과 코멘트만 표시한다.
// 후보를 고르는 동작은 항상 비공개 초안 편집으로 이어진다.
class SceneReview extends StatefulWidget {
  const SceneReview({
    super.key,
    required this.url,
    this.mark,
    this.exercise = VideoExercise.front,
  });
  final String url;
  final VideoExercise exercise;
  final ClassVideoMark? mark;

  @override
  State<SceneReview> createState() => _SceneReviewState();
}

class _SceneReviewState extends State<SceneReview> {
  final _source = SceneSource();
  int _progress = 0;
  String? _jpeg, _problem;
  List<SceneCandidate>? _candidates;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _source.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final value = await _source.read(
        widget.url,
        widget.mark?.tMs ?? widget.exercise.code,
        (percent) {
          if (mounted && percent != _progress) {
            setState(() => _progress = percent);
          }
        },
      );
      if (!mounted) return;
      if (value == 'multiple') {
        _problem = '두 사람이 보여요. 한 사람만 보이는 영상을 선택해 주세요.';
      } else if (widget.mark != null) {
        _jpeg = value;
      } else {
        _candidates = (jsonDecode(value) as List)
            .cast<Map<String, dynamic>>()
            .map(SceneCandidate.new)
            .toList();
        if (_candidates!.isEmpty) {
          _problem =
              '분석할 동작을 찾지 못했어요. 촬영 방향과 관절 가림을 확인해 주세요. 원본을 재생하고 원하는 장면에서 직접 피드백을 작성해 주세요.';
        }
      }
    } catch (_) {
      if (!mounted) return;
      _problem = '장면을 불러오지 못했어요. 영상을 다시 열어 주세요. 공개된 내용은 바뀌지 않았어요.';
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final mark = widget.mark;
    final current = _jpeg;
    return Scaffold(
      appBar: AppBar(title: Text(mark == null ? '운동 장면 선택' : '회원 화면 미리보기')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: _problem != null
              ? Center(child: Text(_problem!))
              : current != null && mark != null
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: ListView(
                        children: [
                          Align(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(16),
                              child: Image.memory(
                                base64Decode(current),
                                height: MediaQuery.sizeOf(context).height * .4,
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            [mark.timeLabel, ?mark.bodyPartLabel].join(' · '),
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            mark.comment,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ],
                      ),
                    ),
                    const Text(
                      '이 사진 한 장과 피드백만 해당 회원에게 보입니다. 다른 사람이 찍히지 않았는지 확인해 주세요.',
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: () => Navigator.pop(context, current),
                      icon: const Icon(Icons.check),
                      label: const Text('승인하고 회원에게 공개'),
                    ),
                  ],
                )
              : _candidates != null
              ? _choices()
              : Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(
                        value: _progress > 0 ? _progress / 100 : null,
                      ),
                      const SizedBox(height: 20),
                      Text(
                        mark == null
                            ? '기기에서 장면을 찾고 있어요 · $_progress%'
                            : '한 장면을 준비하고 있어요',
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('중단'),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  Widget _choices() {
    final items = _candidates!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '다시 볼 장면 ${items.length}개',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        const Text('검토할 장면을 누르면 피드백 초안이 열려요. 선택하지 않은 장면은 저장하지 않아요.'),
        const SizedBox(height: 12),
        Expanded(
          child: ListView.builder(
            itemCount: items.length + 1,
            itemBuilder: (context, i) {
              // 전체 비교는 개별 사진과 분리해 긴 설명도 작은 화면에서 스크롤할 수 있게 한다.
              if (i == 0) {
                final summary = items.first.trend;
                if (summary == null) return const SizedBox.shrink();
                return Card(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(summary),
                  ),
                );
              }
              final item = items[i - 1];
              return Card(
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => Navigator.pop(context, item),
                  child: Row(
                    children: [
                      ColoredBox(
                        color: Colors.black,
                        child: SizedBox(
                          width: 90,
                          height: 115,
                          child: Image.memory(
                            base64Decode(item.thumb),
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.label,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            if (item.target != null) Text(item.target!),
                            if (item.detail != null) Text(item.detail!),
                            if (item.guidance != null)
                              Text(
                                '분석 보류 · ${item.guidance}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            const SizedBox(height: 6),
                            Text(
                              '${ClassVideoMark.formatMs(item.time)}.${((item.time % 1000) ~/ 10).toString().padLeft(2, '0')}',
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right),
                      const SizedBox(width: 10),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
