#!/usr/bin/env bash

# This script finds open Dependabot pull requests in a GitHub repository and posts a "@dependabot recreate" comment on each of them.

set -euo pipefail

detect_current_repo() {
  local origin_url
  local repo

  if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "Error: current directory is not inside a git repository." >&2
    return 1
  fi

  if ! origin_url=$(git remote get-url origin 2>/dev/null); then
    echo "Error: could not determine the origin remote for the current repository." >&2
    return 1
  fi

  case "$origin_url" in
    git@github.com:*)
      repo="${origin_url#git@github.com:}"
      ;;
    https://github.com/*)
      repo="${origin_url#https://github.com/}"
      ;;
    ssh://git@github.com/*)
      repo="${origin_url#ssh://git@github.com/}"
      ;;
    git://github.com/*)
      repo="${origin_url#git://github.com/}"
      ;;
    *)
      echo "Error: unsupported origin remote format: $origin_url" >&2
      return 1
      ;;
  esac

  repo="${repo%.git}"

  if [[ ! "$repo" =~ ^[^/]+/[^/]+$ ]]; then
    echo "Error: could not parse owner/repo from origin remote: $origin_url" >&2
    return 1
  fi

  printf '%s\n' "$repo"
}

main() {
  local repo_source

  if [[ $# -gt 1 ]]; then
    echo "Usage: $0 [owner/repo]" >&2
    exit 1
  fi

  if [[ $# -eq 1 ]]; then
    REPO="$1"
    repo_source="argument"
  else
    REPO="$(detect_current_repo)"
    repo_source="current directory"
  fi

  echo "Finding open Dependabot PRs in $REPO..."
  echo "Using repository from $repo_source."

  PR_NUMBERS=$(gh pr list \
    --repo "$REPO" \
    --state open \
    --app dependabot \
    --json number \
    --jq '.[].number')

  if [[ -z "${PR_NUMBERS}" ]]; then
    echo "No open Dependabot PRs found."
    exit 0
  fi

  echo "Posting '@dependabot recreate' to:"
  echo "$PR_NUMBERS"

  while IFS= read -r pr; do
    [[ -z "$pr" ]] && continue
    echo "Commenting on PR #$pr"
    gh pr comment "$pr" \
      --repo "$REPO" \
      --body "@dependabot recreate"
  done <<< "$PR_NUMBERS"

  echo "Done."
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
