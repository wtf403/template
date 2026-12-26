# Editable single-container starter. Replace this with your application's Dockerfile.
# Supply an owner-reviewed, digest-pinned official base in the build workflow.
ARG BASE_IMAGE=docker.io/library/busybox:1.37.0-musl
FROM ${BASE_IMAGE}
WORKDIR /www
RUN printf 'Application ready\n' > index.html \
    && printf 'ok\n' > healthz \
    && chmod 0444 index.html healthz
USER 10001:10001
EXPOSE 8080
HEALTHCHECK --interval=10s --timeout=3s --retries=3 CMD wget -q -O /dev/null http://127.0.0.1:8080/healthz || exit 1
CMD ["httpd", "-f", "-p", "8080", "-h", "/www"]
