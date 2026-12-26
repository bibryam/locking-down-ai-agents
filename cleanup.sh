#!/usr/bin/env bash
# Deletes everything the demo created: every object labelled
# app.kubernetes.io/part-of=locking-down-ai-agents, the shared fixtures included.
# The cluster, kagent and agentgateway stay. Run setup/fixtures.sh before the next check.
set -euo pipefail
label=app.kubernetes.io/part-of=locking-down-ai-agents

# Every kind that kagent, agentgateway and the Gateway API define, then the Kubernetes kinds we use.
products="$(kubectl api-resources --verbs=list,delete -o name |
  grep -E '(kagent\.dev|solo\.io|agentgateway\.dev|gateway\.networking\.k8s\.io)$' | paste -sd, -)"
core=deployments,services,pods,jobs,configmaps,secrets,serviceaccounts,networkpolicies
core=$core,roles,rolebindings,clusterroles,clusterrolebindings
core=$core,validatingadmissionpolicies,validatingadmissionpolicybindings

kubectl delete "$products" -A -l "$label" --ignore-not-found
kubectl delete "$core" -A -l "$label" --ignore-not-found
kubectl delete namespaces -l "$label" --ignore-not-found
