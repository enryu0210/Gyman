import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/supabase/supabase_client.dart';
import '../../../core/util/date_format_ko.dart';
import '../../auth/auth_providers.dart';
import 'monthly_report.dart';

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

  Future<MonthlyReport> load(DateTime month) async {
    if (_client.auth.currentUser?.id != _scope.userId) {
      throw StateError('로그인 계정이 변경되었습니다.');
    }
    final response = await _client.rpc(
      'center_monthly_report',
      params: {
        'p_center_id': _scope.centerId,
        'p_month': formatKoreanDate(month),
      },
    );
    return MonthlyReport.fromJson(response);
  }
}

typedef SaveReport = Future<bool> Function(String name, Uint8List bytes);

// 플랫폼 저장창만 분리해 테스트에서는 실제 파일을 기기에 남기지 않고 내용을 확인한다.
final saveReportProvider = Provider<SaveReport>(
  (ref) => (name, bytes) async {
    final result = await FilePicker.saveFile(
      dialogTitle: '월별 경영 리포트 저장',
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
