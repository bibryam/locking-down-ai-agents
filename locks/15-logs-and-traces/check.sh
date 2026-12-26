#!/usr/bin/env bash
# Lock 15: Logs and traces: keep content out by default
set -euo pipefail
cd "$(dirname "$0")"
source ../../lib.sh

MARKER="card-4471-heron"
sql() { kubectl -n kagent exec deploy/kagent-postgresql -c postgresql -- psql -U postgres -d kagent -At -c "$1"; }

kubectl apply -f agent.yaml -f policy.yaml
wait_ready agent traced-agent
sleep 5 # the policy takes a few seconds to reach the API

step "A turn with $MARKER in the prompt, the tool call and the answer"
turn="$(ask traced-agent "echo $MARKER")"
echo "$turn"
grep -q '^state: completed' <<<"$turn" || not_enforced "inconclusive, the turn did not complete. Run it again."
task="$(sed -n 's/^task: //p' <<<"$turn")"

# The spans arrive a few seconds after the turn. Wait for the outermost one, then for stragglers.
trace=""
for _ in $(seq 20); do
  trace="$(sql "select trace_id from enterprise.genai_spans where task_id='$task' and span_name='a2a.request' limit 1")"
  [ -n "$trace" ] && break
  sleep 3
done
[ -n "$trace" ] || not_enforced "no trace of the turn was stored, so there is nothing to check."
sleep 5

step "Its trace: span, agent, caller, stored input, stored output"
spans="$(sql "select span_name, agent_id, user_id, '[' || input || ']', '[' || output || ']' from enterprise.genai_spans where trace_id='$trace' order by ts")"
echo "$spans"
hits="$(sql "select count(*) from enterprise.genai_spans s where trace_id='$trace' and s::text ilike '%$MARKER%'")"
echo "Spans that contain $MARKER in any column: $hits"

step "Another user (group readers) opens this trace through the tracing API"
# A gRPC-Web request: 5 bytes of framing, then the 32-character trace id as field 1.
denied="$(printf '\0\0\0\0\042\012\040%s' "$trace" | client_curl --max-time 30 -o /dev/null -D - \
  "$KAGENT_UI_URL/api/rpc.kagent.solo.io.TracingAPI/GetChatTraceDetails" --data-binary @- \
  -H "Authorization: Bearer $(token readers)" -H 'Content-Type: application/grpc-web+proto' -H 'X-Grpc-Web: 1' |
  tr -d '\r' | grep -i '^grpc-')" || true
echo "$denied"

if grep -q "$MARKER" <<<"${turn#*text: }" && grep -q '^execute_tool bash|kagent/traced-agent|admin|' <<<"$spans" &&
  [ "$hits" = 0 ] && grep -qi 'grpc-status: 7' <<<"$denied"; then
  enforced "the trace names the agent, the caller and each call but holds no content, and another user cannot open it."
fi
not_enforced "the trace holds content, misses the turn, or another user could open it."
