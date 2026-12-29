import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
import { categories, complete } from './studio/scoring.js';

// 영상별 비율을 평균하면 짧은 영상 하나가 긴 영상만큼 영향을 준다. 구간 수를 먼저 합친다.
export function audit(reports) {
  const result = { included: 0, practice: 0, duplicates: 0, withheld: 0 };
  const seen = new Set();
  for (const key of Object.keys(categories))
    result[key] = { videos: 0, hits: 0, missed: 0, extra: 0 };
  for (const report of reports) {
    if (report.practice === true) { result.practice++; continue; }
    if (report.practice !== false || report.version !== 1 || !report.scores ||
        !Array.isArray(report.withheld) || !complete(report.labels))
      throw Error('확정된 트레이너 비교 파일이 필요합니다.');
    const id = JSON.stringify(report);
    if (seen.has(id)) { result.duplicates++; continue; }
    seen.add(id);
    result.included++;
    result.withheld += report.withheld.length;
    for (const key of Object.keys(categories)) {
      const score = report.scores[key];
      const label = report.labels[key];
      if (label.status === 'unknown' && score === null) continue;
      if (!score || label.status === 'unknown' || !Array.isArray(score.matches) ||
          !Array.isArray(score.misses) || !Array.isArray(score.extras) ||
          score.matches.length !== score.hits ||
          score.hits + score.misses.length !== label.ranges.length)
        throw Error('비교 구간 수와 판정 기록이 맞지 않습니다.');
      const item = result[key];
      item.videos++;
      item.hits += score.hits;
      item.missed += score.misses.length;
      item.extra += score.extras.length;
    }
  }
  for (const key of Object.keys(categories)) {
    const item = result[key];
    const { hits, missed, extra } = item;
    item.precision = hits + extra ? hits / (hits + extra) : null;
    item.recall = hits + missed ? hits / (hits + missed) : null;
  }
  return result;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    const files = process.argv.slice(2);
    console.log(JSON.stringify(audit(files.map((f) => JSON.parse(readFileSync(f, 'utf8')))), null, 2));
  } catch {
    console.error('비교 파일을 읽지 못했습니다. 연습용이 아닌 확정된 비교 결과인지 확인해 주세요.');
    process.exitCode = 1;
  }
}
