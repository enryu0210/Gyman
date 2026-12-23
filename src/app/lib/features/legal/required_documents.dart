import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/app_info.dart';
import '../../core/supabase/supabase_client.dart';
import '../auth/auth_providers.dart';

class RequiredDocuments {
  RequiredDocuments(this.client);
  final SupabaseClient client;

  Future<bool> current(String userId) async {
    final row = await client
        .from('user_consents')
        .select('terms_version,privacy_version')
        .eq('user_id', userId)
        .maybeSingle();
    return row?['terms_version'] == kTermsVersion &&
        row?['privacy_version'] == kPrivacyVersion;
  }

  Future<void> accept(String userId) async {
    // 로그인 계정이 바뀌면 서버도 이전 화면에서 보낸 요청을 거절한다.
    await client.rpc(
      'accept_required_documents',
      params: {
        'p_user': userId,
        'p_terms': kTermsVersion,
        'p_privacy': kPrivacyVersion,
        'p_terms_accepted': true,
        'p_privacy_accepted': true,
      },
    );
  }
}

final documentsRepositoryProvider = Provider(
  (ref) => RequiredDocuments(ref.watch(supabaseClientProvider)),
);

// 다른 계정의 동의 결과가 남지 않게 사용자별로 조회하고 화면을 떠나면 폐기한다.
final requiredDocumentsProvider = FutureProvider.autoDispose<bool>((ref) async {
  final id = ref.watch(authStateProvider).asData?.value?.id;
  if (id == null || !ref.watch(isSupabaseReadyProvider)) return true;
  return ref.watch(documentsRepositoryProvider).current(id);
});
