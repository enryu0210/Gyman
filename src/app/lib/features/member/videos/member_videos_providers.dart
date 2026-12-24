import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/supabase/supabase_client.dart';
import '../../auth/auth_providers.dart';
import 'member_videos_repository.dart';

// 세션이 바뀌면 이전 회원의 사진을 캐시에서 다시 꺼내지 않는다.
final myVideosProvider = FutureProvider.autoDispose
    .family<List<ApprovedScene>, int>((ref, offset) {
      final user = ref.watch(authStateProvider).asData?.value;
      if (user == null) return const [];
      return MemberVideosRepository(
        ref.watch(supabaseClientProvider),
      ).page(offset);
    });
