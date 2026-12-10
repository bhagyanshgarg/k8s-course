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
Public image: **`ghcr.io/bhagyanshgarg/hello-site:1.0`**

Run it anywhere: `docker run -p 8080:80 ghcr.io/bhagyanshgarg/hello-site:1.0`

Local copies were deleted, and the image was pulled back while logged out of ghcr.io, which proves it is public:
```
$ docker rmi ghcr.io/bhagyanshgarg/hello-site:1.0 hello-site:1.0
$ docker run -d --name hello-reg -p 8082:80 ghcr.io/bhagyanshgarg/hello-site:1.0
Digest: sha256:6b7211156644e2b23d078e458427b8068abcf8cf70bb6915c6fe173322a7b4f3
Status: Downloaded newer image for ghcr.io/bhagyanshgarg/hello-site:1.0
$ curl -s localhost:8082
<h1>Hello, Kubernetes course!</h1>
<p>Built by Bhagyansh Garg with a Dockerfile.</p>
```

## Step 6 — voting app with Compose
```
$ docker compose -f labs/ch01-why-kubernetes/compose.yaml up -d
$ docker compose -f labs/ch01-why-kubernetes/compose.yaml ps
SERVICE   IMAGE                                          STATUS              PORTS
db        postgres:15-alpine                             Up About a minute   5432/tcp
redis     redis:7-alpine                                 Up About a minute   6379/tcp
result    dockersamples/examplevotingapp_result:before   Up About a minute   0.0.0.0:8081->80/tcp, [::]:8081->80/tcp
vote      dockersamples/examplevotingapp_vote:before     Up About a minute   0.0.0.0:8080->80/tcp, [::]:8080->80/tcp
worker    dockersamples/examplevotingapp_worker:latest   Up 20 seconds       
```

## Step 7 — vote and watch the result update
One vote for Cats on http://localhost:8080. Result page at http://localhost:8081:

![result page with 1 vote](result.png)

```
$ docker compose -f labs/ch01-why-kubernetes/compose.yaml logs worker
worker-1  | Connected to db
worker-1  | Found redis at 172.21.0.3
worker-1  | Connecting to redis
worker-1  | Processing vote for 'a' by 'a81e96902c43d68'
```

## Step 8 — break it on purpose
While the worker was stopped, the two new votes were not lost: they waited in the Redis `votes` list (length 2), and the database and result page stayed at 1 vote because nothing moved them. Compose did not restart the stopped worker on its own. When I ran `docker compose start worker`, it drained the queue (length 0) and both votes appeared in Postgres.

```
$ docker compose -f compose.yaml stop worker
 Container ch01-why-kubernetes-worker-1 Stopping 
 Container ch01-why-kubernetes-worker-1 Stopped 
# two votes for Dogs (b), sent with: curl -s -d vote=b localhost:8080
$ docker compose -f compose.yaml exec redis redis-cli llen votes
2
$ docker compose -f compose.yaml exec db psql -U postgres -c 'select vote, count(*) from votes group by vote;'
 vote | count 
------+-------
 a    |     1
(1 row)

$ docker compose -f compose.yaml start worker
 Container ch01-why-kubernetes-worker-1 Starting 
 Container ch01-why-kubernetes-worker-1 Started 
$ docker compose -f compose.yaml exec redis redis-cli llen votes
0
$ docker compose -f compose.yaml exec db psql -U postgres -c 'select vote, count(*) from votes group by vote;'
 vote | count 
------+-------
 a    |     1
 b    |     2
(2 rows)

$ docker compose -f compose.yaml logs worker | tail -4
worker-1  | Found redis at 172.21.0.3
worker-1  | Connecting to redis
worker-1  | Processing vote for 'b' by '8e54a9dee5e15f1'
worker-1  | Processing vote for 'b' by 'e270d5d13952344'
```
