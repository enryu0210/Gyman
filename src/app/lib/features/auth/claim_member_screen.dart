/// 신규 회원과 직원은 초대를 확인한 뒤 역할에 맞는 화면으로 이동한다.
/// 활동이 중지된 트레이너는 새 초대 대신 상태 확인·문의·로그아웃을 제공한다.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../settings/settings_providers.dart';
import 'admin_invite_dialog.dart';
import 'auth_providers.dart';
import 'role_repository.dart';

class ClaimMemberScreen extends ConsumerStatefulWidget {
  const ClaimMemberScreen({super.key});

  @override
  ConsumerState<ClaimMemberScreen> createState() => _ClaimMemberScreenState();
}

class _ClaimMemberScreenState extends ConsumerState<ClaimMemberScreen> {
  final _codeCtrl = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // 소셜 가입자는 login_screen 의 동의 체크박스 흐름을 타지 않는다(버튼=동의 간주).
    // 세션이 생긴 뒤 첫 착지 화면인 여기서 동의 기록을 보장한다. recordConsent 는
    // upsert(멱등)라 이메일 가입자가 거쳐도 중복 무해하고, 실패해도 예외를 삼켜
    // 연결 흐름을 막지 않는다. (동의 자체는 가입 시점에 이미 게이트됨)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(settingsRepositoryProvider).recordConsent();
    });
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    super.dispose();
  }

  Future<void> _claim() async {
    final code = _codeCtrl.text.trim();
    if (code.isEmpty) {
      setState(() => _error = '초대 코드를 입력해 주세요.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (RoleRepository.isStaffCode(code)) {
        await acceptStaffCode(context, ref, code);
        return;
      }
      final memberId = await ref
          .read(roleRepositoryProvider)
          .claimMemberProfile(code);
      if (memberId == null) {
        if (!mounted) return;
        setState(() => _error = '코드가 올바르지 않거나 이미 사용된 코드입니다.');
        return;
      }
      // 연결 성공 → 역할 재판정 → 라우터가 /member/home 으로 redirect.
      if (!mounted) return;
      ref.invalidate(currentRoleInfoProvider);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('계정이 연결되었습니다.')));
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '연결 중 오류가 발생했습니다. 잠시 후 다시 시도해 주세요.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final paused =
        ref.watch(currentRoleInfoProvider).value?.isTrainerPaused == true;

    return Scaffold(
      appBar: AppBar(
        title: Text(paused ? '계정 상태' : '계정 연결'),
        actions: [
          // 미연결 상태에서도 설정(문의·약관·탈퇴·로그아웃)에 닿게 — U1.
          IconButton(
            tooltip: '설정',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => context.push('/settings'),
          ),
        ],
      ),
      body: paused
          ? Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.pause_circle_outline, size: 48),
                    const SizedBox(height: 16),
                    Text(
                      '트레이너 활동이 중지되었습니다',
                      style: Theme.of(context).textTheme.titleLarge,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      '센터 관리자에게 활동 재개를 요청해 주세요.\n재개 후 아래 버튼을 누르면 다시 접속할 수 있습니다.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: () => ref.invalidate(currentRoleInfoProvider),
                      icon: const Icon(Icons.refresh),
                      label: const Text('상태 다시 확인'),
                    ),
                  ],
                ),
              ),
            )
          : SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 32,
                    vertical: 24,
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Icon(Icons.link, size: 56, color: colors.primary),
                        const SizedBox(height: 16),
                        Text(
                          '초대 코드 입력',
                          style: Theme.of(context).textTheme.headlineSmall,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '회원·트레이너·센터 관리자 초대 코드를 입력해 주세요.',
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: colors.onSurfaceVariant),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 24),
                        TextField(
                          controller: _codeCtrl,
                          enabled: !_busy,
                          autocorrect: false,
                          textCapitalization: TextCapitalization.characters,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _claim(),
                          decoration: const InputDecoration(
                            labelText: '초대 코드',
                            hintText: '회원 코드 또는 TRN- / ADM- 코드',
                            border: OutlineInputBorder(),
                            prefixIcon: Icon(Icons.vpn_key_outlined),
                          ),
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: 8),
                          Text(_error!, style: TextStyle(color: colors.error)),
                        ],
                        const SizedBox(height: 20),
                        FilledButton(
                          onPressed: _busy ? null : _claim,
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                          ),
                          child: _busy
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Text('연결하기'),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          '코드가 없다면 초대를 보낸 담당자에게 문의해 주세요.',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.onSurfaceVariant),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}
