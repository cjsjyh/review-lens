# ReviewLens

GUI로 코드 리뷰를 돕는 macOS 앱. 변경사항을 설명해주고, 문제가 생길 수 있는 곳을 찾아 알려줍니다.

## 기능

1. **입력**: 세 가지 방식 중 고릅니다. 변경사항은 `gh pr diff` / `git diff base...target` 으로 불러옵니다.
   - `PR 주소`: PR 주소(GitHub / GitHub Enterprise)를 한 줄에 하나씩 입력합니다. 여러 개를 넣으면 PR마다 탭이 열립니다.
   - `PR 선택`: 저장소(`owner/repo`, 사내 GitHub은 `host/owner/repo` 또는 저장소 주소)를 입력하면 최근 열린 PR 10개를 불러옵니다. "더 불러오기"로 10개씩 더 가져오고, 체크박스로 리뷰할 PR을 고릅니다. 목록 위 메뉴로 승인 상태(승인됨 · 변경 요청 · 승인 전)와 담당자(Assignee)에 따라 걸러 볼 수 있습니다. 입력한 저장소는 다음 실행 때도 남아 있습니다.
   - `브랜치 비교`: 로컬 저장소의 base·target 브랜치를 비교합니다.
   - PR을 여러 개 고르면 실행 방식을 정합니다. `동시에 (병렬)`는 모두 한 번에 분석하고, `하나씩 (순차)`는 앞 리뷰가 끝나면 다음을 시작합니다. 순차일 때 차례를 기다리는 탭은 시계 아이콘으로 표시되고, 닫으면 건너뜁니다.
2. **PR 전체 설명**: 개요, 핵심 변경, 리뷰 포인트, 전체 위험도
3. **코드 동작 설명**: diff의 각 hunk 바로 위에 Claude의 설명 표시. 변경 부분 위·사이·아래의 변경 없는 코드는 "위로/아래로 20줄", "모두 펼치기"로 이어서 볼 수 있음 (모든 보기 모드)
4. **잠재적 문제**: 문제가 될 줄에 표시 + 영향/제안. 변경 범위 밖(호출부 등)의 문제는 개요에 "변경 범위 밖"으로 표시
5. **Claude 질문 창**: 분석 세션을 이어서(`--resume`) 질문. hunk/이슈 카드의 말풍선 버튼으로 해당 위치를 인용해 질문
6. **보기 모드** (탭 아래 헤더 가운데): `설명` 변경 설명만 · `리뷰` 문제사항 목록 + 코멘트 등록(문제마다 왼쪽 화살표로 접기, 상단 "모두 접기/펼치기") · `통합` 둘 다
7. **PR 코멘트 등록**: 문제사항을 체크하고 "PR 코멘트로 등록"을 누르면 등록 창이 뜹니다. 리뷰 종류(코멘트 / 승인 / 변경 요청)를 고르고, 메인 코멘트와 각 코드 코멘트를 마지막으로 고친 뒤 등록합니다. diff 안의 문제는 해당 코드 줄에, diff 밖 문제는 메인 코멘트 아래에 들어갑니다. 문제를 고르지 않고 메인 코멘트만 쓰거나 승인만 할 수도 있습니다. 브랜치 비교 모드에서는 마크다운 복사만 가능
8. **파일 목록 필터**: 사이드바 상단 입력창. 일반 텍스트(공백으로 구분한 단어 모두 포함) 또는 `.*` 버튼을 켜서 정규식(대소문자 무시). 체크리스트 버튼으로 표시할 파일을 직접 고르거나 확장자·테스트 파일 단위로 켜고 끌 수 있음. 파일 우클릭 → "이 파일만 보기" / "목록에서 숨기기"
9. **확인 완료 체크**: 파일 왼쪽 체크박스, 또는 diff 상단 "확인 완료 → 다음" (⇧⌘↩, 다음 미확인 파일로 이동). 확인한 파일은 목록 하단 "확인 완료" 섹션으로 모임
10. **질문 창 접기/펼치기**: 탭 아래 헤더 오른쪽 버튼, 질문 창 상단 `»` 버튼, 또는 ⌘J. 파일 목록도 헤더 왼쪽 버튼(⌃⌘S)으로 접을 수 있음
11. **커스텀 리뷰 프롬프트**: 설정(⌘,) 또는 시작 화면의 "편집…". 기본 프롬프트가 채워져 있고 자유롭게 수정 가능, "기본 프롬프트로 되돌리기" 지원. 출력 형식·diff 등 화면 표시에 필요한 부분은 자동으로 붙음
12. **최근 리뷰 히스토리**: 시작 화면 오른쪽 목록. 클릭하면 diff·분석 결과·확인 표시·코멘트 편집 내용·질문 기록까지 그대로 열리고, 질문은 이전 Claude 세션을 이어서 진행. 우클릭 → "최신 변경사항으로 새로 리뷰" / "기록 삭제". 저장 위치: `~/Library/Application Support/ReviewLens/History/` (최근 100개)

13. **탭으로 여러 리뷰 동시 진행**: 창 상단 탭 바에서 `+` 또는 ⌘T 로 새 탭을 열어 리뷰를 여러 개 동시에 분석·질문할 수 있습니다. 탭마다 상태가 독립적이고, 탭 아이콘으로 상태를 표시합니다 (분석 중 스피너, 답변 중 말풍선, 문제 있음 주황, 문제 없음 초록). 다른 탭을 보고 있어도 작업은 계속됩니다. 작업 중인 탭을 닫으면 확인을 묻고, 닫으면 그 탭의 Claude 작업이 중단되며 진행 상태는 히스토리에 저장됩니다. 이미 탭에 열린 리뷰를 히스토리에서 누르면 그 탭으로 이동합니다. 모델·리뷰 프롬프트·히스토리는 모든 탭이 공유합니다.
14. **연결된 Claude 계정 표시**: 탭 바 오른쪽 끝에 `claude` CLI가 로그인된 계정(이메일)이 표시됩니다. 누르면 조직·플랜·인증 방식·로그인 만료 시각을 보여주고, 로그인이 안 되어 있으면 `claude auth login` 안내가 나옵니다. 설정(⌘,)에서도 볼 수 있고, 앱으로 돌아올 때 자동으로 다시 확인합니다 (`claude auth status`).

### 단축키

| 키 | 동작 |
|---|---|
| ⌘T | 새 탭 |
| ⌘W | 탭 닫기 (마지막 탭이면 창 닫기) |
| ⌃Tab / ⌃⇧Tab | 다음 / 이전 탭 |
| ⌘1 … ⌘8, ⌘9 | 해당 번호 탭, 마지막 탭 |
| ⌘N | 새 창 |
| ⇧⌘N | 현재 탭을 처음 화면으로 (진행 중인 분석은 취소) |
| ⌘, | 리뷰 프롬프트 / 모델 설정 |
| ⌘J | Claude 질문 창 접기/펼치기 |
| ⌃⌘S | 파일 목록 접기/펼치기 |
| ⇧⌘↩ | 현재 파일 확인 완료 → 다음 파일 |
| ↩ (또는 ⌘↩) | 질문 전송 |
| ⇧↩ | 질문 입력 중 줄바꿈 |
| ⌘↩ | PR 주소 모드에서 리뷰 시작 (입력창의 ↩는 줄바꿈) |

모델은 기본(Claude Code 설정) · Fable · Opus · Sonnet · Haiku 중 선택합니다.

## 다운로드

[Releases](https://github.com/cjsjyh/review-lens/releases)에서 `ReviewLens-<버전>-macos-universal.zip` 을 받아 압축을 풀고 `ReviewLens.app` 을 `/Applications` 로 옮기세요 (Apple Silicon / Intel 공용).

Apple 공증(notarization)을 받지 않은 ad-hoc 서명 앱이라 처음 실행 시 경고가 뜹니다. Finder에서 우클릭 → 열기, 또는:

```bash
xattr -dr com.apple.quarantine /Applications/ReviewLens.app
```

실행에는 아래 요구사항의 `claude` / `gh` CLI 로그인이 필요합니다.

## 요구사항

| 항목 | 용도 | 확인 / 설치 |
|---|---|---|
| macOS 14 이상 | 실행 | |
| Xcode Command Line Tools (Swift 5.10+) | 빌드 (Xcode 앱은 필요 없음) | `xcode-select --install` · 확인: `swift --version` |
| Claude Code CLI (`claude`), 로그인된 상태 | 분석·질문 (별도 API 키 불필요) | https://claude.com/claude-code · 확인: `claude --version` |
| GitHub CLI (`gh`), 로그인된 상태 | PR 주소 · PR 선택 모드, PR 코멘트 등록 | `brew install gh` · `gh auth login --hostname <host>` · 확인: `gh auth status` |
| git | 브랜치 비교 모드 | macOS 기본 포함 |

앱은 터미널에 로그인된 `gh` / `claude` 계정을 그대로 사용합니다. Finder에서 실행하면 `~/.zshrc` 의 환경변수(`GH_TOKEN`, `ANTHROPIC_API_KEY` 등)는 적용되지 않으니, `gh auth login` 과 Claude Code 로그인으로 인증해 두세요.

## 빌드 / 실행

모든 명령은 프로젝트 루트(`review-lens/`)에서 실행합니다.

### 앱 빌드 (권장)

```bash
./scripts/build-app.sh
```

release 빌드 → `build/ReviewLens.app` 생성 (Apple Silicon + Intel universal, 아이콘 포함, ad-hoc 서명).

배포용 zip 과 SHA-256 체크섬까지 만들려면:

```bash
./scripts/build-app.sh --zip
```

→ `build/ReviewLens-<버전>-macos-universal.zip`, `.sha256`. 버전은 `scripts/build-app.sh` 의 `CFBundleShortVersionString`.

```bash
open build/ReviewLens.app
```

### 설치

```bash
cp -R build/ReviewLens.app /Applications/
```

다른 Mac에 복사했을 때 "확인되지 않은 개발자" 경고가 뜨면 Finder에서 우클릭 → 열기, 또는:

```bash
xattr -dr com.apple.quarantine /Applications/ReviewLens.app
```

### 개발 중 실행

```bash
swift build
```

```bash
swift run ReviewLens
```

`swift run` 으로 실행하면 Dock 아이콘은 기본 아이콘으로 보입니다 (번들이 아니므로).

### 헤드리스 CLI (파이프라인 확인용)

```bash
swift run review-cli --repo ~/code/my-repo --base main --target feature/x
```

```bash
swift run review-cli --repo ~/code/my-repo --base main --target feature/x --analyze
```

```bash
swift run review-cli --pr https://github.com/owner/repo/pull/123 --repo ~/code/repo --analyze --model sonnet
```

```bash
swift run review-cli --pr https://github.com/owner/repo/pull/123 --analyze --comments-dry-run
```

| 옵션 | 설명 |
|---|---|
| `--pr <url>` | PR 주소로 로드 |
| `--repo <path>` | 로컬 저장소 (브랜치 모드는 필수, PR 모드는 선택) |
| `--base` / `--target` | 브랜치 비교 |
| `--analyze` | Claude 분석 실행 (없으면 diff 파일 목록만 출력) |
| `--model <fable\|opus\|sonnet\|haiku>` | 모델 지정 (기본: Claude Code 설정) |
| `--comments-dry-run` | 등록될 PR 리뷰 JSON만 출력. **실제로 등록하지 않음** |
| `--history-roundtrip` | 히스토리 저장 → 복원이 원본과 같은지 확인 |
| `--account` | claude CLI에 로그인된 계정 요약 출력 (단독 사용) |

### 아이콘 다시 만들기

아이콘은 `scripts/make-icon.swift` 가 코드로 그립니다. 수정 후:

```bash
./scripts/make-icon.sh
```

`Resources/AppIcon.icns` 와 미리보기 `Resources/AppIcon.png` 가 갱신됩니다. 그다음 `./scripts/build-app.sh` 로 앱을 다시 빌드하세요. (Finder/Dock 아이콘이 바로 안 바뀌면 `killall Dock`)

### 정리

```bash
rm -rf .build build
```

리뷰 히스토리까지 지우려면:

```bash
rm -rf ~/Library/Application\ Support/ReviewLens
```

## 동작 방식

- Claude에게는 `--tools Read,Grep,Glob,Bash` 만 주고, Bash는 `git show/log/grep/diff/blame` 만 사전 허용합니다 (MCP 서버 미사용). 단, 사용자의 Claude Code 설정에 Bash 허용 규칙이 따로 있으면 그것도 적용됩니다. 앱은 저장소를 checkout 하거나 수정하지 않습니다.
- 로컬 저장소를 지정하면 Claude가 저장소 안에서 변경된 코드를 사용하는 곳을 찾아 영향 범위를 분석합니다. 작업 트리가 head 브랜치가 아니어도 `git show <head>:<path>` 로 확인합니다.
- diff는 hunk ID(`H<파일>.<번호>`)와 줄 번호를 붙여 전달하고, 응답의 위치를 실제 diff와 대조해 표시합니다.
- lock 파일·minified 파일은 화면에는 보이지만 Claude에게는 내용을 보내지 않습니다.

## 구조

```
Sources/
  ReviewCore/      Shell 실행, diff 파싱, PR/브랜치 로딩, Claude 연동
  ReviewLens/      SwiftUI 앱 (시작 화면, 파일 목록, diff+설명, 개요, 질문 패널)
  review-cli/      파이프라인 확인용 CLI
Resources/         AppIcon.icns, AppIcon.png
scripts/
  build-app.sh     .app 번들 빌드
  make-icon.sh     아이콘 생성 (make-icon.swift 실행 → iconutil)
```

## 라이선스

[MIT](LICENSE)
