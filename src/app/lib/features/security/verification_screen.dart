import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr/qr.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/supabase_client.dart';
import '../auth/auth_providers.dart';
import 'account_security.dart';

/// 관리자 계정을 확인하는 동안 기존 화면과 인증 앱 등록 자료를 계정 간에 공유하지 않는다.
class VerificationScreen extends ConsumerWidget {
  const VerificationScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final check = ref.watch(accountCheckProvider);
    final account = check.asData?.value;
    final step = account?.step;
    final waiting = check.isLoading || step == AccessStep.ready;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('계정 보호'),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (waiting)
                    const Center(child: CircularProgressIndicator())
                  else if (step == AccessStep.enroll ||
                      step == AccessStep.challenge)
                    _Authenticator(key: ValueKey(account), account: account!)
                  else ...[
                    Text(
                      step == AccessStep.revoked
                          ? '이 기기에서 로그아웃되었습니다. 다시 로그인해 주세요.'
                          : '계정 상태를 확인할 수 없습니다. 연결을 확인해 주세요.',
                    ),
                    if (step != AccessStep.revoked)
                      OutlinedButton(
                        onPressed: () => ref.invalidate(accountCheckProvider),
                        child: const Text('다시 확인'),
                      ),
                  ],
                  if (!waiting)
                    TextButton(
                      onPressed: () async {
                        // 다른 기기의 인증 세션까지 끝내지 않고 이 기기에서만 계정을 정리한다.
                        try {
                          await ref
                              .read(supabaseClientProvider)
                              .auth
                              .signOut(scope: SignOutScope.local);
                        } catch (_) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('로그아웃 상태를 다시 확인해 주세요.'),
                              ),
                            );
                          }
                        }
                      },
                      child: Text(
                        step == AccessStep.revoked ? '로그인 화면으로' : '이 기기 로그아웃',
                      ),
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

class _Authenticator extends ConsumerStatefulWidget {
  const _Authenticator({super.key, required this.account});
  final AccountCheck account;
  @override
  ConsumerState<_Authenticator> createState() => _AuthenticatorState();
}

class _AuthenticatorState extends ConsumerState<_Authenticator> {
  final code = TextEditingController();
  AuthMFAEnrollResponse? enrollment;
  bool busy = false;
  String? error;
  bool get first => widget.account.step == AccessStep.enroll;
  @override
  void dispose() {
    code.dispose();
    enrollment = null;
    super.dispose();
  }

  Future<void> submit() async {
    if (busy) return;
    final registering = first && enrollment == null;
    if (!registering && code.text.length != 6) {
      setState(() => error = '숫자 6자리를 입력해 주세요.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    final repo = ref.read(securityRepositoryProvider);
    try {
      if (registering) {
        final result = await repo.startEnrollment();
        if (!mounted) return;
        if (result.totp == null) throw StateError('등록 상태 확인이 필요합니다.');
        setState(() => enrollment = result);
      } else {
        final number = code.text;
        code.clear();
        await repo.verify(number, enrollmentId: enrollment?.id);
        if (!mounted) return;
        ref.invalidate(currentRoleInfoProvider);
        ref.invalidate(accountCheckProvider);
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => error = registering
              ? '등록을 시작할 수 없습니다. 로그인 상태를 확인해 주세요.'
              : '새로 표시된 인증 번호를 확인하고 다시 시도해 주세요.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final totp = enrollment?.totp;
    final setup = first && totp == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(
          Icons.verified_user_outlined,
          size: 42,
          color: Theme.of(context).colorScheme.primary,
        ),
        const SizedBox(height: 18),
        Text(
          first ? '인증 앱 등록' : '관리자 2단계 인증',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 10),
        Text(
          first
              ? '인증 앱에서 계정 추가를 선택하고 아래 QR을 스캔하세요. 등록 키는 다른 사람에게 보내지 마세요.'
              : '인증 앱에서 Gyman 옆에 표시되는 6자리 번호를 입력해 주세요.',
        ),
        if (totp != null) ...[
          const SizedBox(height: 14),
          Center(
            child: Semantics(
              label: '인증 앱 등록용 QR 코드',
              child: CustomPaint(
                size: const Size.square(224),
                painter: _LocalQr(totp.uri),
              ),
            ),
          ),
          ExpansionTile(
            title: const Text('직접 입력할 등록 키 보기'),
            children: [
              SelectableText(
                totp.secret,
                style: const TextStyle(fontFamily: 'monospace'),
              ),
            ],
          ),
        ],
        const SizedBox(height: 18),
        if (!setup)
          TextField(
            controller: code,
            enabled: !busy,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6),
            ],
            autocorrect: false,
            enableSuggestions: false,
            obscureText: true,
            onSubmitted: (_) => submit(),
            decoration: const InputDecoration(labelText: '인증 번호 6자리'),
          ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        const SizedBox(height: 14),
        FilledButton(
          onPressed: busy ? null : submit,
          child: Text(
            busy
                ? '확인 중…'
                : setup
                ? '등록용 QR 표시'
                : '인증하기',
          ),
        ),
        const SizedBox(height: 12),
        const Text('인증 앱을 잃어버렸다면 운영자에게 본인 확인을 요청하세요.'),
      ],
    );
  }
}

// 등록 주소를 웹 서비스에 보내지 않고 인증 앱이 읽을 수 있는 여백을 포함해 직접 그린다.
class _LocalQr extends CustomPainter {
  _LocalQr(this.uri);
  final String uri;
  @override
  void paint(Canvas canvas, Size size) {
    final image = QrImage(
      QrCode.fromData(data: uri, errorCorrectLevel: QrErrorCorrectLevel.M),
    );
    final unit = size.shortestSide / (image.moduleCount + 8);
    final paint = Paint()..isAntiAlias = false;
    canvas.drawRect(Offset.zero & size, paint..color = Colors.white);
    paint.color = Colors.black;
    for (var row = 0; row < image.moduleCount; row++) {
      for (var col = 0; col < image.moduleCount; col++) {
        if (image.isDark(row, col)) {
          canvas.drawRect(
            Rect.fromLTWH(unit * (col + 4), unit * (row + 4), unit, unit),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_LocalQr oldDelegate) => uri != oldDelegate.uri;
}
