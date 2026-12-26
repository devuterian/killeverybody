# LOG-20261227-001: CLI 정책 파일 검사

Opened: 2026-12-27 03-15-22 KST
Recorded by agent: killeverybody-feat

## Metadata

- Run type: worker
- Base: `b377e8e`

## Task

기존 `--policy`는 예외와 프리셋을 합친 뒤 종료 후보만 출력해서 실행 중이지 않은 앱의 규칙이나 중복된 보호 출처를 확인하기 어려웠다.

## Scope

- CLI, 사용 예시, 자동 테스트만 추가했다. GUI와 종료 대상 판정 기준은 유지했다.

## Entry 2026-12-27 03-17-58 KST

- 변경 전 Debug CLI에서 `--check-policy sample.json`은 `unknown argument --check-policy`로 종료 코드 2를 반환했다.
- `KillEverybodyCLI.swift`에서 `--check-policy PATH [--json]`은 기존 정책 읽기와 번들 ID 병합을 공유하고 프로세스 조회 전에 반환한다. `printPolicyCheck`가 출처를 표시한다. 사용법은 `docs/build.md`에 추가했다.
- `./scripts/smoke-check.sh`와 Xcode 27.2의 앱·CLI Debug 빌드(`CODE_SIGNING_ALLOWED=NO`) 통과. Sparkle 2.11.1 임베드를 확인했다. 기존 SharedFileList 사용 중단 경고는 유지했다.
- `python3 scripts/test-cli-policy.py "$CLI"` 결과 `CLI policy checks passed`. 공백·중복, 세 출처 중첩, 이전 버전 키, 버전 충돌, 2 MiB와 초과 1바이트, 형식 오류, 옵션 충돌과 원본 보존을 검사했다.
- `--dry-run --json`의 후보 수와 배열 길이가 일치했다(최종 검사 160개). Finder 예외 파일로 대조한 Finder 후보 수는 기본 1개, 정책 적용 0개, 같은 정책의 강한 모드 1개, 정책 해제 1개였다. 실제 종료와 LaunchAgent 변경은 하지 않았다.
- `./scripts/check-commit-standards.sh` 통과.
