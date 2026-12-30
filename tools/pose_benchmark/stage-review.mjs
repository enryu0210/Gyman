// 격리 웹 빌드에만 추론 모듈을 넣는다. 시험 영상과 결과 파일이 포함되지 않도록 하나씩 복사한다.
import { copyFile, mkdir, readFile, writeFile } from 'node:fs/promises';
import { createHash } from 'node:crypto';
import { join, resolve } from 'node:path';

if (!process.argv[2]) throw Error('웹 빌드 폴더가 필요합니다.');
const root = resolve(process.argv[2]);
const source = (path) => new URL('./' + path, import.meta.url);
const model = 'assets/rtm-s.onnx';
const expected = JSON.parse(await readFile(source('checksums.json'), 'utf8'));
if (
  createHash('sha256')
    .update(await readFile(source(model)))
    .digest('hex') !== expected[model]
)
  throw Error('검증한 RTMPose-S 파일이 아닙니다.');
const target = join(root, 'pose');
for (const folder of ['assets', 'ort']) await mkdir(join(target, folder), { recursive: true });
for (const name of [
  'analysis',
  'motion',
  'tracking',
  'inference',
  'measurements',
  'intervals',
  'squat-rules',
  'squat-review',
  'squat-metrics',
  'lift-review',
  'bench-motion',
  'photo',
  'live-camera',
  'live-stability',
  'live-reference',
])
  await copyFile(source('studio/' + name + '.js'), join(target, name + '.js'));
for (const name of [model, 'models.js']) await copyFile(source(name), join(target, name));
for (const name of [
  'ort.wasm.min.mjs',
  'ort-wasm-simd-threaded.mjs',
  'ort-wasm-simd-threaded.wasm',
])
  await copyFile(source('node_modules/onnxruntime-web/dist/' + name), join(target, 'ort', name));
const bridge = join(root, 'video-review.js');
const text = await readFile(bridge, 'utf8');
if (!text.includes('const poseEnabled = false;')) throw Error('장면 검토 설정을 확인하세요.');
await writeFile(bridge, text.replace('const poseEnabled = false;', 'const poseEnabled = true;'));
