#!/bin/bash
# Run from a clone of the microphonia Git bundle. Never stage local files.
set -euo pipefail
cd "$(dirname "$0")/.."
export GH_HOST=github.com
owner=mustafa-boorenie
repo="$owner/microphonia"
url="https://github.com/$repo.git"
fail() { echo "$*" >&2; exit 1; }
command -v gh >/dev/null || fail 'Install the GitHub CLI (brew install gh), then run gh auth login.'
[[ "$(gh api user --jq .login)" = "$owner" ]] || fail "Use gh auth login or gh auth switch to select $owner on github.com."
[[ "$(git branch --show-current)" = main ]] || fail 'Run this from the main branch of the downloaded Git bundle.'
commit="$(git rev-parse HEAD)"
git merge-base --is-ancestor 974527b87293479a1de9ae8475e0f46f11d0e14c "$commit" || fail 'Unexpected project history.'
if git log --format= --name-only "$commit" | grep -Ei '\.(json|caf|m4a|wav|sqlite.*|p12|mobileprovision)$|LocalSigning.xcconfig$' >/dev/null; then
  fail 'Potential private files detected in commit history. Check the history before publishing.'
fi
if git remote get-url origin >/dev/null 2>&1; then
  [[ "$(git remote get-url origin)" = "$url" && "$(git remote get-url --push origin)" = "$url" ]] || fail 'Existing origin differs. Clone the bundle with -o archive.'
else
  git remote add origin "$url"
fi
info() { gh repo view "$repo" --json nameWithOwner,visibility,isEmpty --jq '[.nameWithOwner,.visibility,.isEmpty] | @tsv'; }
if ! details="$(info 2>/dev/null)"; then
  gh repo create "$repo" --private --description 'Local dictation for iPhone and Mac over Tailscale'
  details="$(info)"
fi
IFS=$'\t' read -r name visibility empty <<< "$details"
[[ "$name" = "$repo" && "$visibility" = PRIVATE ]] || fail 'Cannot verify a private destination. No push attempted.'
remote_git() { git -c credential.helper= -c 'credential.https://github.com.helper=!gh auth git-credential' "$@"; }
remote_sha() { remote_git ls-remote origin refs/heads/main | cut -f1; }
if [[ "$empty" = true ]]; then
  remote_git push -u origin main:refs/heads/main
elif [[ "$(remote_sha)" != "$commit" ]]; then
  fail 'Repository already contains other work. No changes pushed.'
fi
[[ "$(remote_sha)" = "$commit" ]] || fail 'Remote commit verification failed.'
echo "Verified $commit at https://github.com/$repo"
