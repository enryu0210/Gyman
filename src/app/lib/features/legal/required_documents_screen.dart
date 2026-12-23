import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/config/app_info.dart';
import '../auth/auth_providers.dart';
import 'required_documents.dart';

class RequiredDocumentsScreen extends ConsumerStatefulWidget {
  const RequiredDocumentsScreen({super.key, required this.userId});
  final String userId;
  @override
  ConsumerState<RequiredDocumentsScreen> createState() => _DocumentsState();
}

class _DocumentsState extends ConsumerState<RequiredDocumentsScreen> {
  bool terms = false, privacy = false, busy = false;
  String? error;
  Future<void> _submit({bool logout = false}) async {
    if (busy || (!logout && !(terms && privacy))) return;
    if (widget.userId != ref.read(authStateProvider).asData?.value?.id) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (logout) {
        await ref.read(authRepositoryProvider).signOut();
      } else {
        await ref.read(documentsRepositoryProvider).accept(widget.userId);
        // 응답만 믿고 홈으로 이동하지 않고 서버에 저장된 두 버전을 확인한다.
        if (mounted) {
          // 동의 전에 서버가 막았던 역할 조회를 새로 수행해야 초대 화면에 잘못 머물지 않는다.
          ref.invalidate(currentRoleInfoProvider);
          ref.invalidate(requiredDocumentsProvider);
        }
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => error = logout
              ? '로그아웃에 실패했습니다. 다시 시도해 주세요.'
              : '저장하지 못했습니다. 계정과 연결 상태를 확인하고 다시 시도해 주세요.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(authStateProvider);
    if (account.asData?.value?.id != widget.userId) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final result = ref.watch(requiredDocumentsProvider);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '필수 문서를 확인해 주세요',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 16),
                  if (result.isLoading || result.asData?.value == true)
                    const LinearProgressIndicator()
                  else if (result.hasError) ...[
                    const Text('동의 내역을 불러오지 못했습니다.'),
                    OutlinedButton(
                      onPressed: () =>
                          ref.invalidate(requiredDocumentsProvider),
                      child: const Text('다시 확인'),
                    ),
                  ] else ...[
                    const Text(
                      '웹 제공 시 접속 정보 처리와 회원 탈퇴 시 채팅 사진 삭제 기준을 추가했습니다. 다른 대화에 쓰인 트레이너 사진은 그 대화가 끝날 때까지 유지합니다.',
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      '계속하려면 두 문서를 읽고 동의해 주세요. 기존 건강정보와 AI 사용 선택은 바뀌지 않습니다.',
                    ),
                    const SizedBox(height: 16),
                    for (final isTerms in [true, false])
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        title: Text(isTerms ? '이용약관 동의' : '개인정보 처리방침 동의'),
                        subtitle: Text(
                          isTerms ? kTermsVersion : kPrivacyVersion,
                        ),
                        value: isTerms ? terms : privacy,
                        onChanged: busy
                            ? null
                            : (v) => setState(() {
                                if (isTerms) {
                                  terms = v == true;
                                } else {
                                  privacy = v == true;
                                }
                              }),
                        secondary: TextButton(
                          onPressed: () => context.push(
                            isTerms ? '/legal/terms' : '/legal/privacy',
                          ),
                          child: const Text('보기'),
                        ),
                      ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: busy || !terms || !privacy
                          ? null
                          : () => _submit(),
                      child: const Text('동의하고 계속하기'),
                    ),
                  ],
                  if (error != null)
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  TextButton(
                    onPressed: busy ? null : () => _submit(logout: true),
                    child: const Text('동의하지 않고 로그아웃'),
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
