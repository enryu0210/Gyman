import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import { createHash } from 'node:crypto';
import { extname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { once } from 'node:events';

const base = new URL('../', import.meta.url);
const font = '../../src/app/assets/fonts/PretendardVariable.ttf';
const files = new Map([
  ['/', 'studio/index.html'],
  ['/font.ttf', font],
  ['/gyman.png', '../../src/app/assets/brand/icon_mark.png'],
  ['/favicon.png', '../../src/app/web/favicon.png'],
  ['/models.js', 'models.js'],
  ['/assets/rtm-s.onnx', 'assets/rtm-s.onnx'],
  ['/example.mp4', 'data/pose_squats.mp4'],
]);
for (const name of [
  'app.js',
  'motion.js',
  'measurements.js',
  'intervals.js',
  'squat-rules.js',
  'squat-review.js',
  'squat-metrics.js',
  'lift-review.js',
  'bench-motion.js',
  'flags.js',
  'review.js',
  'scoring.js',
  'coach.js',
  'landmarks.js',
  'comparison.js',
  'coach.css',
  'guides.js',
  'review.css',
  'analysis.js',
  'photo.js',
  'live-camera.js',
  'live-stability.js',
  'live-reference.js',
  'inference.js',
  'tracking.js',
  'trends.js',
  'player.js',
  'style.css',
]) {
  files.set('/' + name, 'studio/' + name);
}
for (const name of [
  'ort.wasm.min.mjs',
  'ort-wasm-simd-threaded.mjs',
  'ort-wasm-simd-threaded.wasm',
]) {
  files.set('/ort/' + name, 'node_modules/onnxruntime-web/dist/' + name);
}

const types = {
  '.js': 'text/javascript',
  '.mjs': 'text/javascript',
  '.wasm': 'application/wasm',
  '.css': 'text/css',
  '.mp4': 'video/mp4',
  '.html': 'text/html; charset=utf-8',
  '.ttf': 'font/ttf',
  '.png': 'image/png',
  '.onnx': 'application/octet-stream',
};

// 이전 실측과 다른 모델이나 예시 영상으로 잘못 실행되는 것을 막는다.
async function verifyAssets() {
  const hashes = JSON.parse(await readFile(new URL('checksums.json', base), 'utf8'));
  for (const name of ['assets/rtm-s.onnx', 'data/pose_squats.mp4']) {
    const contents = await readFile(new URL(name, base)).catch(() => null);
    if (!contents || createHash('sha256').update(contents).digest('hex') !== hashes[name]) {
      throw Error('시제품 자료를 먼저 준비해 주세요. python prepare.py --studio');
    }
  }
}

export async function openStudio(port = 0) {
  await verifyAssets();
  // 허용된 정적 파일만 제공한다. 사용자 영상은 서버로 받을 경로를 두지 않는다.
  const server = createServer(async (req, res) => {
    if (
      req.headers.host !== '127.0.0.1:' + server.address().port ||
      !['GET', 'HEAD'].includes(req.method)
    ) {
      return res.writeHead(403).end();
    }
    const file = files.get(req.url);
    if (!file) return res.writeHead(404).end();
    try {
      const data = await readFile(new URL(file, base));
      res.setHeader('Content-Type', types[extname(file)]);
      res.setHeader('X-Content-Type-Options', 'nosniff');
      res.setHeader('Cross-Origin-Resource-Policy', 'same-origin');
      res.setHeader('Cross-Origin-Opener-Policy', 'same-origin');
      res.setHeader('Cross-Origin-Embedder-Policy', 'require-corp');
      res.setHeader('Referrer-Policy', 'no-referrer');
      res.setHeader('Cache-Control', 'no-store');
      res.setHeader(
        'Content-Security-Policy',
        "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; worker-src 'self'; connect-src 'self'; img-src 'self' blob:; media-src 'self' blob:; font-src 'self'; style-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'",
      );
      if (file.endsWith('.mp4')) {
        res.setHeader('Accept-Ranges', 'bytes');
        const match = /^bytes=(\d+)-(\d*)$/.exec(req.headers.range ?? '');
        if (match) {
          const start = Number(match[1]);
          const end = Math.min(Number(match[2] || data.length - 1), data.length - 1);
          if (start > end)
            return res.writeHead(416, { 'Content-Range': 'bytes */' + data.length }).end();
          res.writeHead(206, {
            'Content-Range': 'bytes ' + start + '-' + end + '/' + data.length,
            'Content-Length': end - start + 1,
          });
          return res.end(data.subarray(start, end + 1));
        }
      }
      res.writeHead(200, { 'Content-Length': data.length }).end(data);
    } catch {
      res.writeHead(500).end();
    }
  });
  server.listen(port, '127.0.0.1');
  await once(server, 'listening');
  return server;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const server = await openStudio(Number(process.argv[2] ?? 4173));
  console.log('Gyman 스쿼트 자세 분석  http://127.0.0.1:' + server.address().port);
}
