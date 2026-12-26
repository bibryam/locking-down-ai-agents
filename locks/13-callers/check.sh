#!/usr/bin/env bash
# Lock 13: Callers: authenticate and authorize every one
set -euo pipefail
cd "$(dirname "$0")"
source ../../lib.sh

AGENT="$KAGENT_API_URL/agents/team-blue/triage-agent"
HELLO='{"jsonrpc":"2.0","id":1,"method":"SendMessage","params":{"message":{"messageId":"m1","role":"ROLE_USER","parts":[{"text":"hi"}]}}}'
call() { client_curl --max-time 60 -w '\nHTTP %{http_code}\n' "$@" </dev/null | sed '/^$/d'; }
chat() { call "$AGENT" -H 'Content-Type: application/json' -H 'A2A-Version: 1.0' -d "$HELLO" "$@"; }

kubectl apply -f policy.yaml -f agent.yaml
wait_ready agent triage-agent team-blue
sleep 5 # the policy takes a few seconds to reach the API
reader="$(token readers)"

step "Chat with triage-agent without a token"
anonymous="$(chat)"
echo "$anonymous"

step "Read the triage-agent card, signed in, group readers (the policy names only support)"
card="$(call "$AGENT/.well-known/agent-card.json" -H "Authorization: Bearer $reader")"
echo "$card"

step "Chat with triage-agent, same caller"
denied="$(chat -H "Authorization: Bearer $reader")"
echo "$denied"

if grep -q 'HTTP 401' <<<"$anonymous" && grep -q 'HTTP 403' <<<"$card" &&
  grep -q '"code":-31403,"message":"permission denied"' <<<"$denied"; then
  enforced "no token is a 401, and a signed-in caller without a grant can neither see the agent nor chat with it."
fi
not_enforced "a caller without a token or without a grant was not refused."
