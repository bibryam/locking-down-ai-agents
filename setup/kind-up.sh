#!/usr/bin/env bash
# Creates a kind cluster named "lockdown" with Solo Enterprise for kagent (on Agent Substrate)
# and Solo Enterprise for agentgateway. Takes about 3 minutes on a fast connection, most of it image pulls.
# Needs: docker, kind, helm, kubectl, curl, about 6 GiB of free Docker memory, and three keys in
# the environment: KAGENT_LICENSE_KEY, AGENTGATEWAY_LICENSE_KEY, OPENAI_API_KEY.
set -euo pipefail
cd "$(dirname "$0")/.."

# --- versions ---------------------------------------------------------------------------------
KAGENT_VERSION=2026.12.2          # Solo Enterprise for kagent. Its CLI pins Agent Substrate 1.1.0.
AGENTGATEWAY_VERSION=v2026.12.2   # Solo Enterprise for agentgateway
GATEWAY_API_VERSION=v1.6.1        # Kubernetes Gateway API CRDs
NODE_IMAGE=kindest/node:v1.37.0
OPENAI_MODEL=gpt-4.1-mini         # the model behind default-model-config

CLUSTER=lockdown
KAGENT_CHARTS=oci://us-docker.pkg.dev/solo-public/kagent-enterprise-helm/charts
AGENTGATEWAY_CHARTS=oci://us-docker.pkg.dev/solo-public/enterprise-agentgateway/charts
KAGENT_CLI=https://storage.googleapis.com/enterprise-kagent-binaries/v$KAGENT_VERSION

# --- checks -----------------------------------------------------------------------------------
for tool in docker kind helm kubectl curl; do
  command -v "$tool" >/dev/null || { echo "ERROR: $tool is not installed" >&2; exit 1; }
done
for key in KAGENT_LICENSE_KEY AGENTGATEWAY_LICENSE_KEY OPENAI_API_KEY; do
  [ -n "${!key:-}" ] || { echo "ERROR: $key is not set in the environment" >&2; exit 1; }
done
if kind get clusters 2>/dev/null | grep -qx "$CLUSTER"; then
  echo "ERROR: a kind cluster named $CLUSTER already exists. Delete it first: setup/kind-down.sh" >&2
  exit 1
fi

# --- the cluster ------------------------------------------------------------------------------
# Substrate gives every workload a certificate through the PodCertificateRequest and
# ClusterTrustBundle APIs, which are still beta: they need the runtimeConfig and feature gates.
# kind adds the context kind-lockdown to your kubeconfig and makes it the current one.
kind create cluster --name "$CLUSTER" --image "$NODE_IMAGE" --config=- <<'YAML'
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
runtimeConfig:
  "certificates.k8s.io/v1beta1": "true"
featureGates:
  ClusterTrustBundle: true
  ClusterTrustBundleProjection: true
  PodCertificateRequest: true
kubeadmConfigPatches:
- |
  kind: KubeletConfiguration
  serializeImagePulls: false
  maxParallelImagePulls: 4
YAML
# Networking of the gVisor sandboxes needs proxy ARP on the node.
docker exec "$CLUSTER-control-plane" sysctl -q net.ipv4.conf.all.proxy_arp=1

# The rest talks to this cluster only, whatever the current context is.
mkdir -p .bin .state
kind get kubeconfig --name "$CLUSTER" >".state/$CLUSTER.kubeconfig"
export KUBECONFIG="$PWD/.state/$CLUSTER.kubeconfig"

# --- Solo Enterprise for kagent, on Agent Substrate -------------------------------------------
os="$(uname -s | tr '[:upper:]' '[:lower:]')"
arch="$(uname -m | sed 's/x86_64/amd64/; s/aarch64/arm64/')"
curl -fsSL -o .bin/kagent "$KAGENT_CLI/kagent-$os-$arch"
chmod +x .bin/kagent

# Local copies of the two charts: with Helm 4 the CLI cannot read them from the registry.
rm -rf .state/charts
helm pull "$KAGENT_CHARTS/kagent-enterprise" --version "$KAGENT_VERSION" --untar --untardir .state/charts
helm pull "$KAGENT_CHARTS/kagent-enterprise-crds" --version "$KAGENT_VERSION" --untar --untardir .state/charts

# Traces go to the bundled PostgreSQL, so there is no ClickHouse to run. Prompts and answers are
# not recorded: global.telemetry.captureContent stays at its default, false.
cat >.state/kagent-values.yaml <<YAML
global:
  cluster: $CLUSTER
  telemetry:
    backend: postgres
clickhouse:
  enabled: false
providers:
  openAI:
    model: $OPENAI_MODEL
substrateWorkerPool:
  replicas: 2
kagent-tools:
  enabled: true
examples:
  enabled: false
YAML
# Substrate sends metrics and logs by default. The PostgreSQL backend stores only traces.
cat >.state/substrate-values.yaml <<'YAML'
otel:
  endpoint: ""
YAML
cat >.state/kagent-cli.yaml <<YAML
install:
  defaultModelProvider: OpenAI
  kagent:
    repository: "$PWD/.state/charts"
    version: "$KAGENT_VERSION"
    valuesFiles: ["$PWD/.state/kagent-values.yaml"]
  substrate:
    valuesFiles: ["$PWD/.state/substrate-values.yaml"]
  atelet:
    valuesFiles: ["$PWD/.state/substrate-values.yaml"]
YAML
# Reads the three keys from the environment. Installs Substrate, PostgreSQL and kagent.
.bin/kagent --config .state/kagent-cli.yaml --timeout 20m install --namespace kagent

# --- Solo Enterprise for agentgateway ---------------------------------------------------------
# --force-conflicts: cloud-provider-kind, when it runs on this machine, installs its own copy of these CRDs.
kubectl apply --server-side --force-conflicts -f \
  "https://github.com/kubernetes-sigs/gateway-api/releases/download/$GATEWAY_API_VERSION/standard-install.yaml"
helm upgrade --install enterprise-agentgateway-crds "$AGENTGATEWAY_CHARTS/enterprise-agentgateway-crds" \
  --version "$AGENTGATEWAY_VERSION" --namespace agentgateway-system --create-namespace --wait
helm upgrade --install enterprise-agentgateway "$AGENTGATEWAY_CHARTS/enterprise-agentgateway" \
  --version "$AGENTGATEWAY_VERSION" --namespace agentgateway-system --wait -f - <<YAML
licensing:
  licenseKey: $AGENTGATEWAY_LICENSE_KEY
YAML

# --- the Gateway, the client pod and the other shared objects ----------------------------------
setup/fixtures.sh

echo
echo "Cluster $CLUSTER is ready. Context: kind-$CLUSTER. Now run ./run-all.sh, or one lock's check.sh."
