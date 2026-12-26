#!/usr/bin/env bash
# Lock 14: Session data: keep it private, expire it
set -euo pipefail
cd "$(dirname "$0")"
source ../../lib.sh

# field <name> <output of ask>; tool_output <task>: what the bash tool returned, not what the model said about it.
field() { sed -n "s/^$1: //p" <<<"$2" | head -1; }
tool_output() {
  client_curl --max-time 30 "$KAGENT_API_URL/agents/kagent/notes-agent" -H "Authorization: Bearer $(token admins)" \
    -H 'Content-Type: application/json' -H 'A2A-Version: 1.0' \
    -d "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"GetTask\",\"params\":{\"id\":\"$1\"}}" </dev/null |
    jq -r '.result.artifacts[]?.parts[]?.data?.response?.result? // empty'
}

kubectl apply -f agent.yaml -f policy.yaml
wait_ready agent notes-agent
sleep 5 # the policy takes a few seconds to reach the API

step "Turn 1: create one file in /data and one in /tmp, then list them"
turn1="$(ask notes-agent 'Run exactly this command: touch /data/kept.txt /tmp/gone.txt; ls /data/kept.txt /tmp/gone.txt')"
session="$(field session "$turn1")"
files1="$(tool_output "$(field task "$turn1")")"
echo "$files1"

step "Turn 2, same session: list both files again"
turn2="$(ask --session "$session" notes-agent 'Run exactly this command: ls /data/kept.txt /tmp/gone.txt')"
files2="$(tool_output "$(field task "$turn2")")"
echo "$files2"

step "Another user, who may chat with this agent, tries to continue that session"
other="$(ask --as writers --session "$session" notes-agent 'Run exactly this command: ls /data')"
echo "$other"

step "Idle expiry on this install"
kubectl -n kagent get configmap kagent-controller -o yaml | grep -m1 idleTtl

if [ -z "$files1" ] || [ -z "$files2" ]; then
  not_enforced "inconclusive, the agent did not run the commands (turns: $(field state "$turn1"), $(field state "$turn2")). Run it again."
fi
if grep -qx '/tmp/gone.txt' <<<"$files1" && grep -qx '/data/kept.txt' <<<"$files2" &&
  grep -q 'gone.txt.*No such file' <<<"$files2" && grep -q '"code":-32001,"message":"task not found"' <<<"$other"; then
  enforced "the file outside /data is gone on the next turn, and another user gets not found for the session."
fi
not_enforced "temporary data survived the turn, or another user reached the session."
