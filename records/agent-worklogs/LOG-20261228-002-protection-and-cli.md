# LOG-20261228-002: 중첩 앱 보호와 CLI 옵션 충돌 검사

Opened: 2026-12-28 03-02-48 KST
Recorded by agent: killeverybody-r20

## Metadata

- 기준 커밋 `11e31f74`, 브랜치 `mtb2/killeverybody-r3-deep-deslop`, Swift 6.4.2 arm64, Xcode 27.2

## Task

종료 후보와 LaunchAgent 판정에서 보호 범위가 어긋나는 경우를 재현하고, CLI에서 상충하는 명령을 거부하도록 했다.

## Scope

공유 번들 판정, 단일 앱 선택, 앱과 CLI의 LaunchAgent 필터, CLI 인자 처리, 정책 정규화와 테스트를 변경했다. UI와 Sparkle 설정은 변경하지 않았다.

## Entry 2026-12-28 03-05-41 KST

- 기준 소스의 임시 복사본에서 비공개 행의 번들 목록과 서비스 필터를 테스트에 노출했다. 3중 앱 경로에서 중간 앱이 빠졌다. 수정 후 `scripts/regression-check.swift`에서 안쪽부터 3개를 모두 확인했다. 프로세스와 LaunchAgent가 예외 ID와 LSUIElement 판정을 공유한다. 중복 번들 쌍을 만들던 행 속성은 제거했다.
- 동일 경로에 없는 번들 ID를 지정해도 실제 목록 조회에서 후보 1개가 반환됐다. 이제 경로와 소유 앱 ID가 모두 맞아야 한다. 읽기 전용 회귀 검사는 후보 앱이 없는 환경에서 이 항목만 건너뛴다.
- 기준 CLI에서 `--execute --dry-run`이 성공했고 `--dry-run -m -a`가 강한 모드로 성공했다. 확인 플래그는 사용하지 않았다. 두 쌍 모두 순서와 무관하게 종료 코드 2를 확인했다. 인자 배열 복사와 별도 첫 요소 제거를 슬라이스의 popFirst로 통합했다.

## Entry 2026-12-28 03-07-11 KST

- 임시 빌드에서 서비스 폴더를 가짜 plist 4개로 고정하고 launchctl 함수를 호출 기록으로 대체했다. 기준은 4개 모두를 해제 대상으로 골랐다. 수정 후 일반 모드는 일반 헬퍼만, 강한 모드는 고정 보호 이름을 제외한 3개만 골랐다. Swift 회귀 검사에 예외 ID, 메뉴 앱, 심볼릭 링크, 고정 보호 이름과 앱 밖 경로를 포함했다.
- `scripts/smoke-check.sh`, `scripts/regression-check.swift` 상단의 swiftc 검사, 두 스킴의 서명 없는 Debug 빌드, Sparkle 2.11.1 포함 확인과 `scripts/test-cli-policy.py`를 통과했다. 기존 LSSharedFileList 사용 중단 경고가 남는다.
- CLI JSON dry-run에서 일반 145개와 강한 모드 338개 모두 개수, 고유 PID와 정렬을 확인했다. 일반 후보의 번들 ID 22개를 예외로 둔 파일을 `--check-policy`로 확인한 뒤 같은 ID가 일반 후보에 0개 남았다. 실제 종료·재개, 관리자 재시도, 서비스 해제와 앱 GUI 조작은 실행하지 않았다.
