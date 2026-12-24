import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import 'account_security.dart';

String _when(DateTime value) => DateFormat('MM.dd HH:mm').format(value);

// 설정 화면을 열기 전에도 각 역할의 첫 화면에서 미확인 경보를 알아볼 수 있게 한다.
class SecuritySettingsIcon extends ConsumerWidget {
  const SecuritySettingsIcon(this.icon, {super.key});
  final IconData icon;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final alerts = ref.watch(securityNoticesProvider);
    final unread =
        alerts.asData?.value.any((notice) => !notice.reviewed) ?? false;
    return Badge(
      isLabelVisible: unread,
      child: Icon(icon, semanticLabel: unread ? '미확인 보안 알림 있음' : null),
    );
  }
}

class AccountSecurityTile extends ConsumerWidget {
  const AccountSecurityTile({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final alerts = ref.watch(securityNoticesProvider);
    final count = alerts.asData?.value.where((e) => !e.reviewed).length ?? 0;
    return ListTile(
      leading: Badge(
        isLabelVisible: count > 0,
        label: Text('$count'),
        child: const Icon(Icons.security_outlined),
      ),
      title: const Text('로그인 기기 및 보안 알림'),
      subtitle: Text(count > 0 ? '확인이 필요한 알림 $count건' : '다른 기기 로그아웃과 이상 활동 확인'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => context.push('/account-security'),
    );
  }
}

class SecurityScreen extends ConsumerStatefulWidget {
  const SecurityScreen({super.key});
  @override
  ConsumerState<SecurityScreen> createState() => _SecurityScreenState();
}

class _SecurityScreenState extends ConsumerState<SecurityScreen> {
  bool busy = false;

  Future<void> refresh() async {
    ref.invalidate(deviceListProvider);
    ref.invalidate(securityNoticesProvider);
    try {
      await Future.wait<Object>([
        ref.read(deviceListProvider.future),
        ref.read(securityNoticesProvider.future),
      ]);
    } catch (_) {
      // 각 목록에서 실패와 빈 내역을 구분해 표시한다.
    }
  }

  void notify(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> closeDevice(LoginDevice device) async {
    if (busy || device.current) return;
    final repository = ref.read(securityRepositoryProvider);
    final account = ref.read(accountCheckProvider).asData?.value;
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('다른 기기에서 로그아웃할까요?'),
        content: Text(
          '${device.title}\n${_when(device.started)}에 시작된 로그인을 종료합니다. 이 기기는 계속 사용할 수 있습니다.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('로그아웃'),
          ),
        ],
      ),
    );
    if (yes != true ||
        !mounted ||
        account != ref.read(accountCheckProvider).asData?.value) {
      return;
    }
    setState(() => busy = true);
    try {
      final ended = await repository.endSession(device.id);
      if (!mounted) return;
      notify(ended ? '선택한 기기에서 로그아웃했습니다.' : '이미 종료된 로그인입니다.');
      await refresh();
    } catch (_) {
      notify('로그인 상태를 다시 확인해 주세요.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> review(SecurityNotice notice) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await ref.read(securityRepositoryProvider).markReviewed(notice.id);
      if (mounted) ref.invalidate(securityNoticesProvider);
    } catch (_) {
      notify('확인 상태를 저장하지 못했습니다.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.titleMedium;
    final notices = ref.watch(securityNoticesProvider);
    final devices = ref.watch(deviceListProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('계정 보안'),
        actions: [
          IconButton(
            onPressed: busy ? null : refresh,
            icon: const Icon(Icons.refresh),
            tooltip: '새로고침',
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            Text('로그인 기기', style: style),
            const Text('한 기기에 여러 로그인이 표시될 수 있습니다. 모르는 로그인을 종료하고 비밀번호를 변경하세요.'),
            devices.when(
              loading: () => const LinearProgressIndicator(),
              error: (_, _) => const Text('기기 목록을 불러올 수 없습니다. 다시 확인해 주세요.'),
              data: (list) => Column(
                children: [
                  for (final device in list)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        device.current
                            ? Icons.verified_user_outlined
                            : Icons.devices_outlined,
                      ),
                      title: Text(device.title),
                      subtitle: Text(
                        '로그인 ${_when(device.started)}\n최근 갱신 ${_when(device.recent)}${device.verified ? ' · 2단계 인증' : ''}',
                      ),
                      trailing: device.current
                          ? const Text('이 기기')
                          : TextButton(
                              onPressed: busy
                                  ? null
                                  : () => closeDevice(device),
                              child: const Text('종료'),
                            ),
                    ),
                ],
              ),
            ),
            const Divider(height: 36),
            Text('보안 알림', style: style),
            const Text(
              '최근 30일 동안의 알림 중 미확인 건을 먼저 표시합니다. 업무 기록과 대조한 뒤 확인해 주세요.',
            ),
            const SizedBox(height: 10),
            notices.when(
              loading: () => const LinearProgressIndicator(),
              error: (_, _) => const Text('알림을 불러올 수 없습니다. 다시 확인해 주세요.'),
              data: (list) => list.isEmpty
                  ? const Text('현재 보안 알림이 없습니다.')
                  : Column(
                      children: [
                        for (final item in list)
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text(_message(item), style: style),
                                  const SizedBox(height: 6),
                                  Text(
                                    '${_when(item.created)} · ${item.own ? '내 계정' : '계정 ${item.reference}'}',
                                  ),
                                  if (item.reviewed)
                                    const Text('확인 완료')
                                  else
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: TextButton(
                                        onPressed: busy
                                            ? null
                                            : () => review(item),
                                        child: const Text('확인했어요'),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  // 실제 저장 완료 여부를 확인할 수 없으므로 보고서와 파일은 요청 횟수로 표현한다.
  String _message(SecurityNotice item) => switch (item.kind) {
    'new_device' => '평소와 다른 기기 또는 네트워크에서 로그인',
    'rapid_login' => '10분 동안 로그인 ${item.quantity}회',
    'bulk_read' => '5분 동안 회원 ${item.quantity}명 조회',
    'many_files' => '5분 동안 사진·영상 링크 ${item.quantity}회 요청',
    'many_reports' => '5분 동안 보고서 내보내기 ${item.quantity}회 요청',
    _ => '보안 확인 필요',
  };
}
