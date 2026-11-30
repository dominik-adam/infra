# Tiny HTTP server for the deploy smoke test (~5 MB, multi-arch base).
FROM busybox:1.37
ARG VERSION=dev
RUN mkdir -p /www && echo "hello from infra smoke test, version ${VERSION}" > /www/index.html
EXPOSE 8080
HEALTHCHECK --interval=5s --timeout=2s --retries=3 CMD wget -qO- http://127.0.0.1:8080/ >/dev/null || exit 1
USER 65534
CMD ["httpd", "-f", "-p", "8080", "-h", "/www"]
