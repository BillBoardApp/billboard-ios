#!/usr/bin/env bash
# backend-commit.sh <branch>: prints the billboard-backend commit that the checks of <branch> compare the API contract
# with, or nothing when they use billboard-backend's default branch.
#
# A release branch can hold the commit it matches in .github/backend-commit: one line, the full commit SHA (40 lowercase
# hexadecimal digits) and nothing else. Without the file nothing is printed. The value goes into a workflow, so
# anything else in the file fails (exit 1) and is never printed. main always follows billboard-backend's default
# branch, so the file on main, or in a pull request to it, fails too. Exits 2 on a usage error.
set -euo pipefail
# Ranges such as a-f mean ASCII only, whatever the runner's locale.
export LC_ALL=C

[ "$#" -eq 1 ] && [ -n "$1" ] || { echo "usage: scripts/ci/backend-commit.sh <branch>" >&2; exit 2; }
branch="$1"
NAME=".github/backend-commit"
FILE="$(cd "$(dirname "$0")/../.." && pwd)/${NAME}"

# -L: a link to nothing is not "no file".
[ -e "$FILE" ] || [ -L "$FILE" ] || exit 0

if [ "$branch" = main ]; then
  echo "backend-commit: ${NAME} is only for a release branch; main is checked against billboard-backend's default branch. Leave the file out." >&2
  exit 1
fi
if [ -L "$FILE" ] || [ ! -f "$FILE" ]; then
  echo "backend-commit: ${NAME} is not a plain file." >&2
  exit 1
fi
# The x keeps every line break the file ends with; one is allowed.
commit="$(cat "$FILE"; printf x)"
commit="${commit%x}"
commit="${commit%$'\n'}"
if ! [[ "$commit" =~ ^[0-9a-f]{40}$ ]]; then
  echo "backend-commit: ${NAME} must hold one full commit SHA of billboard-backend (40 lowercase hexadecimal digits) and nothing else." >&2
  exit 1
fi
printf '%s\n' "$commit"
