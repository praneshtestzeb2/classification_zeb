#!/usr/bin/env bash
# Load test for the PSE proxy after host_classification / intent_classification were added.
# Each intercepted request now gets two classifications, so this pushes the number of
# activities up and watches build time and proxy memory.
#
#   PERF_LEVEL=small|medium|large   (default: medium)
#     small  ->   300 metadata requests, concurrency 20
#     medium ->  1500 metadata requests, concurrency 50
#     large  ->  5000 metadata requests, concurrency 100
#
# Needs: bash, curl, xargs; npm for the heavy install phase (skipped if missing).
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RES="$ROOT/results"; mkdir -p "$RES"
OUT="$RES/perf-results.txt"
# shellcheck disable=SC1091
[ -f /tmp/ir_envs ] && . /tmp/ir_envs

case "${PERF_LEVEL:-medium}" in
  small) N=300;  C=20 ;;
  large) N=5000; C=100 ;;
  *)     N=1500; C=50 ;;
esac

log() { echo "$*" | tee -a "$OUT"; }
phase() { # name cmd...
  local name="$1"; shift; local s e rc
  s=$(date +%s); "$@"; rc=$?; e=$(date +%s)
  log "$(printf '%-28s %6ss  rc=%s' "$name" "$((e-s))" "$rc")"
}

: > "$OUT"
log "PERF_LEVEL=${PERF_LEVEL:-medium} requests=$N concurrency=$C host=$(uname -n) nproc=$(nproc 2>/dev/null || echo ?)"
log "start $(date -u +%FT%TZ)"

bash "$ROOT/scripts/mem-sampler.sh" start

# 1. Heavy npm install: thousands of tarball + metadata requests through the proxy.
heavy_npm() {
  command -v npm >/dev/null || { echo "npm missing - skipped"; return 0; }
  local d=/tmp/ir-npm-heavy; rm -rf "$d"; mkdir -p "$d"; cd "$d" || return 1
  cat > package.json <<'JSON'
{
  "name": "ir-npm-heavy",
  "version": "1.0.0",
  "private": true,
  "dependencies": {
    "@angular/core": "^17.0.0", "@angular/common": "^17.0.0", "@babel/core": "^7.23.0",
    "@nestjs/core": "^10.0.0", "@nestjs/common": "^10.0.0", "aws-sdk": "^2.1500.0",
    "axios": "^1.6.0", "eslint": "^8.55.0", "express": "^4.18.2", "jest": "^29.7.0",
    "lodash": "^4.17.21", "moment": "^2.29.4", "mongoose": "^8.0.0", "next": "^14.0.0",
    "react": "^18.2.0", "react-dom": "^18.2.0", "rxjs": "^7.8.1", "sequelize": "^6.35.0",
    "typescript": "^5.3.0", "webpack": "^5.89.0", "webpack-cli": "^5.1.4", "vue": "^3.3.0",
    "prettier": "^3.1.0", "puppeteer-core": "^21.6.0", "sharp": "^0.33.0", "socket.io": "^4.7.2"
  }
}
JSON
  npm cache clean --force >/dev/null 2>&1
  npm install --no-audit --no-fund --ignore-scripts --loglevel=error
  log "npm packages installed: $(find node_modules -maxdepth 2 -name package.json 2>/dev/null | wc -l)"
}
phase "heavy-npm-install" heavy_npm

# 2. Metadata storm: many small requests spread over several registries.
URLS=(
  "https://registry.npmjs.org/express" "https://registry.npmjs.org/react" "https://registry.npmjs.org/lodash"
  "https://registry.npmjs.org/axios" "https://pypi.org/simple/requests/" "https://pypi.org/simple/numpy/"
  "https://pypi.org/pypi/flask/json" "https://proxy.golang.org/github.com/google/uuid/@v/list"
  "https://proxy.golang.org/golang.org/x/text/@v/list" "https://index.crates.io/se/rd/serde"
  "https://rubygems.org/api/v1/gems/rails.json" "https://api.nuget.org/v3-flatcontainer/newtonsoft.json/index.json"
  "https://repo1.maven.org/maven2/com/google/guava/guava/maven-metadata.xml" "https://repo.packagist.org/p2/monolog/monolog.json"
)
storm() {
  local list=/tmp/ir-storm-urls.txt; : > "$list"
  local i=0
  while [ $i -lt "$N" ]; do echo "${URLS[$((i % ${#URLS[@]}))]}?ir_perf=$i" >> "$list"; i=$((i+1)); done
  xargs -P "$C" -n 1 curl -s -o /dev/null --max-time 30 -w '%{http_code}\n' < "$list" > /tmp/ir-storm-codes.txt
  log "storm status codes: $(sort /tmp/ir-storm-codes.txt | uniq -c | tr '\n' ' ')"
}
phase "metadata-storm($N@$C)" storm

# 3. Many distinct hosts (the classifier sees each host for the first time).
HOSTS=(registry.npmjs.org registry.yarnpkg.com pypi.org files.pythonhosted.org repo1.maven.org repo.maven.apache.org
  plugins.gradle.org proxy.golang.org sum.golang.org index.crates.io static.crates.io rubygems.org index.rubygems.org
  api.nuget.org repo.packagist.org getcomposer.org github.com api.github.com codeload.github.com raw.githubusercontent.com
  objects.githubusercontent.com gitlab.com bitbucket.org cdn.jsdelivr.net unpkg.com cdnjs.cloudflare.com dl.google.com
  storage.googleapis.com download.docker.com registry-1.docker.io auth.docker.io deb.debian.org archive.ubuntu.com
  dl-cdn.alpinelinux.org nodejs.org go.dev sh.rustup.rs example.com httpbin.org www.google.com)
distinct() {
  printf 'https://%s/\n' "${HOSTS[@]}" | xargs -P 20 -n 1 curl -s -o /dev/null -L --max-time 20 -w '%{http_code} %{url_effective}\n' > /tmp/ir-distinct.txt
  log "distinct hosts hit: ${#HOSTS[@]}"
}
phase "distinct-hosts(${#HOSTS[@]})" distinct

# 4. One large streamed download (~70 MB) - checks the proxy does not buffer whole bodies.
phase "large-download(70MB)" curl -s -o /dev/null --max-time 300 https://dl.google.com/go/go1.22.0.linux-amd64.tar.gz

bash "$ROOT/scripts/mem-sampler.sh" stop | tee -a "$OUT"
log "end $(date -u +%FT%TZ)"
echo; echo "Results: $OUT"
