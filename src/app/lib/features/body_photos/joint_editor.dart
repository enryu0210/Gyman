import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../domain/photo_joints.dart';
import '../../domain/posture_metrics.dart';
import 'joint_board.dart';

// 비교 전에 모델을 실행하지 않으므로 기준 사진 크기만 직접 읽는다.
Future<PoseSnapshot> emptyPose(Uint8List jpeg) async {
  // 웹에서는 압축 사진의 헤더에서 크기를 제공하지 않으므로 실제 표시할 첫 프레임을 읽는다.
  final codec = await ui.instantiateImageCodec(jpeg);
  try {
    final frame = await codec.getNextFrame();
    try {
      return PoseSnapshot(
        points: const {},
        imageWidth: frame.image.width,
        imageHeight: frame.image.height,
      );
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

class JointEditor extends StatefulWidget {
  const JointEditor({super.key, required this.jpeg, required this.initial});
  final Uint8List jpeg;
  final PoseSnapshot initial;

  @override
  State<JointEditor> createState() => _JointEditorState();
}

class _JointEditorState extends State<JointEditor> {
  late final draft = JointDraft(widget.initial);
  PoseLandmarkType active = jointOrder.first;
  bool get blind => widget.initial.points.isEmpty;

  void _place(PoseLandmarkType key, double x, double y) {
    final first = draft.current[key] == null;
    setState(() {
      draft.place(key, x, y);
      // 처음 네 점을 표시할 때만 다음 빈자리로 이동한다. 보정 중에는 선택을 유지한다.
      active = first
          ? jointOrder.firstWhere(
              (k) => draft.current[k] == null,
              orElse: () => key,
            )
          : key;
    });
  }

  Widget _nudge(String title, IconData icon, int dx, int dy) {
    final point = draft.current[active];
    return IconButton(
      tooltip: title,
      icon: Icon(icon),
      onPressed: point == null
          ? null
          : () {
              _place(
                active,
                (point.x + dx / widget.initial.imageWidth).clamp(0.0, 1.0),
                (point.y + dy / widget.initial.imageHeight).clamp(0.0, 1.0),
              );
            },
    );
  }

  Widget _controls() {
    final theme = Theme.of(context);
    final issue = draft.issue;
    final hint = !draft.complete
        ? '화면 왼쪽이 회원의 오른쪽입니다. ${active.title} 위치를 찍어 주세요.'
        : issue ?? '점을 끌거나 사진을 누르세요. 두 손가락으로 확대할 수 있어요.';
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              for (final key in jointOrder)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Material(
                      color: active == key
                          ? theme.colorScheme.primary
                          : theme.colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(10),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => setState(() => active = key),
                        child: Semantics(
                          button: true,
                          selected: active == key,
                          label: key.title,
                          excludeSemantics: true,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 7),
                            child: Column(
                              children: [
                                Icon(
                                  draft.current[key] != null
                                      ? Icons.check_circle_outline
                                      : Icons.circle_outlined,
                                  size: 16,
                                  color: active == key
                                      ? theme.colorScheme.onPrimary
                                      : theme.colorScheme.onSurface,
                                ),
                                Text(
                                  key.title,
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: active == key
                                        ? theme.colorScheme.onPrimary
                                        : theme.colorScheme.onSurface,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            hint,
            style: theme.textTheme.bodySmall?.copyWith(
              color: issue != null && draft.complete
                  ? theme.colorScheme.error
                  : null,
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              Flexible(child: Text('1px씩', style: theme.textTheme.labelMedium)),
              _nudge('왼쪽으로 1픽셀', Icons.arrow_back, -1, 0),
              _nudge('위로 1픽셀', Icons.arrow_upward, 0, -1),
              _nudge('아래로 1픽셀', Icons.arrow_downward, 0, 1),
              _nudge('오른쪽으로 1픽셀', Icons.arrow_forward, 1, 0),
            ],
          ),
          FilledButton(
            onPressed: issue == null
                ? () => Navigator.pop(context, draft.current)
                : null,
            child: Text(blind ? 'AI와 비교' : '수정 적용'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final board = JointBoard(
      jpeg: widget.jpeg,
      pose: draft.current,
      active: active,
      onPlace: _place,
      onSelect: (key) => setState(() => active = key),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(blind ? '기준점 표시' : '관절 위치 수정'),
        leading: IconButton(
          tooltip: '편집 취소',
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.close),
        ),
        actions: [
          IconButton(
            tooltip: '한 단계 취소',
            icon: const Icon(Icons.undo),
            onPressed: !draft.canUndo
                ? null
                : () => setState(() {
                    draft.undo();
                    if (!draft.complete) {
                      active = jointOrder.firstWhere(
                        (k) => draft.current[k] == null,
                      );
                    }
                  }),
          ),
          IconButton(
            tooltip: '처음으로',
            icon: const Icon(Icons.restart_alt),
            onPressed: () => setState(() {
              draft.reset();
              active = jointOrder.first;
            }),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            if (box.maxWidth >= 600 && box.maxHeight < 500) {
              return Row(
                children: [
                  Expanded(child: board),
                  SizedBox(width: 312, child: _controls()),
                ],
              );
            }
            return Column(
              children: [
                Expanded(child: board),
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: box.maxHeight * 0.53),
                  child: _controls(),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
