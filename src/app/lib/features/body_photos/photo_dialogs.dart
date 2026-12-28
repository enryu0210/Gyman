import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../../domain/models/body_assessment.dart';
import '../../domain/photo_comparison.dart';
import '../../domain/photo_quality.dart';
import 'jpeg_native.dart' if (dart.library.js_interop) 'jpeg_web.dart';
import 'live_guide.dart';

String photoDate(DateTime day) => DateFormat('yyyy.MM.dd').format(day);

Future<bool> photoConfirm(
  BuildContext context,
  String title,
  String details,
  String action,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        scrollable: true,
        content: Text(details),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

Future<String?> reviewPhoto(
  BuildContext context,
  BodyAssessment record,
  BodyPhotoView view,
) async {
  final key = GlobalKey<FormState>();
  var text = record.trainerComment ?? '';
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: const Text('사진과 설명 공개'),
      content: Form(
        key: key,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${photoDate(photoDay(record.assessedAt))} · ${view.label}\n이 사진과 아래 설명을 회원 본인에게 공개합니다.',
            ),
            const SizedBox(height: 16),
            TextFormField(
              initialValue: text,
              maxLength: 500,
              minLines: 3,
              maxLines: 5,
              decoration: const InputDecoration(
                labelText: '회원에게 전할 설명',
                alignLabelWithHint: true,
                border: OutlineInputBorder(),
              ),
              validator: (value) =>
                  (value ?? '').trim().isEmpty ? '설명을 입력해 주세요.' : null,
              onChanged: (value) => text = value,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: () {
            if (key.currentState!.validate()) {
              Navigator.pop(context, text.trim());
            }
          },
          child: const Text('회원에게 공개'),
        ),
      ],
    ),
  );
}

class PhotoDraft {
  final DateTime date;
  final Uint8List jpegBytes;
  final bool guided;
  const PhotoDraft(this.date, this.jpegBytes, {this.guided = false});
}

class PhotoCapture extends StatefulWidget {
  const PhotoCapture({
    super.key,
    required this.view,
    this.canGuide,
    this.loadPrevious,
    this.previousDate,
  });
  final Future<Uint8List?> Function()? loadPrevious;
  final DateTime? previousDate;
  final BodyPhotoView view;
  final Future<bool> Function()? canGuide;
  @override
  State<PhotoCapture> createState() => _PhotoCaptureState();
}

class _PhotoCaptureState extends State<PhotoCapture> {
  DateTime day = photoDay(DateTime.now());
  Uint8List? bytes;
  String? error;
  bool busy = false;
  bool guided = false;
  bool align = true;
  String? advice;

  // 촬영을 취소하거나 교체하면 공용 이미지 캐시에도 미리보기를 남기지 않는다.
  void _discard() {
    final previous = bytes;
    if (previous != null) MemoryImage(previous).evict();
    bytes = null;
    advice = null;
    guided = false;
  }

  @override
  void dispose() {
    _discard();
    super.dispose();
  }

  Future<void> _guide() async {
    final check = widget.canGuide;
    if (check == null || busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      var accessLost = false;
      final shot = await Navigator.push<Uint8List>(
        context,
        MaterialPageRoute(
          builder: (_) => LiveGuide(
            view: widget.view,
            check: check,
            loadPrevious: align ? widget.loadPrevious : null,
            onAccessLost: () => accessLost = true,
          ),
        ),
      );
      if (!mounted) return;
      if (accessLost) {
        // 재촬영 중 동의가 철회되면 이전 미리보기로도 돌아가지 않는다.
        setState(_discard);
        Navigator.pop(context);
        return;
      }
      if (shot == null) return;
      setState(() {
        _discard();
        bytes = shot;
        guided = true;
        day = photoDay(DateTime.now());
      });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _pick(ImageSource source) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final file = await ImagePicker().pickImage(
        source: source,
        maxHeight: 1600,
        maxWidth: 1600,
        imageQuality: 86,
        requestFullMetadata: false,
      );
      if (file == null || !mounted) return;
      if (await file.length() > 12 * 1024 * 1024) throw const FormatException();
      final image = await jpeg(await file.readAsBytes());
      if (image.isEmpty || image.length > 5 * 1024 * 1024) {
        throw const FormatException();
      }
      final warning = await inspectJpeg(image);
      if (mounted) {
        setState(() {
          _discard();
          bytes = image;
          advice = warning;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          error = '사진을 열 수 없습니다. 작은 JPG 사진으로 다시 시도해 주세요.';
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final today = photoDay(DateTime.now());
    return Scaffold(
      appBar: AppBar(title: Text('${widget.view.label} 사진 등록')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (guided)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '자동 촬영 완료 · ${photoDate(day)}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    onPressed: busy ? null : () => setState(_discard),
                    icon: const Icon(Icons.delete_outline),
                    tooltip: '촬영한 사진 버리기',
                  ),
                ],
              )
            else ...[
              Text(
                '지난번과 같은 위치에서 촬영해 주세요',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(
                '발 위치와 카메라 거리·높이를 맞추고, 1배율로 수평을 유지해 주세요. '
                '휴대폰을 세로로 잡고 좌우 여백을 줄여 머리부터 발끝까지 한 사람만 담아 주세요.'
                '${widget.view == BodyPhotoView.side ? ' 측면은 매번 같은 쪽을 보고 서 주세요.' : ''}',
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.calendar_today_outlined),
                label: Text('촬영일  ${photoDate(day)}'),
                onPressed: busy
                    ? null
                    : () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: day,
                          firstDate: DateTime(2000),
                          lastDate: today,
                        );
                        if (picked != null && mounted) {
                          setState(() => day = picked);
                        }
                      },
              ),
            ],
            if (bytes != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Image.memory(
                  bytes!,
                  height: guided
                      ? (MediaQuery.sizeOf(context).height * .47).clamp(
                          250.0,
                          530.0,
                        )
                      : 300,
                  fit: BoxFit.contain,
                ),
              ),
            if (advice != null)
              Text(
                advice!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (busy) const LinearProgressIndicator(),
            if (guided) const Text('머리와 발끝, 촬영 방향을 확인해 주세요.\n아직 저장되지 않았어요.'),
            if (widget.canGuide != null) ...[
              if (widget.previousDate != null && widget.loadPrevious != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('지난 사진 구도에 맞추기'),
                  subtitle: Text(
                    '${photoDate(photoDay(widget.previousDate!))} · ${widget.view.label} 어깨와 발목 위치를 점선으로 표시해요.',
                  ),
                  value: align,
                  onChanged: busy
                      ? null
                      : (value) => setState(() => align = value),
                ),
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: busy ? null : _guide,
                icon: const Icon(Icons.center_focus_strong),
                label: Text(guided ? '자동으로 다시 촬영' : 'AI 자동 촬영'),
              ),
              const SizedBox(height: 8),
              if (bytes == null) ...[
                const Text('전신이 보이고 2초간 멈추면 한 장을 찍어요. 실시간 영상은 이 기기에서만 처리해요.'),
                const SizedBox(height: 12),
              ],
            ],
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: busy ? null : () => _pick(ImageSource.camera),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('촬영'),
                ),
                OutlinedButton.icon(
                  onPressed: busy ? null : () => _pick(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('사진 선택'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Text('저장 후 설명을 작성하고 공개하기 전까지는 담당 트레이너만 볼 수 있어요.'),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: busy || bytes == null
                  ? null
                  : () => Navigator.pop(
                      context,
                      PhotoDraft(day, bytes!, guided: guided),
                    ),
              child: const Text('비공개로 저장'),
            ),
          ],
        ),
      ),
    );
  }
}
