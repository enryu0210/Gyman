import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'scene_source.dart';

// 원본 주소, 회원 식별자와 로그인 토큰은 별도 분석 창으로 보내지 않는다.
class WorkoutButton extends StatelessWidget {
  const WorkoutButton({super.key, this.enabled = true});
  final bool enabled;

  Future<void> _open(BuildContext context) async {
    try {
      if (await launchUrl(setReviewUri, webOnlyWindowName: '_blank')) return;
    } catch (_) {
      // 새 창을 허용하지 않는 환경에서도 기존 기록 화면을 계속 쓸 수 있다.
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('새 탭을 열 수 없어요. 브라우저 설정을 확인해 주세요.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!hasPoseAnalysis) return const SizedBox.shrink();
    return TextButton.icon(
      onPressed: enabled ? () => _open(context) : null,
      icon: const Icon(Icons.video_library_outlined),
      label: const Text('세트 분석'),
    );
  }
}
