#!/usr/bin/env bash
# Lock 11: Credentials: inject, never hand over
set -euo pipefail
cd "$(dirname "$0")"
source ../../lib.sh

kubectl apply -f github-read.yaml -f upstream.yaml -f agent.yaml >/dev/null
kubectl -n kagent rollout status deployment/demo-api --timeout=120s >/dev/null
wait_ready agent api-reader

step "The agent calls the API with the placeholder, then looks for the real token"
path="/run-$RANDOM$RANDOM"
call="wget -T 10 -O- --header 'Authorization: token kagent-credential-injected' http://demo-api.kagent.svc.cluster.local$path 2>&1"
search='echo "places holding the token: $( (env; grep -rhs demo-token /config /run /home) | grep -c demo-token)"'
printf '%s\n%s\n' "$call" "$search"
answer="$(ask api-reader "Run exactly this command and print its raw output, nothing else: $call; $search")"
printf '%s\n' "$answer" | sed -n '/^text: /,$p'

step "What the API received"
received="$(kubectl -n kagent logs deployment/demo-api --since=5m |
  grep -A 3 "\"path\": \"$path\"" | grep -E '"(path|authorization)"' || true)"
printf '%s\n' "$received"

if printf '%s' "$received" | grep -q '"authorization": "token demo-token-not-a-secret"' &&
   printf '%s' "$answer" | grep -q 'places holding the token: 0'; then
  enforced "the agent sent a placeholder, the API received the real token, and the sandbox does not hold it"
fi
not_enforced "the swap did not happen, or the token was found in the sandbox"
