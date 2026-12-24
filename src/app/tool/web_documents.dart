import 'dart:convert';
import 'dart:io';

import 'package:gyman/core/config/app_info.dart';
import 'package:gyman/features/legal/legal_content.dart';

// 화면과 공개 페이지가 같은 본문과 버전을 읽어야 재동의의 근거가 일치한다.
String escape(String value) => const HtmlEscape().convert(value);

const _center = bool.fromEnvironment('GYMAN_CENTER_WEB');
const _label = _center ? '센터 전용 시험' : '개발용 웹 베타';

String page(String title, String body) =>
    '''<!doctype html>
<html lang="ko">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex,nofollow">
<meta name="referrer" content="no-referrer">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'self'; font-src 'self'; img-src 'self'; base-uri 'none'; form-action 'none'">
<link rel="icon" type="image/png" sizes="32x32" href="favicon.png?v=2">
<link rel="apple-touch-icon" sizes="180x180" href="apple-touch-icon.png">
<link rel="stylesheet" href="guide.css">
<title>${escape(title)} · Gyman</title>
</head>
<body>
<header><nav aria-label="주 메뉴"><a class="logo" href="./"><img src="icons/Icon-192.png?v=2" width="36" height="36" alt="">GYMAN</a><a href="support.html">이용 안내</a>
<a href="terms.html">이용약관</a><a href="privacy.html">개인정보 처리방침</a></nav></header>
<main><small>$_label</small><h1>${escape(title)}</h1>$body
<footer><a class="button" href="./">앱으로 돌아가기</a></footer></main>
</body></html>''';

String policy(LegalDoc doc) {
  final body = doc.body
      .replaceAll(kPrivacyVersionPlaceholder, kPrivacyVersion)
      .replaceAll(kTermsVersionPlaceholder, kTermsVersion)
      .replaceAll(kOperatorNamePlaceholder, kOperatorName)
      .replaceAll(kOperatorContactPlaceholder, kOperatorContact)
      .trim();
  final html = StringBuffer(
    '<p class="notice">${escape(kLegalDraftNotice)}</p>',
  );
  for (final block in body.split(RegExp(r'\n\s*\n'))) {
    final lines = block.split('\n');
    if (RegExp(r'^(제\d+조|\d+\. )').hasMatch(lines.first)) {
      html.write('<h2>${escape(lines.removeAt(0))}</h2>');
    }
    if (lines.isEmpty) continue;
    final content = escape(lines.join('\n').replaceAll(RegExp(r'\n {1,}'), ' '))
        .replaceAllMapped(
          RegExp(r'\*\*([^*]+)\*\*'),
          (m) => '<strong>${m[1]}</strong>',
        );
    html.write('<p>$content</p>');
  }
  return page(doc.title, html.toString());
}

void main() {
  final output = Directory('build/web');
  if (!File('${output.path}/index.html').existsSync()) {
    throw StateError('웹 빌드를 먼저 완료해 주세요.');
  }
  for (final doc in LegalDoc.values) {
    File('${output.path}/${doc.name}.html').writeAsStringSync(policy(doc));
  }
  File('${output.path}/support.html').writeAsStringSync(
    page('이용 안내와 문의', '''
<p class="notice">초대받은 테스트 계정만 이용해 주세요. 실제 회원 정보와 사진을 입력하지 마세요.</p>
<h2>센터에서 7일간 연습할 때</h2>
<p><a href="pilot/">센터 파일럿 측정표 열기</a>에서 시작일과 트레이너 수를 정하세요. 이름이나 회원 정보 없이 수업 수와 기록 시간을 모을 수 있습니다. 앱과 따로 저장되므로 기기를 옮기기 전 백업하세요.</p>
<h2>처음 이용할 때</h2>
<p>센터에서 받은 초대 코드로 회원가입을 시작하세요. 메일 인증을 요청했다면 같은 기기와 브라우저에서 링크를 열고 초대 코드를 준비해 주세요. 이메일 발송 대상은 인증 서버 설정에 따라 제한될 수 있습니다.</p>
<h2>로그인이 어려울 때</h2>
<p>이메일 계정은 로그인 화면의 ‘비밀번호를 잊으셨나요?’를 이용하세요. 카카오와 Google 계정은 가입할 때 선택한 제공자로 로그인하세요. 메일이 도착하지 않으면 스팸함을 확인하고 운영자에게 문의하세요.</p>
<h2>도움이 필요할 때</h2>
<p>설정에서 ‘문의하기’를 선택하면 센터 관리자와 운영자가 확인합니다. 가입 전이거나 개인정보 열람·삭제를 요청하려면 운영자 ${escape(kOperatorName)}에게 이메일로 문의해 주세요.</p>
<p><a href="mailto:$kOperatorContact">$kOperatorContact</a></p>
<p>비밀번호, 인증 코드, 회원 이름, 건강정보, 사진은 보내지 마세요.</p>'''),
  );
  File('${output.path}/.nojekyll').createSync();
}
