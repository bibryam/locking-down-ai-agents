#!/usr/bin/env bash
# Lock 7: Tools: allowlist per agent and per role
set -euo pipefail
cd "$(dirname "$0")"
source ../../lib.sh

kubectl apply -f access.yaml -f policy.yaml
sleep 5   # let the proxy pick up the change

# mcp <caller> <method> <params>: one MCP request with that caller's virtual key.
mcp() {
  gw /github/mcp -w '\nHTTP %{http_code}\n' -H "Authorization: Bearer $1-demo-key" \
    -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' \
    -d "{\"jsonrpc\": \"2.0\", \"id\": 1, \"method\": \"$2\", \"params\": $3}"
}
tools() { mcp "$1" tools/list '{}' | sed -n 's/^data: //p' | jq -c '[.result.tools[].name]'; }

step "The server has add_issue_comment, delete_issue and echo. What each caller sees (tools/list)"
alice="$(tools alice)"
bob="$(tools bob)"
echo "alice (developer): $alice"
echo "bob (no role):     $bob"

step "bob calls add_issue_comment anyway"
echo "\$ POST /github/mcp, bob's key, tools/call add_issue_comment"
call="$(mcp bob tools/call '{"name": "add_issue_comment", "arguments": {"body": "hi"}}')"
echo "$call"

[ "$alice" = '["add_issue_comment"]' ] || not_enforced "alice should see add_issue_comment and nothing else"
[ "$bob" = '[]' ] || not_enforced "bob still sees tools"
case "$call" in *'"error"'*'unknown resource'*) ;; *) not_enforced "bob's call was not refused" ;; esac
enforced "bob does not see add_issue_comment, and his call to it is refused"
