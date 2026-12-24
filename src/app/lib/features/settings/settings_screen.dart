/// 설정 화면 — 모든 역할 공통 진입(`/settings`).
///
/// 운톡 불만 대응의 집결지:
///   - 문의하기(#5)        : 접수 당시 센터 관리자와 서비스 운영자가 확인
///   - 이용약관/개인정보(3.5): 약관·정책 열람
///   - 회원 탈퇴(#1)        : 익명화 탈퇴 (회원에게만 노출)
///   - 로그아웃
///
/// **U1(빈/미연결 상태에도 탈출구 보장):** 라우터에서 역할 무관 진입을 허용하므로,
///   계정 연결 전(role=null) 사용자도 여기서 탈퇴·문의에 닿을 수 있다.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../core/config/app_info.dart';
import '../../domain/models/enums.dart';
import '../auth/auth_providers.dart';
import '../auth/admin_invite_dialog.dart';
import '../legal/legal_content.dart';
import '../security/security_screen.dart';
import '../member/ai_consent/ai_consent_setting_tile.dart';
import '../member/notifications/reminder_setting_tile.dart';
import '../trainer/booking/days_off_screen.dart';
import '../trainer/booking/working_hours_screen.dart';
import 'delete_account_dialog.dart';
import 'inquiry_dialog.dart';
import 'sensitive_consent_tile.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 역할 — 탈퇴 노출 판단용. 트레이너/관리자는 베타에서 운영자가 관리하므로 숨김.
    final role = ref.watch(currentRoleProvider).value;
    final canDelete =
        role != UserRole.trainer &&
        role != UserRole.admin &&
        ref.watch(currentRoleInfoProvider).value?.isTrainerPaused != true;
    // PT 알림은 본인 예약 기준이라 회원에게만 노출.
    final isMember = role == UserRole.member;

    return Scaffold(
      appBar: AppBar(title: const Text('설정')),
      body: ListView(
        children: [
          if (role == UserRole.admin &&
              ref.watch(managementScopeProvider) == null)
            const ListTile(
              leading: Icon(Icons.lock_outline),
              title: Text('관리 권한을 확인할 수 없습니다.'),
              subtitle: Text('센터 배정이나 운영 권한을 확인한 뒤 다시 로그인해 주세요.'),
            ),
          if (role == UserRole.admin &&
              ref.watch(managementScopeProvider)?.centerId != null)
            ListTile(
              leading: const Icon(Icons.mark_email_unread_outlined),
              title: const Text('트레이너 초대 수락'),
              subtitle: const Text('같은 센터에서 수업도 담당할 때 사용합니다.'),
              onTap: () => showStaffInvite(context, ref, trainer: true),
            ),
          // 관리자를 겸하는 트레이너도 본인 근무표만 편집한다.
          if (role == UserRole.trainer) ...[
            if (ref.watch(isAdminProvider).asData?.value == false)
              ListTile(
                leading: const Icon(Icons.mark_email_unread_outlined),
                title: const Text('센터 관리자 초대 수락'),
                subtitle: const Text('소속 센터의 관리자 초대 코드 입력'),
                onTap: () => showStaffInvite(context, ref, trainer: false),
              ),
            const _SectionLabel('정산'),
            ListTile(
              leading: const Icon(Icons.receipt_long_outlined),
              title: const Text('내 정산 내역'),
              subtitle: const Text('월별 확정 금액 · 이의 제기와 답변'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/trainer/settlements'),
            ),
            const _SectionLabel('수업 예약'),
            ListTile(
              leading: const Icon(PhosphorIconsRegular.clock),
              title: const Text('근무 시간'),
              subtitle: const Text('요일별 근무 시간과 휴게 시간 변경'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showWorkingHours(context),
            ),
            ListTile(
              leading: const Icon(Icons.event_busy_outlined),
              title: const Text('날짜별 휴무'),
              subtitle: const Text('특정 날짜만 새 예약 신청 중지'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => const DaysOffScreen()),
              ),
            ),
            const Divider(height: 1),
          ],
          if (isMember) ...[
            const _SectionLabel('알림'),
            const PtReminderSettingTile(),
            const Divider(height: 1),

            // AI 사용 동의 — 회원 본인만 끌 수 있는 거부권(0040, A-2).
            // 트레이너 동의 기록이 없으면 타일이 스스로 비활성 상태로 표시된다.
            const _SectionLabel('AI 사용'),
            const AiConsentSettingTile(),
            const Divider(height: 1),
          ],

          const _SectionLabel('계정 보호'),
          const AccountSecurityTile(),
          const Divider(height: 1),
          const _SectionLabel('지원'),
          ListTile(
            leading: const Icon(Icons.mail_outline),
            title: const Text('문의하기'),
            subtitle: const Text('센터 관리자와 서비스 운영자에게 문의하기'),
            onTap: () async {
              final sent = await showInquiryDialog(context);
              if (sent == true && context.mounted) {
                ScaffoldMessenger.of(context)
                  ..hideCurrentSnackBar()
                  ..showSnackBar(
                    const SnackBar(content: Text('문의가 접수되었습니다. 확인 후 처리하겠습니다.')),
                  );
              }
            },
          ),
          const Divider(height: 1),

          const _SectionLabel('약관·정책'),
          // 가입 직후 연결 전에도 선택 동의를 철회할 수 있다.
          if (canDelete) ...[
            const SensitiveConsentTile(),
            const Divider(height: 1),
          ],
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: const Text('이용약관'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(LegalDoc.terms.route),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.privacy_tip_outlined),
            title: const Text('개인정보 처리방침'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(LegalDoc.privacy.route),
          ),
          const Divider(height: 1),

          const _SectionLabel('계정'),
          ListTile(
            leading: const Icon(Icons.logout),
            title: const Text('로그아웃'),
            onTap: () => ref.read(signInControllerProvider.notifier).signOut(),
          ),
          if (canDelete) ...[
            const Divider(height: 1),
            ListTile(
              leading: Icon(
                Icons.person_remove_outlined,
                color: Theme.of(context).colorScheme.error,
              ),
              title: Text(
                '회원 탈퇴',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              subtitle: const Text('개인정보 익명 처리 후 계정 삭제'),
              onTap: () async {
                final done = await showDeleteAccountDialog(context);
                // 성공 시 컨트롤러가 로그아웃 → 라우터가 /login 으로 보냄(별도 처리 불필요).
                if (done == true && context.mounted) {
                  ScaffoldMessenger.of(context)
                    ..hideCurrentSnackBar()
                    ..showSnackBar(
                      const SnackBar(content: Text('탈퇴가 완료되었습니다.')),
                    );
                }
              },
            ),
          ],

          const SizedBox(height: 24),
          Center(
            child: Text(
              '앱 버전 $kAppVersion',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

/// 섹션 구분 라벨 — 리스트 그룹 헤더.
class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
          color: Theme.of(context).colorScheme.primary,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
