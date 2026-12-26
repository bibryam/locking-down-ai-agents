#!/usr/bin/env bash
# Lock 2: Resources: cap CPU and memory per agent, suspend when idle
set -euo pipefail
cd "$(dirname "$0")"
source ../../lib.sh

# The last time a worker killed the low-memory agent for going over its limit.
last_kill() {
  kubectl -n kagent logs -l ate.dev/worker-pool=kagent-default --tail=-1 |
    grep 'over its memory limit' | grep '"ate.template.name":"low-memory-' |
    jq -c '{time, msg, memoryLimitBytes, used: ."ate.stats.memory.usage"}' | sort | tail -1
}

step "A Harness with a CPU and memory limit, and an agent with a 256Mi limit"
show kubectl apply -f harness.yaml -f low-memory.yaml
wait_ready agent low-memory

step "Ask that agent to hold 400 MB in memory"
before="$(last_kill || true)"
ask --timeout 90 low-memory 'Run: head -c 400m /dev/zero | tail -c 400m | wc -c' || true

step "The worker's log"
after="$(last_kill || true)"
echo "$after"

step "A normal turn, and what Substrate did with the agent when it ended"
turn="$(ask low-memory 'Reply OK.')"
echo "$turn"
session="$(sed -n 's/^session: //p' <<<"$turn")"
sleep 3
state="$(kubectl -n ate-system logs -l app=ate-api-server --all-containers --tail=-1 --since=2m |
  grep "session-${session:-none}" | grep 'Actor state changed' |
  jq -c 'select(."ate.actor.operation.name" == "suspend" and ."ate.actor.state" == "suspended")
    | {time, msg, operation: ."ate.actor.operation.name", state: ."ate.actor.state"}' || true)"
echo "$state"

if [ -z "$after" ] || [ "$after" = "$before" ]; then
  not_enforced "no worker reported killing the agent for its memory use."
fi
[ -n "$state" ] || not_enforced "the agent was not suspended after its turn."
enforced "Substrate killed the agent over its memory limit, and suspended it after a normal turn."
