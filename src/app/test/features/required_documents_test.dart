import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/legal/required_documents.dart';
import 'package:gyman/features/legal/required_documents_screen.dart';
import 'package:gyman/features/auth/auth_providers.dart';
import 'package:gyman/features/auth/auth_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;

class _Repository extends Fake implements RequiredDocuments {
  bool fail = true;
  final saved = <String>[];
  @override
  Future<void> accept(String id) async {
    if (fail) throw StateError('연결 실패');
    saved.add(id);
  }
}

class _Auth extends Fake implements AuthRepository {
  bool out = false;
  @override
  Future<void> signOut() async {
    out = true;
  }
}

void main() {
  for (final reject in [true, false]) {
    testWidgets('개정 문서 확인과 선택 보존 · 거절 $reject', (tester) async {
      final repo = _Repository();
      final auth = _Auth();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            documentsRepositoryProvider.overrideWithValue(repo),
            requiredDocumentsProvider.overrideWith((_) async => false),
            authRepositoryProvider.overrideWithValue(auth),
            authStateProvider.overrideWith(
              (_) => Stream.value(
                const User(
                  id: 'a',
                  appMetadata: {},
                  userMetadata: {},
                  aud: 'test',
                  createdAt: '2026-12-23',
                ),
              ),
            ),
          ],
          child: const MaterialApp(home: RequiredDocumentsScreen(userId: 'a')),
        ),
      );
      await tester.pumpAndSettle();
      if (reject) {
        final leave = find.text('동의하지 않고 로그아웃');
        await tester.ensureVisible(leave);
        await tester.tap(leave);
        await tester.pumpAndSettle();
        expect(auth.out, isTrue);
        expect(repo.saved, isEmpty);
        return;
      }
      final submit = find.byType(FilledButton);
      for (final i in [0, 1]) {
        expect(tester.widget<FilledButton>(submit).onPressed, isNull);
        await tester.tap(find.byType(Checkbox).at(i));
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.textContaining('저장하지 못했습니다'), findsOneWidget);
      repo.fail = false;
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(repo.saved, ['a']);
    });
  }
}
