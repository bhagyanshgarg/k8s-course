# projects/p1-voting-app/Makefile
#   make cluster       create the kind cluster from ../kind-config.yaml (skipped if it exists)
#   make up            namespace + Secret + every manifest, then wait for the rollouts
#   make test          run smoke-test.sh
#   make status        show what is running
#   make down          delete the vote-app namespace (and so everything in it)
#   make cluster-down  delete the whole kind cluster
#   make validate      server dry-run + yamllint + kubeconform
# DB_PASSWORD defaults to the sample app's hardcoded "postgres" (README, Known
# limitations); override with `make up DB_PASSWORD=...`.
NS          ?= vote-app
CLUSTER     ?= k8s-course
DB_USER     ?= postgres
DB_PASSWORD ?= postgres
DEPLOYS     := redis db worker vote result

.PHONY: cluster up secret test status down cluster-down validate

cluster:
	kind get clusters | grep -qx $(CLUSTER) || kind create cluster --config ../kind-config.yaml

up:
	kubectl apply -f 00-namespace.yaml
	$(MAKE) secret
	kubectl apply -f . -R
	for d in $(DEPLOYS); do kubectl -n $(NS) rollout status deploy/$$d --timeout=180s || exit 1; done

# create-or-update the Secret without writing it to disk
secret:
	kubectl -n $(NS) create secret generic db-credentials \
	  --from-literal=POSTGRES_USER=$(DB_USER) \
	  --from-literal=POSTGRES_PASSWORD='$(DB_PASSWORD)' \
	  --dry-run=client -o yaml \
	| kubectl label --local -f - -o yaml \
	  app.kubernetes.io/name=db app.kubernetes.io/part-of=voting-app \
	| kubectl apply -f -

test:
	./smoke-test.sh

status:
	kubectl -n $(NS) get all,configmap,secret -o wide

down:
	kubectl delete namespace $(NS) --ignore-not-found --wait=true
	@echo "left over:"; kubectl get all -A | grep vote || echo "  nothing"

cluster-down:
	kind delete cluster --name $(CLUSTER)

validate:
	kubectl apply -f . -R --dry-run=server
	yamllint -c ../../.yamllint .
	kubeconform -strict -summary -ignore-missing-schemas $$(grep -rlE '^kind:' . --include='*.yaml')
