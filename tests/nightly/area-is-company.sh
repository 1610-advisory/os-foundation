#!/bin/bash
# An area folder that is a second copy of the company repo (areas/os here). Acme Co is
# made up. No host API: fetch and push are off.
# Checks: the URL rule (https, SSH, .git, trailing /, case), the add-area check, the
# nightly review and reports skip it with one warning line and write nothing into it,
# and lint reports it with the fix.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SAME="$ROOT/template/skills/_host/same-repo.sh"

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

pass() {
  printf 'PASS: %s\n' "$*"
}

# shellcheck disable=SC1090
. "$SAME"

same_url() {
  [ "$(os_url_norm "$1")" = "$(os_url_norm "$2")" ] || fail "url: $1 and $2 should match"
}
diff_url() {
  [ "$(os_url_norm "$1")" != "$(os_url_norm "$2")" ] || fail "url: $1 and $2 should differ"
}
same_url "https://example.test/acme/acme-os" "https://Example.test/Acme/acme-os.git/"
same_url "https://example.test/acme/acme-os" "git@example.test:acme/acme-os.git"
same_url "https://example.test/acme/acme-os" "ssh://git@example.test:22/acme/acme-os"
same_url "https://example.test/acme/acme-os" "https://bot@example.test/acme/acme-os/"
same_url "git@example.test:acme/acme-os" "example.test:/acme/acme-os"
diff_url "https://example.test/acme/acme-os" "https://example.test/acme/acme-finance"
diff_url "https://example.test/acme/acme-os" "git@example.test:acme/acme-os-finance"
diff_url "https://example.test/acme/acme-os" "https://other.test/acme/acme-os"
pass "url rule"

BOX=$(mktemp -d "${TMPDIR:-/tmp}/osf-area-co.XXXXXX")
trap 'rm -rf "$BOX"' EXIT

export HOME="$BOX/home" XDG_CONFIG_HOME="$BOX/config"
mkdir -p "$HOME" "$XDG_CONFIG_HOME"
export OS_SYNC_ENGINE="$ROOT/tests/nightly/fake-engine.sh"
export OS_SKIP_FETCH=1 OS_SKIP_PUSH=1 OS_NOW=2026-10-24 OS_LINT_NO_GROK=1 OS_LINT_NO_HOST=1
export GIT_AUTHOR_NAME="Ada Admin" GIT_AUTHOR_EMAIL="ada@example.com"
export GIT_COMMITTER_NAME="Ada Admin" GIT_COMMITTER_EMAIL="ada@example.com"
export GIT_AUTHOR_DATE="2026-10-24T12:00:00" GIT_COMMITTER_DATE="2026-10-24T12:00:00"
unset OS_REVIEW_CAP OS_AUTOMATION OS_RUN_ID || true

COMPANY_URL="https://example.test/acme/acme-os.git"

make_company() {
  local co=$1
  mkdir -p "$co/people" "$co/notes"
  cp -R "$ROOT/template/skills" "$co/skills"
  printf '%s\n' "Return one JSON line." > "$co/skills/nightly-review/review-prompt.md"
  printf '%s\n' "Return one JSON line." > "$co/skills/reports/report-prompt.md"
  cat > "$co/company-profile.md" << 'EOF'
---
type: company-profile
summary: "Acme Co"
updated: 2026-10-24
company_slug: acme
level: team
switches: []
os_version: 1
host: forgejo
host_url: "http://127.0.0.1:9"
org: acme
sync_engine: ""
runner: ubuntu-latest
---

# Acme Co
EOF
  cat > "$co/people/Ada Admin.md" << 'EOF'
---
type: person
summary: "Admin"
slug: ada
github: acme-admin
email: ada@example.com
role: admin
areas: [finance, admin]
---

# Ada Admin
EOF
  printf '%s\n' "# Acme" "JUDGMENT-CALL confirm the price" > "$co/notes/root.md"
  printf '%s\n' "areas/" > "$co/.gitignore"
  git -C "$co" init -q -b main
  git -C "$co" add -A
  git -C "$co" commit -q -m "Acme company"
  git -C "$co" remote add origin "$COMPANY_URL"
}

make_area() {
  local co=$1 name=$2
  mkdir -p "$co/areas/$name/notes"
  printf '# %s\n' "$name" > "$co/areas/$name/AGENTS.md"
  printf '%s\n' "# Note" "JUDGMENT-CALL confirm the price" > "$co/areas/$name/notes/widget.md"
  git -C "$co/areas/$name" init -q -b main
  git -C "$co/areas/$name" add -A
  git -C "$co/areas/$name" commit -q -m "$name area: start"
  git -C "$co/areas/$name" remote add origin "https://example.test/acme/acme-${name}.git"
}

# areas/os: a second clone of the company repo, with the company remote in <form>.
add_company_copy() {
  local co=$1 url=$2
  git clone -q "$co" "$co/areas/os"
  git -C "$co/areas/os" remote set-url origin "$url"
}

one_case() {
  local label=$1 url=$2 co out rc
  co="$BOX/$label/acme"
  mkdir -p "$BOX/$label"
  make_company "$co"
  make_area "$co" finance
  make_area "$co" admin
  add_company_copy "$co" "$url"

  # add-area check: the folder and the URL are refused, the real area is not.
  set +e
  out=$(bash "$SAME" "$co" "$co/areas/os" 2>&1); rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "$label: same-repo.sh did not refuse areas/os (exit $rc)"
  printf '%s\n' "$out" | grep -F 'Remove the area from the area list' >/dev/null || fail "$label: no fix in: $out"
  bash "$SAME" "$co" "$co/areas/finance" || fail "$label: same-repo.sh refused areas/finance"
  set +e
  bash "$SAME" --url "$co" "$url" 2>/dev/null; rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "$label: same-repo.sh --url did not refuse $url"
  bash "$SAME" --url "$co" "https://example.test/acme/acme-finance.git" || fail "$label: --url refused the finance repo"

  # Nightly review: one warning line, nothing written into areas/os.
  out=$(bash "$co/skills/nightly-review/run.sh" --root "$co" --date 2026-10-24 2>&1) \
    || fail "$label: nightly review failed: $out"
  [ "$(printf '%s\n' "$out" | grep -c '^warning: skipped areas/os is the company repo')" -eq 1 ] \
    || fail "$label: want one warning line, got: $out"
  local digest="$XDG_CONFIG_HOME/acme-os/state/digests/2026-10-24.json"
  jq -e '[.items[].repo] | index("areas/finance") != null' "$digest" >/dev/null \
    || fail "$label: finance was not reviewed: $(cat "$digest")"
  if jq -e '[.items[].repo] | index("areas/os") != null' "$digest" >/dev/null; then
    fail "$label: areas/os was reviewed"
  fi

  # Reports: same skip, and no reports/ folder in the company copy or at the root.
  out=$(bash "$co/skills/reports/run.sh" --root "$co" --date 2026-10-24 --week 2026-W43 2>&1) \
    || fail "$label: reports failed: $out"
  [ "$(printf '%s\n' "$out" | grep -c '^warning: skipped areas/os is the company repo')" -eq 1 ] \
    || fail "$label: reports: want one warning line, got: $out"
  git -C "$co/areas/finance" cat-file -e "review/2026-10-24:reports/2026-10-24-to-decide.md" \
    || fail "$label: finance got no to-decide page"
  [ ! -e "$co/areas/os/reports" ] || fail "$label: reports/ written into areas/os"
  [ ! -e "$co/reports" ] || fail "$label: reports/ written at the company root"
  if git -C "$co/areas/os" for-each-ref --format='%(refname)' refs/heads/review | grep -q .; then
    fail "$label: a review branch was made in areas/os"
  fi
  [ -z "$(git -C "$co/areas/os" status --porcelain)" ] || fail "$label: areas/os is not clean"
  [ -z "$(git -C "$co" status --porcelain)" ] || fail "$label: the company checkout is not clean"

  # Lint: a finding with the fix for areas/os, none for finance.
  set +e
  out=$(bash "$co/skills/lint/lint.sh" --root "$co" 2>&1)
  set -e
  printf '%s\n' "$out" | grep -F 'finding: area: areas/os is the company repo, not an area repo. Remove the area from the area list' >/dev/null \
    || fail "$label: lint did not report areas/os: $out"
  if printf '%s\n' "$out" | grep -F 'finding: area: areas/finance' >/dev/null; then
    fail "$label: lint reported areas/finance"
  fi
  pass "$label: add-area check, nightly review, reports, lint"
}

one_case https "https://Example.test/acme/acme-os/"
one_case ssh "git@example.test:acme/acme-os.git"

# A worktree of the company repo under areas/ is the same repo too.
co="$BOX/worktree/acme"
mkdir -p "$BOX/worktree"
make_company "$co"
git -C "$co" worktree add -q "$co/areas/os" -b side 2>/dev/null
git -C "$co/areas/os" remote remove origin 2>/dev/null || true
os_area_is_company "$co" "$co/areas/os" || fail "worktree: not seen as the company repo"
pass "worktree"

# No remote on either side, separate repos: not a match.
co="$BOX/plain/acme"
mkdir -p "$BOX/plain"
make_company "$co"
git -C "$co" remote remove origin
make_area "$co" finance
git -C "$co/areas/finance" remote remove origin
if os_area_is_company "$co" "$co/areas/finance"; then fail "plain: two local repos matched"; fi
pass "no remote"

# The check tools layout (.github/scripts/tools/): lib.sh finds host/same-repo.sh there.
(
  # shellcheck disable=SC1091
  . "$ROOT/template/.github/scripts/tools/add-teammate/lib.sh"
  co="$BOX/plain/acme"
  git -C "$co" remote add origin "git@example.test:Acme/acme-os.git"
  git -C "$co/areas/finance" remote add origin "https://example.test/acme/acme-os/"
  os_area_is_company "$co" "$co/areas/finance"
) || fail "tools layout: the check did not load or did not match"
pass "tools layout"
