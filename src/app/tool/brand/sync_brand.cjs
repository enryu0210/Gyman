// 카카오·앱스토어 등록용으로 확정한 파일을 그대로 사용한다.
// 시작 화면은 앱의 글꼴과 같은 글꼴로 한 번 렌더링해 플랫폼 간 구도를 맞춘다.
const fs = require('node:fs/promises');
const path = require('node:path');
const { chromium } = require('playwright-core');

const app = path.resolve(__dirname, '../..');
const source = path.resolve(app, '../../assets/brand/Gyman');
const files = {
  'Gyman-AppStore-1024.png': [
    'assets/brand/icon_ios.png', 'assets/brand/icon_master.png', 'web/gyman.png',
  ],
  'web/gyman-512.png': [
    'assets/brand/icon_foreground.png', 'web/icons/Icon-512.png', 'web/icons/Icon-maskable-512.png',
  ],
  'web/gyman-192.png': [
    'assets/brand/icon_mark.png', 'web/icons/Icon-192.png', 'web/icons/Icon-maskable-192.png',
  ],
  'web/apple-touch-icon.png': ['web/apple-touch-icon.png'],
  'web/favicon-32.png': ['web/favicon.png'],
  'web/favicon.ico': ['web/favicon.ico'],
};

async function renderSplash(browser) {
  const image = await fs.readFile(path.join(source, 'Gyman-AppStore-1024.png'), 'base64');
  const font = await fs.readFile(path.join(app, 'assets/fonts/PretendardVariable.ttf'), 'base64');
  const page = await browser.newPage({
    viewport: { width: 240, height: 208 }, deviceScaleFactor: 4,
  });
  await page.route('**/*', route => route.abort());
  // 아이콘 가장자리와 같은 어두운 색을 써서 배경 위에 별도 사각형이 드러나지 않게 한다.
  await page.setContent(`<!doctype html><meta charset="utf-8"><style>
    @font-face{font-family:Pretendard;src:url(data:font/ttf;base64,${font});font-weight:100 900}
    body{margin:0;background:#090a0e;color:#c6ff00;text-align:center;overflow:hidden}
    img{position:absolute;top:-9px;left:30px;width:180px;height:180px;
        mask-image:radial-gradient(ellipse 49% 44%,black 82%,transparent)}
    strong{position:absolute;top:135px;left:0;right:0;font:800 36px/44px Pretendard;letter-spacing:2px}
    .system img{top:28px;left:28px;width:184px;height:184px}
    .system strong{display:none}
  </style><img alt="" src="data:image/png;base64,${image}"><strong>GYMAN</strong>`);
  await page.evaluate(async () => {
    await document.images[0].decode();
    const loaded = await document.fonts.load('800 36px Pretendard');
    if (!loaded.length) throw new Error('시작 화면 글꼴을 확인하세요.');
  });
  const logo = await page.screenshot();
  // Android 12 이상에서는 시스템 원형 마스크가 바벨을 자르지 않도록 여백을 확보한다.
  await page.setViewportSize({ width: 240, height: 240 });
  await page.evaluate(() => document.body.classList.add('system'));
  const symbol = await page.screenshot();
  return { logo, symbol };
}

async function syncBrand() {
  for (const file of Object.keys(files)) await fs.access(path.join(source, file));
  const browser = await chromium.launch({ channel: 'chrome', headless: true });
  try {
    const { logo, symbol } = await renderSplash(browser);
    for (const [file, outputs] of Object.entries(files)) {
      for (const output of outputs) {
        await fs.copyFile(path.join(source, file), path.join(app, output));
      }
    }
    await fs.writeFile(path.join(app, 'assets/brand/splash_logo.png'), logo);
    await fs.writeFile(path.join(app, 'web/brand-splash.png'), logo);
    await fs.writeFile(path.join(app, 'assets/brand/splash_bolt.png'), symbol);
  } finally {
    await browser.close();
  }
}

syncBrand().catch(error => {
  console.error('브랜드 파일 준비 실패', error.message.split('\n')[0]);
  process.exitCode = 1;
});
