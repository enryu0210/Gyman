import { createServer } from 'node:http';
import { readFile, writeFile, mkdir } from 'node:fs/promises';
import { extname, join, resolve, sep } from 'node:path';
import { build } from 'esbuild';
import { chromium } from 'playwright-core';

const auto = process.argv.includes('--auto');
const raw = auto || process.argv.includes('--raw');
const quick = process.argv.includes('--quick');
const second = process.argv.includes('--video-2');
const long = process.argv.includes('--long');
const videoOnly = long || second || process.argv.includes('--video');
const names = ['lite', 'full', 'heavy', 'lightning', 'thunder', 'rtm-t', 'rtm-s', 'rtm-m'];
// 순서에 따른 예열 영향을 줄이기 위해 영상 첫 재측정은 반대로 진행한다.
if (videoOnly && !long && !second) names.reverse();
const selected = names.filter((name) => process.argv.includes(name));
// 조건을 섞거나 모델명을 오타 내면 기존 측정 파일을 덮어쓸 수 있다.
const directories = {
  '--quick': 'check',
  '--auto': 'auto',
  '--raw': 'raw',
  '--video': 'repeat1',
  '--video-2': 'repeat2',
  '--long': 'long',
};
const flags = Object.keys(directories);
const args = process.argv.slice(2);
if (
  args.filter((arg) => flags.includes(arg)).length > 1 ||
  args.some((arg) => !flags.includes(arg) && !names.includes(arg))
) {
  throw Error('시험 옵션은 한 번에 하나만 지정하고 모델 이름을 확인하세요.');
}
const bundle = await build({
  stdin: {
    contents: `
    import * as tf from '@tensorflow/tfjs-core';
    export {tf};
    export {loadGraphModel} from '@tensorflow/tfjs-converter';
    export {setThreadsCount,setWasmPaths} from '@tensorflow/tfjs-backend-wasm';`,
    resolveDir: process.cwd(),
  },
  format: 'esm',
  bundle: true,
  write: false,
  platform: 'browser',
  logLevel: 'error',
});

// 벤치마크에 필요한 공개 입력과 런타임만 루프백 주소에서 읽게 한다.
const roots = {
  mp: 'node_modules/@mediapipe/tasks-vision',
  tfwasm: 'node_modules/@tensorflow/tfjs-backend-wasm/dist',
  ort: 'node_modules/onnxruntime-web/dist',
  assets: 'assets',
  data: 'data',
};
const types = {
  '.js': 'text/javascript',
  '.mjs': 'text/javascript',
  '.wasm': 'application/wasm',
  '.json': 'application/json',
  '.jpg': 'image/jpeg',
  '.mp4': 'video/mp4',
  '.html': 'text/html',
};
const server = createServer(async (req, res) => {
  try {
    const path = new URL(req.url, 'http://localhost').pathname.slice(1) || 'index.html';
    const [folder, ...parts] = path.split('/');
    let content;
    if (path === 'index.html')
      content = Buffer.from(
        '<!DOCTYPE html><meta charset="utf-8"><title>Gyman 자세 인식 검증</title>',
      );
    else if (path === 'tf.js') content = bundle.outputFiles[0].contents;
    else if (['measure.js', 'models.js'].includes(path)) content = await readFile(path);
    else {
      if (!Object.hasOwn(roots, folder)) throw Error('미허용 경로');
      const file = resolve(roots[folder], ...parts);
      if (!file.startsWith(resolve(roots[folder]) + sep)) throw Error('미허용 경로');
      content = await readFile(file);
    }
    res.setHeader('Content-Type', types[extname(path)] || 'application/octet-stream');
    // 브라우저의 비디오 탐색에는 부분 응답이 필요하다.
    const range = req.headers.range?.match(/^bytes=(\d+)-(\d*)$/);
    if (range && path.endsWith('.mp4')) {
      const start = Number(range[1]),
        end = range[2] ? Number(range[2]) : content.length - 1;
      res.writeHead(206, {
        'Accept-Ranges': 'bytes',
        'Content-Range': 'bytes ' + start + '-' + end + '/' + content.length,
      });
      res.end(content.slice(start, end + 1));
    } else res.end(content);
  } catch {
    res.writeHead(404).end();
  }
});
await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
const host = 'http://127.0.0.1:' + server.address().port;
const output = join('results', directories[flags.find((key) => args.includes(key))] ?? 'main');
await mkdir(output, { recursive: true });
let browser;
try {
  browser = await chromium.launch({
    executablePath: process.env.CHROME_EXECUTABLE,
    headless: true,
  });
  console.log('Chromium', browser.version());
  for (const name of selected.length ? selected : names) {
    const page = await browser.newPage();
    try {
      await page.goto(host);
      page.on('pageerror', (e) => console.error(name, e.message.slice(0, 160)));
      const results = await page.evaluate(
        async (args) => (await import('/measure.js')).measure(args),
        { name, quick, videoOnly, raw, long, auto },
      );
      await writeFile(
        join(output, name + '.json'),
        JSON.stringify({ ...results, browser: browser.version() }),
      );
      const ok = results.photos.filter((p) => p.samples.base.points).length;
      console.log(name, ok + '/' + results.photos.length, results.frames.length, '프레임');
    } catch (e) {
      console.error(name, e.message.slice(0, 670));
      process.exitCode = 1;
    } finally {
      await page.close();
    }
  }
} finally {
  await browser?.close();
  server.close();
}
