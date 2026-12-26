#!/usr/bin/env bash
# Shell helpers for the checks. Sourced by every locks/NN-*/check.sh.
# Everything talks to the current kubectl context. HTTP calls are sent from the "client" pod
# (setup/fixtures/client.yaml), so there are no port-forwards.

GATEWAY_URL="http://agentgateway-proxy.agentgateway-system.svc.cluster.local"
KAGENT_API_URL="http://kagent-controller.kagent.svc.cluster.local:8083"
KAGENT_UI_URL="http://kagent-ui.kagent.svc.cluster.local:8080"
export GATEWAY_URL KAGENT_API_URL KAGENT_UI_URL

# --- output -----------------------------------------------------------------------------------
# step "<text>": a heading. show <command...>: print the command, then run it (never with secrets).
step() { printf '\n== %s\n' "$*"; }
show() { printf '$ %s\n' "$*"; "$@"; }

# One of these ends every check.
enforced()     { printf '\nENFORCED: %s\n' "$*"; exit 0; }
not_enforced() { printf '\nNOT ENFORCED: %s\n' "$*"; exit 1; }
shown()        { printf '\nSHOWN: %s\n' "$*"; exit 0; }
skipped()      { printf '\nSKIPPED: %s\n' "$*"; exit 0; }

# --- HTTP from inside the cluster -------------------------------------------------------------
# client_curl <curl arguments...>: run curl in the client pod. Reads stdin, for "-d @-".
client_curl() { kubectl -n agentgateway-system exec -i deploy/client -- curl -sS "$@"; }

# gw <path> [curl arguments...]: call the agentgateway proxy. The path comes first. Example:
#   gw /v1/chat/completions -w '\nHTTP %{http_code}\n' -H 'Content-Type: application/json' -d '{...}'
gw() {
  local url_path="$1"; shift
  client_curl --max-time 60 "$GATEWAY_URL$url_path" "$@" </dev/null
}

# --- kagent -----------------------------------------------------------------------------------
# token <role>: a bearer token from kagent's bundled demo identity provider.
# Roles: admins, writers, readers (the token's Groups claim), or norole (no group).
token() {
  local user
  case "$1" in
    admins) user=admin ;; writers) user=writer ;; readers) user=reader ;; norole) user=norole ;;
    *) echo "token: unknown role '$1' (admins, writers, readers, norole)" >&2; return 2 ;;
  esac
  client_curl --max-time 20 "$KAGENT_UI_URL/autoauth/token" -H 'Content-Type: application/json' \
    -d "{\"user_type\":\"$user\"}" </dev/null | jq -er .access_token
}

# ask [--as <role>] [--session <id>] [--timeout <seconds>] <agent> "<prompt>"
# Sends one message to an Agent in namespace kagent (A2A SendMessage) and waits until the turn
# ends or stops for an approval. Default role: admins. Default timeout: 180 seconds. Prints:
#   session: <id>            pass it to --session to continue the conversation
#   task: <id>
#   state: completed         or failed, input-required, ...
#   approval: {...}          only when a tool call waits for approval
#   text: <the answer>
# When kagent refuses the call it prints "state: refused", "http: <code>" and "error: <body>".
# Returns 0 whenever kagent answered, also with a refusal; 1 when there was no answer in time.
ask() {
  local role=admins session="" timeout=180 bearer body out code
  local hitl="https://kagent.dev/extensions/hitl/v1"
  while :; do
    case "${1:-}" in
      --as) role="$2"; shift 2 ;;
      --session) session="$2"; shift 2 ;;
      --timeout) timeout="$2"; shift 2 ;;
      *) break ;;
    esac
  done
  bearer="$(token "$role")" || { echo "ask: could not get a token for $role" >&2; return 1; }
  body="$(jq -nc --arg text "$2" --arg session "$session" --arg id "msg-$(date +%s)-$$-$RANDOM" '
    {jsonrpc: "2.0", id: 1, method: "SendMessage", params: {message:
      ({messageId: $id, role: "ROLE_USER", parts: [{text: $text}]}
       + if $session == "" then {} else {contextId: $session} end)}}')"
  out="$(printf '%s' "$body" | client_curl --max-time "$timeout" -w '\n%{http_code}' \
    "$KAGENT_API_URL/agents/kagent/$1" -d @- -H "Authorization: Bearer $bearer" \
    -H 'Content-Type: application/json' -H 'A2A-Version: 1.0' -H "A2A-Extensions: $hitl")" ||
    { echo "state: no-answer"; echo "ask: no answer from $1 within ${timeout}s" >&2; return 1; }
  code="${out##*$'\n'}"
  body="${out%$'\n'*}"
  if ! printf '%s' "$body" | jq -e '.result.task' >/dev/null 2>&1; then
    printf 'state: refused\nhttp: %s\nerror: %s\n' "$code" "$body"
    return 0
  fi
  printf '%s' "$body" | jq -r --arg hitl "$hitl" '.result.task
    | "session: \(.contextId)", "task: \(.id)",
      "state: \(.status.state | sub("TASK_STATE_"; "") | ascii_downcase | gsub("_"; "-"))",
      (.status.message.metadata[$hitl]? // empty | "approval: \(tojson)"),
      "text: \([(.artifacts // [])[].parts[]?.text // empty] + [.status.message.parts[]?.text // empty]
               | map(select(length > 0)) | join("\n"))"'
}

# wait_ready <kind> <name> [namespace] [timeout seconds]: wait for condition Ready.
# Defaults: namespace kagent, 300 seconds. A new Agent is Ready once its first snapshot is built.
wait_ready() {
  local ns="${3:-kagent}" timeout="${4:-300}"
  kubectl -n "$ns" wait --for=condition=Ready "$1/$2" --timeout="${timeout}s" >/dev/null && return 0
  echo "ERROR: $1/$2 in $ns is not Ready after ${timeout}s. Its conditions:" >&2
  kubectl -n "$ns" get "$1" "$2" -o json |
    jq -r '.status.conditions[]? | "  \(.type)=\(.status) \(.reason): \(.message)"' >&2
  return 1
}
