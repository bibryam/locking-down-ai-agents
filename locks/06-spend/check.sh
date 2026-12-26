#!/usr/bin/env bash
# Lock 6: Spend: set budgets, not only rate limits
set -euo pipefail
cd "$(dirname "$0")"
source ../../lib.sh

kubectl apply -f route.yaml -f budget.yaml
sleep 5   # let the proxy pick up the change

# The gateway debits a budget after the response. The first call of the day spends carol's 5 tokens
# and the next one is refused. Calls that still go through are not printed.
step "carol calls a model after her 5 tokens for today are gone"
echo "\$ POST /spend/v1/chat/completions, carol's key, \"model\": \"fast\""
for _ in 1 2 3; do
  answer="$(gw /spend/v1/chat/completions -w '\nHTTP %{http_code}\n' \
    -H 'Authorization: Bearer carol-demo-key' -H 'Content-Type: application/json' \
    -d '{"model": "fast", "max_tokens": 16, "messages": [{"role": "user", "content": "Hi"}]}')"
  case "$answer" in *"HTTP 200") sleep 2 ;; *) break ;; esac
done

case "$answer" in
  *"HTTP 200") not_enforced "carol was still served after her budget was spent" ;;
  *) echo "$answer" ;;
esac
case "$answer" in *budget_exceeded*"HTTP 429") ;; *) not_enforced "the call failed, but not because of the budget" ;; esac
enforced "carol's daily token budget is spent, so the gateway answers 429"
