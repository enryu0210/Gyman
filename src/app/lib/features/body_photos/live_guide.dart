import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../domain/models/body_assessment.dart';
import '../../domain/photo_quality.dart';
import 'live_source_stub.dart'
    if (dart.library.js_interop) 'live_source_web.dart';

class LiveGuide extends StatefulWidget {
  const LiveGuide({
    super.key,
    required this.view,
    required this.check,
    required this.onAccessLost,
    this.loadPrevious,
  });
  final Future<Uint8List?> Function()? loadPrevious;
  final BodyPhotoView view;
  final Future<bool> Function() check;
  final VoidCallback onAccessLost;

  @override
  State<LiveGuide> createState() => _LiveGuideState();
}

class _LiveGuideState extends State<LiveGuide> {
  final _camera = LiveSource();
  Timer? _timer;
  bool _closed = false;
  String _stage = 'checking';
  int _elapsed = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _verify();
  }

  void _stop() {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    _camera.cancel();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  void _fail(String text) {
    if (_closed) return;
    _stop();
    setState(() => _error = text);
  }

  // 동의 확인이 지연되거나 실패한 경우에도 카메라를 계속 켜 두지 않는다.
  Future<bool> _verify({bool finalCheck = false}) async {
    try {
      final allowed = await widget.check().timeout(const Duration(seconds: 4));
      if (_closed) return false;
      if (allowed) {
        if (_stage == 'checking') setState(() => _stage = 'permission');
        if (!finalCheck && _stage != 'review') {
          _timer = Timer(const Duration(seconds: 4), _verify);
        }
        return true;
      }
    } catch (_) {
      // 통신 오류도 동의가 확인되지 않은 것으로 취급한다.
    }
    if (!_closed) widget.onAccessLost();
    _fail('촬영 권한을 확인할 수 없어요. 회원 동의와 연결 상태를 확인해 주세요.');
    return false;
  }

  void _update(String stage, int elapsed) {
    if (_closed) return;
    if (stage == 'referenceInvalid') {
      _fail('지난 사진의 전신 구도를 확인할 수 없어요. 구도 맞추기를 꺼 주세요.');
      return;
    }
    if (stage == 'denied' || stage == 'unavailable' || stage == 'interrupted') {
      _fail(switch (stage) {
        'denied' => '카메라 권한이 필요해요. 브라우저 설정에서 카메라를 허용해 주세요.',
        'interrupted' => '화면을 벗어났거나 카메라가 멈춰 촬영을 중단했어요.',
        _ => '카메라를 열 수 없어요. 다른 앱에서 사용 중인지 확인해 주세요.',
      });
      return;
    }
    if (stage == _stage && _elapsed == elapsed) return;
    setState(() {
      _stage = stage;
      _elapsed = elapsed;
    });
  }

  Future<void> _start(Object host) async {
    // 웹 뷰가 붙기 전에 화면을 닫은 경우 카메라를 요청하지 않는다.
    await WidgetsBinding.instance.endOfFrame;
    if (_closed) return;
    try {
      Uint8List? previous;
      if (widget.loadPrevious != null) {
        _update('reference', 0);
        previous = await widget.loadPrevious!().timeout(
          const Duration(seconds: 8),
        );
        if (_closed || !mounted) return;
        if (previous == null) {
          _fail('지난 사진을 확인할 수 없어요. 권한을 확인하거나 구도 맞추기를 꺼 주세요.');
          return;
        }
        _update('permission', 0);
      }
      final bytes = await _camera.capture(
        host,
        widget.view.code,
        _update,
        previous,
      );
      if (_closed || !mounted) return;
      if (bytes.isEmpty || bytes.length > 5 * 1024 * 1024) {
        throw const FormatException();
      }
      _timer?.cancel();
      _update('review', 2000);
      if (!await _verify(finalCheck: true) || !mounted || _closed) return;
      _stop();
      Navigator.pop(context, bytes);
    } catch (_) {
      _fail(
        _stage == 'reference'
            ? '지난 사진을 불러오지 못했어요. 다시 시도하거나 구도 맞추기를 꺼 주세요.'
            : '자동 촬영을 시작할 수 없어요. 다시 시도하거나 일반 촬영을 이용해 주세요.',
      );
    }
  }

  String get _message =>
      qualityAdvice(_stage) ??
      switch (_stage) {
        'reference' => '지난 사진 확인 중',
        'nearer' => '지난번보다 작게 보여요. 카메라를 가까이 옮겨 주세요.',
        'farther' => '지난번보다 크게 보여요. 카메라를 뒤로 옮겨 주세요.',
        'up' => '화면 속 몸을 조금 위로 맞춰 주세요.',
        'down' => '화면 속 몸을 조금 아래로 맞춰 주세요.',
        'left' => '화면 속 몸을 왼쪽 점선으로 맞춰 주세요.',
        'right' => '화면 속 몸을 오른쪽 점선으로 맞춰 주세요.',
        'checking' => '촬영 동의 확인 중',
        'permission' => '카메라 연결 중',
        'loading' => '전신 인식 준비 중',
        'multiple' => '한 사람만 화면에 담아 주세요',
        'margin' => '머리와 발끝에 여백을 주세요',
        'center' => '화면 가운데에 서 주세요',
        'closer' => '조금 더 가까이 와 주세요',
        'stand' => '몸을 펴고 서 주세요',
        'direction' => '${widget.view.label}으로 서 주세요',
        'moving' => '움직임 감지 · 잠시 멈춰 주세요',
        'steady' => '자동 촬영까지 ${((2000 - _elapsed) / 1000).toStringAsFixed(1)}초',
        'review' => '사진 확인 중',
        _ => '전신이 보이도록 맞춰 주세요',
      };

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xffceff00);
    final ready = _stage == 'steady' || _stage == 'review';
    final panel = Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _message,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: ready ? accent : Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 19,
            ),
          ),
          const SizedBox(height: 12),
          LinearProgressIndicator(
            value: _elapsed / 2000,
            color: accent,
            backgroundColor: Colors.white24,
            minHeight: 6,
            borderRadius: BorderRadius.circular(4),
          ),
          const SizedBox(height: 10),
          const Text(
            '2초간 멈추면 한 장을 찍어요.\n실시간 영상은 저장하지 않아요.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white70),
          ),
        ],
      ),
    );
    return PopScope<Uint8List>(
      onPopInvokedWithResult: (popped, _) {
        if (popped) _stop();
      },
      child: Scaffold(
        backgroundColor: const Color(0xff101316),
        appBar: AppBar(
          backgroundColor: const Color(0xff101316),
          foregroundColor: Colors.white,
          title: Text(
            '${widget.view.label} 자동 촬영',
            style: const TextStyle(color: Colors.white),
          ),
          actions: [
            if (ready || _stage == 'moving')
              const Padding(
                padding: EdgeInsets.only(right: 16),
                child: Row(
                  children: [
                    Icon(
                      Icons.accessibility_new_rounded,
                      color: accent,
                      size: 18,
                    ),
                    SizedBox(width: 4),
                    Text(
                      '전신 인식',
                      style: TextStyle(
                        color: accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
          ],
          leading: IconButton(
            icon: const Icon(Icons.close),
            tooltip: '자동 촬영 중단',
            onPressed: () => Navigator.pop(context),
          ),
        ),
        body: SafeArea(
          child: _error != null
              ? Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      children: [
                        const Icon(
                          Icons.no_photography_outlined,
                          size: 44,
                          color: Colors.white70,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white),
                        ),
                        const SizedBox(height: 24),
                        FilledButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('사진 등록으로 돌아가기'),
                        ),
                      ],
                    ),
                  ),
                )
              : LayoutBuilder(
                  builder: (context, size) {
                    final wide = size.maxWidth > size.maxHeight;
                    return Flex(
                      direction: wide ? Axis.horizontal : Axis.vertical,
                      children: [
                        Expanded(
                          child: _stage == 'checking'
                              ? const Center(child: CircularProgressIndicator())
                              : HtmlElementView.fromTagName(
                                  tagName: 'div',
                                  onElementCreated: _start,
                                ),
                        ),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: wide ? size.maxWidth * .4 : size.maxWidth,
                            maxHeight: wide
                                ? size.maxHeight
                                : size.maxHeight * .4,
                          ),
                          child: SingleChildScrollView(child: panel),
                        ),
                      ],
                    );
                  },
                ),
        ),
      ),
    );
  }
}
