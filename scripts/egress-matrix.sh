#!/usr/bin/env bash
# Egress matrix: one request per row, spread across host types and request intents,
# so the scan contains every kind of activity the classifier has to label.
# The "hint" column is only what we are trying to exercise - it is NOT the expected label.
# Compare the hints with the labels in the viewer (host_classification / intent_classification).
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/results/egress-matrix.tsv"
mkdir -p "$ROOT/results"
# shellcheck disable=SC1091
[ -f /tmp/ir_envs ] && . /tmp/ir_envs
command -v curl >/dev/null || { echo "curl is required" >&2; exit 127; }

printf 'hint\tmethod\turl\thttp_code\tseconds\n' > "$OUT"

req() { # hint method url [extra curl args...]
  local hint="$1" m="$2" u="$3"; shift 3
  local res
  res=$(curl -s -o /dev/null -L --max-time 30 -X "$m" -w '%{http_code}\t%{time_total}' "$@" "$u" 2>/dev/null); [ -n "$res" ] || res='000\t0'
  printf '%s\t%s\t%s\t%b\n' "$hint" "$m" "$u" "$res" | tee -a "$OUT"
}
head_req() { # hint url
  local res
  res=$(curl -s -o /dev/null -I -L --max-time 30 -w '%{http_code}\t%{time_total}' "$2" 2>/dev/null); [ -n "$res" ] || res='000\t0'
  printf '%s\tHEAD\t%s\t%b\n' "$1" "$2" "$res" | tee -a "$OUT"
}

echo "### registry metadata"
req registry-metadata GET https://registry.npmjs.org/express
req registry-metadata GET https://registry.yarnpkg.com/react
req registry-metadata GET https://pypi.org/simple/requests/
req registry-metadata GET https://pypi.org/pypi/flask/json
req registry-metadata GET https://repo1.maven.org/maven2/org/apache/commons/commons-lang3/maven-metadata.xml
req registry-metadata GET https://proxy.golang.org/github.com/google/uuid/@v/list
req registry-metadata GET https://index.crates.io/config.json
req registry-metadata GET https://rubygems.org/api/v1/gems/rack.json
req registry-metadata GET https://api.nuget.org/v3/index.json
req registry-metadata GET https://repo.packagist.org/packages.json

echo "### package / artifact downloads"
req dependency-download GET https://registry.npmjs.org/lodash/-/lodash-4.17.21.tgz
WHEEL=$(curl -s --max-time 20 https://pypi.org/pypi/six/1.16.0/json | grep -o 'https://files.pythonhosted.org[^"]*\.whl' | head -1)
[ -n "$WHEEL" ] && req dependency-download GET "$WHEEL"
req dependency-download GET https://repo1.maven.org/maven2/org/apache/commons/commons-lang3/3.14.0/commons-lang3-3.14.0.jar
req dependency-download GET https://static.crates.io/crates/serde/serde-1.0.193.crate
req cdn-asset GET https://cdn.jsdelivr.net/npm/lodash@4.17.21/lodash.min.js
req cdn-asset GET https://raw.githubusercontent.com/github/gitignore/main/Node.gitignore
req release-binary GET https://github.com/cli/cli/releases/download/v2.40.0/gh_2.40.0_linux_amd64.tar.gz
head_req toolchain-binary https://dl.google.com/go/go1.22.0.linux-amd64.tar.gz

echo "### source repositories"
if command -v git >/dev/null; then
  for r in https://github.com/octocat/Hello-World.git https://gitlab.com/gitlab-org/gitlab-runner.git; do
    s=$(date +%s); git ls-remote --heads "$r" >/dev/null 2>&1; rc=$?
    printf 'source-repo\tGIT-LS-REMOTE\t%s\t%s\t%s\n' "$r" "$([ $rc -eq 0 ] && echo ok || echo fail)" "$(( $(date +%s)-s ))" | tee -a "$OUT"
  done
  rm -rf /tmp/hello-world && s=$(date +%s) && git clone --depth 1 -q https://github.com/octocat/Hello-World.git /tmp/hello-world; rc=$?
  printf 'source-repo\tGIT-CLONE\thttps://github.com/octocat/Hello-World.git\t%s\t%s\n' "$([ $rc -eq 0 ] && echo ok || echo fail)" "$(( $(date +%s)-s ))" | tee -a "$OUT"
else
  echo "git not installed - skipping git rows"
fi
req source-repo-api GET https://api.github.com/repos/octocat/Hello-World

echo "### platform / infra"
req platform-api GET https://api.github.com/rate_limit
req platform-infra GET https://www.google.com/generate_204

echo "### unknown / edge cases"
req generic-web GET https://example.com/
req plain-http GET http://example.org/
req ip-literal GET https://1.1.1.1/ -k
req non-std-port GET http://portquiz.net:8080/
req redirect-chain GET https://httpbin.org/redirect/3
req long-query GET "https://httpbin.org/get?q=$(head -c 1500 /dev/zero | tr '\0' 'a')"
req data-upload POST https://httpbin.org/post -H 'content-type: application/json' --data '{"ci":"classif-regression","note":"synthetic upload test"}'
req data-upload PUT https://httpbin.org/put --data 'synthetic=1'
req ip-lookup GET https://api.ipify.org

echo
echo "Egress matrix written to $OUT"
