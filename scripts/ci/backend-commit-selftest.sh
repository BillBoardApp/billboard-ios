#!/usr/bin/env bash
# Self-test for scripts/ci/backend-commit.sh: runs a copy of it beside small .github/backend-commit files.
#
#   ./scripts/ci/backend-commit-selftest.sh
#
# Covers the branch without the file (nothing printed, so the default branch), a full commit SHA, and what must fail
# without being printed: a short SHA, a branch name, a second line, workflow and shell syntax, a link, and the file on
# main. The copy lives in a temporary directory, so this repository's own file is never read or changed.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/backend-commit-selftest.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT
mkdir -p "${WORK}/scripts/ci" "${WORK}/.github"
cp "${ROOT}/scripts/ci/backend-commit.sh" "${WORK}/scripts/ci/"
FILE="${WORK}/.github/backend-commit"
SHA="0123456789abcdef0123456789abcdef01234567"

failures=0
# expect <description> <branch> <expected exit> <expected output>: runs the script on the file as it is now. Neither
# output may hold a part of a refused file (PAYLOAD).
expect() {
  local what="$1" branch="$2" want_exit="$3" want="$4" got status=0 errors="${WORK}/errors"
  got="$("${WORK}/scripts/ci/backend-commit.sh" "${branch}" 2>"${errors}")" || status=$?
  if [[ "${status}" != "${want_exit}" || "${got}" != "${want}" ]] || grep -q PAYLOAD "${errors}"; then
    echo "FAIL: ${what}: exit ${status}, printed '${got}', errors '$(cat "${errors}")'" >&2
    failures=$((failures + 1))
  else
    echo "ok: ${what}"
  fi
}
# refuse <description> <text, with \n for a line break>: a file that holds it fails on a release branch, nothing printed.
refuse() {
  printf '%b' "$2" > "${FILE}"
  expect "$1 is refused" release/1.3 1 ""
}

expect "no file: the default branch" release/1.3 0 ""
expect "no file on main" main 0 ""

printf '%s\n' "${SHA}" > "${FILE}"
expect "a full commit SHA" release/1.3 0 "${SHA}"
expect "a branch cut from the release branch" fix/deep-link 0 "${SHA}"
expect "the file on main is refused" main 1 ""
expect "no branch is a usage error" "" 2 ""
printf '%s' "${SHA}" > "${FILE}"
expect "a full commit SHA without a line break" release/1.3 0 "${SHA}"

refuse "an empty file" ''
refuse "a short SHA" '0123456\n'
refuse "39 digits" "${SHA%?}"'\n'
refuse "41 digits" "${SHA}0"'\n'
refuse "capital letters" '0123456789ABCDEF0123456789ABCDEF01234567\n'
refuse "a branch name" 'main\n'
refuse "a second line" "${SHA}"'\nref=PAYLOAD\n'
refuse "a line before the SHA" 'PAYLOAD\n'"${SHA}"'\n'
refuse "an empty second line" "${SHA}"'\n\n'
refuse "a space after the SHA" "${SHA}"' \n'
refuse "a Windows line break" "${SHA}"'\r\n'
refuse "an option" '--upload-pack=PAYLOAD\n'
# shellcheck disable=SC2016 # kept as written
refuse "shell syntax" '$(echo PAYLOAD)\n'
# shellcheck disable=SC2016 # kept as written
refuse "a workflow expression" '${{ secrets.PAYLOAD }}\n'
refuse "a workflow command" '::set-env name=PAYLOAD::1\n'

rm "${FILE}"
printf '%s\n' "${SHA}" > "${WORK}/elsewhere"
ln -s "${WORK}/elsewhere" "${FILE}"
expect "a link is refused" release/1.3 1 ""
rm "${FILE}"
ln -s "${WORK}/nothing" "${FILE}"
expect "a link to nothing is refused" release/1.3 1 ""
rm "${FILE}"
mkdir "${FILE}"
expect "a folder is refused" release/1.3 1 ""

if [[ ${failures} -gt 0 ]]; then
  echo "backend-commit self-test: ${failures} failure(s)" >&2
  exit 1
fi
echo "backend-commit self-test: ok"
