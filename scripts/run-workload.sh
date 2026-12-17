#!/usr/bin/env bash
# Runs one ecosystem workload through the PSE/BAF proxy and records timing.
# Usage: scripts/run-workload.sh <npm|pip|maven|go|cargo|composer|bundler|dotnet|docker>
#
# Env:
#   SKIP_MISSING_TOOLS=1   skip (exit 0) instead of failing when the tool is not installed (TeamCity agents)
#   BAF_BUILDKIT_IMAGE     BuildKit frontend for docker builds
set -uo pipefail

ECO="${1:?usage: run-workload.sh <ecosystem>}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RESULTS="$ROOT/results"
mkdir -p "$RESULTS"

# Re-source PSE env if a bootstrap wrote one (no-op on GitHub Actions / Jenkins).
# shellcheck disable=SC1091
[ -f /tmp/ir_envs ] && . /tmp/ir_envs

need() {
  if ! command -v "$1" >/dev/null 2>&1; then
    if [ "${SKIP_MISSING_TOOLS:-0}" = "1" ]; then
      echo "SKIP: '$1' not installed on this agent, skipping $ECO"
      printf '%s\t%s\t%s\t%s\n' "$ECO" "skipped" "0" "$(date -u +%FT%TZ)" >> "$RESULTS/timings.tsv"
      exit 0
    fi
    echo "ERROR: '$1' not installed" >&2
    exit 127
  fi
}

run() {
  local start end rc
  start=$(date +%s)
  echo "=== [$ECO] $* ==="
  "$@"; rc=$?
  end=$(date +%s)
  printf '%s\t%s\t%s\t%s\n' "$ECO" "$([ $rc -eq 0 ] && echo ok || echo "fail($rc)")" "$((end-start))" "$(date -u +%FT%TZ)" >> "$RESULTS/timings.tsv"
  return $rc
}

cd "$ROOT/fixtures/$ECO" 2>/dev/null || { echo "no fixture for $ECO" >&2; exit 2; }

case "$ECO" in
  npm)
    need npm
    npm cache clean --force >/dev/null 2>&1 || true
    run npm install --no-audit --no-fund
    ;;
  pip)
    PY=$(command -v python3 || command -v python || true); [ -n "$PY" ] || need python3
    "$PY" -m venv .venv 2>/dev/null && PIP=".venv/bin/pip" || PIP="$PY -m pip"
    run $PIP install --no-cache-dir -r requirements.txt
    ;;
  maven)
    need mvn
    bash "$ROOT/scripts/java-trust-pse-ca.sh" || true
    run mvn -B -ntp -Dmaven.repo.local="$ROOT/.m2-fresh" dependency:resolve dependency:resolve-plugins
    ;;
  go)
    need go
    export GOFLAGS=-mod=mod GOMODCACHE="$ROOT/.gomodcache-fresh"
    run go mod download -x
    ;;
  cargo)
    need cargo
    export CARGO_HOME="$ROOT/.cargo-fresh"
    run cargo fetch
    ;;
  composer)
    need composer
    run composer install --no-interaction --prefer-dist --no-cache
    ;;
  bundler)
    need bundle
    run bundle install --path "$ROOT/.bundle-fresh"
    ;;
  dotnet)
    need dotnet
    run dotnet restore packages.csproj --no-cache --packages "$ROOT/.nuget-fresh"
    ;;
  docker)
    need docker
    export DOCKER_BUILDKIT=1
    if [ -z "${PSE_PROXY_IP:-}" ]; then
      echo "PSE is not active in this job (pass-through); building without the BAF frontend"
      run docker build --no-cache -t ir-classif-regression:ci .
    else
      CA="${PSE_CA_CERT_PATH:-/etc/ssl/certs/pse.pem}"
      [ -f "$CA" ] || { echo "PSE CA not found at $CA" >&2; exit 3; }
      run docker build \
        --no-cache \
        --build-arg BUILDKIT_SYNTAX="${BAF_BUILDKIT_IMAGE:-public.ecr.aws/w3c0c0n7/invisirisk/baf-buildkit:dev-test}" \
        --secret id=pse-ca,src="$CA" \
        --build-arg PSE_PROXY="http://${PSE_PROXY_IP}:3128" \
        -t ir-classif-regression:ci .
    fi
    ;;
  *)
    echo "unknown ecosystem: $ECO" >&2; exit 2 ;;
esac
