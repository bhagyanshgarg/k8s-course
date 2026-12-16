# Lab 10: One front door for the voting app

Replaces the vote/result NodePorts with one Envoy Gateway, routed by hostname.

| File | Step |
|---|---|
| `gateway.yaml` | 1 and 5: GatewayClass `eg`, Gateway `web` (HTTP 80 + HTTPS 443) |
| `routes.yaml` | 2 and 3: HTTPRoutes by host, `/results` path route with URLRewrite |
| `services-clusterip.yaml` | 2: vote and result back to ClusterIP |
| `vote-canary.yaml`, `vote-canary-route.yaml`, `count.sh` | 4: canary Deployment/Service, weighted route, counter |
| `stretch/` | 6: cert-manager config, ClusterIssuer, annotated Gateway; 7: rate limit |

Run (Envoy Gateway v1.7.0 installed first, see the lesson 10.3 command):

    kubectl apply -f gateway.yaml -f routes.yaml -f services-clusterip.yaml
    kubectl apply -f vote-canary.yaml -f vote-canary-route.yaml
    # TLS secret is created with kubectl, never committed (see SUBMISSION.md)
    kubectl -n envoy-gateway-system port-forward svc/$(kubectl get svc -n envoy-gateway-system \
      -l gateway.envoyproxy.io/owning-gateway-name=web -o jsonpath='{.items[0].metadata.name}') 8888:80
