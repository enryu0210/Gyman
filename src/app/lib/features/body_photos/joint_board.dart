import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../domain/posture_metrics.dart';
import 'pose_lines.dart';

// 한 손가락은 점 또는 사진을 옮기고, 두 손가락은 초점을 유지한 채 확대한다.
class JointBoard extends StatefulWidget {
  const JointBoard({
    super.key,
    required this.jpeg,
    required this.pose,
    required this.active,
    required this.onPlace,
    required this.onSelect,
  });
  final Uint8List jpeg;
  final PoseSnapshot pose;
  final PoseLandmarkType active;
  final void Function(PoseLandmarkType, double, double) onPlace;
  final ValueChanged<PoseLandmarkType> onSelect;
  @override
  State<JointBoard> createState() => _JointBoardState();
}

class _JointBoardState extends State<JointBoard> {
  double _zoom = 1, _startZoom = 1;
  Offset _pan = Offset.zero, _start = Offset.zero;
  Rect _startArea = Rect.zero;
  PoseLandmarkType? _moving;
  PoseKeypoint? _preview;
  bool _pinching = false;
  final _pointers = <int>{};
  Offset? _down;

  // 드래그로 인정되는 시점에는 손가락이 이미 점을 벗어날 수 있다.
  // 최초 누른 좌표에서 잡을 점을 고르고, 두 손가락 확대 중에는 선택을 해제한다.
  void _trackStart(PointerDownEvent event) {
    _pointers.add(event.pointer);
    _down = _pointers.length == 1 ? event.localPosition : null;
  }

  Rect _area(Size size, double zoom, Offset pan) {
    final source = Size(
      widget.pose.imageWidth.toDouble(),
      widget.pose.imageHeight.toDouble(),
    );
    final fit = applyBoxFit(BoxFit.contain, source, size).destination * zoom;
    // 사진 바깥으로 완전히 밀려나지 않게 하며 회전 시에도 새 화면 기준으로 맞춘다.
    final dx = ((fit.width - size.width) / 2).clamp(0.0, double.infinity);
    final dy = ((fit.height - size.height) / 2).clamp(0.0, double.infinity);
    return Rect.fromCenter(
      center:
          size.center(Offset.zero) +
          Offset(pan.dx.clamp(-dx, dx), pan.dy.clamp(-dy, dy)),
      width: fit.width,
      height: fit.height,
    );
  }

  PoseLandmarkType? _near(Offset touch, Rect area) {
    PoseLandmarkType? nearest;
    double distance = 24;
    for (final entry in widget.pose.points.entries) {
      final d = (PoseLines.position(entry.value, area) - touch).distance;
      if (d < distance) {
        nearest = entry.key;
        distance = d;
      }
    }
    return nearest;
  }

  void _zoomAt(Size size, Rect from, Offset anchor, Offset focus, double next) {
    setState(() {
      _zoom = next.clamp(1.0, 6.0);
      final scale = _area(size, _zoom, Offset.zero).width / from.width;
      final pan =
          focus + (from.center - anchor) * scale - size.center(Offset.zero);
      _pan = _area(size, _zoom, pan).center - size.center(Offset.zero);
    });
  }

  void _begin(ScaleStartDetails event, Rect area) {
    _startArea = area;
    _startZoom = _zoom;
    _pinching = event.pointerCount > 1;
    _start = _pinching ? event.localFocalPoint : _down ?? event.localFocalPoint;
    _moving = _pinching || _down == null ? null : _near(_start, area);
    if (_moving != null) widget.onSelect(_moving!);
  }

  void _update(ScaleUpdateDetails event, Size size) {
    if (event.pointerCount > 1) _pinching = true;
    if (_pinching || _moving == null) {
      _preview = null;
      _moving = null;
      _zoomAt(
        size,
        _startArea,
        _start,
        event.localFocalPoint,
        _startZoom * event.scale,
      );
      return;
    }
    final point = widget.pose[_moving!]!;
    final delta = event.localFocalPoint - _start;
    setState(
      () => _preview = PoseKeypoint(
        x: (point.x + delta.dx / _startArea.width).clamp(0.0, 1.0),
        y: (point.y + delta.dy / _startArea.height).clamp(0.0, 1.0),
      ),
    );
  }

  void _end(ScaleEndDetails event) {
    final point = _preview;
    // 연속 이동 중에는 화면만 갱신하고 손을 뗄 때 한 번만 실행 취소 목록에 넣는다.
    if (point != null && _moving != null) {
      widget.onPlace(_moving!, point.x, point.y);
    }
    setState(() {
      _preview = null;
      _moving = null;
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final size = box.biggest;
      final area = _area(size, _zoom, _pan);
      final render = _preview == null || _moving == null
          ? widget.pose
          : PoseSnapshot(
              imageWidth: widget.pose.imageWidth,
              imageHeight: widget.pose.imageHeight,
              points: {...widget.pose.points, _moving!: _preview!},
            );
      void zoom(double factor) {
        final current = widget.pose[widget.active];
        final focus = current == null
            ? area.center
            : PoseLines.position(current, area);
        _zoomAt(size, area, focus, size.center(Offset.zero), _zoom * factor);
      }

      return ColoredBox(
        color: const Color(0xFF16191D),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Semantics(
              container: true,
              label: '관절 표시 사진',
              image: true,
              child: Listener(
                onPointerDown: _trackStart,
                onPointerUp: (event) => _pointers.remove(event.pointer),
                onPointerCancel: (event) => _pointers.remove(event.pointer),
                child: GestureDetector(
                  // 웹에서 사진이 버튼으로 해석되면 탭 위치가 중앙으로 바뀐다.
                  // 사진은 원래 좌표를 받고, 키보드 조작은 별도의 방향 버튼으로 제공한다.
                  excludeFromSemantics: true,
                  behavior: HitTestBehavior.opaque,
                  dragStartBehavior: DragStartBehavior.down,
                  onTapUp: (event) {
                    final point = event.localPosition;
                    if (!area.contains(point)) return;
                    widget.onPlace(
                      widget.active,
                      (point.dx - area.left) / area.width,
                      (point.dy - area.top) / area.height,
                    );
                  },
                  onScaleStart: (event) => _begin(event, area),
                  onScaleUpdate: (event) => _update(event, size),
                  onScaleEnd: _end,
                  child: ClipRect(
                    child: CustomPaint(
                      foregroundPainter: PoseLines(
                        render,
                        rect: area,
                        active: widget.active,
                      ),
                      child: Stack(
                        children: [
                          Positioned.fromRect(
                            rect: area,
                            child: Image.memory(
                              widget.jpeg,
                              fit: BoxFit.fill,
                              excludeFromSemantics: true,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              right: 6,
              top: 6,
              child: Material(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(22),
                child: Column(
                  children: [
                    IconButton(
                      tooltip: '사진 확대',
                      color: Colors.white,
                      icon: const Icon(Icons.add),
                      onPressed: () => zoom(1.6),
                    ),
                    Text(
                      '${_zoom.toStringAsFixed(1)}×',
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                    IconButton(
                      tooltip: '사진 축소',
                      color: Colors.white,
                      icon: const Icon(Icons.remove),
                      onPressed: () => zoom(1 / 1.6),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}
