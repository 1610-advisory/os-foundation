#!/bin/bash
# Run the app's own Look checks on a pull request that changes ops/views/.
set -euo pipefail

usage() {
  cat << 'EOF'
usage: look-check.sh --base <sha> --head <sha>

Run `ops-server check-views` on the head commit's ops/views/client/ (the
company's view files, theme.toml among them) when the pull request changes a
file under ops/views/. This refuses what the app refuses, for example
a company Look whose colors fail the contrast check.

It needs the company runner: the repo variable OS_RUNNER names the runner on
the company's own host, and OS_LOOK_IMAGE names the ops-server image there
(for example ops-server:<install>-current). The image is never pulled. On any
other runner it prints a notice and skips: a skip is not a pass.

The head is data: its ops/views/client/ is copied out with git and mounted
read only in a container with no network.

Prints one status line on stdout, the last line:
  look: pass | look: fail | look: not changed |
  look: skipped (needs the company runner)
Exit 0 = pass, skipped or not changed; 1 = the checks refuse the views;
2 = bad arguments or the check could not run.
EOF
}

base=""
head=""
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --base) base=${2:-}; shift 2 ;;
    --head) head=${2:-}; shift 2 ;;
    *) usage >&2; exit 2 ;;
  esac
done
case "$base" in ''|*[!0-9a-f]*) usage >&2; exit 2 ;; esac
case "$head" in ''|*[!0-9a-f]*) usage >&2; exit 2 ;; esac

notice() {
  if [ "${GITHUB_ACTIONS:-}" = "true" ]; then
    printf '::notice title=Look check::%s\n' "$1" >&2
  else
    printf 'notice: %s\n' "$1" >&2
  fi
}

skip() {
  notice "Look check skipped: $1. A skip is not a pass."
  echo "look: skipped (needs the company runner)"
  exit 0
}

if [ -z "$(git diff --name-only "$base" "$head" -- ops/views/ 2>/dev/null)" ]; then
  echo "look: not changed"
  exit 0
fi

image=${OS_LOOK_IMAGE:-}
if [ "${RUNNER_ENVIRONMENT:-}" = "github-hosted" ]; then
  skip "it needs the company runner (set the repo variables OS_RUNNER and OS_LOOK_IMAGE)"
fi
if [ -z "$image" ]; then
  skip "OS_LOOK_IMAGE is not set (the ops-server image on the company runner)"
fi
# A plain image name only: never an option, never a registry pull.
if ! printf '%s' "$image" | grep -Eq '^[a-z0-9][a-z0-9._/-]*:[A-Za-z0-9._-]+$'; then
  echo "look check failed: OS_LOOK_IMAGE is not a plain image name" >&2
  echo "look: fail"
  exit 2
fi
if ! command -v docker >/dev/null 2>&1; then
  skip "docker is not on this runner"
fi
if ! docker image inspect "$image" >/dev/null 2>&1; then
  skip "the image named in OS_LOOK_IMAGE is not on this runner"
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/out"
# Only the head's ops/views/, from git: no working-tree file, no link outside the folder.
git archive --format=tar "$head" ops/views | tar -x -C "$work/out"
# check-views takes the client folder itself (paths in its output are client/<file>).
views="$work/out/ops/views/client"
if [ ! -d "$views" ]; then
  # The head has no ops/views/client/: nothing to check.
  echo "look: not changed"
  exit 0
fi
find "$views" -type l -delete
chmod -R a+rX "$work"

log="$work/log"
set +e
docker run --rm --pull=never --network none --read-only --tmpfs /tmp --cap-drop ALL \
  --security-opt no-new-privileges -v "$views:/views:ro" "$image" check-views /views > "$log" 2>&1
rc=$?
set -e
cat "$log" >&2
if [ "$rc" -eq 0 ]; then
  echo "look: pass"
  exit 0
fi
# 125 to 127 are docker's own failures (the container did not start); any other code is check-views refusing.
case "$rc" in
  125|126|127)
    echo "look check failed: check-views could not run (exit $rc)" >&2
    echo "look: fail"
    exit 2
    ;;
esac
echo "look check failed: the app refuses these views (see the lines above)" >&2
echo "look: fail"
exit 1
