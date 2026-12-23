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
FROM golang:1.27.5@sha256:3e9fdd830830e9c6005d172aefd8a14aa1fd193c9975c6cb244b7810173f6d1a AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
# The version shown in the daily report: VERSION when set, else the short
# commit Coolify passes as SOURCE_COMMIT ("Include Source Commit in Build" on
# the application), else "dev". /health reports the full SOURCE_COMMIT as
# `commit` (main.commit, empty when unset; the deploy workflow compares it with
# the commit it deployed).
ARG VERSION=dev
ARG SOURCE_COMMIT=
RUN v="${VERSION}"; \
    if [ "$v" = dev ] && [ -n "${SOURCE_COMMIT}" ]; then v="$(printf %.7s "${SOURCE_COMMIT}")"; fi; \
    CGO_ENABLED=0 go build -trimpath -ldflags "-s -w -X main.version=${v} -X main.commit=${SOURCE_COMMIT}" \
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
