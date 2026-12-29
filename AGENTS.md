# AGENTS.md

Guidance for coding agents working in this repository.

## Overview

`terraformer` is a Go CLI (cobra + viper, Go 1.27) that wraps `terraform` for
consistent local/Docker/CI runs, shipped as a multi-arch Docker image with
Terraform, a pre-mirrored provider cache, the AWS CLI and the Vault CLI. It is
intentionally generic: no company-specific hosts, registries, providers or
naming conventions belong in this repo. Deployment context
(`REPO`/`ACCOUNT`/`ENVIRONMENT`/`REGION`), `state.yaml` gating and backend
keys are all optional features.

## Commands

There is no local Go build: everything goes through Docker.

```bash
make check                # Dockerfile `check` stage: golangci-lint (lint + fmt), go test -race, hadolint, terraform fmt
make build                # image for this machine
make run ARGS="plan path" # run the image with the repo mounted at /terraform
make example CMD=plan     # run the examples with a sample context
make help                 # all targets
go test ./internal/terraform -run TestSubcommandArgs -v   # single test, if Go is installed locally
```

## Layout

- `cmd/terraformer/main.go` → `cli.Execute()` returns the exit code (terraform's own code is propagated).
- `internal/cli/`
  - `root.go`: the `settings` table defines every flag, its env aliases and default. Each is bound through viper to `TERRAFORMER_<FLAG>` first, then legacy/short env names (`REPO`, `ENVIRONMENT`, `SERVICES`, …). Add new config here, then read it in `optionsFor`.
  - `targets.go`: resolves directories (path arg → `SERVICES` under `SERVICES_DIR` → `DIRECTORY` → cwd) and splits passthrough args after `--`.
  - `service_check.go`: skips dirs without `*.tf`, applies optional `state.yaml` gating.
  - `commands.go`: `init`, `validate`, `plan`, `apply`, `destroy`, `state`; `version.go` (ldflags-injected `version`, `gitCommit`, `gitTreeState`).
- `internal/terraform/`
  - `runner.go`: `Options`, `Init`, `Run` (silent init + subcommand), `Shell`, env construction (`buildEnv`), default flags per subcommand (`subcommandArgs`), signal forwarding, `CleanCache`.
  - `context.go`: context slug, backend-key template expansion, `TF_VAR_*` export.
  - `output.go`: status banners (respects `NO_COLOR`) and `PlanFilter` that hides refresh noise.
  - `github_summary.go`: CI step summary (`GITHUB_STEP_SUMMARY`, `TERRAFORMER_SUMMARY_MIRROR_PATH`).

## Behaviour worth knowing

- `init` runs with `-upgrade` by default (`TERRAFORMER_UPGRADE=false` to disable) so stale lock files don't pin versions missing from the image mirror; this matches terraformer 1.x.
- Passthrough flags after `--` and `TERRAFORMER_EXTRA_ARGS` are appended *after* wrapper defaults so they override them.
- `apply` only adds `-input=false` together with `-auto-approve` (terraform otherwise refuses to apply). `--auto-approve` never affects `destroy`.
- Context values are exported as `TF_VAR_*` (not `-var`) so configurations that don't declare them still work; existing `TF_VAR_*` and `TF_DATA_DIR` values are never overridden.
- With a terminal, SIGINT is not forwarded (the tty already delivers it; a second one makes terraform exit without releasing locks).
- Providers are mirrored at image build time from `providers.tf`; `terraform.rc` makes `registry.terraform.io` providers install only from `/providers`.

## Removing files

Never delete files. Move them into `_to_delete/` at the repo root, keeping their original path (`services/foo/old.tf` → `_to_delete/services/foo/old.tf`). `_to_delete/` is gitignored, so git sees the removal while a copy stays for review; the maintainer deletes it by hand. Mention anything moved there when reporting the change.

## Versions

Everything is pinned and verified; do not loosen it.

- Base images, Terraform, Vault, Go, Alpine, golangci-lint and hadolint are `FROM name:tag@sha256:...` lines in the `Dockerfile` (Terraform and Vault come from the official `hashicorp/terraform` and `hashicorp/vault` images). Keep versions literal, not `ARG`s, so Renovate can bump tag and digest together. Go also in `go.mod`; module hashes in `go.sum`.
- `providers.tf` pins every provider to an exact version; `.terraform.lock.hcl` (committed) holds each provider's package hashes. The image build fails if a mirrored provider is not in the lock file. Change both together.
- Everything was chosen from releases published on or before 2026-11-15, before the HashiCorp CI compromise (HCSEC-2026-64). `renovate.json` freezes HashiCorp, cloudflare and zitadel bumps until a person removes that rule.
- GitHub Actions are pinned to commit SHAs with a `# vX.Y.Z` comment.

CI (`.github/workflows/ci.yml`) reads the Terraform version from the Dockerfile's `FROM` line for the image tag, runs the `check` stage, then builds the multi-arch image and pushes to `ghcr.io/stephenwolfe1/terraformer` (using `GITHUB_TOKEN`, only from `develop` and `v*` tags, in the `ghcr` environment) (`develop` → `latest` and `tf-<terraform version>`). Releases are cut by release-please (`.github/workflows/release-please.yml`), which tags `vX.Y.Z` with a GitHub App token (so the tag triggers CI) and CI publishes `X.Y.Z` and `X.Y`.

## Consumers

`github.com/stephenwolfe1/terraform` (homelab) runs this image with `DIRECTORY=/terraform/services/<name>`, an explicit `TF_DATA_DIR=/terraform/.terraform`, backend keys hard-coded in each service, no context and no `state.yaml`. Keep those paths working.
