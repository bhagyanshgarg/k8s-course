# Lab 3 submission: Write and fix manifests

Date: 2026-12-11. Cluster: kind `k8s-course` (Kubernetes v1.37.0), kubectl v1.37.4,
kubeconform v0.8.0, yamllint 1.38.0, yq v4.54.3.

## 1. Generated Deployments

```
kubectl create deployment vote   --image=dockersamples/examplevotingapp_vote:before   --replicas=2 --dry-run=client -o yaml > labs/ch03-yaml/manifests/vote-deployment.yaml
kubectl create deployment result --image=dockersamples/examplevotingapp_result:before --dry-run=client -o yaml > labs/ch03-yaml/manifests/result-deployment.yaml
kubectl create deployment worker --image=dockersamples/examplevotingapp_worker:latest --dry-run=client -o yaml > labs/ch03-yaml/manifests/worker-deployment.yaml
kubectl create deployment redis  --image=redis:7-alpine      --dry-run=client -o yaml > labs/ch03-yaml/manifests/redis-deployment.yaml
kubectl create deployment db     --image=postgres:15-alpine  --dry-run=client -o yaml > labs/ch03-yaml/manifests/db-deployment.yaml

$ kubectl apply --dry-run=server -f labs/ch03-yaml/manifests/
deployment.apps/db created (server dry run)
deployment.apps/redis created (server dry run)
deployment.apps/result created (server dry run)
deployment.apps/vote created (server dry run)
deployment.apps/worker created (server dry run)
```

Observation: kubectl 1.37 no longer writes `creationTimestamp: null`, but it still adds
`strategy: {}`, `resources: {}` and `status: {}`. For images with a path
(`dockersamples/examplevotingapp_vote`) it invents a container name with a random suffix
(`examplevotingapp-vote-8bmlq`); for `redis` and `postgres` it uses the image name.

## 2. Annotated vote Deployment

`manifests/vote-deployment.yaml`: every line has a comment. Removed `strategy: {}`,
`resources: {}` and `status: {}`, renamed the container to `vote`, added `containerPort: 80`.

```
$ kubeconform -strict -summary labs/ch03-yaml/manifests/vote-deployment.yaml
Summary: 1 resource found in 1 file - Valid: 1, Invalid: 0, Errors: 0, Skipped: 0
```

## 3. The six broken files

| File | Error message (first tool that caught it) | Cause | Fix |
|---|---|---|---|
| 01-tabs.yaml | `error converting YAML to JSON: yaml: line 5: found character that cannot start any token` (kubectl, before reaching the server) | A TAB indents `name:`. YAML allows only spaces for indentation. | Replace the tab with two spaces. |
| 02-indent.yaml | `error converting YAML to JSON: yaml: line 10: mapping values are not allowed in this context` (kubectl) | `ports:` is indented deeper than its sibling `image:`, so the parser reads it as part of the image string `nginx:1.27-alpine ports`. | Line `ports:` up with `image:`. |
| 03-list.yaml | `Pod in version "v1" cannot be handled as a Pod: json: cannot unmarshal object into Go struct field PodSpec.spec.containers of type []v1.Container` (server) | `containers` must be a list, but `name`/`image` were written as a map (no `- `). | Start the container with `- name: web`. |
| 04-kind.yaml | `pod in version "v1" cannot be handled as a Pod: no kind "pod" is registered for version "v1"` (server) | Kinds are case-sensitive. | `kind: Pod`. |
| 05-types.yaml | `json: cannot unmarshal bool into Go struct field EnvVar.spec.containers.env.value of type string`; after fixing that: `cannot unmarshal string into Go struct field ContainerPort.spec.containers.ports.containerPort of type int32` (server) | Two type errors: bare `yes` is a YAML 1.1 boolean but env values must be strings; `"80"` is a string but `containerPort` is an int32. The server reports only the first one; kubeconform reports both at once. | `value: "yes"` and `containerPort: 80`. |
| 06-selector.yaml | `The Deployment "broken-6" is invalid: spec.template.metadata.labels: Invalid value: {"app":"website"}: selector does not match template labels` (server only; kubeconform says valid) | `selector.matchLabels` is `app: web` but the Pod template is labelled `app: website`. | Template label `app: web`. |

```
$ kubectl apply --dry-run=server -f labs/ch03-yaml/fixed/
pod/broken-1 created (server dry run)
pod/broken-2 created (server dry run)
pod/broken-3 created (server dry run)
pod/broken-4 created (server dry run)
pod/broken-5 created (server dry run)
deployment.apps/broken-6 created (server dry run)

$ kubeconform -strict -summary labs/ch03-yaml/fixed/
Summary: 6 resources found in 6 files - Valid: 6, Invalid: 0, Errors: 0, Skipped: 0
```

## 4. The silent failure

kubeconform only checks each file against the JSON schema of its kind: is every field
known, and does every value have the right type? `app: website` is a perfectly valid
string label, and `app: web` is a perfectly valid selector, so the schema is satisfied.
The rule that a Deployment's selector must match its own template's labels is a
cross-field rule. It lives in the API server's validation code, not in the schema, so only
`kubectl apply --dry-run=server` (or a real apply) catches it. The server is strict here
because a Deployment whose Pods don't match its selector would create Pods forever
without ever seeing them as its own.

A Service is different: its selector points at *other* objects (Pods) that may not exist
yet, may come later, or may be created by a different team. Kubernetes cannot know which
Pods you meant, so a Service with `selector: {app: website}` is accepted without any
warning. It simply gets no endpoints. I proved it on the cluster: with the fixed
broken-6 Deployment running (Pods labelled `app=web`) and a Service selecting
`app: website`, the EndpointSlice was empty (`ENDPOINTS <unset>`); after patching the
selector to `app: web` it listed both Pod IPs (`10.244.2.2,10.244.1.3`). The symptom is
"connection refused / no route" at runtime, not an error at apply time.

## 5. Stretch: validate on every commit

`.githooks/pre-commit` runs yamllint and kubeconform on the staged YAML files (skipping
`broken/`), with the repo's `.yamllint` rules. Enable it once per clone with
`make hooks` (`git config core.hooksPath .githooks`). `make validate` checks all of `labs/`.

A commit with a deliberate error (`containerport` instead of `containerPort`) was blocked:

```
$ git commit -m "deliberate error test"
pre-commit: yamllint labs/ch03-yaml/manifests/bad-test.yaml
pre-commit: kubeconform labs/ch03-yaml/manifests/bad-test.yaml
labs/ch03-yaml/manifests/bad-test.yaml - Pod bad-test is invalid: problem validating schema. Check JSON formatting: jsonschema validation failed with 'https://raw.githubusercontent.com/yannh/kubernetes-json-schema/master/master-standalone-strict/pod-v1.json#' - at '/spec/containers/0/ports/0': missing property 'containerPort' - at '/spec/containers/0/ports/0': additional properties 'containerport' not allowed
Summary: 1 resource found in 1 file - Valid: 0, Invalid: 1, Errors: 0, Skipped: 0
pre-commit: validation failed, commit blocked. Fix the errors above.
```

And one with a tab (yamllint catches it too):

```
pre-commit: yamllint labs/ch03-yaml/manifests/bad-tab.yaml
labs/ch03-yaml/manifests/bad-tab.yaml
  4:1       error    syntax error: found character '\t' that cannot start any token (syntax)
...
pre-commit: validation failed, commit blocked. Fix the errors above.
```

## 6. Stretch: transform with yq

```
for f in labs/ch03-yaml/manifests/*-deployment.yaml; do
  yq -i '.spec.replicas = 3 | .metadata.labels."app.kubernetes.io/part-of" = "voting-app"' "$f"
done

$ git diff --stat
 labs/ch03-yaml/manifests/db-deployment.yaml     | 9 +++++----
 labs/ch03-yaml/manifests/redis-deployment.yaml  | 9 +++++----
 labs/ch03-yaml/manifests/result-deployment.yaml | 9 +++++----
 labs/ch03-yaml/manifests/vote-deployment.yaml   | 3 ++-
 labs/ch03-yaml/manifests/worker-deployment.yaml | 9 +++++----
 5 files changed, 22 insertions(+), 17 deletions(-)
```

Notes:
- `yq -i '…' file1 file2 …` in one call does **not** edit each file: it treats them as one
  stream and writes all five documents into the first file. Hence the loop.
- yq re-indents kubectl's lists (`- image:` moves two spaces right) and puts one space
  before inline comments. That is why the four generated files show 9 changed lines and
  the vote file (already in yq style) only 3.
- `replicas: 3` is fine for vote, result and worker, but not for redis and db: three
  separate Postgres Pods without shared storage are three different databases. Chapter 9
  (StatefulSets) handles that properly.
