import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/env.dart';
import '../../../core/supabase/supabase_client.dart';
import '../../../core/util/date_format_ko.dart';
import '../../auth/auth_providers.dart';
import 'monthly_report.dart';
import 'operating_expense.dart';

final reportRepositoryProvider = Provider((ref) {
  final scope = ref.watch(managementScopeProvider);
  if (scope == null || scope.isServiceOperator || scope.centerId == null) {
    throw StateError('센터 관리자 권한이 필요합니다.');
  }
  return ReportRepository(ref.watch(supabaseClientProvider), scope);
});

final monthlyReportProvider = FutureProvider.autoDispose
    .family<MonthlyReport, DateTime>(
      (ref, month) => ref.watch(reportRepositoryProvider).load(month),
    );

class ReportRepository {
  const ReportRepository(this._client, this._scope);
  final SupabaseClient _client;
  final ManagementScope _scope;

  Map<String, dynamic> _period(DateTime month) {
    if (_client.auth.currentUser?.id != _scope.userId) {
      throw StateError('로그인 계정이 변경되었습니다.');
    }
    return {'p_center_id': _scope.centerId, 'p_month': formatKoreanDate(month)};
  }

  Future<void> saveExpense(MonthlyReport report, ExpenseChange change) async {
    await _client.rpc(
      'manage_operating_expenses',
      params: {
        ..._period(report.month),
        'p_revision': report.expenses.revision,
        ...change.params,
      },
    );
  }

  Future<MonthlyReport> load(DateTime month) async {
    final response = await _client.rpc(
      'center_recovery_report',
      params: _period(month),
    );
    return MonthlyReport.fromJson(response);
  }
}

typedef SaveReport = Future<bool> Function(String name, Uint8List bytes);

// 브라우저 저장창은 사용자가 취소할 수 있어 내보내기 시작과 완료를 구분한다.
Future<void> recordCenterExport(
  WidgetRef ref,
  ManagementScope scope,
  String report,
  DateTime start,
) async {
  if (!Env.centerWeb) return;
  await ref
      .read(supabaseClientProvider)
      .rpc(
        'record_center_export',
        params: {
          'p_center': scope.centerId,
          'p_report': report,
          'p_start': formatKoreanDate(start),
        },
      );
}

// 플랫폼 저장창만 분리해 테스트에서는 실제 파일을 기기에 남기지 않고 내용을 확인한다.
final saveReportProvider = Provider<SaveReport>(
  (ref) => (name, bytes) async {
    final result = await FilePicker.saveFile(
      dialogTitle: '센터 리포트 저장',
      fileName: name,
      bytes: bytes,
      mimeType:
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      windowsOptions: const WindowsOptions(saveExtensions: ['xlsx']),
      darwinOptions: const DarwinOptions(saveExtensions: ['xlsx']),
    );
    // 웹은 브라우저 다운로드를 시작한 후 경로를 돌려주지 않는다.
    return kIsWeb || result != null;
  },
);
