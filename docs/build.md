# 빌드·실행 (개발자)

## 요구 사항

- 실행 최소 환경: **macOS 13.0(Ventura) 이상** (개발·빌드도 최신 macOS와 전체 Xcode 권장)
- **Xcode** (SwiftUI 앱은 `xcodebuild`에 전체 Xcode가 필요한 경우가 많음)

## Xcode에서

1. 저장소를 클론합니다.
2. `KillEverybodyApp/KillEverybodyApp.xcodeproj`를 엽니다. 처음 열면 **Swift Package(Sparkle)** 를 받느라 잠시 걸릴 수 있습니다.
3. 스킴 **KillEverybodyApp** → **Run (⌘R)**.

## 명령줄 (서명 끔)

```bash
cd KillEverybodyApp
xcodebuild -scheme KillEverybodyApp -configuration Debug build CODE_SIGNING_ALLOWED=NO
```

산출물은 `…/Build/Products/Debug/killeverybody.app` (또는 Release)입니다. 로그의 `BUILD_DIR` / DerivedData를 참고하세요.

**GitHub Releases DMG**(`KillEverybody-macOS.dmg`)를 열면 **`killeverybody.app`** 옆에 **`killeverybody-cli`** 실행 파일도 같이 들어 있습니다(Sparkle 업데이트로 받는 DMG도 동일).

## CLI (`killeverybody-cli`)

GUI 없이 **같은 후보 수집 로직**을 터미널에서 돌릴 수 있습니다. 소스는 `KillEverybodyApp/KillEverybodyCLI/`이고, Xcode 스킴 **KillEverybodyCLI**로 빌드하면 `killeverybody-cli` 실행 파일이 나옵니다.

```bash
cd KillEverybodyApp
xcodebuild -scheme KillEverybodyCLI -configuration Debug build CODE_SIGNING_ALLOWED=NO
# DerivedData 기본 경로에서 Products/Debug/killeverybody-cli 를 찾거나, -derivedDataPath 로 고정하세요.
```

**기본은 `--dry-run`**: 후보만 출력하고 `SIGKILL`은 보내지 않습니다. 실제 종료는 `--execute --yes`가 필요합니다.

```bash
/path/to/killeverybody-cli --dry-run
/path/to/killeverybody-cli --dry-run --json
/path/to/killeverybody-cli --aggressive --dry-run
# 앱에서보낸 정책 JSON과 동일한 예외·메뉴바 번들 병합:
/path/to/killeverybody-cli --policy ./policy.json --dry-run
```

`--help`에 전체 옵션이 있습니다.

### 정책 파일만 확인하기

```bash
/path/to/killeverybody-cli --check-policy ./policy.json
/path/to/killeverybody-cli --check-policy ./policy.json --json
```

`--check-policy`는 실행 중인 앱을 조회하거나 종료하지 않습니다. 정책 파일을 읽고 **적당히 죽이기**에 적용할 번들 ID를 한 줄씩 보여 줍니다. 앞뒤 공백과 중복을 제거하고, 같은 ID에 해당하는 출처를 모두 표시합니다. `exempt`는 예외 앱, `menubar`는 메뉴바로 지정한 앱, `preset`은 기본 보호 목록입니다.

JSON의 `rules`에는 각 `bundleID`와 `sources`가 들어 있습니다. 파일 형식이나 버전이 맞지 않거나 2 MiB를 넘으면 종료 코드 2를 반환합니다. 다른 실행 옵션과 함께 쓸 수 없습니다.

설치 여부나 실제 보호 상태는 검사하지 않습니다. 시스템 보호 목록, LSUIElement, 상위 앱의 보호까지 반영한 종료 후보는 `--policy ./policy.json --dry-run`으로 확인합니다.

저장소 루트에서 `python3 scripts/test-cli-policy.py /path/to/killeverybody-cli`를 실행하면 정책 검사를 자동으로 테스트합니다.

## 타입 검사만 (Xcode 없이 시도)

```bash
./scripts/smoke-check.sh
```

전체 Xcode가 없으면 여기서도 실패할 수 있습니다.

## README 히어로 아이콘

GitHub는 README 안의 `<img>`에 **CSS `style`(border-radius 등)을 적용하지 않습니다.** 상단 둥근 아이콘은 미리 마스크한 PNG(`docs/readme-app-icon.png`)를 씁니다.

마스크는 **SwiftUI `RoundedRectangle(..., style: .continuous)`** 와 같은 연속 곡률 베지어(맥·iOS 앱 아이콘 크롬과 동일 계열, macOS 26 포함)입니다. 단순 `rounded_rectangle`이 아닙니다.

앱 아이콘 에셋을 바꾼 뒤 아래를 한 번 실행하세요 (Pillow 필요: `pip install pillow`).

```bash
python3 scripts/generate-readme-icon.py
```
