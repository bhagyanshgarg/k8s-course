# Lab 1 — Docker basics and the voting app with Compose

## Step 1 — repository
`k8s-course` with `.github/workflows/validate.yaml` and `.github/pull_request_template.md` on `main`; this lab on branch `lab-01`.

```
$ docker run --rm hello-world | head -2

Hello from Docker!
```

## Step 2 — run and inspect a container

```
$ docker ps --filter name=web
CONTAINER ID   IMAGE               COMMAND                  CREATED        STATUS        PORTS                                     NAMES
ab0d31aea2ed   nginx:1.27-alpine   "/docker-entrypoint.…"   1 second ago   Up 1 second   0.0.0.0:8080->80/tcp, [::]:8080->80/tcp   web
$ curl -s localhost:8080 | head -5
<!DOCTYPE html>
<html>
<head>
<title>Welcome to nginx!</title>
<style>
$ docker exec web ls /usr/share/nginx/html
50x.html
index.html
```

## Step 3 — build your own image

```
$ curl -s localhost:8081
<h1>Hello, Kubernetes course!</h1>
<p>Built by Bhagyansh Garg with a Dockerfile.</p>
$ docker history hello-site:1.0
IMAGE          CREATED         CREATED BY                                      SIZE      COMMENT
6b7211156644   1 second ago    /bin/sh -c #(nop)  EXPOSE 80                    0B        
e7e5620fc09a   2 seconds ago   /bin/sh -c #(nop) COPY file:661022e800a521be…   24.6kB    
7d70ee89ab32   2 seconds ago   /bin/sh -c #(nop)  LABEL org.opencontainers.…   0B        
65645c7bb6a0   20 months ago   RUN /bin/sh -c set -x     && apkArch="$(cat …   38.7MB    buildkit.dockerfile.v0
<missing>      20 months ago   ENV NJS_RELEASE=1                               0B        buildkit.dockerfile.v0
<missing>      20 months ago   ENV NJS_VERSION=0.8.10                          0B        buildkit.dockerfile.v0
<missing>      20 months ago   CMD ["nginx" "-g" "daemon off;"]                0B        buildkit.dockerfile.v0
<missing>      20 months ago   STOPSIGNAL SIGQUIT                              0B        buildkit.dockerfile.v0
<missing>      20 months ago   EXPOSE map[80/tcp:{}]                           0B        buildkit.dockerfile.v0
<missing>      20 months ago   ENTRYPOINT ["/docker-entrypoint.sh"]            0B        buildkit.dockerfile.v0
<missing>      20 months ago   COPY 30-tune-worker-processes.sh /docker-ent…   16.4kB    buildkit.dockerfile.v0
<missing>      20 months ago   COPY 20-envsubst-on-templates.sh /docker-ent…   12.3kB    buildkit.dockerfile.v0
<missing>      20 months ago   COPY 15-local-resolvers.envsh /docker-entryp…   12.3kB    buildkit.dockerfile.v0
<missing>      20 months ago   COPY 10-listen-on-ipv6-by-default.sh /docker…   12.3kB    buildkit.dockerfile.v0
<missing>      20 months ago   COPY docker-entrypoint.sh / # buildkit          8.19kB    buildkit.dockerfile.v0
<missing>      20 months ago   RUN /bin/sh -c set -x     && addgroup -g 101…   5.36MB    buildkit.dockerfile.v0
<missing>      20 months ago   ENV DYNPKG_RELEASE=1                            0B        buildkit.dockerfile.v0
<missing>      20 months ago   ENV PKG_RELEASE=1                               0B        buildkit.dockerfile.v0
<missing>      20 months ago   ENV NGINX_VERSION=1.27.5                        0B        buildkit.dockerfile.v0
<missing>      20 months ago   LABEL maintainer=NGINX Docker Maintainers <d…   0B        buildkit.dockerfile.v0
<missing>      22 months ago   CMD ["/bin/sh"]                                 0B        buildkit.dockerfile.v0
<missing>      22 months ago   ADD alpine-minirootfs-3.21.3-x86_64.tar.gz /…   8.5MB     buildkit.dockerfile.v0
```

## Step 4 — volumes and networks

```
$ docker exec db psql -U postgres -c "create table notes(t text); insert into notes values ('still here');"
CREATE TABLE
INSERT 0 1
$ docker rm -f db
db
$ docker exec db psql -U postgres -c "select * from notes;"
     t      
------------
 still here
(1 row)

$ docker run --rm --network appnet redis:7-alpine redis-cli -h redis ping
PONG
# same command from a container NOT on appnet (default bridge):
$ docker run --rm redis:7-alpine redis-cli -h redis ping
Could not connect to Redis at redis:6379: Name does not resolve
```

## Step 5 — push to ghcr.io
TODO: `ghcr.io/bhagyanshgarg/hello-site:1.0` (public)

## Step 6 — voting app with Compose
TODO

## Step 7 — vote and watch
TODO: screenshot `result.png` and a worker log line

## Step 8 — break it on purpose
TODO
