# Gyman 디자인 시스템 — 에너제틱 스포츠

> 이 문서가 **디자인 결정의 단일 출처**다. 색·폰트·간격·형태를 바꿀 땐 여기부터 갱신하고,
> 구현체인 `src/app/lib/core/theme/app_theme.dart`(ColorScheme + 컴포넌트 테마)를 맞춘다.
> 시각/UI 결정 전 항상 이 문서를 먼저 읽는다.

## 제품 맥락
- **무엇:** 헬스장 PT 트레이너 앱. 트레이너(수업기록·회원관리·예약·재등록)와 회원(예약·기록열람·동기부여)이 함께 쓴다.
- **무드:** 에너제틱 스포츠 — 생동감 있고 동기부여되지만, 트레이너의 데이터 화면에서 시끄럽지 않게.
- **핵심 원칙(한 줄):** 에너지는 **볼트 라임 한 색**으로만, 나머지 무게는 **잉크 블랙 + 여백 + 큰 숫자**가 잡는다.

## 2026-12-16 화면별 적용 기준

- **예약·일정·두 홈·근무표**는 밝은 수업표를 기준으로 한다. 시스템 다크 모드도 지원한다. 날짜와 시간을 같은 폭의 숫자로 맞추고, 선택은 라임 배경과 체크 또는 굵은 글씨로 구별한다. 본문과 선택하지 않은 칸에는 중립색을 쓴다.
- **회원 예약**은 주간 날짜와 연속된 시작 시각을 한 화면에 둔다. 예를 들어 15시 50분과 16시는 시간대를 바꾸지 않고 고른다. 하단에 선택 구간과 승인 절차를 표시한다.
- **트레이너 일정**은 하루를 기준으로 정렬한다. 모든 날짜의 승인 대기 목록은 건수를 눌러 연다. 수업 사이 간격은 예약 가능 여부와 구분한다. 홈과 일정은 같은 수업 상태를 쓴다.
- **운동 기록·변화 추이**는 차콜 바탕에 현재 수치와 단위를 구별하고 라임으로 핵심 동작과 그래프를 강조한다. 종목을 확실히 구분할 수 있을 때만 직전 기록과 비교한다.
- 화면별 검증과 비교는 [개편 기록](docs/design_review/implementation.md)에 남긴다. 아래 과거 결정과 겹치는 경우 이번 기준이 우선한다.

## 결정적 규칙 — 볼트 라임 사용법
볼트 라임(`#C6FF00`)은 밝은 배경 위에서 **텍스트/아이콘 색으로 쓰면 WCAG 대비가 무너져 안 보인다**(리서치 검증).
따라서 라임은 **"채우기(fill) 배경 + 그 위 잉크색 글씨"로만** 쓴다.

- ✅ 스트릭 블록 배경, "임박" 칩 배경, 프로그레스 게이지 채움, 라임 CTA 버튼(`AppTheme.voltButtonStyle`)
- ❌ 라임으로 된 본문/제목 텍스트, 라임 아이콘(라이트 배경 위), 라임 얇은 테두리

## 컬러
구현: `AppTheme` 상수 + `ColorScheme`(`_scheme`). 라이트는 강조=잉크(차분), 다크는 강조=볼트(전기적).

| 토큰 | HEX | ColorScheme 역할 | 용도 |
|------|-----|------------------|------|
| Ink | `#16181D` | (light) `primary` / `onTertiaryContainer` | 텍스트·기본 버튼·라이트 강조·라임 위 글씨 |
| Volt | `#C6FF00` | `tertiaryContainer` / (dark) `primary` | 강조 채우기 전용 |
| Canvas (light) | `#F4F5F3` | `scaffoldBackgroundColor` | 앱 배경 |
| Surface (light) | `#FFFFFF` | `surface` / 카드 | 카드·시트·다이얼로그 |
| Line (light) | `#E6E7E3` | 카드/디바이더 경계 | 그림자 대신 얇은 선으로 구획 |
| Canvas (dark) | `#0F1012` | `scaffoldBackgroundColor` | 다크 앱 배경 |
| Surface (dark) | `#16181D` | `surface` | 다크 카드 |
| Line (dark) | `#262930` | 경계 | 다크 구획선 |
| Error | `#E5484D` (dark `#FF6169`) | `error` | 상태·경고 |

- **다크 모드**: `ThemeMode.system`으로 자동. 다크에선 `primary=Volt`라 강조 텍스트/버튼이 라임으로 살아난다(다크 배경 대비 안전).

## 타이포그래피
- **폰트: Pretendard** (가변폰트 단일 파일 `assets/fonts/PretendardVariable.ttf`, OFL). `fontFamily: 'Pretendard'` 전역 적용.
  - google_fonts 미사용(오프라인 동작 + deps 지침). 라이선스: `assets/fonts/OFL.txt`.
- **위계(Material 3 textTheme + Pretendard):**
  - 핵심 숫자(잔여 횟수·오늘 수업 건수): `displaySmall`~ 초대형, `FontWeight.w800`, `tabular` 느낌으로 크게.
  - 헤드라인/인사말: `headlineSmall` w800, 자간 `-0.02em`.
  - 앱바 타이틀: w800 / 19px / 자간 `-0.2`.
  - 본문: 기본(w400~500). 보조 텍스트는 `onSurfaceVariant`.
  - 리스트 타이틀: w700 / 15px.

## 형태 · 간격
- **라운드:** 카드 `20`, 버튼/입력칸/칩 `12`, 다이얼로그 `20`.
- **카드:** `elevation 0` + 얇은 경계선(`Line`) + `surfaceTint` 투명. 그림자 대신 선으로 구획(플랫·클린).
- **간격:** 화면 패딩 `16`, 카드 내부 `16~18`, 카드 사이 `14~16`.
- **아이콘:** Material `*_outlined` 라인 아이콘. **이모지를 섹션 마커로 쓰지 않는다**(AI-slop). 유일한 예외 없음 — 스트릭도 `Icons.bolt`.

## 컴포넌트 (app_theme.dart 컴포넌트 테마)
- **기본 CTA:** `FilledButton` = 잉크(라이트)/볼트(다크), 라운드 12.
- **라임 CTA:** 강조가 필요한 버튼만 `AppTheme.voltButtonStyle`(라임 배경 + 잉크 글씨) 명시.
- **볼트 블록:** "에너지 한 방" 요소(회원 홈 스트릭). `Material(color: AppTheme.volt, radius 20)` + 잉크색 글씨/아이콘. 라이트/다크 공통 고정.
- **잉크 블록:** 집중이 필요한 트레이너 요소(재등록 관리 등)에 near-black 배경 + 흰 글씨 + 라임 강조 수치.
- **배지/칩:** 안읽음·대기 건수는 `errorContainer`, "임박" 등 긍정 강조는 볼트 칩.
- **메뉴 그리드(`core/widgets/app_menu_grid.dart`):** 홈 "바로가기"는 `ListTile` 세로 나열(=설정 화면 같은 밋밋함) 대신 **아이콘 칩 + 라벨 2열 격자 타일**로. 타일=카드 톤(surface + `AppTheme.lineColor` 테두리 + 라운드 16). 화면당 대표 액션 1개만 `highlight`=볼트 채우기(회원=예약 신청). 배지는 타일 우상단 카운트 필. 회원·트레이너 홈이 공유.

## 브랜드 마크 · 앱 아이콘 · 스플래시
- **마크 = 볼트 라임 번개(bolt)** 위에 잉크 블랙. 앱 무드("에너지=볼트 라임 한 색")를 한 글리프로 압축. 날카로운 지그재그 폴리곤 = 스포티/에너제틱.
- **앱 아이콘:** 잉크 배경 + 번개(텍스트 없음 — 작게 축소돼도 읽히도록). 안드로이드는 adaptive(foreground=번개 / background=잉크 `#16181D`) + 구버전 폴백. iOS/web은 실사용 타깃 아니라 미생성.
- **스플래시:** 잉크 배경(라이트/다크 공통 — 브랜드 스플래시는 항상 다크) + `번개 + GYMAN` 워드마크(Pretendard w800). 안드로이드 12+는 OS 규격상 번개 마크만.
- **소스 = `src/app/tool/brand/gen_brand.py`** (Pillow 절차 생성). 색/모양/워드마크를 바꾸면 이 스크립트를 고치고 재생성:
  `python tool/brand/gen_brand.py` → `dart run flutter_launcher_icons` → `dart run flutter_native_splash:create`.
  결과물 `assets/brand/*.png`는 빌드 타임 입력일 뿐(런타임 번들 아님, `flutter:assets` 미등록).

## 미리보기
- 디자인 피치 보드(초기 회원/트레이너 홈 목업): https://claude.ai/code/artifact/53aa62a1-f61a-4d70-8756-ee62d36f4752
- 홈 격자+히어로 목업(라이트/다크, 2026-07-16): https://claude.ai/code/artifact/8c0827aa-e68a-410d-912d-4ed42e569048
- 회원 목록 재설계 목업(라이트/다크, 2026-07-16): https://claude.ai/code/artifact/f4d06333-8a76-4bc2-9741-6fddd741602c
- 회원 상세 계약·최근수업 섹션 목업(라이트/다크, 2026-07-16): https://claude.ai/code/artifact/7fb9848d-07b3-45ae-8c18-c5ed300dd7f6

## 결정 로그
| 날짜 | 결정 | 근거 |
|------|------|------|
| 2026-07-15 | 초기 디자인 시스템 확정: "블랙 + 볼트 라임" 에너제틱 스포츠 | 기존 = Flutter 기본 Indigo 시드(디자인 전무). 사용자 선택 = 에너제틱 스포츠. 리서치: near-black+단일 하이에너지 강조+큰 숫자가 피트니스 앱 공식이나, 라임은 fill 전용이어야 대비 안전. |
| 2026-07-15 | Pretendard 채택 | 한국어 앱 표준·가변폰트·OFL. 테마 주석에도 후보로 예정돼 있었음. |
| 2026-07-16 | 트레이너 홈에 "오늘 할 일" 잉크 히어로 도입 | 회원 홈(볼트 스트릭 히어로)과 달리 트레이너 홈은 카드만 있어 밋밋 → 흩어진 배지 카운트(승인·검수·채팅)를 잉크 블록 + 볼트 큰 숫자 하나로 집약. 배지=네비게이션 / 히어로=총량 으로 역할 분리(중복 아님). 잉크 블록은 다크에서 canvas와 명도가 가까워 볼트 얇은 테두리로 분리(라임 테두리는 다크에서만 안전). |
| 2026-07-16 | 홈 메뉴를 세로 리스트 → 2열 격자 컴포넌트(`AppMenuGrid`)로 | 사용자 피드백: `ListTile` 나열이 "일자 목록"처럼 밋밋해 실제 앱 느낌·검증이 어려움. 아이콘 칩+라벨 격자 타일로 밀도·스캔성 확보. 회원/트레이너 공용 컴포넌트라 톤 일관. 대표 액션 1개만 볼트 강조로 시선 유도. |
| 2026-07-16 | 회원 목록/상세를 디자인 시스템에 정렬 | 목록: `ListTile`+`Divider` → 카드 타일(홈 격자와 같은 `menuTileSurface`/`menuTileBorder` 톤, 다크에서 배경에 안 묻힘) + "전체/관리 필요" 큰 숫자 요약(관리 필요>0 → `error`색). 상세: 하드코딩 `Colors.green`(가입 체크)·`Colors.red`(삭제) → 테마색(`primary`/`error`)으로 교체해 다크 함정 제거, 로컬 `_NotFoundView` → 공용 `AppEmptyView`. 링크 상태는 "예외에 집중" 원칙 — 미가입만 회색 칩, 가입 완료는 무표식. |
| 2026-07-16 | 회원 상세 계약·최근수업 섹션 정렬 | 계약: 제목에 묻혀 있던 "잔여 N회"를 `headlineMedium` w800 **큰 숫자**로 승격(트레이너 최다 조회 값), 잔여/총 비율을 **볼트 세션 게이지**로(DESIGN.md 승인 fill 용도). 활성=강조색·소진=회색. 최근수업: 상태 배지의 `Colors.amber/red/orange.shade100`(다크 카드 위 밝은 블록 함정)을 `renewalAlertStyle`처럼 밝기별 분기로 교체, 통증 칩 `Colors.deepOrange`·삭제 `Colors.red`도 동일 정리. |
| 2026-07-16 | 세션 상태 배지 공용화(`SessionStatusBadge`) + 예약 화면 정렬 | 상태→색 매핑이 예약 화면·최근수업에 **복제**돼 한쪽만 고치면 톤이 어긋나던 것을 `session_log/session_status_badge.dart` 한 곳으로 추출(밝기별 분기 내장). 예약 화면: 승인대기 앰버 블록(`Colors.amber.shade50/200/900`) 다크 대응 분기, 로컬 `_ErrorView`/`_EmptyView` → 공용 `AppErrorView`/`AppEmptyView`. 상세 잔여 카드(인바디·수업영상) 삭제 버튼 `Colors.red` → `error`. 이로써 **트레이너 측 하드코딩 색 부채 소진**(남은 `renewal_alerts_card`는 이미 밝기 분기된 기준 패턴). |
| 2026-07-16 | 회원 측 화면 일괄 정렬 + `SessionStatusBadge`를 `core/widgets/`로 이전 | 세션 상태 배지는 회원·트레이너 공용 도메인 개념이라 `trainer/session_log/` → `core/widgets/session_status_badge.dart`로 이전(회원 예약 화면도 재사용, amber 하드코딩 제거). 회원 기록/셀프로그 "통증" `Colors.deepOrange`·삭제 `Colors.red` → 밝기 분기/`error`. 회원 수업영상 목록을 `ListTile`+`Divider` → 카드 행(내 기록·받은 안내와 톤 통일). 출석 달력의 PT/셀프 마커(파랑/주황)는 **범례 있는 2-카테고리 데이터 색**이라 색맹 안전 위해 브랜드색으로 바꾸지 않고 유지(의도적 예외 — 브랜드 크롬 아님). |
| 2026-07-16 | 트레이너 수업기록 화면 색 정리 → **앱 전체 하드코딩 색 다크 함정 소진** | `session_log_screen`·`manage_favorites_dialog`: 삭제 `Colors.red`→`error`, 로컬 에러뷰→`AppErrorView`, 저장 스피너 `Colors.white`→`onPrimary`(다크에선 버튼 배경=볼트라 흰 스피너가 대비 실패), 즐겨찾기 별 `Colors.amber`→`tertiary`("읽히는 볼트" 라이트=딥올리브/다크=볼트). 이로써 `renewal_alerts_card`(밝기 분기 기준 패턴) 외 하드코딩 색 전무. |
| 2026-07-16 | 남은 화면(채팅·AI검수·관리자·설정·faq·약관·auth) 감사 → 정렬 확인 | 나머지 전 화면을 훑어 **디자인 시스템이 이미 스며 있음**을 확인(테마 role·카드·공용 상태뷰). 유일한 수정: 트레이너 채팅 목록 안읽음 배지 솔리드 `error` → `errorContainer`(홈 격자 배지·DESIGN.md 규칙과 통일). 설정=그룹형 `ListTile`(정석), 채팅 전체화면 뷰어 black/white(사진 뷰어 관례), 출석 달력 PT/셀프 2색(데이터 인코딩)은 **의도적 유지**. → 화면별 디자인 롤아웃 사실상 완료. |
| 2026-07-17 | 브랜드 아이덴티티 에셋(앱 아이콘 + 스플래시) 도입 | 화면 롤아웃은 끝났으나 런처 아이콘이 여전히 Flutter 기본(파란 로고)이라 앱의 첫인상 = 유일한 브랜드 공백. 마크 = 잉크 배경 위 볼트 라임 번개(무드 한 글리프 압축, 라임=어두운 배경 위라 대비 안전). 아이콘엔 워드마크 배제(소형 가독성), 스플래시엔 `번개+GYMAN`(Pretendard w800). PNG는 절차 생성기(`tool/brand/gen_brand.py`, Pillow)로 뽑아 소스 추적 가능하게 유지 → `flutter_launcher_icons`/`flutter_native_splash`로 네이티브 반영. iOS/web은 미타깃이라 제외, `android:label` gyman→Gyman. |
| 2026-12-16 | 밝은 수업표와 차콜 운동 기록을 함께 적용 | 회원과 트레이너가 같은 날짜 선택 규칙을 사용하고, 운동할 때는 직전 기록과 현재 값을 함께 확인한다. |
