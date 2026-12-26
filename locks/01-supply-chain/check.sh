#!/usr/bin/env bash
# Lock 1: Supply chain: pin every part to an immutable version
set -euo pipefail
cd "$(dirname "$0")"
source ../../lib.sh

step "The pinned template: skill by digest, plugin by commit"
show kubectl apply -f pinned.yaml

step "The same template with a tag and a branch name"
out="$(show kubectl apply --dry-run=server -f unpinned.yaml 2>&1)" || true
echo "$out"

if grep -q 'source.oci: Invalid value' <<<"$out" && grep -q 'git.commit: Invalid value' <<<"$out"; then
  enforced "kagent rejected a skill image by tag and a plugin on a branch."
fi
not_enforced "kagent accepted an unpinned skill or plugin."
