# Lab 10: One front door (submission notes)

Kind cluster `k8s-course`, Envoy Gateway v1.7.0, 2026-12-16. Gateway address
`172.22.0.5` (from `cloud-provider-kind`); tests used port-forward on 8888/8443.

| Step | Result |
|---|---|
| 1 Gateway | `web` PROGRAMMED True, ADDRESS 172.22.0.5 |
| 2 Host routes | vote.localtest.me and result.localtest.me work; no NodePort Services left; localhost:30080/30081 dead |
| 3 Path route | `vote.localtest.me/results` returns the result page |
| 4 Canary | see counts below; header route always hits the canary |
| 5 TLS | `curl -k https://vote.localtest.me:8443` returns the page; key deleted, only a Secret in the cluster |
| 6 cert-manager | Certificate `localtest-auto-tls` Ready True, served by the Gateway |
| 7 Rate limit | 20 requests: 10 x 200, 10 x 429 |

## Canary counts (50 requests each)

| Weights stable/canary | stable | canary |
|---|---|---|
| 90/10 | 46 | 4 |
| 50/50 | 24 | 26 |
| 0/100 | 0 | 50 |

Header `x-canary: true`: 10 of 10 requests hit `vote-canary`.

## TLS secret

    openssl req -x509 -newkey rsa:2048 -nodes -days 30 -keyout tls.key -out tls.crt \
      -subj "/CN=*.localtest.me" -addext "subjectAltName=DNS:*.localtest.me"
    kubectl create secret tls localtest-tls -n vote-app --cert=tls.crt --key=tls.key
    rm tls.key tls.crt
