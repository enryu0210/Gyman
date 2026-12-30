import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/supabase/supabase_client.dart';
import '../auth/auth_providers.dart';
import '../member/attendance/member_attendance_providers.dart';
import '../self_log/self_log_providers.dart';
import 'scene_source.dart';

class WorkoutButton extends ConsumerStatefulWidget {
  const WorkoutButton({super.key, this.enabled = true, this.personal = false});
  final bool enabled, personal;
  @override
  ConsumerState<WorkoutButton> createState() => _WorkoutButtonState();
}

class _WorkoutButtonState extends ConsumerState<WorkoutButton> {
  final _links = <String>[];

  @override
  void dispose() {
    for (final key in _links) {
      unbindWorkout(key);
    }
    super.dispose();
  }

  Future<bool> _save(String text, String owner) async {
    if (!mounted || !widget.personal) return false;
    final client = ref.read(supabaseClientProvider);
    // 장시간 운동하는 동안 로그아웃하거나 계정이 바뀌면 전송하지 않는다.
    if (client.auth.currentUser?.id != owner) return false;
    try {
      final data = jsonDecode(text) as Map<String, dynamic>;
      await client.rpc(
        'save_workout_sets',
        params: {
          'p_account': owner,
          'p_id': data['id'],
          'p_date': data['date'],
          'p_sets': data['sets'],
        },
      );
      if (mounted) {
        ref.invalidate(mySelfLogsProvider);
        ref.invalidate(attendanceDataProvider);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _open() async {
    try {
      var uri = setReviewUri;
      if (widget.personal && ref.read(isSupabaseReadyProvider)) {
        final owner = ref.read(supabaseClientProvider).auth.currentUser?.id;
        if (owner != null) {
          final key = bindWorkout((text) => _save(text, owner));
          if (key.isNotEmpty) {
            _links.add(key);
            uri = uri.replace(fragment: key);
          }
        }
      }
      if (await launchUrl(uri, webOnlyWindowName: '_blank')) return;
    } catch (_) {
      // 새 창을 허용하지 않는 환경에서도 기존 기록 화면을 계속 쓸 수 있다.
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('새 탭을 열 수 없어요. 브라우저 설정을 확인해 주세요.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!hasPoseAnalysis) return const SizedBox.shrink();
    return TextButton.icon(
      onPressed: widget.enabled ? _open : null,
      icon: const Icon(Icons.video_library_outlined),
      label: const Text('세트 분석'),
    );
  }
}
