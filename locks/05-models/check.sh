#!/usr/bin/env bash
# Lock 5: Models: allow only approved models
set -euo pipefail
cd "$(dirname "$0")"
source ../../lib.sh

kubectl apply -f access.yaml -f model.yaml
sleep 5   # let the proxy pick up the change

# chat_as_bob <model>: bob's virtual key is valid, but he does not hold the role data-science.
chat_as_bob() {
  echo "\$ POST /models/v1/chat/completions, bob's key, \"model\": \"$1\"" >&2
  gw /models/v1/chat/completions -w '\nHTTP %{http_code}\n' \
    -H 'Authorization: Bearer bob-demo-key' -H 'Content-Type: application/json' \
    -d "{\"model\": \"$1\", \"messages\": [{\"role\": \"user\", \"content\": \"Hi\"}]}"
}

step "An approved model, a caller without the role"
denied="$(chat_as_bob advanced)"
echo "$denied"

step "A model that is not published"
unknown="$(chat_as_bob gpt-4o)"
echo "$unknown"

case "$denied" in *model_authorization_denied*"HTTP 403") ;; *) not_enforced "bob was not refused the model advanced" ;; esac
case "$unknown" in *model_not_found*"HTTP 404") ;; *) not_enforced "a model that is not published was not refused" ;; esac
enforced "bob gets a 403 for advanced, and a name that is not published does not exist"
