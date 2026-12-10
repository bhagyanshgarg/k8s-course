# start from a small, official base image
FROM nginx:1.27-alpine

LABEL org.opencontainers.image.source="https://github.com/bhagyanshgarg/k8s-course"

# add your file into the image
COPY index.html /usr/share/nginx/html/index.html

# documents the port; it does not publish it
EXPOSE 80
# no CMD needed: the nginx base image already starts nginx
