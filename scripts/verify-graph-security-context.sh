#!/usr/bin/env bash
#
# Guards konnektr-io/charts#143 — the graph chart's API and Events pods must
# pass the Kubernetes `restricted` Pod Security Standard by default.
#
# `helm lint` + `helm template` only prove that the chart renders; they cannot
# see whether the rendered pods would pass Pod Security Admission. This script
# renders both Deployments and asserts on the rendered securityContext values:
#
#   1. the pod securityContext sets runAsNonRoot: true and
#      seccompProfile.type: RuntimeDefault;
#   2. the container securityContext sets allowPrivilegeEscalation: false,
#      capabilities.drop: [ALL], runAsNonRoot: true and seccompProfile
#      RuntimeDefault;
#   3. a consumer can still add fields on top of the defaults (deep merge), and
#      the defaults survive the override.
set -euo pipefail

CHART_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/graph"
failures=0

if [[ ! -d "$CHART_DIR/charts" ]]; then
  echo "FAIL: $CHART_DIR/charts is missing — run 'helm dependency update graph' first" >&2
  exit 1
fi

ok() { echo "ok:   $1"; }
bad() {
  echo "FAIL: $1"
  failures=$((failures + 1))
}

# render_deployment <api|events> <outfile> [extra helm --set args...]
render_deployment() {
  local kind="$1" out="$2"
  shift 2
  helm template test "$CHART_DIR" \
    --set cluster.enabled=false --set api.enabled=true --set events.enabled=true \
    --show-only "templates/${kind}-deployment.yaml" "$@" >"$out" 2>/dev/null
}

# sc_block <file> <header indent> -> lines of the securityContext block whose
# header sits at exactly <header indent> spaces (children at >= indent+2).
sc_block() {
  local file="$1" indent="$2"
  local hdr
  hdr="$(printf '%*s' "$indent" '')securityContext:"
  awk -v hdr="$hdr" -v ind="$indent" '
    $0 == hdr { inblock = 1; next }
    inblock {
      match($0, /^ */)
      if (RLENGTH >= ind + 2) { print; next }
      exit
    }
  ' "$file"
}

# assert_block <description> <block text> <literal>...
assert_block() {
  local desc="$1" block="$2"
  shift 2
  local missing=0 literal
  for literal in "$@"; do
    if ! printf '%s\n' "$block" | grep -Fq -- "$literal"; then
      bad "$desc — missing '$literal'"
      missing=1
    fi
  done
  if (( missing == 0 )); then ok "$desc"; fi
}

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# 1. Library defaults must make both pods restricted-PSA compliant.
for kind in api events; do
  file="$tmp/$kind-default.yaml"
  if ! render_deployment "$kind" "$file"; then
    bad "$kind Deployment does not render with chart defaults"
    continue
  fi

  pod="$(sc_block "$file" 6)"
  assert_block "$kind pod securityContext is restricted-compliant" "$pod" \
    "runAsNonRoot: true" \
    "seccompProfile:" \
    "type: RuntimeDefault"

  container="$(sc_block "$file" 10)"
  assert_block "$kind container securityContext is restricted-compliant" "$container" \
    "allowPrivilegeEscalation: false" \
    "drop:" \
    "- ALL" \
    "runAsNonRoot: true" \
    "seccompProfile:" \
    "type: RuntimeDefault"
done

# 2. Consumer values must still merge on top of the defaults (e.g. adding
#    fsGroup for a volume, or opting into a read-only root filesystem).
override_file="$tmp/api-override.yaml"
if render_deployment api "$override_file" \
  --set api.podSecurityContext.fsGroup=2000 \
  --set api.securityContext.readOnlyRootFilesystem=true; then
  pod="$(sc_block "$override_file" 6)"
  assert_block "consumer pod override renders beside the defaults" "$pod" \
    "fsGroup: 2000" \
    "runAsNonRoot: true"

  container="$(sc_block "$override_file" 10)"
  assert_block "consumer container override keeps the restricted defaults" "$container" \
    "readOnlyRootFilesystem: true" \
    "allowPrivilegeEscalation: false" \
    "- ALL" \
    "runAsNonRoot: true"
else
  bad "api Deployment does not render when a consumer overrides the security contexts"
fi

if (( failures > 0 )); then
  echo "$failures check(s) failed"
  exit 1
fi
echo "all securityContext checks passed"
