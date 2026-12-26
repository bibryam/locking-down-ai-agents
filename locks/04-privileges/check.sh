#!/usr/bin/env bash
# Lock 4: Privileges: run as non-root with least privilege
set -euo pipefail
cd "$(dirname "$0")"
source ../../lib.sh

step "The same Harness, asking for raw sockets"
refusal="$(show kubectl apply --dry-run=server -f add-net-raw.yaml 2>&1)" || true
echo "$refusal"

step "The Harness with drop: [ALL], seen from inside the agent"
show kubectl apply -f harness.yaml
wait_ready agent least-privilege
out="$(ask least-privilege 'Run: id -u; grep -E "CapEff|CapBnd" /proc/self/status; touch /usr/bin/x')"
echo "$out"

if grep -q 'Unsupported value: "NET_RAW"' <<<"$refusal" && grep -q '65532' <<<"$out" &&
   grep -Eq 'CapBnd:[[:space:]]*0000000000000000' <<<"$out"; then
  enforced "kagent rejected NET_RAW, and the agent runs as uid 65532 with an empty capability set."
fi
not_enforced "NET_RAW was accepted, or the agent runs as root or can gain capabilities."
