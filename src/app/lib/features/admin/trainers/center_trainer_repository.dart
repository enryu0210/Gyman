import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/supabase/supabase_client.dart';
import '../../auth/auth_providers.dart';
import '../../operator/center_invitation.dart';
import 'center_trainer.dart';

final centerTrainerRepositoryProvider = Provider<CenterTrainerRepository>((
  ref,
) {
  final scope = ref.watch(managementScopeProvider);
  if (scope == null || scope.isServiceOperator || scope.centerId == null) {
    throw StateError('센터 관리자 권한이 필요합니다.');
  }
  return CenterTrainerRepository(
    ref.watch(supabaseClientProvider),
    scope.userId,
    scope.centerId!,
  );
});

final trainerRosterProvider = FutureProvider.autoDispose(
  (ref) => ref.watch(centerTrainerRepositoryProvider).roster(),
);

final trainerInvitesProvider = FutureProvider.autoDispose
    .family<CenterInvitations, String>(
      (ref, centerId) =>
          ref.watch(centerTrainerRepositoryProvider).invites(centerId),
    );

class CenterTrainerRepository implements InvitationRepository {
  CenterTrainerRepository(this._client, this._userId, this._centerId);
  final SupabaseClient _client;
  final String _userId;
  final String _centerId;

  // 열려 있던 초대 창이 다른 계정이나 변경된 담당 센터로 저장되지 않게 한다.
  Future<dynamic> _call(
    String name,
    Map<String, dynamic> params, {
    String? centerId,
  }) async {
    if (_client.auth.currentUser?.id != _userId ||
        (centerId != null && centerId != _centerId)) {
      throw StateError('로그인 계정이나 담당 센터가 변경되었습니다.');
    }
    return _client.rpc(name, params: {...params, 'p_center_id': _centerId});
  }

  Future<TrainerRoster> roster() async =>
      TrainerRoster.fromJson(await _call('center_trainers', {}));

  Future<void> edit(String id, String name, String? phone) async {
    await _call('center_edit_trainer', {
      'p_trainer_id': id,
      'p_name': name.trim(),
      'p_phone': phone?.trim(),
    });
  }

  Future<void> setPaused(String id, bool paused) async {
    await _call('center_set_trainer_paused', {
      'p_trainer_id': id,
      'p_paused': paused,
    });
  }

  @override
  Future<CenterInvitations> invites(String centerId) async =>
      CenterInvitations.fromJson(
        await _call('center_trainer_invites', {}, centerId: centerId),
      );

  @override
  Future<IssuedInvite> issueInvite(
    String centerId,
    String name,
    String email, {
    String? replaceId,
  }) async {
    final row = await _call('center_issue_trainer_invite', {
      'p_name': name.trim(),
      'p_email': email.trim().toLowerCase(),
      'p_replace_id': ?replaceId,
    }, centerId: centerId);
    return IssuedInvite(
      code: row['code'] as String,
      expiresAt: DateTime.parse(row['expires_at'] as String).toLocal(),
    );
  }

  @override
  Future<void> cancelInvite(String id) async {
    await _call('center_cancel_trainer_invite', {'p_id': id});
  }
}
