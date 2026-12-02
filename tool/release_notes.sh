#!/usr/bin/env bash
set -euo pipefail

head=$(git rev-parse --verify "${1:-HEAD}^{commit}")
if [[ $(git rev-parse --is-shallow-repository) == true ]]; then
  echo 'Release notes require the full Git history and release tags.' >&2
  exit 1
fi
previous=
if git rev-parse --verify --quiet "$head^" >/dev/null; then
  previous=$(git describe --first-parent --tags --abbrev=0 --always \
    --match 'v[0-9]*.[0-9]*.[0-9]*+[0-9]*' "$head^")
fi
if [[ "$previous" == v* ]]; then
  printf '## 自 `%s` 以来的提交\n\n' "$previous"
  range="$previous..$head"
else
  printf '## 首个版本的提交\n\n'
  range=$head
fi
git log --no-merges --format='- `%h` %s' "$range"
