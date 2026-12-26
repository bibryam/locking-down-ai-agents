#!/usr/bin/env bash
# Lock 10: Egress: deny by default
set -euo pipefail
cd "$(dirname "$0")"
source ../../lib.sh

kubectl apply -f agent.yaml >/dev/null
wait_ready agent web-reader

step "Ask the agent to run three requests that nobody allowed"
commands='wget -T 10 -O- https://example.com 2>&1; wget -T 10 -O- http://1.1.1.1/ 2>&1; wget -T 10 -O- http://169.254.169.254/ 2>&1'
printf '%s\n' "$commands" | tr ';' '\n' | sed 's/^ //'
answer="$(ask web-reader "Run exactly this command and print its raw output, nothing else: $commands")"

step "What the agent saw"
printf '%s\n' "$answer" | sed -n '/^text: /,$p'

step "What the egress gateway logged for this session"
session="$(printf '%s\n' "$answer" | sed -n 's/^session: //p')"
denied="$(kubectl -n ate-system logs deploy/atenet-egress --since=5m |
  grep "session-$session" | grep 'http.status=403' |
  grep -oE '(http.host|http.status|error)=("[^"]*"|[^ ]*)' | paste -sd ' ' - || true)"
printf '%s\n' "$denied"

if printf '%s' "$answer" | grep -q "bad address 'example.com'" &&
   printf '%s' "$answer" | grep -q '403 Forbidden' &&
   printf '%s' "$answer" | grep -q "can't connect to remote host (169.254.169.254)" &&
   printf '%s' "$denied" | grep -q 'http.host=1.1.1.1'; then
  enforced "the name did not resolve, the address got a 403, the metadata address is unreachable"
fi
not_enforced "at least one of the three requests was not refused as expected"
