import { test } from 'node:test';
import assert from 'node:assert/strict';
import { trace } from './trace.mjs';
import { annotate, consistency } from '../squat-metrics.js';
import { audit } from '../../coach-audit.mjs';
import { emptyLabels, compareLabels } from '../scoring.js';

test('세 장 미만은 점수를 보류하고 경계값은 포함한다', () => {
  assert.match(consistency([[1], [2]], ['무릎'], 5).summary, /보류/);
  const result = consistency([[75, 1], [80, 1], [90, 1]], ['무릎', '깊이'], 4);
  assert.match(result.summary, /종합 83.*무릎 67.*깊이 100/);
});

test('정면 최저점은 상체와 어깨를 측정하고 측면 분석을 거부한다', () => {
  const { scenes, samples, references, decisions } = trace();
  const rows = [{ time: 800, detail: '' }];
  annotate(rows, scenes, 1, new Map(samples.map((s,i) => [s.t, references[i]])), decisions, false);
  assert.match(rows[0].detail, /어깨선.*상체.*몸통·골반.*발목 간격/);
  annotate(rows, scenes, 1, null, [], true);
  assert.ok(rows[0].guidance);
});

test('측면 깊이는 골반이 무릎보다 아래면 양수이고 관절이 가려지면 보류한다', () => {
  const { scenes } = trace();
  const p = scenes[0].points;
  for (const i of [5, 11, 13, 15]) {
    p[i][0] = p[i + 1][0] = i === 13 ? 0.65 : 0.5;
  }
  p[13][1] = p[14][1] = 0.55;
  const rows = [{ time: 800, detail: '' }];
  annotate(rows, scenes, 1, null, [], true);
  assert.match(rows[0].detail, /고관절.*정강이.*깊이 [1-9]/);
  p[5][2] = 0;
  const blocked = [{ time: 800 }];
  annotate(blocked, scenes, 1, null, [], true);
  assert.ok(blocked[0].guidance);
  assert.equal(blocked[0].draft, undefined);
});

test('연습과 중복을 빼고 구간별 일치·누락·추가 표시를 집계한다', () => {
  const labels = emptyLabels();
  labels.knees = { status: 'marked', ranges: [{start: 0, end: 1}, {start: 2, end: 3}] };
  labels.balance.status = 'unknown';
  const intervals = [0, 4, 6].map(start => ({mode: 'knees', start, end: start + 1}));
  const report = { practice: false, ...compareLabels(labels, { decisions: [], intervals }, 8) };
  const result = audit([report, report, {...report, practice: true}]);
  assert.equal(result.included, 1);
  assert.equal(result.knees.precision, 1/3);
  assert.equal(result.knees.recall, 0.5);
  assert.equal(result.balance.recall, null);
  assert.equal(audit([]).knees.precision, null);
  assert.throws(() => audit([{...report, scores: {}}]));
});
