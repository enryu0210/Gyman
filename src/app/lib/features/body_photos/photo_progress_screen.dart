import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/widgets/async_state_views.dart';
import '../../domain/models/body_assessment.dart';
import '../../domain/photo_comparison.dart';
import '../videos/scene_source.dart' show hasPoseAnalysis;
import 'photo_analysis.dart';
import 'photo_dialogs.dart';
import 'photo_pair.dart';
import 'photo_repository.dart';

class PhotoProgressScreen extends ConsumerStatefulWidget {
  const PhotoProgressScreen({super.key, this.memberId});
  // 회원 경로에는 프로필 번호를 받지 않고 로그인한 본인만 조회한다.
  final String? memberId;
  @override
  ConsumerState<PhotoProgressScreen> createState() => _PhotoProgressState();
}

class _PhotoProgressState extends ConsumerState<PhotoProgressScreen> {
  BodyPhotoView? _view;
  String? _selected;
  int _weeks = 4;
  bool _busy = false;
  bool get trainer => widget.memberId != null;

  void _refresh() {
    // 재조회 때 직전 권한으로 내려받은 사진도 다시 인증한다.
    ref.invalidate(photoBytes);
    ref.invalidate(photoAlbum(widget.memberId));
  }

  Future<void> _run(
    Future<void> Function(PhotoRepository) action,
    String message,
  ) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action(ref.read(photoRepository));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) {
        _refresh();
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _consent(PhotoAlbum album) async {
    final revoke = album.consent;
    final confirm = await photoConfirm(
      context,
      revoke ? '사진 동의를 철회할까요?' : '체형 사진 촬영·보관 동의',
      revoke
          ? '새 촬영과 분석, 공개가 중단됩니다. 이미 저장한 기록은 유지됩니다. 삭제는 설정의 문의하기에서 요청할 수 있어요.'
          : '담당 트레이너가 자세와 변화를 설명하기 위해 정면·측면·후면 사진을 촬영해 Gyman에 보관합니다. '
                '트레이너가 검수한 자료만 본인에게 공개합니다. AI 사용에도 동의하면 기기에서 전신과 움직임을 확인해 자동으로 촬영하고, 사진에서 어깨와 골반 위치를 추정할 수 있습니다. 실시간 영상과 분석값은 저장하지 않습니다.\n\n'
                '마지막 수업일부터 3년간 보관합니다. 거절해도 다른 수업 기능은 이용할 수 있으며, 이 화면에서 동의를 철회할 수 있습니다.',
      revoke ? '철회하기' : '동의하기',
    );
    if (!confirm || !mounted) return;
    await _run(
      (repo) => repo.consent(album),
      revoke ? '동의 상태를 확인하고 다시 시도해 주세요.' : '설정의 건강정보 처리 동의와 현재 연결 상태를 확인해 주세요.',
    );
  }

  Future<void> _capture(PhotoAlbum album, BodyPhotoView view) async {
    await _run((repo) async {
      if (!await repo.canAdd(album.memberId)) throw StateError('동의 확인 필요');
      if (!mounted) return;
      final previous = photoHistory(
        album.rows,
        album.memberId,
        view,
        trainer: true,
      ).firstOrNull;
      final draft = await Navigator.push<PhotoDraft>(
        context,
        MaterialPageRoute(
          builder: (_) => PhotoCapture(
            view: view,
            previousDate: previous?.assessedAt,
            loadPrevious: previous == null
                ? null
                : () async {
                    // 인계와 동의 철회가 반영되도록 파일을 읽기 전후로 다시 확인한다.
                    if (!await repo.mayAnalyze(album, previous.id)) return null;
                    final bytes = await repo.read(previous.photos[view]!);
                    return await repo.mayAnalyze(album, previous.id)
                        ? bytes
                        : null;
                  },
            canGuide: album.canAnalyze && hasPoseAnalysis
                ? () => repo.mayGuide(album)
                : null,
          ),
        ),
      );
      if (draft == null || !mounted) return;
      if (draft.guided && !await repo.mayGuide(album)) {
        throw StateError('촬영 권한 변경');
      }
      if (!mounted) return;
      _selected = await repo.save(
        album.memberId,
        view,
        draft.date,
        draft.jpegBytes,
      );
      _view = view;
    }, '사진 등록을 확인하지 못했습니다. 동의와 저장 목록을 확인해 주세요.');
  }

  Future<void> _review(BodyAssessment row, BodyPhotoView view) async {
    final text = await reviewPhoto(context, row, view);
    if (!mounted || text == null) return;
    await _run(
      (repo) => repo.review(row, text),
      '공개하지 못했습니다. 동의 상태와 사진을 확인해 주세요.',
    );
  }

  Future<void> _hide(BodyAssessment row) async {
    if (!await photoConfirm(
          context,
          '공개를 취소할까요?',
          '회원 화면에서 이 기록의 사진과 설명이 사라집니다. 설명은 삭제되며 사진은 비공개로 남습니다.',
          '공개 취소하기',
        ) ||
        !mounted) {
      return;
    }
    await _run((repo) => repo.review(row, null), '공개 상태를 다시 확인해 주세요.');
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(photoAlbum(widget.memberId));
    return Scaffold(
      appBar: AppBar(
        title: const Text('체형 사진 비교'),
        actions: [
          IconButton(
            tooltip: '사진 새로고침',
            onPressed: _busy ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: state.when(
          skipLoadingOnRefresh: false,
          loading: () => const AppLoadingView(),
          error: (_, _) =>
              AppErrorView(message: '사진 기록을 불러오지 못했습니다.', onRetry: _refresh),
          data: (album) => album == null
              ? const Center(child: Text('연결된 회원 정보를 확인해 주세요.'))
              : AbsorbPointer(absorbing: _busy, child: _content(album)),
        ),
      ),
    );
  }

  Widget _content(PhotoAlbum album) {
    List<BodyAssessment> history(BodyPhotoView view) =>
        photoHistory(album.rows, album.memberId, view, trainer: trainer);
    final view =
        _view ??
        BodyPhotoView.values.firstWhere(
          (v) => history(v).isNotEmpty,
          orElse: () => BodyPhotoView.front,
        );
    final records = history(view);
    final pair = records.isEmpty
        ? null
        : comparePhotos(records, _selected, _weeks);
    final current = pair?.current;
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
      children: [
        if (_busy) const LinearProgressIndicator(),
        if (trainer && !album.canAdd)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              album.consent
                  ? '건강정보 동의와 담당 상태를 확인해 주세요.'
                  : '회원이 운동 기록 → 체형 사진 비교에서 촬영에 동의하면 사진을 등록할 수 있어요.',
            ),
          ),
        if (!trainer && !album.consent)
          OutlinedButton(
            onPressed: () => _consent(album),
            child: const Text('사진 촬영·보관 동의 안내'),
          ),
        if (trainer && album.canAdd)
          FilledButton.icon(
            onPressed: () => _capture(album, view),
            icon: const Icon(Icons.add_a_photo_outlined),
            label: Text('${view.label} 사진 등록'),
          ),
        const SizedBox(height: 10),
        _switches(
          BodyPhotoView.values,
          view,
          (v) => v.label,
          (v) => setState(() {
            _selected = null;
            _view = v;
          }),
        ),
        const SizedBox(height: 10),
        if (pair == null || current == null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 44),
            child: Column(
              children: [
                Icon(
                  Icons.compare_outlined,
                  size: 48,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(height: 14),
                Text(
                  '${trainer ? "등록한" : "공개된"} ${view.label} 사진이 없습니다.',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Text(
                  trainer
                      ? '같은 발 위치와 카메라 높이·거리에서 촬영해 주세요.'
                      : '트레이너가 설명을 작성해 공개한 사진만 볼 수 있어요.',
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          )
        else ...[
          DropdownButtonFormField<String>(
            key: ValueKey(current.id),
            initialValue: current.id,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: '비교 기준일',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            items: [
              for (final (index, row) in records.indexed)
                DropdownMenuItem(
                  value: row.id,
                  child: Text(
                    '${photoDate(photoDay(row.assessedAt))}  ·  ${records.length - index}회차'
                    '${trainer ? (row.needsReview ? "  비공개" : "  공개") : ""}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (id) => setState(() => _selected = id),
          ),
          const SizedBox(height: 10),
          _switches(
            photoIntervals,
            _weeks,
            (v) => '$v주',
            (v) => setState(() => _weeks = v),
          ),
          PhotoPair(pair: pair, view: view),
          if (trainer) ...[
            if (hasPoseAnalysis &&
                album.canAnalyze &&
                view == BodyPhotoView.front)
              PhotoAnalysisButton(album: album, record: current),
            // 여러 방향이 묶인 옛 기록은 한 장만 검수한 뒤 전부 공개하지 않는다.
            if (album.canAdd && current.photos.length == 1)
              FilledButton(
                onPressed:
                    ref.watch(photoBytes(current.photos[view]!)).asData == null
                    ? null
                    : () => _review(current, view),
                child: Text(current.needsReview ? '설명 작성 후 공개' : '공개 설명 수정'),
              ),
            if (current.isVisibleToMember)
              TextButton(
                onPressed: () => _hide(current),
                child: const Text('공개 취소'),
              ),
          ],
          const SizedBox(height: 8),
          Text(
            '목표일 전후 7일 이내의 가장 가까운 사진을 비교합니다. 촬영 거리나 각도에 따라 다르게 보일 수 있어요.',
            style: theme.textTheme.bodySmall,
          ),
        ],
        if (!trainer && album.consent)
          TextButton(
            onPressed: () => _consent(album),
            child: const Text('사진 촬영·보관 동의 철회'),
          ),
      ],
    );
  }

  Widget _switches<T extends Object>(
    List<T> values,
    T selected,
    String Function(T) label,
    ValueChanged<T> choose,
  ) => SegmentedButton<T>(
    showSelectedIcon: false,
    segments: [
      for (final value in values)
        ButtonSegment(value: value, label: Text(label(value))),
    ],
    selected: {selected},
    onSelectionChanged: (values) => choose(values.single),
  );
}
