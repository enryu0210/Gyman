import '../../../core/util/date_format_ko.dart';

enum AiFeature {
  message('회원 안내'),
  memo('메모'),
  renewal('재등록'),
  coaching('코칭');

  const AiFeature(this.label);
  final String label;
}

class AiUsage {
  const AiUsage({
    this.calls = 0,
    this.cached = 0,
    this.instant = 0,
    this.timedDrafts = 0,
    this.elapsedMs = 0,
    this.generated = 0,
    this.daily = 0,
    this.temporary = 0,
    this.provider = 0,
  });

  factory AiUsage.fromJson(Map<String, dynamic> row) => AiUsage(
    calls: row['calls'] as int,
    cached: row['cached'] as int? ?? 0,
    instant: row['instant'] as int? ?? 0,
    timedDrafts: row['timed_drafts'] as int? ?? 0,
    elapsedMs: row['elapsed_ms'] as int? ?? 0,
    generated: row['generated'] as int,
    daily: row['daily_fallback'] as int,
    temporary: row['temporary_fallback'] as int,
    provider: row['provider_fallback'] as int,
  );

  final int calls;
  final int cached;
  final int instant;
  final int timedDrafts;
  final int elapsedMs;
  final int generated;
  final int daily;
  final int temporary;
  final int provider;
  // 날짜별 평균끼리 더하면 수업이 적은 날의 영향이 커져 원래 건수로 나눈다.
  double? get averageSeconds =>
      timedDrafts == 0 ? null : elapsedMs / timedDrafts / 1000;
  int get fallback => daily + temporary + provider + instant;
  int get drafts => generated + fallback;

  // 429는 호출과 기본 초안에 모두 해당하므로 대체율 분모에는 저장된 초안만 쓴다.
  double? get fallbackRate => drafts == 0 ? null : fallback / drafts;

  AiUsage operator +(AiUsage other) => AiUsage(
    calls: calls + other.calls,
    cached: cached + other.cached,
    instant: instant + other.instant,
    timedDrafts: timedDrafts + other.timedDrafts,
    elapsedMs: elapsedMs + other.elapsedMs,
    generated: generated + other.generated,
    daily: daily + other.daily,
    temporary: temporary + other.temporary,
    provider: provider + other.provider,
  );
}

// 날짜 자체가 한국 영업일이다. 기기의 시간대와 일광 절약 시간으로 날짜가 밀리지 않게 한다.
DateTime _day(String value) => DateTime.parse('${value}T00:00:00Z');

class CenterAiUsage {
  CenterAiUsage._(
    this.start,
    this.today,
    this.trackingStart,
    this.days,
    this.features,
  );
  final DateTime start;
  final DateTime today;
  final DateTime trackingStart;
  final Map<DateTime, AiUsage> days;
  final Map<AiFeature, AiUsage> features;

  DateTime get end {
    final last = start.add(const Duration(days: 6));
    return last.isAfter(today) ? today : last;
  }

  String get period => '${formatKoreanDate(start)} ~ ${formatKoreanDate(end)}';
  AiUsage get total =>
      features.values.fold(const AiUsage(), (sum, value) => sum + value);

  factory CenterAiUsage.fromJson(Map<String, dynamic> data) {
    final start = _day(data['start'] as String);
    final today = _day(data['today'] as String);
    final tracking = _day(data['tracking_start'] as String);
    final days = <DateTime, AiUsage>{};
    final features = {
      for (final feature in AiFeature.values) feature: const AiUsage(),
    };
    for (var i = 0; i < 7; i++) {
      final day = start.add(Duration(days: i));
      // 미측정일과 사용량이 0인 날이 섞이지 않게 한다.
      if (!day.isBefore(tracking) && !day.isAfter(today)) {
        days[day] = const AiUsage();
      }
    }
    for (final row in (data['rows'] as List).cast<Map<String, dynamic>>()) {
      final date = _day(row['day'] as String);
      final feature = AiFeature.values.byName(row['feature'] as String);
      final usage = AiUsage.fromJson(row);
      days[date] = days[date]! + usage;
      features[feature] = features[feature]! + usage;
    }
    return CenterAiUsage._(
      start,
      today,
      tracking,
      Map.unmodifiable(days),
      Map.unmodifiable(features),
    );
  }
}
