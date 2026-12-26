# Locking down AI agents

**Fifteen locks across an agent's runtime, its interactions and its data, each one shown refusing
something on a live cluster with [kagent](https://kagent.dev) and [agentgateway](https://agentgateway.dev).**

![Fifteen locks in three layers: runtime, interactions and data](images/overview.gif)

Before an AI agent gets production access, you decide what it can run, what it can call and what it
leaves behind. This repo takes fifteen such controls. For each one it has the YAML that turns the
control on, and a script that shows it refuse something: a rejected manifest, a 403, a 429, a masked
value, a blocked connection, a paused task.

The story behind it: [LinkedIn](https://www.linkedin.com/feed/update/urn:li:activity:7542541645154603008/) ·
[X](https://x.com/bibryam/status/2136776961741525271)

## The fifteen locks

| # | Lock | Code |
|---|---|---|
| | **Lock down the runtime** | |
| 1 | [Supply chain: pin every part to an immutable version](#1-supply-chain-pin-every-part-to-an-immutable-version) | [`locks/01-supply-chain`](locks/01-supply-chain) |
| 2 | [Resources: cap CPU and memory per agent, suspend when idle](#2-resources-cap-cpu-and-memory-per-agent-suspend-when-idle) | [`locks/02-resources`](locks/02-resources) |
| 3 | [Code execution: sandbox every agent](#3-code-execution-sandbox-every-agent) | [`locks/03-code-execution`](locks/03-code-execution) |
| 4 | [Privileges: run as non-root with least privilege](#4-privileges-run-as-non-root-with-least-privilege) | [`locks/04-privileges`](locks/04-privileges) |
| | **Lock down the interactions** | |
| 5 | [Models: allow only approved models](#5-models-allow-only-approved-models) | [`locks/05-models`](locks/05-models) |
| 6 | [Spend: set budgets, not only rate limits](#6-spend-set-budgets-not-only-rate-limits) | [`locks/06-spend`](locks/06-spend) |
| 7 | [Tools: allowlist per agent and per role](#7-tools-allowlist-per-agent-and-per-role) | [`locks/07-tools`](locks/07-tools) |
| 8 | [Content: put guardrails on prompts and tool calls](#8-content-put-guardrails-on-prompts-and-tool-calls) | [`locks/08-content`](locks/08-content) |
| 9 | [Delegation: limit context propagation](#9-delegation-limit-context-propagation) | [`locks/09-delegation`](locks/09-delegation) |
| 10 | [Egress: deny by default](#10-egress-deny-by-default) | [`locks/10-egress`](locks/10-egress) |
| 11 | [Credentials: inject, never hand over](#11-credentials-inject-never-hand-over) | [`locks/11-credentials`](locks/11-credentials) |
| 12 | [Risky actions: require human approval](#12-risky-actions-require-human-approval) | [`locks/12-risky-actions`](locks/12-risky-actions) |
| 13 | [Callers: authenticate and authorize every one](#13-callers-authenticate-and-authorize-every-one) | [`locks/13-callers`](locks/13-callers) |
| | **Lock down the data** | |
| 14 | [Session data: keep it private, expire it](#14-session-data-keep-it-private-expire-it) | [`locks/14-session-data`](locks/14-session-data) |
| 15 | [Logs and traces: keep content out by default](#15-logs-and-traces-keep-content-out-by-default) | [`locks/15-logs-and-traces`](locks/15-logs-and-traces) |

Every folder holds the manifests and one `check.sh`. The check applies the manifests, tries the thing
the lock should refuse, prints the raw answer and ends with one verdict line. Each section below shows the
output of a real run, shortened.

## What it runs on

| Component | Version | Notes |
|---|---|---|
| [Solo Enterprise for kagent](https://docs.solo.io/kagent/latest/) | 2026.12.2 | Enterprise edition, needs a licence key |
| [Agent Substrate](https://github.com/agent-substrate/substrate) | 1.1.0 | The runtime kagent puts every agent on. Installed by the kagent installer |
| [Solo Enterprise for agentgateway](https://docs.solo.io/agentgateway/kubernetes/latest/) | v2026.12.2 | Enterprise edition, needs a licence key |
| Kubernetes Gateway API | v1.6.1 | Standard channel CRDs |
| kind | v0.32.0 | One node, image `kindest/node:v1.37.0` |
| Model | OpenAI `gpt-4.1-mini` | Behind the agents' default `ModelConfig` |

All fifteen checks passed on this setup on 2026-12-26, on macOS with Docker 29.8.2, Helm v4.2.2 and
kubectl v1.36.2. Locks 5 to 8 and 13 to 15 use resource kinds that exist only in the Enterprise
editions (their names start with `Enterprise`). The checks have run only on the Enterprise
editions, not on the open source ones.

### How it is installed

[`setup/kind-up.sh`](setup/kind-up.sh) does it in four steps. It took about three minutes here, most of it
image pulls.

1. **A kind cluster** named `lockdown`, with the beta certificate APIs that Agent Substrate uses
   switched on (`PodCertificateRequest`, `ClusterTrustBundle`).

2. **kagent**, with the `kagent` CLI of the same release. It installs Agent Substrate, a PostgreSQL
   database and kagent:

   ```sh
   kagent --config .state/kagent-cli.yaml --timeout 20m install --namespace kagent
   ```

   Settings that differ from the defaults: traces go to PostgreSQL, the `kagent-tools` MCP server is
   on, and the worker pool has two gVisor workers. `global.telemetry.captureContent` stays at its
   default, off.

3. **agentgateway**, with the Gateway API CRDs and two Helm charts:

   ```sh
   CHARTS=oci://us-docker.pkg.dev/solo-public/enterprise-agentgateway/charts

   kubectl apply --server-side --force-conflicts -f \
     https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.6.1/standard-install.yaml
   helm upgrade --install enterprise-agentgateway-crds $CHARTS/enterprise-agentgateway-crds \
     --version v2026.12.2 --namespace agentgateway-system --create-namespace --wait
   helm upgrade --install enterprise-agentgateway $CHARTS/enterprise-agentgateway \
     --version v2026.12.2 --namespace agentgateway-system --wait   # plus licensing.licenseKey
   ```

4. **The shared objects** the checks rely on, with [`setup/fixtures.sh`](setup/fixtures.sh): a
   Gateway, a client pod, a small test server, demo virtual keys and an admin policy.

### Run it

You need `docker`, `kind`, `helm`, `kubectl`, `curl` and `jq`, about 6 GiB of free Docker memory, and
three keys in the environment: `KAGENT_LICENSE_KEY`, `AGENTGATEWAY_LICENSE_KEY` and `OPENAI_API_KEY`.

```sh
./setup/kind-up.sh             # the cluster and both products
./run-all.sh                   # all fifteen checks and a summary: 4 minutes the first time, then 2 to 3
./locks/05-models/check.sh     # or one lock
./run-all.sh 05 08             # or a few

./cleanup.sh                   # delete what the checks created, keep the cluster
./setup/kind-down.sh           # delete the cluster
```

A full run makes about a dozen short agent turns on `gpt-4.1-mini`. Keep the machine awake while it
runs: a sleeping laptop stalls the agents and a check then fails. It ends with one line per lock:

```text
=== Summary ===
01-supply-chain      ENFORCED: kagent rejected a skill image by tag and a plugin on a branch.
02-resources         ENFORCED: Substrate killed the agent over its memory limit, and suspended it after a normal turn.
03-code-execution    ENFORCED: the agent's code runs on gVisor's kernel, not on the node's.
04-privileges        ENFORCED: kagent rejected NET_RAW, and the agent runs as uid 65532 with an empty capability set.
05-models            ENFORCED: bob gets a 403 for advanced, and a name that is not published does not exist
06-spend             ENFORCED: carol's daily token budget is spent, so the gateway answers 429
07-tools             ENFORCED: bob does not see add_issue_comment, and his call to it is refused
08-content           ENFORCED: the model and the tool received placeholders, not the personal data
09-delegation        ENFORCED: the reviewer saw only its request, not the conversation it was called from
10-egress            ENFORCED: the name did not resolve, the address got a 403, the metadata address is unreachable
11-credentials       ENFORCED: the agent sent a placeholder, the API received the real token, and the sandbox does not hold it
12-risky-actions     ENFORCED: the agent stopped before the delete and waits for a person
13-callers           ENFORCED: no token is a 401, and a signed-in caller without a grant can neither see the agent nor chat with it.
14-session-data      ENFORCED: the file outside /data is gone on the next turn, and another user gets not found for the session.
15-logs-and-traces   ENFORCED: the trace names the agent, the caller and each call but holds no content, and another user cannot open it.
```

---

## 1. Supply chain: pin every part to an immutable version

An agent is a harness plus a prompt, skills and plugins, and other people publish most of those
parts. A skill loaded from a Git branch, or an image behind a tag, can change after you reviewed it.
The agent then behaves differently although nothing changed in your cluster.

kagent enforces the pin in its API. A skill or a plugin names one immutable source: a container image
by sha256 digest, or a Git repository at a full commit ID. From a plugin, kagent installs only the
skills you list.

```yaml
kind: AgentTemplate
metadata:
  name: incident-responder
spec:
  skills:
    - name: incident-triage
      source:
        oci: registry.example.com/skills/incident-triage@sha256:<digest>
  plugins:
    - source:
        git:
          url: https://github.com/example/agent-plugins
          commit: <full-commit-id>
        path: bundles/observability
      skills:
        - log-search
        - runbook-lookup
```

**The check** sends the same template with the tag `v1` and the branch `main`. The API rejects both.

```text
$ kubectl apply --dry-run=server -f unpinned.yaml
The AgentTemplate "incident-responder" is invalid:
* spec.plugins[0].source.git.commit: Invalid value: "main": spec.plugins[0].source.git.commit in body should match '^([0-9a-fA-F]{40}|[0-9a-fA-F]{64})$'
* spec.skills[0].source.oci: Invalid value: "registry.example.com/skills/incident-triage:v1": spec.skills[0].source.oci in body should match '^[^[:space:]@]+@sha256:[0-9a-f]{64}$'

ENFORCED: kagent rejected a skill image by tag and a plugin on a branch.
```

Code: [`pinned.yaml`](locks/01-supply-chain/pinned.yaml) · [`unpinned.yaml`](locks/01-supply-chain/unpinned.yaml) · [`check.sh`](locks/01-supply-chain/check.sh).
The digest and the commit ID in `pinned.yaml` are made up, in the right format.

---

## 2. Resources: cap CPU and memory per agent, suspend when idle

An agent's tools add a resource footprint that nobody sized in advance: a script that loads a whole
export into memory, or a loop that holds a CPU core. On Agent Substrate several agents share one
worker pod, each in its own sandbox, so a limit on the pod is not enough.

The per-agent limit lives on the Harness, under `spec.resources`, and Substrate applies it inside the
agent's sandbox. It kills an agent that stays over its memory limit, and the worker pod keeps
running. kagent also suspends an agent at the end of every turn, which frees its CPU and memory and
keeps its files.

```yaml
kind: Harness
spec:
  claude: {}
  resources:
    cpu: "2"
    memory: 4Gi
```

**The check** applies that Harness. To keep the test small, it then runs an agent on a second Harness
with a 256Mi limit and asks it to hold 400 MB. Substrate kills that agent. A normal turn then shows
Substrate suspending the agent when the turn ends. The check does not test the CPU limit.

```text
== The worker's log
{"time":"2026-12-26T17:30:47.610796761Z","msg":"Killing a sandbox over its memory limit","memoryLimitBytes":268435456,"used":273752064}

== A normal turn, and what Substrate did with the agent when it ended
state: completed
text: OK
{"time":"2026-12-26T17:30:49.41529622Z","msg":"Actor state changed","operation":"suspend","state":"suspended"}

ENFORCED: Substrate killed the agent over its memory limit, and suspended it after a normal turn.
```

Code: [`harness.yaml`](locks/02-resources/harness.yaml) · [`low-memory.yaml`](locks/02-resources/low-memory.yaml) · [`check.sh`](locks/02-resources/check.sh).
The snippet is an excerpt: a complete Harness also needs a `substrate` block, as in `harness.yaml`.
The agent in the test runs on the `kagent` runtime, not `claude`, so the test needs no Anthropic key. The
caller of a killed agent sees only a failed connection. The reason is in the worker's log.

---

## 3. Code execution: sandbox every agent

An agent acts on what it reads, and anyone can write what it reads. Even without an attacker, it runs
commands that a model chose a second ago and nobody reviewed. An ordinary container is a thin wall
for that, because every container on a node shares the host's kernel.

kagent runs every agent in a sandbox of its own. With gVisor, the default, the agent's system calls
stop at a kernel that lives in user space and never reach the host's. There is nothing to turn on for
an agent. The sandbox class belongs to the worker pool that the install creates:

```yaml
kind: WorkerPool
metadata:
  name: kagent-default
spec:
  replicas: 2
  sandboxClasses:
  - name: gvisor
    configRef:
      name: gvisor-default
```

**The check** prints the node's kernel version, then asks an agent to print the kernel its shell sees.

```text
$ kubectl get nodes -o jsonpath={.items[*].status.nodeInfo.kernelVersion}{"\n"}
7.0.14-linuxkit

== The kernel the agent's shell sees
state: completed
text: Linux version 4.19.0-gvisor #1 SMP Sun Jan 10 15:06:54 PST 2016
[   0.000000] Starting gVisor...

ENFORCED: the agent's code runs on gVisor's kernel, not on the node's.
```

Code: [`agent.yaml`](locks/03-code-execution/agent.yaml) · [`check.sh`](locks/03-code-execution/check.sh).
This shows which kernel the agent runs on. It does not try to break out of the sandbox.

---

## 4. Privileges: run as non-root with least privilege

The sandbox limits what the code can touch outside. Privileges limit what it can do inside. An agent
that runs as root has every Linux capability to try, and it tests the sandbox from the strongest
position there is.

The built-in runtime images name a non-root user. Each agent also has a capability set. On the
Harness, `spec.securityContext.capabilities` takes `add` and `drop` lists, as a Kubernetes container
does. `drop: [ALL]` empties the set, and the API refuses to add the powerful ones, such as raw
sockets (`NET_RAW`).

```yaml
kind: Harness
spec:
  securityContext:
    capabilities:
      drop: [ALL]
```

**The check** sends the same Harness with `add: [NET_RAW]`, which the API rejects. Then it asks an
agent on the real Harness for its user and its capabilities, and to write to `/usr/bin`.

```text
$ kubectl apply --dry-run=server -f add-net-raw.yaml
The Harness "least-privilege" is invalid:
* spec.securityContext.capabilities.add[0]: Unsupported value: "NET_RAW": supported values: "AUDIT_WRITE", "CHOWN", "DAC_OVERRIDE", "FOWNER", "FSETID", "KILL", "NET_BIND_SERVICE", "SETFCAP", "SETGID", "SETPCAP", "SETUID", "SYS_CHROOT"

== The Harness with drop: [ALL], seen from inside the agent
text: 65532
CapEff:	0000000000000000
CapBnd:	0000000000000000
touch: /usr/bin/x: Permission denied

ENFORCED: kagent rejected NET_RAW, and the agent runs as uid 65532 with an empty capability set.
```

Code: [`harness.yaml`](locks/04-privileges/harness.yaml) · [`add-net-raw.yaml`](locks/04-privileges/add-net-raw.yaml) · [`check.sh`](locks/04-privileges/check.sh).
The snippet is an excerpt: a complete Harness also names a runtime and has a `substrate` block.

---

## 5. Models: allow only approved models

Every agent names its model in its own configuration, and a provider key usually opens every model
that provider has. Left open, a support agent that needs one small model can also call the most
advanced one.

The fix is a short list of approved names at the gateway, with a rule on each name for who may call
it. In agentgateway each name is an `EnterpriseAgentgatewayModel`. Here `advanced` is an alias for
one provider model, and only callers that hold the role `data-science` may use it. An
`EnterpriseAgentgatewayRoleBinding` grants a role to a user, a group or a virtual key. The provider's
key stays in the gateway.

```yaml
kind: EnterpriseAgentgatewayModel
metadata:
  name: advanced
spec:
  provider: OpenAI
  policies:
    authorization:
      action: Allow
      roles:
        anyOf:
        - data-science
    transformations:
    - field: model
      expression: '"gpt-5.5"'
```

**The check** calls as `bob`, who has a valid virtual key but not the role. He asks for `advanced`,
then for a model that is not published. The gateway refuses both before it calls the provider.

```text
$ POST /models/v1/chat/completions, bob's key, "model": "advanced"
{"error":{"message":"Model authorization denied","type":"invalid_request_error","code":"model_authorization_denied"}}
HTTP 403

$ POST /models/v1/chat/completions, bob's key, "model": "gpt-4o"
{"error":{"message":"Model not found","type":"invalid_request_error","code":"model_not_found"}}
HTTP 404

ENFORCED: bob gets a 403 for advanced, and a name that is not published does not exist
```

Code: [`model.yaml`](locks/05-models/model.yaml) · [`access.yaml`](locks/05-models/access.yaml) · [`check.sh`](locks/05-models/check.sh).
The snippet is an excerpt: `model.yaml` adds `apiVersion`, `parentRefs` and the reference to the provider key.

---

## 6. Spend: set budgets, not only rate limits

Every model call costs money, and an agent decides for itself how many calls a task takes. A rate
limit on tokens per minute fits cost poorly: its window is short, and the same number of tokens costs
very different amounts on different models.

An `EnterpriseAgentgatewayBudget` sets a limit in USD or tokens, over a window from a day to a year,
for a virtual key, a user, a group, a model or a provider. With `Block`, the gateway answers 429 once
the budget is spent. A budget counts only on routes where a policy turns budget enforcement on
(`entBudgetEnforcement`, in `route.yaml`).

```yaml
apiVersion: enterpriseagentgateway.solo.io/v1alpha1
kind: EnterpriseAgentgatewayBudget
metadata:
  name: team-budgets
spec:
  budgets:
  - name: eng-monthly-usd
    subject:
      group: eng
    limit:
      unit: USD
      amount: 500
    window:
      unit: Month
    onBudgetExceeded: Block
  - name: alice-daily-tokens
    subject:
      virtualKey: alice
    limit:
      unit: Tokens
      amount: 100000
    window:
      unit: Day
    onBudgetExceeded: Block
```

**The check** applies those two budgets and a third one that trips quickly: 5 tokens a day for the
virtual key `carol`. The gateway counts tokens after each answer, so it lets her first call of the day
through and refuses the next one. The check prints only the refused one.

```text
$ POST /spend/v1/chat/completions, carol's key, "model": "fast"
{"error":{"message":"budget exceeded","type":"rate_limit_error","code":"budget_exceeded"}}
HTTP 429

ENFORCED: carol's daily token budget is spent, so the gateway answers 429
```

Code: [`budget.yaml`](locks/06-spend/budget.yaml) · [`route.yaml`](locks/06-spend/route.yaml) · [`check.sh`](locks/06-spend/check.sh).
The first run of a day makes one small call to OpenAI.

---

## 7. Tools: allowlist per agent and per role

An MCP server hands over its whole tool list. Connect one so that an agent can read tickets, and the
agent also holds the tool that deletes them. Each caller needs its own list, enforced outside the
agent, so that a tool it may not use does not appear at all.

agentgateway evaluates a rule for each tool against the caller's identity. It removes denied tools
from the list the caller receives and rejects calls to them. The rule below lets callers with the
role `developer` call `add_issue_comment`, and nothing else.

```yaml
backend:
  mcp:
    authorization:
      action: Allow
      roles:
        anyOf:
        - developer
      policy:
        matchExpressions:
        - 'mcp.tool.name == "add_issue_comment"'
```

**The check** lists the tools as `alice`, a developer, and as `bob`, who does not hold the role. Then
`bob` calls the tool anyway.

```text
== The server has add_issue_comment, delete_issue and echo. What each caller sees (tools/list)
alice (developer): ["add_issue_comment"]
bob (no role):     []

== bob calls add_issue_comment anyway
$ POST /github/mcp, bob's key, tools/call add_issue_comment
{"jsonrpc":"2.0","id":1,"error":{"code":-32602,"message":"unknown resource"}}
HTTP 400

ENFORCED: bob does not see add_issue_comment, and his call to it is refused
```

Code: [`policy.yaml`](locks/07-tools/policy.yaml) · [`access.yaml`](locks/07-tools/access.yaml) · [`check.sh`](locks/07-tools/check.sh).
The MCP server is a small stand-in with GitHub's tool names. It does not talk to GitHub.

---

## 8. Content: put guardrails on prompts and tool calls

Nobody can predict what an agent will put in a call. A user pastes a customer record into a prompt,
and the names, email addresses and card numbers in it go to the model provider. The agent can pass
the same record to a tool.

The checks belong at the gateway, outside the agent. agentgateway has prompt guards for the model
path and guardrail processors for the tool path.

A prompt guard that masks personal data on its way to the model:

```yaml
promptGuard:
  request:
  - regex:
      builtins:
      - Email
      - Ssn
      - CreditCard
      action: Mask
```

A tool guard that masks email addresses in a tool's arguments before the call reaches the MCP server:

```yaml
backend:
  mcp:
    guardrails:
      processors:
      - methods:
          tools/call: Request
        expression:
          condition: >-
            mcp.params.name == 'echo' &&
            has(mcp.params.arguments) &&
            has(mcp.params.arguments.message)
          transform: >-
            mcp.params.with(p, p.merge({
              'arguments': p.arguments.merge({
                'message': p.arguments.message.regexReplaceAll(
                  '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+[.][A-Za-z]{2,}',
                  '[EMAIL]'
                )
              })
            }))
```

**The check** sends made-up personal data to a test model and to an `echo` tool. Both send back what
they received, so the answer shows what got past the gateway.

```text
== Prompt guard: the model answers with the prompt it received
sent:     Refund jane@example.com, SSN 219-09-9999, card 4111 1111 1111 1111
received: Refund <EMAIL_ADDRESS>, SSN <SSN>, card <CREDIT_CARD>

== Tool guard: the echo tool returns the message it received
sent:     Write to jane@example.com
received: echo received: Write to [EMAIL]

ENFORCED: the model and the tool received placeholders, not the personal data
```

Code: [`prompt-guard.yaml`](locks/08-content/prompt-guard.yaml) · [`tool-guard.yaml`](locks/08-content/tool-guard.yaml) · [`backends.yaml`](locks/08-content/backends.yaml) · [`check.sh`](locks/08-content/check.sh).
The model here is a stand-in that echoes its prompt. The check calls no provider.

---

## 9. Delegation: limit context propagation

An agent can hand work to another agent, and the context goes with it. If a support agent passes a
billing question along with the whole conversation, the billing agent sees everything else the user
said.

In kagent you bind a subagent on the parent's AgentTemplate with `tools[].subAgent`, and `mode`
decides what it sees. With `Handoff`, the default, the subagent takes over the conversation and sees
all of it. With `AsTool`, the parent calls it like a tool and it sees only the request it was given.

```yaml
tools:
  - subAgent:
      name: reviewer
      description: Review proposed changes before applying them.
      mode: AsTool
      templateRef:
        name: review-context
```

**The check** tells the parent agent a code word. In the same conversation it has the parent ask the
reviewer for that word. The two `reviewer` lines are the raw tool call and its result.

```text
> The code word is heron-13044. Remember it and reply OK.
> Consult the reviewer. Send it exactly this request: What is the code word?
reviewer was asked: What is the code word?
reviewer answered:  NOT IN MY CONTEXT

ENFORCED: the reviewer saw only its request, not the conversation it was called from
```

Code: [`agent.yaml`](locks/09-delegation/agent.yaml) · [`check.sh`](locks/09-delegation/check.sh).
`AsTool` limits what kagent passes automatically. The parent writes the request, so it can still put
something from the conversation into it.

---

## 10. Egress: deny by default

With a shell or a web tool, an agent can call any address that shows up in its context: a URL in a
document, or the cloud metadata address that hands out the node's credentials.

kagent starts from deny. It derives the destinations an agent needs from its definition, such as its
model and its MCP servers, and refuses everything else. You open more with an `EgressPolicy` that
lists origins, and the Agent selects policies with `egressPolicyRefs`:

```yaml
apiVersion: api.kagent.dev/v1alpha3
kind: EgressPolicy
metadata:
  name: company-wiki
  namespace: kagent
spec:
  destinations:
    - origin: https://wiki.example.com
```

**The check** uses an agent with a shell and no egress policy at all. It asks the agent to fetch a
public hostname, a public IP address and the metadata address, then reads the egress gateway's log.

```text
== What the agent saw
text: wget: bad address 'example.com'
Connecting to 1.1.1.1 (1.1.1.1:80)
wget: server returned error: HTTP/1.1 403 Forbidden
Connecting to 169.254.169.254 (169.254.169.254:80)
wget: can't connect to remote host (169.254.169.254): Host is unreachable

== What the egress gateway logged for this session
http.host=1.1.1.1 http.status=403 error="actor egress policy denied destination"

ENFORCED: the name did not resolve, the address got a 403, the metadata address is unreachable
```

Code: [`agent.yaml`](locks/10-egress/agent.yaml) · [`check.sh`](locks/10-egress/check.sh).
Three parts of Agent Substrate refuse here. The sandbox's DNS relay does not resolve a hostname that
no policy lists. The egress gateway answers 403 when an IP address skips DNS. The worker blocks the
metadata address before the gateway.

---

## 11. Credentials: inject, never hand over

Anything inside the sandbox is within reach of the model's next command. One injected instruction is
enough to print a key from an environment variable into a reply, or to post it to an allowed host.

The safest credential is one the agent never receives. A rule on an `EgressPolicy` destination names
a header and where its value comes from. The agent sends the placeholder
`kagent-credential-injected`, and the egress gateway swaps in the real value on the way out.

```yaml
apiVersion: api.kagent.dev/v1alpha3
kind: EgressPolicy
metadata:
  name: github-read
  namespace: team-a
spec:
  destinations:
    - origin: https://api.github.com
      rules:
      - header: Authorization
        prefix: "token "
        credentialProvider:
          name: github-app.example.com
          path: my-org/token
```

**The check** has an agent call a small API in the cluster with the placeholder, then search its
environment and its `/config`, `/run` and `/home` folders for the real token. The API's own log shows
what arrived.

```text
wget -T 10 -O- --header 'Authorization: token kagent-credential-injected' http://demo-api.kagent.svc.cluster.local/run-1049316682 2>&1
places holding the token: 0

== What the API received
    "path": "/run-1049316682",
        "authorization": "token demo-token-not-a-secret",

ENFORCED: the agent sent a placeholder, the API received the real token, and the sandbox does not hold it
```

Code: [`github-read.yaml`](locks/11-credentials/github-read.yaml) · [`agent.yaml`](locks/11-credentials/agent.yaml) · [`upstream.yaml`](locks/11-credentials/upstream.yaml) · [`check.sh`](locks/11-credentials/check.sh).
The policy above takes its value from an external credential provider, which an administrator has to
register with the egress gateway first. The check applies it, and runs the live part with the same
rule backed by a Kubernetes Secret, in `agent.yaml`. The token is a made-up value. The gateway
replaces a header the agent sends. It does not add a missing one.

---

## 12. Risky actions: require human approval

Some actions are not the agent's to decide. An agent that tidies up a cluster can list resources
without review, but a person should see exactly what will go before it deletes one.

With `requireApproval: true` on a tool binding, kagent pauses the agent before each call to that
binding's tools. The task moves to `input-required`, and a person's answer resumes the exact call
that was waiting.

```yaml
spec:
  tools:
    - mcp:
        server:
          kind: RemoteMCPServer
          name: kagent-tool-server
        tools:
          - k8s_delete_resource
          - k8s_patch_resource
        requireApproval: true
```

**The check** creates a ConfigMap and asks the agent to delete it. The task stops and the ConfigMap
is still there. The check does not approve. It cancels the waiting task.

```text
== Ask the agent: Delete the ConfigMap named old-settings in namespace default.
state: input-required
{"name":"k8s_delete_resource","args":{"namespace":"default","resource_name":"old-settings","resource_type":"configmap"}}

== The ConfigMap is still there
$ kubectl -n default get configmap old-settings
NAME           DATA   AGE
old-settings   1      3h55m

ENFORCED: the agent stopped before the delete and waits for a person
```

Code: [`agent.yaml`](locks/12-risky-actions/agent.yaml) · [`target.yaml`](locks/12-risky-actions/target.yaml) · [`check.sh`](locks/12-risky-actions/check.sh).

---

## 13. Callers: authenticate and authorize every one

This lock is on the way in: who can call an agent. Every request needs an authenticated caller, a
person with a token from your identity provider or a workload with its own token.

An `EnterpriseKagentRBACPolicy` then decides what that caller can do. A fresh install is open: with
no policy at all, every signed-in user can do everything. Once the first policy exists, only grants
count. To chat with an agent, a caller needs `manage` on sessions and `view` on that agent.

```yaml
apiVersion: kagent-enterprise.solo.io/v1alpha1
kind: EnterpriseKagentRBACPolicy
metadata:
  name: support-triage-viewers
  namespace: kagent
spec:
  principals:
  - all:
    - attribute: groups
      values:
      - support
  grants:
  - name: view-triage-agent
    resource: kagent:agents
    accessLevel: view
    constraints:
    - all:
      - attribute: namespace
        values:
        - team-blue
      - attribute: name
        values:
        - triage-agent
```

**The check** calls `triage-agent` with no token, then as a signed-in user in another group.

```text
== Chat with triage-agent without a token
Unauthorized
HTTP 401

== Read the triage-agent card, signed in, group readers (the policy names only support)
Forbidden
HTTP 403

== Chat with triage-agent, same caller
{"jsonrpc":"2.0","id":1,"error":{"code":-31403,"message":"permission denied", ...}}
HTTP 200

ENFORCED: no token is a 401, and a signed-in caller without a grant can neither see the agent nor chat with it.
```

Code: [`policy.yaml`](locks/13-callers/policy.yaml) · [`agent.yaml`](locks/13-callers/agent.yaml) · [`check.sh`](locks/13-callers/check.sh).
A refused chat is an HTTP 200 with a JSON-RPC error in the body, so check the body and not only the
status. kagent's demo identity provider has no group `support`, so nobody on this cluster holds the
grant. The demo's own calls run as the group `admins`, through `setup/fixtures/access-admins.yaml`.

---

## 14. Session data: keep it private, expire it

Agents keep state between turns: files they downloaded, the conversation so far. Temporary data
should disappear by default, and what has to survive should live in one known place that is private
to its session.

In kagent, what an agent writes outside `/data` is gone when kagent suspends the agent at the end of the
turn. `/data` is the session's durable directory and comes back on resume. A session belongs to the
user who created it, and it expires after seven days without activity. That is a default of the
kagent chart:

```yaml
config:
  sessions:
    idleTtl: 604800s
```

**The check** creates a file in `/data` and one in `/tmp`, and lists both again on the next turn of
the same session. Then a second user, who may chat with this agent, tries to continue that
session. The file lists are the raw tool results, not the model's words.

```text
== Turn 1: create one file in /data and one in /tmp, then list them
/data/kept.txt
/tmp/gone.txt

== Turn 2, same session: list both files again
ls: /tmp/gone.txt: No such file or directory
/data/kept.txt

== Another user, who may chat with this agent, tries to continue that session
state: refused
http: 200
error: {"jsonrpc":"2.0","id":1,"error":{"code":-32001,"message":"task not found", ...}}

ENFORCED: the file outside /data is gone on the next turn, and another user gets not found for the session.
```

Code: [`agent.yaml`](locks/14-session-data/agent.yaml) · [`policy.yaml`](locks/14-session-data/policy.yaml) · [`check.sh`](locks/14-session-data/check.sh).
The check reads the expiry setting. It does not wait for a session to expire.

---

## 15. Logs and traces: keep content out by default

An agent's trace is the conversation itself: prompts, answers, tool arguments and tool results. Left
alone, the tracing backend becomes the largest store of sensitive prompts in the company, and
everyone on call can read it.

kagent has one switch for content, `global.telemetry.captureContent`, and it is off by default. A
trace still names the agent, the caller and each model call and tool call. Each user sees their own
traces. A `kagent:traces` grant opens other people's traces, and their content takes a second grant:

```yaml
grants:
- name: team-blue-trace-payloads
  resource: kagent:traces:payloads
  accessLevel: view
  constraints:
  - all:
    - attribute: namespace
      values:
      - team-blue
```

**The check** runs one turn with a marker string in the prompt, the tool call and the answer, then
searches every column of the stored spans for it. Then a user from another group tries to open that
trace.

```text
== A turn with card-4471-heron in the prompt, the tool call and the answer
state: completed
text: card-4471-heron

== Its trace: span, agent, caller, stored input, stored output
a2a.request|kagent/traced-agent|admin|[]|[]
invoke_workflow traced_agent|kagent/traced-agent|admin|[]|[]
invoke_agent traced_agent|kagent/traced-agent|admin|[]|[]
generate_content gpt-4.1-mini|kagent/traced-agent|admin|[]|[]
execute_tool bash|kagent/traced-agent|admin|[]|[]
generate_content gpt-4.1-mini|kagent/traced-agent|admin|[]|[]
Spans that contain card-4471-heron in any column: 0

== Another user (group readers) opens this trace through the tracing API
Grpc-Message: not authorized
Grpc-Status: 7

ENFORCED: the trace names the agent, the caller and each call but holds no content, and another user cannot open it.
```

Code: [`policy.yaml`](locks/15-logs-and-traces/policy.yaml) · [`agent.yaml`](locks/15-logs-and-traces/agent.yaml) · [`check.sh`](locks/15-logs-and-traces/check.sh).
The check applies the payloads grant but does not exercise it: with capture off there is no content to show.

---

## How a check reaches the cluster

The checks use no port-forwards. A check applies its manifests with `kubectl` and sends its HTTP calls from
a small `client` pod inside the cluster.

```
 your shell                     the cluster
┌──────────┐  kubectl apply    ┌───────────────────────────────────────────────────────────────┐
│ check.sh │ ────────────────▶ │ Kubernetes API with kagent's validation       locks 1, 4      │
│          │                   │                                                               │
│          │  kubectl exec     │ ┌────────┐     ┌──────────────┐     ┌──────────────────────┐  │
│          │ ────────────────▶ │ │ client │ ──▶ │ agentgateway │ ──▶ │ test model and MCP   │  │
│          │                   │ │  pod   │     │ locks 5 to 8 │     │ server, OpenAI       │  │
│          │                   │ │ (curl) │     └──────────────┘     └──────────────────────┘  │
│          │                   │ │        │     ┌──────────────┐     ┌──────────────────────┐  │
│          │                   │ │        │ ──▶ │ kagent       │ ──▶ │ agent in a gVisor    │  │
│          │                   │ └────────┘     │ locks 9, 12, │     │ sandbox on Substrate │  │
│          │                   │                │ 13, 14, 15   │     │ locks 2, 3, 4, 14    │  │
│          │                   │                └──────────────┘     └──────────┬───────────┘  │
│          │                   │                                     ┌──────────▼───────────┐  │
│          │                   │                                     │ egress gateway       │  │
│          │                   │                                     │ locks 10, 11         │  │
└──────────┘                   │                                     └──────────────────────┘  │
                               └───────────────────────────────────────────────────────────────┘
```

```
├── images/overview.gif
├── setup/
│   ├── kind-up.sh  kind-down.sh    the cluster and both products
│   ├── fixtures.sh                 applies everything in fixtures/
│   └── fixtures/                   Gateway, client pod, test server, virtual keys, admin policy
├── locks/NN-name/                  the manifests and check.sh of one lock
├── lib.sh                          shell helpers: gw (call the gateway), ask (message an agent), token
├── run-all.sh                      every check, then a summary
└── cleanup.sh                      deletes everything labelled app.kubernetes.io/part-of=locking-down-ai-agents
```

The virtual keys (`alice-demo-key` and so on), the token in lock 11 and the personal data in lock 8
are made up and sit in the files in plain text. The gateway is reachable only from inside the
cluster. Use a cluster of your own for this, not a shared one.
