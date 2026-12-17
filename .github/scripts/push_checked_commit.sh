#!/usr/bin/env bash
set -euo pipefail

target_ref="$1"
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
commit="$(git rev-parse HEAD)"
python3 "$script_dir/check_binary_files.py" --base HEAD^ --head "$commit"

# The Checks API needs the commit to exist on GitHub before it can report a result.
candidate_ref="refs/heads/test/sponsor-compatibility-${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}"
git push origin "$commit:$candidate_ref"
cleanup() {
  git push --force-with-lease="$candidate_ref:$commit" origin ":$candidate_ref" ||
    echo "::warning::临时赞助兼容分支清理失败：$candidate_ref"
}
trap cleanup EXIT

gh api --method POST "repos/$GITHUB_REPOSITORY/check-runs" \
  -f name='Binary file guard' -f head_sha="$commit" -f status=completed -f conclusion=success \
  -f details_url="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID" >/dev/null
git push origin "$commit:$target_ref"
