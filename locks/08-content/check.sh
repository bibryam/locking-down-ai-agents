#!/usr/bin/env bash
# Lock 8: Content: put guardrails on prompts and tool calls
set -euo pipefail
cd "$(dirname "$0")"
source ../../lib.sh

kubectl apply -f backends.yaml -f prompt-guard.yaml -f tool-guard.yaml
sleep 5   # let the proxy pick up the change

step "Prompt guard: the model answers with the prompt it received"
prompt="Refund jane@example.com, SSN 219-09-9999, card 4111 1111 1111 1111"
echo "sent:     $prompt"
model="$(gw /echo/model/v1/chat/completions -H 'Content-Type: application/json' \
  -d "{\"model\": \"echo-model\", \"messages\": [{\"role\": \"user\", \"content\": \"$prompt\"}]}" |
  jq -r '.choices[0].message.content')"
echo "received: $model"

step "Tool guard: the echo tool returns the message it received"
message="Write to jane@example.com"
echo "sent:     $message"
tool="$(gw /echo/mcp -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' \
  -d "{\"jsonrpc\": \"2.0\", \"id\": 1, \"method\": \"tools/call\",
       \"params\": {\"name\": \"echo\", \"arguments\": {\"message\": \"$message\"}}}" |
  sed -n 's/^data: //p' | jq -r '.result.content[0].text')"
echo "received: $tool"

[ "$model" = "Refund <EMAIL_ADDRESS>, SSN <SSN>, card <CREDIT_CARD>" ] ||
  not_enforced "the model did not receive a fully masked prompt"
[ "$tool" = "echo received: Write to [EMAIL]" ] ||
  not_enforced "the tool did not receive a masked message"
enforced "the model and the tool received placeholders, not the personal data"
