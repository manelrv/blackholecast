# Build context is server/ (Coolify base directory /server).
#
# No `# syntax=` directive on purpose: the builder's bundled Dockerfile
# frontend is used, so there is no remote frontend image to pin.
#
# Both base images are pinned by digest. To update deliberately: pick the new
# tag (keep the golang version in step with go.mod), then
#   docker buildx imagetools inspect golang:<tag>
#   docker buildx imagetools inspect gcr.io/distroless/static-debian12:nonroot
# copy the top-level "Digest:" of each into the FROM lines below, rebuild, run
# the container and check /health, and commit the change on its own.
FROM golang:1.27.4@sha256:205c7636d74e0ffbe3d007162df7d74f859f5a8c8322dfb9f907977686c126cf AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
# The version shown in the daily report: VERSION when set, else the short
# commit Coolify passes as SOURCE_COMMIT ("Include Source Commit in Build" on
# the application), else "dev".
ARG VERSION=dev
ARG SOURCE_COMMIT=
RUN v="${VERSION}"; \
    if [ "$v" = dev ] && [ -n "${SOURCE_COMMIT}" ]; then v="$(printf %.7s "${SOURCE_COMMIT}")"; fi; \
    CGO_ENABLED=0 go build -trimpath -ldflags "-s -w -X main.version=${v}" \
    -o /out/blackholecast-server ./cmd/blackholecast-server

# distroless/static ships CA certificates and a nonroot user (uid 65532) but no
# shell or curl, so the health check is the binary's own -healthcheck flag. It
# probes the default :8080; if you override the port, set BLACKHOLECAST_ADDR
# (read by both the server and the probe), not only -addr.
FROM gcr.io/distroless/static-debian12:nonroot@sha256:afa5c872c891853ca7fcf1f12c3edb23f7eeef36189728842dd51042ff57f7ab
COPY --from=build /out/blackholecast-server /blackholecast-server
USER nonroot:nonroot
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=5s --retries=3 \
    CMD ["/blackholecast-server", "-healthcheck"]
ENTRYPOINT ["/blackholecast-server"]
