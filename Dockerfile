# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
#
# Supply-chain pinning: every base image is pinned by tag AND digest, and the
# Terraform and Vault binaries come from digest-pinned official images, so a
# retagged or republished upstream image cannot change a build. Provider zips
# are checked against .terraform.lock.hcl. Versions are literals (not ARGs) so
# Renovate/Dependabot can bump tag and digest together. Everything pinned here
# was published before 2026-11-15, ahead of the HashiCorp CI compromise
# (HCSEC-2026-64); do not bump to anything newer until a person lifts the
# Renovate freeze rule.

########################
# Terraform for the build platform (provider mirroring and checks)
########################
FROM --platform=$BUILDPLATFORM hashicorp/terraform:1.17.1@sha256:a5d5a5a892c98f60fcbfa81eac2a40fc19e7b3fa7719bccae10ff6111d22524a AS terraform-cli

########################
# Terraform and Vault for the target platform (copied into the final image)
########################
FROM hashicorp/terraform:1.17.1@sha256:a5d5a5a892c98f60fcbfa81eac2a40fc19e7b3fa7719bccae10ff6111d22524a AS terraform-target
FROM hashicorp/vault:2.2.1@sha256:962a92876e168d68eaaa24b0b8b49bbce1cb63024060a67bba95cd158a366fc2 AS vault-target

########################
# Provider mirror for the *target* platform. Edit providers.tf and
# .terraform.lock.hcl together to change providers.
########################
FROM terraform-cli AS mirror

ARG TARGETOS=linux
ARG TARGETARCH

COPY providers.tf /tmp/providers/providers.tf
COPY .terraform.lock.hcl /tmp/providers.lock.hcl
RUN terraform -chdir=/tmp/providers providers mirror -platform=${TARGETOS}_${TARGETARCH} /mirror

# Every mirrored package must match a zip hash (zh:) recorded in the committed
# lock file, and nothing may be missing or extra.
RUN <<'EOF'
set -eu
have=0
bad=0
find /mirror -name '*.zip' > /tmp/zips
while IFS= read -r z; do
  sum=$(sha256sum "$z")
  sum=${sum%% *}
  if grep -q "\"zh:${sum}\"" /tmp/providers.lock.hcl; then
    echo "ok       ${z##*/}"
  else
    echo "NOT IN .terraform.lock.hcl: ${z##*/} (sha256 ${sum})" >&2
    bad=$((bad + 1))
  fi
  have=$((have + 1))
done < /tmp/zips
want=$(grep -c '^provider "' /tmp/providers.lock.hcl)
echo "lock file lists ${want} providers; mirror has ${have} packages; ${bad} unverified"
if [ "$bad" -ne 0 ] || [ "$want" -ne "$have" ]; then
  exit 1
fi
EOF

########################
# Go wrapper (cross-compiled on the build platform)
########################
FROM --platform=$BUILDPLATFORM golang:1.27.3-alpine@sha256:fa3d596898d9f126af7c01d14ee7597bab3f39cccf392ef36b69fe77cd681f18 AS build

ARG TARGETOS=linux
ARG TARGETARCH
ARG VERSION="dev"
ARG GIT_COMMIT=""
ARG GIT_TREE_STATE=""

# Never download another Go toolchain; module hashes come from go.sum.
ENV GOTOOLCHAIN=local \
  GOFLAGS=-mod=readonly

WORKDIR /src
COPY go.mod go.sum ./
RUN --mount=type=cache,target=/go/pkg/mod go mod download && go mod verify

COPY cmd/ cmd/
COPY internal/ internal/
RUN --mount=type=cache,target=/go/pkg/mod --mount=type=cache,target=/root/.cache/go-build \
  CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build -trimpath \
  -ldflags "-s -w \
    -X github.com/stephenwolfe1/terraformer/internal/cli.version=${VERSION} \
    -X github.com/stephenwolfe1/terraformer/internal/cli.gitCommit=${GIT_COMMIT} \
    -X github.com/stephenwolfe1/terraformer/internal/cli.gitTreeState=${GIT_TREE_STATE}" \
  -o /out/terraformer ./cmd/terraformer

########################
# Checks: docker buildx build --target check .  (make check)
# Not part of the default image build.
########################
FROM --platform=$BUILDPLATFORM golangci/golangci-lint:v2.15.0@sha256:fbfcfd12a6f8d7f1b97b3362ca80fc2a244d46863148c73cb88e7793af96c481 AS golangci-lint
FROM --platform=$BUILDPLATFORM hadolint/hadolint:v2.15.1@sha256:32dac94127fd60b7b7e3fbfc65e1383b9b5e25c9bfd7b8536de7a539fe68a12d AS hadolint

FROM --platform=$BUILDPLATFORM golang:1.27.3@sha256:e519d3b0a5b285e5aa53ab9eef02bc6bbb9cb04608389b743a136a9ce75f0d1e AS check

ENV GOTOOLCHAIN=local \
  GOFLAGS=-mod=readonly

COPY --from=golangci-lint /usr/bin/golangci-lint /usr/local/bin/golangci-lint
COPY --from=hadolint /bin/hadolint /usr/local/bin/hadolint
COPY --from=terraform-cli /bin/terraform /usr/local/bin/terraform

WORKDIR /src
COPY go.mod go.sum ./
RUN --mount=type=cache,target=/go/pkg/mod go mod download && go mod verify

COPY . .
RUN --mount=type=cache,target=/go/pkg/mod \
  --mount=type=cache,target=/root/.cache/go-build \
  --mount=type=cache,target=/root/.cache/golangci-lint <<'EOF'
set -eu
echo "==> golangci-lint config";   golangci-lint config verify
echo "==> go format";              golangci-lint fmt --diff
echo "==> go lint";                golangci-lint run
echo "==> go test";                go test -race -count=1 ./...
echo "==> dockerfile lint";        hadolint Dockerfile
echo "==> terraform fmt";          terraform fmt -check -diff -recursive .
echo "==> all checks passed"
EOF

########################
# Runtime image
########################
FROM alpine:3.24.3@sha256:be2656061b536c1883c4034790e21d0a09c5aaaf51968b89368a3c0371ea2c9a

# Packages come from Alpine's signed repositories (apk verifies signatures);
# versions float within the pinned release, which hadolint DL3018 is told to allow.
RUN apk add --no-cache bash git openssh-client make jq curl unzip ca-certificates aws-cli \
  && git config --system --add safe.directory '*'

COPY --from=terraform-target /bin/terraform /usr/local/bin/terraform
COPY --from=vault-target /bin/vault /usr/local/bin/vault
COPY --from=mirror --chmod=755 /mirror /providers
COPY --from=build /out/terraformer /usr/local/bin/terraformer
COPY terraform.rc /etc/terraform.rc

ENV TF_CLI_CONFIG_FILE=/etc/terraform.rc \
  AWS_PAGER="" \
  LANG=C.UTF-8

RUN terraform version && vault version && aws --version && terraformer version

WORKDIR /terraform
ENTRYPOINT ["terraformer"]
