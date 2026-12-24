/// 로그인 화면.
///
/// **현재 (Phase 1.1) 범위:**
///   - 이메일/비밀번호 입력 → Supabase Auth 로그인
///   - 로딩 인디케이터 + 에러 메시지 표시
///   - Supabase 미설정 시 안내 카드 (개발 초기 진입점)
///
/// 회원과 직원의 초대 코드를 구분해 가입을 진행한다.
///
/// 참고: docs/wireframes/01_auth.md (와이어프레임).
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show OAuthProvider;
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/env.dart';
import '../../core/theme/app_theme.dart';
import '../legal/legal_content.dart';
import 'admin_invite_dialog.dart';
import 'auth_providers.dart';
import 'role_repository.dart';
import 'auth_repository.dart';
import 'password_reset_request_dialog.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();

  /// 회원·트레이너·센터 관리자 초대 코드.
  final _codeCtrl = TextEditingController();
  bool _obscurePassword = true;

  /// false=로그인, true=초대 코드로 회원가입.
  bool _isSignUp = false;

  /// 회원가입 시 필수 동의 — 둘 다 체크해야 가입 버튼 활성화(Phase 3.5).
  bool _agreeTerms = false;
  bool _agreePrivacy = false;

  /// 민감정보(건강정보) 처리 **선택** 동의 — 0041 / 처리방침 제3항.
  ///
  /// 부상 이력·인바디·체형 사진은 건강정보라 법적으로 **별도 동의**가 필요하다.
  /// 필수 2종과 달리 체크하지 않아도 가입되며, 가입 버튼 활성화 조건에도 넣지
  /// 않는다 — 넣으면 "선택"이라고 써놓고 강제하는 셈이 된다.
  bool _agreeSensitive = false;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    // 폼 검증 — 비어있거나 형식 잘못이면 즉시 종료
    if (!(_formKey.currentState?.validate() ?? false)) return;

    // 키보드 닫기 — 모바일에서 에러 메시지 가리는 것 방지
    FocusScope.of(context).unfocus();

    if (_isSignUp && (!_agreeTerms || !_agreePrivacy)) return;
    final controller = ref.read(signInControllerProvider.notifier);
    if (_isSignUp) {
      // 확인 창에는 서버에 보낸 코드와 같은 역할을 표시한다.
      final inviteCode = _codeCtrl.text;
      final completed = await controller.signUp(
        email: _emailCtrl.text,
        password: _passwordCtrl.text,
        inviteCode: inviteCode,
        sensitiveAgreed: _agreeSensitive,
        confirmStaff: (center) async =>
            mounted &&
            await confirmStaffInvite(
              context,
              center,
              trainer: RoleRepository.isTrainerCode(inviteCode),
            ),
      );
      if (!completed) return;
    } else {
      await controller.signIn(
        email: _emailCtrl.text,
        password: _passwordCtrl.text,
      );
    }

    // 로그인 성공 시 라우터 redirect가 자동으로 홈/연결 화면으로 보냄.
    // 회원가입은 이메일 인증 설정에 따라 안내가 필요해 별도 처리.
    if (!mounted) return;
    final state = ref.read(signInControllerProvider);
    if (_isSignUp && !state.hasError) {
      // 인증 메일 발송(설정 ON) 또는 즉시 로그인(설정 OFF) 모두 대응되는 안내.
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              '이메일 인증이 필요하면 같은 브라우저에서 메일의 링크를 열고 초대 코드를 다시 입력해 주세요.',
            ),
          ),
        );
    }
    // 실패 시 ref.listen에서 SnackBar 표시.
  }

  /// 소셜 로그인 시작 (카카오/구글).
  ///
  /// 성공 = "브라우저 오픈"이지 로그인 완료가 아니다. 인증 후 딥링크로 복귀하면
  /// authStateProvider 스트림이 세션을 받아 라우터가 자동 분기한다(신규 사용자는
  /// /member/claim 으로). 버튼 탭 = 약관·개인정보 동의 간주(하단 카피 명시),
  /// 계정 연결 시 필수 동의를 기록한다. 실패는 ref.listen 의 SnackBar.
  Future<void> _social(OAuthProvider provider) async {
    FocusScope.of(context).unfocus();
    await ref
        .read(signInControllerProvider.notifier)
        .signInWithProvider(provider);
  }

  /// 비밀번호 재설정 — 이메일 입력 다이얼로그 → 메일 발송 안내.
  Future<void> _forgotPassword() async {
    FocusScope.of(context).unfocus();
    final sent = await showPasswordResetRequestDialog(context);
    if (sent != true || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('재설정 메일을 확인하고 같은 브라우저에서 링크를 열어 주세요.')),
      );
  }

  @override
  Widget build(BuildContext context) {
    final isReady = ref.watch(isSupabaseReadyProvider);
    final signInState = ref.watch(signInControllerProvider);

    // 로그인 실패 시 SnackBar로 메시지 표시 (state.hasError 감지)
    ref.listen(signInControllerProvider, (previous, next) {
      if (next.hasError && !next.isLoading) {
        final err = next.error;
        final msg = err is AuthFailure ? err.message : '알 수 없는 오류가 발생했습니다.';
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(msg)));
      }
    });

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Header(),
                  if (Env.embeddedConfig) ...[
                    const SizedBox(height: 16),
                    const Text(
                      Env.centerWeb
                          ? '센터 전용 시험 · 가상 자료와 테스트 계정만 이용해 주세요.'
                          : '개발용 웹 베타 · 테스트 계정으로만 이용해 주세요. 실제 회원 정보와 사진은 입력하지 마세요.',
                      textAlign: TextAlign.center,
                    ),
                    TextButton(
                      onPressed: () async {
                        try {
                          if (await launchUrl(
                            Uri.base.resolve('support.html'),
                            webOnlyWindowName: '_blank',
                          )) {
                            return;
                          }
                        } catch (_) {
                          // 브라우저가 새 창을 차단해도 앱 안에서 문의 방법을 안내한다.
                        }
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                '새 창을 열 수 없습니다. 설정의 문의하기를 이용해 주세요.',
                              ),
                            ),
                          );
                        }
                      },
                      child: const Text(
                        Env.centerWeb ? '센터 이용 안내와 문의' : '웹 베타 이용 안내와 문의',
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                  if (!isReady) ...[
                    const _SupabaseMissingCard(),
                    const SizedBox(height: 16),
                  ],
                  Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextFormField(
                          controller: _emailCtrl,
                          enabled: isReady && !signInState.isLoading,
                          keyboardType: TextInputType.emailAddress,
                          textInputAction: TextInputAction.next,
                          autocorrect: false,
                          autofillHints: const [AutofillHints.email],
                          decoration: const InputDecoration(
                            labelText: '이메일',
                            prefixIcon: Icon(Icons.mail_outline),
                          ),
                          validator: _validateEmail,
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _passwordCtrl,
                          enabled: isReady && !signInState.isLoading,
                          obscureText: _obscurePassword,
                          textInputAction: TextInputAction.done,
                          autofillHints: const [AutofillHints.password],
                          decoration: InputDecoration(
                            labelText: '비밀번호',
                            prefixIcon: const Icon(Icons.lock_outline),
                            suffixIcon: IconButton(
                              tooltip: _obscurePassword ? '비밀번호 표시' : '비밀번호 숨김',
                              icon: Icon(
                                _obscurePassword
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                              ),
                              onPressed: () => setState(
                                () => _obscurePassword = !_obscurePassword,
                              ),
                            ),
                          ),
                          validator: _validatePassword,
                          onFieldSubmitted: (_) => _submit(),
                        ),
                        // 회원가입 시에만 초대 코드 필수 — 유효 코드 없이는 가입 불가.
                        if (_isSignUp) ...[
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _codeCtrl,
                            enabled: isReady && !signInState.isLoading,
                            obscureText: true,
                            enableSuggestions: false,
                            autocorrect: false,
                            textCapitalization: TextCapitalization.characters,
                            textInputAction: TextInputAction.done,
                            decoration: const InputDecoration(
                              labelText: '초대 코드',
                              hintText: '회원·트레이너·센터 관리자 초대 코드',
                              prefixIcon: Icon(Icons.vpn_key_outlined),
                            ),
                            validator: (v) {
                              if (!_isSignUp) return null;
                              if ((v ?? '').trim().isEmpty) {
                                return '초대 코드를 입력해 주세요.';
                              }
                              return null;
                            },
                            onFieldSubmitted: (_) => _submit(),
                          ),
                          // 필수 동의 — 둘 다 체크해야 가입 가능(Phase 3.5).
                          const SizedBox(height: 8),
                          _ConsentCheckbox(
                            value: _agreeTerms,
                            enabled: isReady && !signInState.isLoading,
                            label: '[필수] 이용약관 동의',
                            onChanged: (v) =>
                                setState(() => _agreeTerms = v ?? false),
                            onView: () => context.push(LegalDoc.terms.route),
                          ),
                          _ConsentCheckbox(
                            value: _agreePrivacy,
                            enabled: isReady && !signInState.isLoading,
                            label: '[필수] 개인정보 처리방침 동의',
                            onChanged: (v) =>
                                setState(() => _agreePrivacy = v ?? false),
                            onView: () => context.push(LegalDoc.privacy.route),
                          ),
                          // 민감정보는 **선택** — 체크 안 해도 가입된다.
                          // 무엇에 동의하는지 한 줄 라벨로는 알 수 없어 요약을
                          // 함께 보여준다(법적으로 "알고 한 동의"여야 하므로).
                          _ConsentCheckbox(
                            value: _agreeSensitive,
                            enabled: isReady && !signInState.isLoading,
                            label: '[선택] 건강정보(민감정보) 처리 동의',
                            description: kSensitiveConsentSummary,
                            onChanged: (v) =>
                                setState(() => _agreeSensitive = v ?? false),
                            onView: () => context.push(LegalDoc.privacy.route),
                          ),
                        ],
                        const SizedBox(height: 24),
                        FilledButton(
                          // 회원가입 모드에선 필수 동의 2개를 모두 체크해야 활성화.
                          onPressed:
                              (isReady &&
                                  !signInState.isLoading &&
                                  (!_isSignUp ||
                                      (_agreeTerms && _agreePrivacy)))
                              ? _submit
                              : null,
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                          ),
                          child: signInState.isLoading
                              ? const SizedBox(
                                  height: 20,
                                  width: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Text(_isSignUp ? '회원가입' : '로그인'),
                        ),
                        // 비밀번호 재설정 — 로그인 모드에서만(가입 중엔 불필요).
                        if (!_isSignUp)
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: (isReady && !signInState.isLoading)
                                  ? _forgotPassword
                                  : null,
                              child: const Text('비밀번호를 잊으셨나요?'),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  // 로그인 ↔ 회원가입 전환. 회원은 가입 후 초대 코드로 연결한다.
                  TextButton(
                    onPressed: (isReady && !signInState.isLoading)
                        ? () => setState(() => _isSignUp = !_isSignUp)
                        : null,
                    child: Text(
                      _isSignUp ? '이미 계정이 있으신가요? 로그인' : '초대 코드로 회원가입',
                    ),
                  ),
                  const SizedBox(height: 8),
                  // 소셜 로그인 — 카카오/구글(안드로이드 우선, 애플은 iOS 빌드 시 추가).
                  // Supabase 미설정 또는 진행 중이면 비활성.
                  const _OrDivider(),
                  const SizedBox(height: 16),
                  _SocialButton(
                    label: '카카오로 시작하기',
                    icon: Icons.chat_bubble,
                    background: const Color(0xFFFEE500),
                    foreground: const Color(0xFF191600),
                    onPressed: (isReady && !signInState.isLoading)
                        ? () => _social(OAuthProvider.kakao)
                        : null,
                  ),
                  const SizedBox(height: 10),
                  _SocialButton(
                    label: 'Google로 시작하기',
                    icon: Icons.g_mobiledata,
                    background: Colors.white,
                    foreground: const Color(0xFF1F1F1F),
                    border: true,
                    onPressed: (isReady && !signInState.isLoading)
                        ? () => _social(OAuthProvider.google)
                        : null,
                  ),
                  const SizedBox(height: 12),
                  // 소셜은 이메일 가입의 동의 체크박스 흐름을 안 타므로 "동의 간주"를 명시.
                  _SocialConsentNotice(),
                  const SizedBox(height: 16),
                  Text(
                    '회원가입에는 회원·트레이너·센터 관리자 초대 코드가 필요합니다.\n'
                    '트레이너는 센터 관리자에게 초대를 요청해 주세요.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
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

  /// 이메일 형식 검증 — RFC 정식 아닌 실용 수준.
  /// (예: 'a@b.c' 만 통과해도 충분, Supabase가 최종 검증)
  static String? _validateEmail(String? value) {
    final v = value?.trim() ?? '';
    if (v.isEmpty) return '이메일을 입력해 주세요.';
    final ok = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v);
    if (!ok) return '이메일 형식이 올바르지 않습니다.';
    return null;
  }

  static String? _validatePassword(String? value) {
    if (value == null || value.isEmpty) return '비밀번호를 입력해 주세요.';
    if (value.length < 6) return '비밀번호는 6자 이상이어야 합니다.';
    return null;
  }
}

class _Header extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      children: [
        // 브랜드 마크 — 볼트 라임 원 + 잉크 아이콘. 라이트/다크 동일(라임=fill).
        Container(
          width: 68,
          height: 68,
          decoration: const BoxDecoration(
            color: AppTheme.volt,
            shape: BoxShape.circle,
          ),
          child: const Icon(
            Icons.fitness_center,
            size: 34,
            color: AppTheme.onVolt,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Gyman',
          style: Theme.of(
            context,
          ).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        Text(
          'PT 트레이너를 위한 회원 관리',
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
        ),
      ],
    );
  }
}

/// 회원가입 동의 한 줄 — 체크박스 + 라벨 + '보기'(약관/정책 열람).
///
/// [description] 이 있으면 라벨 아래에 작은 설명을 덧붙인다. 민감정보처럼
/// "무엇에 동의하는지"가 라벨만으로 전달되지 않는 항목에 쓴다.
class _ConsentCheckbox extends StatelessWidget {
  const _ConsentCheckbox({
    required this.value,
    required this.enabled,
    required this.label,
    required this.onChanged,
    required this.onView,
    this.description,
  });

  final bool value;
  final bool enabled;
  final String label;
  final String? description;
  final ValueChanged<bool?> onChanged;
  final VoidCallback onView;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Row(
      // 설명이 붙으면 여러 줄이 되므로 체크박스를 위쪽에 고정한다.
      crossAxisAlignment: description == null
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        Checkbox(
          value: value,
          onChanged: enabled ? onChanged : null,
          visualDensity: VisualDensity.compact,
        ),
        Expanded(
          child: GestureDetector(
            onTap: enabled ? () => onChanged(!value) : null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 체크박스와 눈높이를 맞추기 위한 위쪽 여백(설명이 있을 때만).
                if (description != null) const SizedBox(height: 10),
                Text(label, style: theme.textTheme.bodyMedium),
                if (description != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    description!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        TextButton(onPressed: onView, child: const Text('보기')),
      ],
    );
  }
}

/// "또는" 구분선 — 이메일 폼과 소셜 버튼 사이.
class _OrDivider extends StatelessWidget {
  const _OrDivider();

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.outlineVariant;
    final textStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Row(
      children: [
        Expanded(child: Divider(color: color)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text('또는', style: textStyle),
        ),
        Expanded(child: Divider(color: color)),
      ],
    );
  }
}

/// 소셜 로그인 버튼 — 공급자별 브랜드 색을 받아 일관된 형태로 렌더.
/// onPressed 가 null 이면 비활성(Supabase 미설정/진행 중).
class _SocialButton extends StatelessWidget {
  const _SocialButton({
    required this.label,
    required this.icon,
    required this.background,
    required this.foreground,
    required this.onPressed,
    this.border = false,
  });

  final String label;
  final IconData icon;
  final Color background;
  final Color foreground;
  final VoidCallback? onPressed;

  /// 흰 배경(구글)처럼 테두리가 필요한 경우.
  final bool border;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 52,
      child: ElevatedButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, color: foreground),
        label: Text(label),
        style: ElevatedButton.styleFrom(
          backgroundColor: background,
          foregroundColor: foreground,
          elevation: 0,
          // 글자 크기를 조절해도 앱의 한글 글꼴을 유지한다.
          textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: border
                ? BorderSide(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  )
                : BorderSide.none,
          ),
        ),
      ),
    );
  }
}

/// 소셜 로그인 동의 간주 안내 + 약관/개인정보 처리방침 열람 링크.
class _SocialConsentNotice extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Column(
      children: [
        Text(
          '소셜 로그인 시 아래 약관에 동의한 것으로 간주됩니다.',
          style: style,
          textAlign: TextAlign.center,
        ),
        // 글자 확대 시 두 약관 링크가 화면 밖으로 밀리지 않게 버튼 단위로 줄을 바꾼다.
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 4,
          children: [
            TextButton(
              onPressed: () => context.push(LegalDoc.terms.route),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: const Text('이용약관'),
            ),
            TextButton(
              onPressed: () => context.push(LegalDoc.privacy.route),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: const Text('개인정보 처리방침'),
            ),
          ],
        ),
      ],
    );
  }
}

/// Supabase 키가 .env에 없을 때 표시되는 안내 카드.
/// 개발 초기 진입점 — 이걸 만나면 사용자가 셋업 안내(.env.example)를 따라 채워야 함.
class _SupabaseMissingCard extends StatelessWidget {
  const _SupabaseMissingCard();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      color: colors.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.warning_amber_rounded, color: colors.onErrorContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Supabase 환경변수가 비어있습니다.\n'
                'src/app/.env 파일에 SUPABASE_URL과 SUPABASE_ANON_KEY를 채워 주세요.',
                style: TextStyle(color: colors.onErrorContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
