import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/auth/auth_providers.dart';
import 'package:gyman/features/trainer/member/member_invitation.dart';
import 'package:gyman/features/trainer/member/member_providers.dart';
import 'package:gyman/features/trainer/member/member_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;

// 브라우저에서 클립보드나 실제 이메일을 쓰지 않고 발급 화면의 자료 수명을 확인한다.
class _Invites extends Fake implements MemberRepository {
  String? target;
  bool failed = false;

  @override
  Future<String> issueInvitation(String memberId, String email) async {
    if (failed) throw StateError('표시 금지 내부 응답');
    target = email;
    return 'MEM-LOCAL-TEST';
  }

  @override
  Future<void> cancelInvitation(String memberId) async {
    target = null;
  }
}

void main() {
  const coach = User(
    id: 'coach',
    appMetadata: {},
    userMetadata: {},
    aud: 'test',
    createdAt: '2026-12-24',
  );
  late _Invites repo;
  late StreamController<User?> session;

  Future<void> open(WidgetTester tester) async {
    repo = _Invites();
    session = StreamController<User?>();
    addTearDown(session.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          memberRepositoryProvider.overrideWithValue(repo),
          authStateProvider.overrideWith((_) => session.stream),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: MemberInvitation(memberId: 'member', memberName: '가상'),
          ),
        ),
      ),
    );
    session.add(coach);
    await tester.pumpAndSettle();
    await tester.tap(find.text('회원 초대 관리'));
    await tester.pumpAndSettle();
  }

  Future<void> issue(WidgetTester tester) async {
    await tester.enterText(find.byType(TextField), 'test@example.invalid');
    await tester.tap(find.text('새 코드 발급'));
    await tester.pumpAndSettle();
  }

  testWidgets('회원 초대는 이메일 입력 후에만 발급하고 취소하면 숨긴다', (tester) async {
    await open(tester);
    await tester.tap(find.text('새 코드 발급'));
    await tester.pumpAndSettle();
    expect(repo.target, isNull);
    await issue(tester);
    expect(repo.target, 'test@example.invalid');
    expect(find.text('MEM-LOCAL-TEST'), findsOneWidget);
    await tester.tap(find.text('초대 취소'));
    await tester.pumpAndSettle();
    expect(repo.target, isNull);
    expect(find.text('MEM-LOCAL-TEST'), findsNothing);
  });

  testWidgets('계정 종료 시 열린 초대 창의 주소와 코드도 숨긴다', (tester) async {
    await open(tester);
    await issue(tester);
    session.add(null);
    await tester.pumpAndSettle();
    expect(find.text('MEM-LOCAL-TEST'), findsNothing);
    expect(find.textContaining('test@example.invalid'), findsNothing);
    expect(find.text('다시 로그인해 주세요.'), findsOneWidget);
  });

  testWidgets('초대 오류에 포함된 서버 응답은 표시하지 않는다', (tester) async {
    await open(tester);
    repo.failed = true;
    await issue(tester);
    expect(find.textContaining('내부 응답'), findsNothing);
    expect(find.textContaining('담당 회원과 동의 상태'), findsOneWidget);
  });
}
