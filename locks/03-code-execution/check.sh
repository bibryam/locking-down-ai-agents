#!/usr/bin/env bash
# Lock 3: Code execution: sandbox every agent
set -euo pipefail
cd "$(dirname "$0")"
source ../../lib.sh

show kubectl apply -f agent.yaml
wait_ready agent sandboxed

step "The sandbox class of the worker pool, and the node's own kernel"
show kubectl -n kagent get workerpools.ate.dev kagent-default -o jsonpath='{.spec.sandboxClasses[*].name}{"\n"}'
show kubectl get nodes -o jsonpath='{.items[*].status.nodeInfo.kernelVersion}{"\n"}'

step "The kernel the agent's shell sees"
out="$(ask sandboxed 'Run: cat /proc/version; dmesg | head -n 1')"
echo "$out"

if grep -q 'gvisor' <<<"$out" && grep -q 'Starting gVisor' <<<"$out"; then
  enforced "the agent's code runs on gVisor's kernel, not on the node's."
fi
not_enforced "the agent's shell did not report a gVisor kernel."
