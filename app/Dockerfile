# BASE is passed in by CI: the same nginx image, pulled through the company
# registry's Docker Hub cache rather than from Docker Hub directly.
ARG BASE=nginx:1.27-alpine
FROM ${BASE}
ARG GIT_SHA=dev
COPY index.html /usr/share/nginx/html/index.html
RUN sed -i "s/__GIT_SHA__/${GIT_SHA}/" /usr/share/nginx/html/index.html
LABEL org.opencontainers.image.revision="${GIT_SHA}"
