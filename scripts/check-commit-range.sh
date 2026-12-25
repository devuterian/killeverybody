#!/bin/sh

set -eu

if [ "$#" -ne 2 ]; then
  echo "usage: $0 <base> <head>" >&2
  exit 2
fi

base=$1
head=$2

repo_root=$(cd "$(dirname "$0")/.." && pwd)
checker="$repo_root/scripts/check-commit-standards.sh"

# GitHub 태그 force-push 시 event.before 가 annotated tag 객체 SHA일 수 있다.
# rev-list A..B 는 커밋만 허용하므로 ^{commit} 으로 벗긴다.
peel_commit() {
  git -C "$repo_root" rev-parse --verify --end-of-options "$1^{commit}"
}

head_p=$(peel_commit "$head")
# A new ref has no previous tip. A rewritten tip may be absent even in a full clone.
if [ "$base" = "0000000000000000000000000000000000000000" ]; then
  commits=$head_p
elif base_p=$(peel_commit "$base" 2>/dev/null); then
  commits=$(git -C "$repo_root" rev-list "${base_p}..${head_p}")
else
  echo "check-commit-range: base ${base} not in this clone; checking head only" >&2
  commits=$head_p
fi

if [ -z "$commits" ]; then
  echo "No commits to check in range $base..$head"
  exit 0
fi

for commit in $commits; do
  tmp=$(mktemp)
  git -C "$repo_root" log -1 --format=%B "$commit" > "$tmp"
  if ! "$checker" "$tmp"; then
    echo >&2
    echo "Offending commit: $commit" >&2
    rm -f "$tmp"
    exit 1
  fi
  rm -f "$tmp"
done

echo "Commit standards passed for range $base..$head"
