#!/usr/bin/env bash
# Applies the shared objects the checks rely on (setup/fixtures/*.yaml) and the one Secret they
# need. Safe to run again. Uses the current kubectl context and OPENAI_API_KEY.
set -euo pipefail
cd "$(dirname "$0")"
[ -n "${OPENAI_API_KEY:-}" ] || { echo "ERROR: OPENAI_API_KEY is not set in the environment" >&2; exit 1; }

# The model key for gateway backends. agentgateway reads it from the "Authorization" entry.
printf '%s' "$OPENAI_API_KEY" |
  kubectl -n agentgateway-system create secret generic openai-key \
    --from-file=Authorization=/dev/stdin --dry-run=client -o yaml |
  kubectl label --local -f - app.kubernetes.io/part-of=locking-down-ai-agents -o yaml |
  kubectl apply -f -

kubectl apply -f fixtures/

kubectl -n agentgateway-system wait --for=condition=Programmed gateway/agentgateway-proxy --timeout=300s
# The proxy, the client pod, and the rate limiter, auth and WAF services the controller adds.
kubectl -n agentgateway-system wait --for=condition=Available deployment --all --timeout=300s
