#!/bin/bash
# Prints the key that decides whether check-scripts.sh may skip scripts/selftest.sh (#61): one hash of everything
# selftest's result depends on. Usage: ./scripts/selftest-key.sh (run in the flow directory)
#
# selftest takes about 20 seconds and runs before every phase, but its result only changes when one of these changes:
#   - the flow's files: what git tracks plus new files that are not ignored, as they are in the working tree
#     (path, contents and the executable bit; selftest runs the scripts). Ignored files (tmp/, .env) are not included
#   - the tools: bash (the /bin/bash the scripts run with and the bash on PATH), git and jq versions, whether go and gofmt /
#     git subtree / ssh-keygen are there (selftest skips some tests without them), the OS, and PATH itself
#     (GNU sed / grep / awk put first on PATH behave differently from the BSD ones)
#   - the variables the Makefile exports (project settings and notification settings). selftest is written not to depend
#     on them, but they reach it, so a change in them runs it again rather than trusting that
# Contents are hashed with git hash-object so that this needs nothing beyond git (no shasum / sha256sum split between OSes).
# Only the hash is printed, so the notification secrets among the exported variables are not written anywhere.
# Exits non-zero when it cannot compute the key; the caller then runs selftest.
set -uo pipefail

[ -f Makefile ] && [ -f scripts/selftest.sh ] || { echo "selftest-key: run in the flow directory." >&2; exit 1; }

# Each file as "<blob hash> <x or -> <path>". git ls-files lists only what is under the current directory (the flow)
list=$(git ls-files -z --cached --others --exclude-standard | while IFS= read -r -d '' f; do
  [ -f "${f}" ] || continue   # a tracked file deleted in the working tree (the deletion still changes the list)
  if [ -x "${f}" ]; then x=x; else x=-; fi
  printf '%s %s\n' "${x}" "${f}"
done) || exit 1
[ -n "${list}" ] || { echo "selftest-key: git lists no files." >&2; exit 1; }
# --stdin-paths reads paths from the repository root, not from the current directory, so they are given as absolute paths.
# --no-filters hashes the bytes as they are (what selftest runs), without .gitattributes conversions
here=$(pwd)
blobs=$(printf '%s\n' "${list}" | cut -c3- | while IFS= read -r p; do printf '%s/%s\n' "${here}" "${p}"; done | git hash-object --no-filters --stdin-paths) || exit 1
[ "$(printf '%s\n' "${blobs}" | wc -l)" -eq "$(printf '%s\n' "${list}" | wc -l)" ] || exit 1

has() { if command -v "$1" >/dev/null 2>&1; then echo "$1: yes"; else echo "$1: no"; fi; }

# The exported names are read from the Makefile, so a variable added there is covered without editing this file.
# $(NOTIFY_SECRET_VARS) stands for the names listed in NOTIFY_SECRET_VARS, which make has exported to us
vars=$(sed -n 's/^export //p' Makefile | tr ' ' '\n' | grep -v '^\$(NOTIFY_SECRET_VARS)$')
vars="${vars} ${NOTIFY_SECRET_VARS:-}"

{
  echo "--- files"
  printf '%s\n' "${blobs}" | paste -d ' ' - <(printf '%s\n' "${list}")
  echo "--- tools"
  echo "bash (running): ${BASH_VERSION}"
  echo "bash (PATH): $(bash --version 2>&1 | head -n 1)"
  git --version
  echo "jq: $(jq --version 2>&1)"
  has go; has gofmt; has ssh-keygen
  git subtree -h >/dev/null 2>&1; echo "git subtree: $?"
  uname -sr
  printf 'PATH=%s\n' "${PATH}"
  echo "--- exported variables"
  for v in $(printf '%s\n' ${vars} | sort -u); do
    case "${v}" in *[!A-Za-z0-9_]*|[0-9]*) continue ;; esac
    if [ -n "${!v+set}" ]; then printf '%s=%s\n' "${v}" "${!v}"; else printf '%s unset\n' "${v}"; fi
  done
} | git hash-object --stdin
