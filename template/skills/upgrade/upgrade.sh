#!/bin/bash
# Move a v0 company folder to v1. One branch, one pull request. Bash 3.2.
set -euo pipefail

DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck disable=SC1091
. "$DIR/../add-teammate/lib.sh"
# shellcheck disable=SC1091
. "$DIR/rules.sh"
# shellcheck disable=SC1091
. "$DIR/refresh.sh"

usage() {
  cat << 'EOF'
usage: upgrade.sh [--dry-run] [--refresh [--pr-only]] [--root <dir>] [--template <dir>] [--level solo|team|app] [--answers <file>]
       upgrade.sh --root-router [--dry-run] [--yes] [--root <dir>]

Dry-run prints changes and conflicts and changes nothing.
A real run makes one merge commit on upgrade/v1 and opens one pull request.
Company content is not rewritten. Keep the logs-archive tag for 90 days.
--refresh (a v1 company): one rules pull request per repo that brings stock skills and
checks the company did not change to this template. Changed ones are listed and kept.
--pr-only (with --refresh, a team or app company on a host): never lift protection, never
push to main, never turn auto-merge on. Each run opens the next pull request per repo: the
check tools (in parts the review reads in full), then the stock skills. Merge it, then run
again.
EOF
}

# --root-router is its own job (root-router.sh): facts and memory back to the root (D163).
for arg in "$@"; do
  if [ "$arg" = "--root-router" ]; then
    exec bash "$DIR/root-router.sh" "$@"
  fi
done

DRY=0
REFRESH=0
PR_ONLY=0
ROOT=""
TEMPLATE=""
LEVEL=""
ANSWERS=""
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --dry-run)
      DRY=1
      shift
      ;;
    --pr-only)
      PR_ONLY=1
      shift
      ;;
    --refresh)
      REFRESH=1
      shift
      ;;
    --root)
      [ $# -ge 2 ] || os_die 1 "missing root"
      ROOT=$2
      shift 2
      ;;
    --template)
      [ $# -ge 2 ] || os_die 1 "missing template"
      TEMPLATE=$2
      shift 2
      ;;
    --level)
      [ $# -ge 2 ] || os_die 1 "missing level"
      LEVEL=$2
      shift 2
      ;;
    --answers)
      [ $# -ge 2 ] || os_die 1 "missing answers file"
      ANSWERS=$2
      shift 2
      ;;
    *)
      os_die 1 "unknown argument: $1"
      ;;
  esac
done

os_need git
[ -n "$ROOT" ] || ROOT=$(pwd)
[ -d "$ROOT" ] || os_die 2 "company folder is missing"
ROOT=$(cd "$ROOT" && pwd)
git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 || os_die 2 "not a git repo"
[ -f "$ROOT/company-profile.md" ] || os_die 2 "company-profile.md is missing"

if [ -z "$TEMPLATE" ] && [ -n "${OS_TEMPLATE:-}" ]; then
  TEMPLATE=$OS_TEMPLATE
fi
if [ -z "$TEMPLATE" ]; then
  guess=$(cd "$DIR/../.." && pwd)
  if [ -f "$guess/company-profile.md" ] && grep -q '{{COMPANY_SLUG}}' "$guess/company-profile.md"; then
    TEMPLATE=$guess
  fi
fi
[ -n "$TEMPLATE" ] || os_die 1 "pass --template <dir>"
if [ "$PR_ONLY" -eq 1 ] && [ "$REFRESH" -eq 0 ]; then
  os_die 1 "--pr-only goes with --refresh"
fi
[ -d "$TEMPLATE" ] || os_die 1 "template folder is missing"

if [ -n "$ANSWERS" ] && [ -z "$LEVEL" ]; then
  LEVEL=$(os_answer_or level "$ANSWERS" "")
fi
[ -n "$LEVEL" ] || LEVEL="solo"
case "$LEVEL" in
  solo|team|app) ;;
  *) os_die 1 "level must be solo, team, or app" ;;
esac

# Host context, set once before any host call. The answers file first, then the profile.
# A v0 team profile has no host: line, and host.sh reads only the profile or OS_HOST.
UP_HOST=""
UP_HOST_URL=""
UP_ORG=""
if [ -n "$ANSWERS" ]; then
  UP_HOST=$(os_answer_or host "$ANSWERS" "")
  UP_HOST_URL=$(os_answer_or host_url "$ANSWERS" "")
  UP_ORG=$(os_answer_or org "$ANSWERS" "")
fi
[ -n "$UP_HOST" ] || UP_HOST=$(os_fm_get "$ROOT/company-profile.md" host 2>/dev/null || true)
[ -n "$UP_HOST_URL" ] || UP_HOST_URL=$(os_fm_get "$ROOT/company-profile.md" host_url 2>/dev/null || true)
[ -n "$UP_ORG" ] || UP_ORG=$(os_fm_get "$ROOT/company-profile.md" org 2>/dev/null || true)
# The slug names every repo. It goes into company-profile.md with the other profile lines.
SLUG=$(rules_resolve_slug || true)
# The host layer that comes with this upgrade script first. The company folder's own copy
# goes away when a run switches the folder from an upgrade branch back to main (B34).
up_find_host() {
  if [ -z "${OS_HOST_SH:-}" ] && [ -f "$DIR/../_host/host.sh" ]; then
    printf '%s\n' "$DIR/../_host/host.sh"
    return 0
  fi
  os_find_host "$ROOT" "$DIR"
}

# Git with no output. os_with_git_token still prints why it stops (B34).
up_git_quiet() {
  git -c credential.helper= "$@" >/dev/null 2>&1
}

# Git with its errors in a file. os_with_git_token still prints why it stops.
up_git_err() {
  local err=$1
  shift
  git -c credential.helper= "$@" 2>"$err"
}

HOST_ON=0
case "$UP_HOST" in
  github|forgejo)
    if OS_HOST_BIN=$(up_find_host); then
      HOST_ON=1
      export OS_HOST_BIN OS_HOST="$UP_HOST" OS_HOST_URL="$UP_HOST_URL" OS_ORG="$UP_ORG" OS_SLUG="$SLUG"
      export OS_PROFILE="$ROOT/company-profile.md"
    fi
    ;;
esac
# Team on a host: check tools on main and rulesets. Solo keeps its host as it is.
TEAM_ON=0
if [ "$HOST_ON" -eq 1 ]; then
  case "$LEVEL" in
    team|app) TEAM_ON=1 ;;
  esac
fi
# Rulesets on private repos need a paid GitHub plan. host.sh prints the plain line.
# A real run stops before any write. A dry run reports it and goes on.
PLAN_FINDING=""
if [ "$TEAM_ON" -eq 1 ] && [ "$UP_HOST" = "github" ]; then
  set +e
  plan_err=$(os_host plan-check 2>&1 >/dev/null)
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then
    if [ "$DRY" -eq 0 ]; then
      printf '%s\n' "$plan_err" >&2
      exit "$rc"
    fi
    PLAN_FINDING=$(printf '%s' "$plan_err" | tail -n 1)
    [ -n "$PLAN_FINDING" ] || PLAN_FINDING="plan-check failed (exit ${rc})"
  fi
fi

os_sha() {
  if os_have shasum; then
    shasum -a 256 "$1" | awk '{print $1}'
  else
    sha256sum "$1" | awk '{print $1}'
  fi
}

upgrade_uname() {
  if [ -n "${OS_UPGRADE_UNAME:-}" ]; then
    printf '%s\n' "$OS_UPGRADE_UNAME"
    return 0
  fi
  uname -s
}

case "$(upgrade_uname)" in
  MINGW*|MSYS*|CYGWIN*)
    os_die 2 "run the upgrade from a Mac or Linux clone of the company repo"
    ;;
esac

REVIEW_VENDOR=""
REVIEW_MODEL=""
REVIEW_KIND=""
if [ -n "$ANSWERS" ]; then
  REVIEW_VENDOR=$(os_answer_or review_vendor "$ANSWERS" "")
  REVIEW_MODEL=$(os_answer_or review_model "$ANSWERS" "")
  REVIEW_KIND=$(os_answer_or review_kind "$ANSWERS" "")
fi
case "$REVIEW_VENDOR" in
  ""|anthropic|openai|xai|openrouter) ;;
  *) os_die 2 "review_vendor must be anthropic, openai, xai, or openrouter" ;;
esac
if [ -z "$REVIEW_KIND" ]; then
  if [ -n "$REVIEW_VENDOR" ]; then
    REVIEW_KIND="second-vendor"
  else
    REVIEW_KIND="same-vendor"
  fi
fi

author_env() {
  GIT_AUTHOR_NAME="${OS_GIT_NAME:-Company OS}" \
    GIT_AUTHOR_EMAIL="${OS_GIT_EMAIL:-os@localhost}" \
    GIT_COMMITTER_NAME="${OS_GIT_NAME:-Company OS}" \
    GIT_COMMITTER_EMAIL="${OS_GIT_EMAIL:-os@localhost}" \
    "$@"
}

# The checks job copies its tools from main, never from the pull request head.
# A v0 main has none, so an upgrade pull request could never pass its checks.
# Like team-on: lift protection, push one commit with only the check files to main,
# then protect with the v1 rules (this also replaces a v0 classic rule and turns on auto-merge).
# The release of a set of check tools: digits in .github/scripts/tools-release.
# Tools from before the marker are release 0.
tools_release() {
  local rel
  rel=$(tr -cd '0-9' < "$1" 2>/dev/null || true)
  printf '%s\n' "${rel:-0}"
}

# The union of two stock lists, the header first. Writes $3.
stock_union() {
  local new=$1 have=$2 out=$3
  [ -f "$new" ] || return 0
  { grep '^#' "$new" || true; { grep -hv '^#' "$new" "$have" || true; } | LC_ALL=C sort -u; } > "$out"
}

# Bytes of diff the model review reads for a range: review-diff.sh with main's
# stock-current.txt, as the checks job measures it (B41, B57).
review_size() {
  local dir=$1 range=$2 hashes size
  hashes=$(mktemp)
  git -C "$dir" show "refs/remotes/origin/main:.github/scripts/stock-current.txt" > "$hashes" 2>/dev/null || : > "$hashes"
  size=$(cd "$dir" && bash "$TEMPLATE/.github/scripts/review-diff.sh" "$range" "$hashes" | wc -c | tr -d ' ')
  rm -f "$hashes"
  printf '%s\n' "${size:-0}"
}

# B58: the model review reads review-rules.md from main, never from the pull request. A
# main without one gets the release's file with the check tools, before any upgrade pull
# request is opened, so the review judges that pull request by the release's rules. A
# file main already has is never replaced. Only the release's file goes on main this way:
# a company's own review-rules.md in the folder goes up later as a normal rules pull
# request, which the review judges. Prints " and review-rules.md" when it adds one.
review_rules_on_main() {
  local main=$1
  [ ! -e "$main/review-rules.md" ] || return 0
  [ -f "$TEMPLATE/review-rules.md" ] || return 0
  cp "$TEMPLATE/review-rules.md" "$main/review-rules.md"
  git -C "$main" add -- review-rules.md
  printf '%s\n' " and review-rules.md"
}

# Does main ($2, a commit in repo $1) have the check tools? checks_build asks this.
checks_main_has_tools() {
  local dir=$1 ref=$2 f
  for f in .github/workflows/checks.yml .github/scripts/checkout.sh \
    .github/scripts/tools/secret-scan.sh .github/review.conf; do
    git -C "$dir" cat-file -e "${ref}:${f}" 2>/dev/null || return 1
  done
}

# The tools release on main ($2 in repo $1), as tools_release reads it.
checks_main_release() {
  local rel
  rel=$(git -C "$1" show "${2}:.github/scripts/tools-release" 2>/dev/null | tr -cd '0-9' || true)
  printf '%s\n' "${rel:-0}"
}

# Will checks-on-main put this release's check tools on main ($2 in repo $1)? Yes when
# main has none, or an older release. Then checks_build replaces the whole of
# .github/scripts and .github/workflows/checks.yml, the company's changes too: these are
# the checks, and a team's checks run main's copy. --refresh says so before it starts.
checks_replace_tools() {
  local dir=$1 ref=$2 new_rel
  checks_main_has_tools "$dir" "$ref" || return 0
  new_rel=$(tools_release "$TEMPLATE/.github/scripts/tools-release")
  [ "$(checks_main_release "$dir" "$ref")" -lt "$new_rel" ]
}

# Build the checks-on-main commit in $CHECKS_TMP/main, on origin/main as last fetched.
# Run again when main moved (#69). Sets CHECKS_LINE, CHECKS_BASE (the main it built on)
# and CHECKS_PUSH (0: main already has it all, nothing to push).
checks_build() {
  local dir=$1 repo=$2 tmp=$CHECKS_TMP owners first f main_rel new_rel rules_added
  checks_done "$dir"
  mkdir -p "$tmp"
  CHECKS_BASE=$(git -C "$dir" rev-parse origin/main)
  CHECKS_PUSH=1
  git -C "$dir" worktree add -q --detach "$tmp/main" "$CHECKS_BASE"
  if checks_main_has_tools "$dir" "$CHECKS_BASE"; then
    # main has check tools. The checks run them from main, so a fix in a newer release
    # reaches the company only here. Never put older tools over newer ones.
    main_rel=$(checks_main_release "$dir" "$CHECKS_BASE")
    new_rel=$(tools_release "$TEMPLATE/.github/scripts/tools-release")
    cp "$tmp/main/.github/scripts/stock-hashes.txt" "$tmp/stock-main" 2>/dev/null || : > "$tmp/stock-main"
    if [ "$main_rel" -lt "$new_rel" ]; then
      cp "$TEMPLATE/.github/workflows/checks.yml" "$tmp/main/.github/workflows/checks.yml"
      rm -rf "$tmp/main/.github/scripts"
      cp -R "$TEMPLATE/.github/scripts" "$tmp/main/.github/scripts"
    elif [ "$main_rel" -eq "$new_rel" ]; then
      # The model review leaves out only this release's stock texts. Same release: this
      # upgrade's list is the one for the skills it brings.
      cp "$TEMPLATE/.github/scripts/stock-current.txt" "$tmp/main/.github/scripts/stock-current.txt"
    fi
    # The stock list only grows: every text some release shipped. Refresh replaces only
    # those, so this release's stock texts go on main whatever the tools release.
    stock_union "$TEMPLATE/.github/scripts/stock-hashes.txt" "$tmp/stock-main" "$tmp/main/.github/scripts/stock-hashes.txt"
    git -C "$tmp/main" add -A -- .github/workflows/checks.yml .github/scripts
    rules_added=$(review_rules_on_main "$tmp/main")
    if [ -n "$rules_added" ] && git -C "$tmp/main" diff --cached --quiet -- .github; then
      author_env git -C "$tmp/main" commit -q -m "Upgrade: review-rules.md on main"
      CHECKS_LINE="checks-on-main: ${repo} added review-rules.md to main"
    elif git -C "$tmp/main" diff --cached --quiet; then
      if [ "$main_rel" -gt "$new_rel" ]; then
        CHECKS_LINE="checks-on-main: ${repo} already: kept the check tools on main (release ${main_rel}; this upgrade has ${new_rel})"
      else
        CHECKS_LINE="checks-on-main: ${repo} already"
      fi
    elif [ "$main_rel" -lt "$new_rel" ]; then
      author_env git -C "$tmp/main" commit -q -m "Upgrade: update check tools on main"
      CHECKS_LINE="checks-on-main: ${repo} updated the check tools on main (release ${main_rel} to ${new_rel})${rules_added}"
    else
      author_env git -C "$tmp/main" commit -q -m "Upgrade: add stock texts to the stock lists on main"
      CHECKS_LINE="checks-on-main: ${repo} kept the check tools on main (release ${main_rel}) and added this release's stock texts to the stock lists${rules_added}"
    fi
    if [ "$(git -C "$tmp/main" rev-parse HEAD)" = "$CHECKS_BASE" ]; then
      CHECKS_PUSH=0
    fi
  else
    mkdir -p "$tmp/main/.github/workflows"
    cp "$TEMPLATE/.github/workflows/checks.yml" "$tmp/main/.github/workflows/checks.yml"
    rm -rf "$tmp/main/.github/scripts"
    cp -R "$TEMPLATE/.github/scripts" "$tmp/main/.github/scripts"
    if [ ! -f "$tmp/main/.github/review.conf" ]; then
      printf 'vendor=%s\nmodel=%s\nkind=%s\n' "$REVIEW_VENDOR" "$REVIEW_MODEL" "$REVIEW_KIND" > "$tmp/main/.github/review.conf"
    fi
    # v0 owned every file ("* @admin"). v1 owns rules files only, so notes merge on green checks.
    # Replace only that stock line. Every line the company added stays, after the rules lines,
    # so it still wins where it did before (the last matching line wins).
    owners=""
    if [ -f "$tmp/main/.github/CODEOWNERS" ]; then
      owners=$(awk '$1 == "*" { $1 = ""; sub(/^ /, ""); print; exit }' "$tmp/main/.github/CODEOWNERS")
    fi
    if [ -n "$owners" ]; then
      first=${owners%% *}
      for f in .github/CODEOWNERS .gitea/CODEOWNERS; do
        : > "$tmp/keep"
        if [ -f "$tmp/main/$f" ]; then
          awk '$1 == "*" || $1 == ".*" { next } { print }' "$tmp/main/$f" > "$tmp/keep"
        fi
        mv "$tmp/keep" "$tmp/keep-${f%%/*}"
      done
      os_codeowners "$tmp/main" "$owners" "$first"
      for f in .github/CODEOWNERS .gitea/CODEOWNERS; do
        if grep -q '[^[:space:]]' "$tmp/keep-${f%%/*}"; then
          { printf '\n%s\n' "# Kept from before the upgrade."; cat "$tmp/keep-${f%%/*}"; } >> "$tmp/main/$f"
        fi
        rm -f "$tmp/keep-${f%%/*}"
      done
      git -C "$tmp/main" add -- .github/CODEOWNERS .gitea/CODEOWNERS
    fi
    git -C "$tmp/main" add -- .github/workflows/checks.yml .github/scripts .github/review.conf
    rules_added=$(review_rules_on_main "$tmp/main")
    CHECKS_LINE="checks-on-main: ${repo}${rules_added:+ (with review-rules.md)}"
    author_env git -C "$tmp/main" commit -q -m "Upgrade: check tools on main"
  fi
}

# Remove the checks-on-main work folder, if there is one.
CHECKS_TMP=""
checks_done() {
  [ -n "$CHECKS_TMP" ] || return 0
  git -C "$1" worktree remove --force "$CHECKS_TMP/main" >/dev/null 2>&1 || true
  rm -rf "$CHECKS_TMP/main"
}

# #69: while protection is off, an open pull request with auto-merge on can merge, even
# with failing checks. checks_on_main turns auto-merge off on each one before the lift,
# and back on once protection is back. These are the ones it turned off, for one repo.
AUTOMERGE_REPO=""
AUTOMERGE_PAUSED=""

# Open pull requests into main that auto-merge could merge: "<n> on", or "<n> unknown"
# when the host cannot say (Forgejo). Fails when the host cannot list them.
automerge_queued() {
  local prs
  prs=$(os_host_try open-prs "$1" 2>/dev/null) || return 1
  printf '%s' "$prs" | jq -r '(.prs // [])[] | select((.base // "main") == "main") | select(.auto_merge != false)
    | "\(.number) \(if .auto_merge == true then "on" else "unknown" end)"'
}

# Turn auto-merge off on each queued pull request, before any lift. If one cannot be
# turned off, put back the ones already off and stop: protection was never lifted.
automerge_pause() {
  local repo=$1 list n state out was
  AUTOMERGE_REPO=$repo
  AUTOMERGE_PAUSED=""
  if ! list=$(automerge_queued "$repo"); then
    os_die 3 "stopped before lifting protection on ${repo}: could not list its open pull requests, to turn auto-merge off on them first. Protection was not lifted. Run upgrade again."
  fi
  while read -r n state; do
    [ -n "$n" ] || continue
    if ! out=$(os_host_try auto-merge-off "$repo" "$n" 2>/dev/null); then
      automerge_restore
      os_die 3 "stopped before lifting protection on ${repo}: could not turn auto-merge off on ${repo}#${n}. Protection was not lifted. Turn auto-merge off on that pull request by hand (or close it), then run upgrade again."
    fi
    was=$(printf '%s' "$out" | jq -r '.was // empty' 2>/dev/null || true)
    if [ -z "$was" ]; then
      was=off
      [ "$state" != "on" ] || was=on
    fi
    if [ "$was" = "on" ]; then
      AUTOMERGE_PAUSED="${AUTOMERGE_PAUSED:+$AUTOMERGE_PAUSED }$n"
      printf 'auto-merge: paused %s#%s\n' "$repo" "$n"
    fi
  done <<< "$list"
}

# --dry-run: the pull requests a real run would pause.
automerge_would_pause() {
  local repo=$1 list n state
  if ! list=$(automerge_queued "$repo"); then
    printf 'auto-merge: could not list the open pull requests of %s. A real run stops there, before it lifts protection.\n' "$repo"
    return 0
  fi
  while read -r n state; do
    [ -n "$n" ] || continue
    if [ "$state" = "on" ]; then
      printf 'auto-merge: would pause %s#%s\n' "$repo" "$n"
    else
      printf 'auto-merge: would pause %s#%s if a merge is scheduled on it\n' "$repo" "$n"
    fi
  done <<< "$list"
}

# Protection is back on: turn auto-merge on again for each paused pull request.
automerge_restore() {
  local n repo=$AUTOMERGE_REPO
  for n in $AUTOMERGE_PAUSED; do
    if os_host_try auto-merge "$repo" "$n" >/dev/null 2>&1; then
      printf 'auto-merge: restored %s#%s\n' "$repo" "$n"
    else
      printf 'auto-merge: could not restore %s#%s. Turn it on again: skills/_host/host.sh auto-merge %s %s\n' "$repo" "$n" "$repo" "$n"
    fi
  done
  AUTOMERGE_PAUSED=""
}

# Protection is still off: auto-merge stays off, so nothing merges on failing checks.
automerge_not_restored() {
  local n repo=$AUTOMERGE_REPO
  for n in $AUTOMERGE_PAUSED; do
    printf 'auto-merge: not restored %s#%s, because protection on %s is off. Protect it first, then: skills/_host/host.sh auto-merge %s %s\n' \
      "$repo" "$n" "$repo" "$repo" "$n" >&2
  done
  AUTOMERGE_PAUSED=""
}

# main already has the check tools: no lift. Protect with the v1 rules all the same.
checks_no_push() {
  local dir=$1 repo=$2
  checks_done "$dir"
  printf '%s\n' "$CHECKS_LINE"
  reprotect "$repo"
  printf 'protected: %s\n' "$repo"
  automerge_restore
}

checks_on_main() {
  local dir=$1 repo=$2 err try=1
  if ! os_with_git_token git -C "$dir" fetch origin; then
    os_die 3 "could not fetch ${repo}"
  fi
  CHECKS_TMP=$(mktemp -d)
  checks_build "$dir" "$repo"
  if [ "$CHECKS_PUSH" -eq 0 ]; then
    checks_no_push "$dir" "$repo"
    return 0
  fi
  automerge_pause "$repo"
  # #69: a pull request can merge while this runs. Build on the newest main, so the push
  # is a fast-forward.
  if ! os_with_git_token up_git_quiet -C "$dir" fetch origin; then
    checks_done "$dir"
    automerge_restore
    os_die 3 "could not fetch ${repo} again before the push. Protection was not lifted. Run upgrade again."
  fi
  if [ "$(git -C "$dir" rev-parse origin/main)" != "$CHECKS_BASE" ]; then
    checks_build "$dir" "$repo"
    if [ "$CHECKS_PUSH" -eq 0 ]; then
      checks_no_push "$dir" "$repo"
      return 0
    fi
  fi
  # unprotect lifts the v1 rulesets and, on GitHub, the v0 classic rule. Both would
  # refuse this push. From here until protect, every way out puts protection back
  # (upgrade_on_exit covers a stop this function does not catch).
  UNPROTECTED=$repo
  os_host unprotect "$repo" >/dev/null
  while true; do
    err=$(mktemp)
    if os_with_git_token up_git_err "$err" -C "$CHECKS_TMP/main" push origin HEAD:refs/heads/main; then
      rm -f "$err"
      break
    fi
    # main moved after the last fetch: build once more on the new main, and push again.
    if [ "$try" -eq 1 ] && grep -qiE 'non-fast-forward|fetch first' "$err" \
      && os_with_git_token up_git_quiet -C "$dir" fetch origin; then
      rm -f "$err"
      try=2
      printf 'checks-on-main: %s: main moved during the push. Building again on the new main.\n' "$repo"
      checks_build "$dir" "$repo"
      [ "$CHECKS_PUSH" -eq 1 ] || break
      continue
    fi
    cat "$err" >&2
    checks_done "$dir"
    reprotect "$repo"
    automerge_restore
    if grep -qi 'workflow' "$err"; then
      rm -f "$err"
      os_die 3 "push refused for ${repo}: the sign-in cannot write workflow files. Add the workflow scope: gh auth refresh -s workflow. Then run upgrade again. Protection on ${repo} is back on."
    fi
    rm -f "$err"
    os_die 3 "could not put the check tools on main of ${repo}. Protection on ${repo} is back on. Fix the push, then run upgrade again."
  done
  checks_done "$dir"
  os_with_git_token up_git_quiet -C "$dir" fetch origin || true
  printf '%s\n' "$CHECKS_LINE"
  reprotect "$repo"
  printf 'protected: %s\n' "$repo"
  automerge_restore
}

# Protect main with the v1 rules. If that fails, say plainly that main is open, and keep
# auto-merge off on the paused pull requests.
reprotect() {
  local repo=$1
  UNPROTECTED=""
  if ! os_host_try protect "$repo" --code-owners --approvals 0 >/dev/null; then
    automerge_not_restored
    os_die 3 "PROTECTION IS OFF on ${repo}: run skills/_host/host.sh protect ${repo} --code-owners --approvals 0"
  fi
}

# Any exit between unprotect and protect (a host error, set -e) protects main again,
# or prints that main is open. Paused auto-merge goes back on only with protection on.
UNPROTECTED=""
upgrade_on_exit() {
  local rc=$? repo=$UNPROTECTED
  # This trap replaces the one add-teammate/lib.sh set. The temp folder goes last: protect
  # below still needs it.
  if [ -z "$repo" ]; then
    if [ -n "$AUTOMERGE_PAUSED" ]; then
      automerge_restore >&2
    fi
    os_cleanup
    return "$rc"
  fi
  UNPROTECTED=""
  if os_host_try protect "$repo" --code-owners --approvals 0 >/dev/null 2>&1; then
    printf 'upgrade stopped. Protection on %s is back on.\n' "$repo" >&2
    automerge_restore >&2
  else
    printf 'PROTECTION IS OFF on %s: run skills/_host/host.sh protect %s --code-owners --approvals 0\n' "$repo" "$repo" >&2
    automerge_not_restored
  fi
  [ "$rc" -ne 0 ] || rc=3
  os_cleanup
  exit "$rc"
}
trap upgrade_on_exit EXIT

main_link_mode() {
  git -C "$ROOT" ls-tree main -- "$1" 2>/dev/null | awk '{print $1}'
}

# Read main, not the work tree. A leftover logs branch does not matter.
if git -C "$ROOT" cat-file -e main:company-profile.md 2>/dev/null \
  && git -C "$ROOT" show main:company-profile.md | grep -q '^level:' \
  && [ "$(main_link_mode .agents/skills)" = "120000" ] \
  && [ "$(main_link_mode .claude/skills)" = "120000" ]; then
  if [ "$REFRESH" -eq 1 ]; then
    upgrade_refresh
    exit $?
  fi
  printf '%s\n' "upgrade: already v1. To bring stock skills and checks to this template, run it with --refresh."
  exit 0
fi
[ "$REFRESH" -eq 0 ] || os_die 2 "refresh is for a v1 company: run upgrade without --refresh first"

# An earlier run's branches: upgrade/v1 in the company folder, upgrade/scripts in each area.
# This script made a branch when its last commit is one it makes. A run rebuilds its own
# branches from main and replaces them on the host. Anything else on them stops the run.
upgrade_made() {
  git -C "$1" log -1 --format=%s "$2" 2>/dev/null | grep -qE '^Upgrade( to v1$|: )'
}

# One plain line with the exact commands for a branch that holds someone else's commits.
# $4: local, host, or both.
FOREIGN=0
foreign_branch() {
  local where=$1 label=$2 branch=$3 side=$4 cmds=""
  case "$side" in
    local|both) cmds="git checkout main && git branch -D ${branch}" ;;
  esac
  case "$side" in
    host|both) cmds="${cmds:+${cmds} && }git push origin --delete ${branch}" ;;
  esac
  printf 'upgrade: stopped: %s has commits on %s that the upgrade did not make. To keep them, merge or close its pull request first. To start over, in %s run: %s (that also closes its pull request). Then run upgrade again.\n' \
    "$label" "$branch" "$where" "$cmds"
  FOREIGN=1
}

# The folder is on its own upgrade branch from an earlier run: go back to main.
upgrade_branch_local() {
  local dir=$1 where=$2 label=$3 branch=$4
  git -C "$dir" show-ref --verify --quiet "refs/heads/${branch}" || return 0
  if ! upgrade_made "$dir" "refs/heads/${branch}"; then
    return 1
  fi
  if [ "$(git -C "$dir" symbolic-ref -q --short HEAD || true)" = "$branch" ] \
    && [ -z "$(git -C "$dir" status --porcelain)" ]; then
    git -C "$dir" checkout -q main || os_die 3 "could not switch ${where} to main"
    printf 'switched %s to main from %s (an earlier upgrade run)\n' "$where" "$branch"
  fi
  return 0
}

# No host: the person merges upgrade/v1 by hand, so a second run leaves it as it is.
if [ "$HOST_ON" -eq 0 ] && git -C "$ROOT" show-ref --verify --quiet refs/heads/upgrade/v1; then
  over="in the company folder: git checkout main && git branch -D upgrade/v1"
  for area in "$ROOT"/areas/*; do
    [ -e "$area/.git" ] || continue
    if git -C "$area" show-ref --verify --quiet refs/heads/upgrade/scripts; then
      over="${over}; in areas/$(basename "$area"): git checkout main && git branch -D upgrade/scripts"
    fi
  done
  printf '%s\n' "upgrade: pending upgrade/v1"
  printf 'To start over, run %s. Then run upgrade again.\n' "$over"
  exit 0
fi

LOCAL_FOREIGN=""
if ! upgrade_branch_local "$ROOT" "the company folder" "the company folder" upgrade/v1; then
  LOCAL_FOREIGN=" root "
fi
for area in "$ROOT"/areas/*; do
  [ -e "$area/.git" ] || continue
  if ! upgrade_branch_local "$area" "areas/$(basename "$area")" "areas/$(basename "$area")" upgrade/scripts; then
    LOCAL_FOREIGN="${LOCAL_FOREIGN} areas/$(basename "$area") "
  fi
done

# The v0 logs branch: the local one, else origin/logs. A fresh clone has only origin/logs.
# A local logs that is not the same as origin/logs stops a real run: one of them has
# logs the other lacks. A real run makes the local branch from origin/logs when needed.
logs_source() {
  local dir=$1 label=$2 has_local=0 has_remote=0
  git -C "$dir" show-ref --verify --quiet refs/heads/logs && has_local=1
  if git -C "$dir" remote get-url origin >/dev/null 2>&1; then
    if [ "$HOST_ON" -eq 1 ]; then
      os_with_git_token up_git_quiet -C "$dir" fetch -q origin "+refs/heads/logs:refs/remotes/origin/logs" || true
    else
      git -C "$dir" fetch -q origin "+refs/heads/logs:refs/remotes/origin/logs" >/dev/null 2>&1 || true
    fi
  fi
  git -C "$dir" show-ref --verify --quiet refs/remotes/origin/logs && has_remote=1
  if [ "$has_local" -eq 1 ] && [ "$has_remote" -eq 1 ] \
    && [ "$(git -C "$dir" rev-parse logs)" != "$(git -C "$dir" rev-parse origin/logs)" ]; then
    if [ "$DRY" -eq 1 ]; then
      printf 'conflict: logs %s: the local logs branch is not the same as origin/logs\n' "$label"
      return 0
    fi
    os_die 2 "${label}: the local logs branch is not the same as origin/logs. Make them match first: push the local one (git push origin logs), or, if it is only behind, git branch -f logs origin/logs. Then run upgrade again."
  fi
  [ "$has_local" -eq 1 ] && return 0
  [ "$has_remote" -eq 1 ] || return 1
  if [ "$DRY" -eq 0 ]; then
    git -C "$dir" branch -q logs origin/logs
  fi
  return 0
}

V0_LOGS=0
V0_LINKS=0
V0_LEVEL=0
V0_FOLDER=0
if logs_source "$ROOT" "the company"; then
  V0_LOGS=1
fi
if [ ! -L "$ROOT/.agents/skills" ]; then
  V0_LINKS=1
fi
if ! os_fm_get "$ROOT/company-profile.md" level >/dev/null 2>&1; then
  V0_LEVEL=1
fi
if [ -d "$ROOT/skills/logs-folder" ]; then
  V0_FOLDER=1
fi

if [ "$DRY" -eq 1 ]; then
  printf '%s\n' "upgrade: dry-run"
  if [ -n "$PLAN_FINDING" ]; then
    printf 'finding: plan: %s\n' "$PLAN_FINDING"
    printf '%s\n' "finding: plan blocks: check tools on main, protect, and the upgrade pull requests. A real run stops before any change."
  fi
else
  if [ "$V0_LOGS" -eq 0 ] && [ "$V0_LINKS" -eq 0 ] && [ "$V0_LEVEL" -eq 0 ] && [ "$V0_FOLDER" -eq 0 ]; then
    os_die 2 "not a v0 folder"
  fi
fi

[ "$V0_LOGS" -eq 1 ] && printf '%s\n' "v0: logs-branch"
[ "$V0_LINKS" -eq 1 ] && printf '%s\n' "v0: no-links"
[ "$V0_LEVEL" -eq 1 ] && printf '%s\n' "v0: no-level"
[ "$V0_FOLDER" -eq 1 ] && printf '%s\n' "v0: logs-folder"

# Teammates with an old logs branch: the company or an area has one, and a host.
# LOGS_DIRS: the folders whose host has the old logs branch, for the admin's last step
# (B61): that branch is still protected the v0 way, so the admin drops it by host.sh.
TEAM_LOGS=0
LOGS_DIRS=""
if git -C "$ROOT" remote get-url origin >/dev/null 2>&1; then
  if [ "$V0_LOGS" -eq 1 ]; then
    TEAM_LOGS=1
    LOGS_DIRS="company"
  fi
  for area in "$ROOT"/areas/*; do
    [ -e "$area/.git" ] || continue
    if git -C "$area" show-ref --quiet --verify refs/heads/logs \
      || git -C "$area" show-ref --quiet --verify refs/remotes/origin/logs; then
      TEAM_LOGS=1
      LOGS_DIRS="${LOGS_DIRS:+${LOGS_DIRS} }$(basename "$area")"
    fi
  done
fi
if [ "$TEAM_LOGS" -eq 1 ]; then
  printf '%s\n' 'log-freeze: before the real run, every teammate saves their logs in each folder that has memory/logs: git -C memory/logs add -A, git -C memory/logs commit -m "Logs: before v1", git -C memory/logs pull --rebase, git -C memory/logs push. Nobody writes a log until the upgrade pull requests merge.'
fi

HASHES="$DIR/v0-hashes.txt"
[ -f "$HASHES" ] || os_die 3 "v0-hashes.txt is missing"

# die=1 stops the real run. Dry run only prints.
preflight_spills() {
  local die=$1 path rel hit=0 area name
  if [ -f "$ROOT/company-rules.md" ] \
    || git -C "$ROOT" cat-file -e main:company-rules.md 2>/dev/null; then
    printf '%s\n' "conflict: company-rules.md exists"
    hit=1
  fi
  if [ -d "$ROOT/areas" ]; then
    for path in "$ROOT"/areas/*/area-rules.md; do
      [ -f "$path" ] || continue
      rel=${path#"$ROOT"/}
      printf 'conflict: %s exists\n' "$rel"
      hit=1
    done
    # Hosted areas are checked after fetch, against origin/main.
    if ! preflight_wants_host; then
      for area in "$ROOT"/areas/*; do
        [ -d "$area" ] || continue
        [ -e "$area/.git" ] || continue
        name=$(basename "$area")
        rel="areas/$name/area-rules.md"
        [ -f "$area/area-rules.md" ] && continue
        if git -C "$area" cat-file -e "main:area-rules.md" 2>/dev/null; then
          printf 'conflict: %s exists\n' "$rel"
          hit=1
        fi
      done
    fi
  fi
  if [ "$hit" -eq 1 ] && [ "$die" -eq 1 ]; then
    exit 2
  fi
}

preflight_wants_host() {
  local kind=""
  if [ -n "${ANSWERS:-}" ] && [ -f "$ANSWERS" ]; then
    kind=$(os_answer_or host "$ANSWERS" "")
  fi
  if [ -z "$kind" ] && [ -f "$ROOT/company-profile.md" ]; then
    kind=$(os_fm_get "$ROOT/company-profile.md" host 2>/dev/null || true)
  fi
  case "$kind" in
    github|forgejo) ;;
    *) return 1 ;;
  esac
  up_find_host >/dev/null
}

preflight_areas() {
  local die=$1 area name rel repo slug found=0 bin
  [ -d "$ROOT/areas" ] || return 0
  slug=$(os_fm_get "$ROOT/company-profile.md" company_slug 2>/dev/null || true)
  if [ -n "${ANSWERS:-}" ] && [ -f "$ANSWERS" ]; then
    case "$slug" in
      ""|*'{{'*) slug=$(os_answer_or slug "$ANSWERS" "$slug") ;;
    esac
    case "$slug" in
      ""|*'{{'*) slug=$(os_answer_or company_slug "$ANSWERS" "$slug") ;;
    esac
  fi
  for area in "$ROOT"/areas/*; do
    [ -d "$area" ] || continue
    [ -e "$area/.git" ] || continue
    name=$(basename "$area")
    rel="areas/$name"
    if [ -n "$(git -C "$area" status --porcelain)" ]; then
      printf 'the area %s has uncommitted changes. Commit or stash them, then run upgrade again.\n' "$rel" >&2
      found=1
      if [ "$die" -eq 1 ]; then
        exit 2
      fi
    fi
    if [ -e "$area/memory/logs/.git" ] && [ -n "$(git -C "$area/memory/logs" status --porcelain)" ]; then
      printf '%s/memory/logs has uncommitted changes. Commit them on the logs branch, then run upgrade again.\n' "$rel" >&2
      found=1
      if [ "$die" -eq 1 ]; then
        exit 2
      fi
    fi
  done
  [ "$found" -eq 0 ] || return 0
  preflight_wants_host || return 0
  bin=$(up_find_host)
  export OS_HOST_BIN="$bin"
  for area in "$ROOT"/areas/*; do
    [ -d "$area" ] || continue
    [ -e "$area/.git" ] || continue
    name=$(basename "$area")
    rel="areas/$name"
    repo=$rel
    case "$slug" in
      ""|*'{{'*) ;;
      *) repo=$(os_area_repo "$slug" "$name") ;;
    esac
    if [ "$die" -eq 0 ]; then
      if ! (os_with_git_token git -C "$area" fetch origin); then
        printf 'could not fetch %s\n' "$repo" >&2
        continue
      fi
    elif ! os_with_git_token git -C "$area" fetch origin; then
      printf 'could not fetch %s\n' "$repo" >&2
      exit 3
    fi
    if git -C "$area" cat-file -e "origin/main:area-rules.md" 2>/dev/null \
      && [ ! -f "$area/area-rules.md" ]; then
      printf 'conflict: areas/%s/area-rules.md exists\n' "$name"
      if [ "$die" -eq 1 ]; then
        exit 2
      fi
    fi
  done
}

plan_skills() {
  local hash path got
  while read -r hash path; do
    [ -n "$hash" ] || continue
    case "$hash" in
      \#*) continue ;;
    esac
    case "$path" in
      skills/*) ;;
      *) continue ;;
    esac
    if [ ! -f "$ROOT/$path" ]; then
      continue
    fi
    got=$(os_sha "$ROOT/$path")
    if [ "$got" = "$hash" ]; then
      if [ -f "$TEMPLATE/$path" ]; then
        printf 'change: %s\n' "$path"
      fi
    elif [ -f "$TEMPLATE/$path" ] && cmp -s "$ROOT/$path" "$TEMPLATE/$path"; then
      :
    else
      printf 'conflict: %s\n' "$path"
    fi
  done < "$HASHES"
}

apply_skills() {
  local hash path got
  while read -r hash path; do
    [ -n "$hash" ] || continue
    case "$hash" in
      \#*) continue ;;
    esac
    case "$path" in
      skills/*) ;;
      *) continue ;;
    esac
    if [ ! -f "$ROOT/$path" ] || [ ! -f "$TEMPLATE/$path" ]; then
      continue
    fi
    got=$(os_sha "$ROOT/$path")
    if [ "$got" = "$hash" ]; then
      cp -p "$TEMPLATE/$path" "$ROOT/$path"
    fi
  done < "$HASHES"
}

# New files inside a skill the company already has. A company-added file is not here.
plan_skill_files() {
  local skill name rel new f
  [ -d "$TEMPLATE/skills" ] || return 0
  for skill in "$TEMPLATE"/skills/*; do
    [ -d "$skill" ] || continue
    name=$(basename "$skill")
    [ "$name" = "logs-folder" ] && continue
    if [ ! -e "$ROOT/skills/$name" ]; then
      printf 'change: skills/%s\n' "$name"
      continue
    fi
    new=0
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      rel="skills/${name}/${f#"$skill"/}"
      if [ ! -e "$ROOT/$rel" ]; then
        new=$((new + 1))
      fi
    done < <(find "$skill" \( -type f -o -type l \) -print)
    if [ "$new" -gt 0 ]; then
      printf 'change: skill-files skills/%s new=%s\n' "$name" "$new"
    fi
  done
}

copy_skill_files() {
  local skill name rel f
  [ -d "$TEMPLATE/skills" ] || return 0
  for skill in "$TEMPLATE"/skills/*; do
    [ -d "$skill" ] || continue
    name=$(basename "$skill")
    [ "$name" = "logs-folder" ] && continue
    if [ ! -e "$ROOT/skills/$name" ]; then
      mkdir -p "$ROOT/skills"
      cp -Rp "$skill" "$ROOT/skills/$name"
      continue
    fi
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      rel="skills/${name}/${f#"$skill"/}"
      [ -e "$ROOT/$rel" ] && continue
      mkdir -p "$(dirname "$ROOT/$rel")"
      cp -Pp "$f" "$ROOT/$rel"
    done < <(find "$skill" \( -type f -o -type l \) -print)
  done
}

# .agents/skills and .claude/skills. A folder of copies is not a link.
# Never ln -sfn onto that folder: it nests a link inside the copies.
skill_link_hash() {
  awk -v p="$1" '$2 == p { print $1; exit }' "$HASHES"
}

fix_skill_link() {
  local repo=$1 linkrel=$2 write=$3
  local dest="$repo/$linkrel" target conflict rel f got want moves tracked unsafe
  if [ -L "$dest" ]; then
    target=$(readlink "$dest")
    if [ "$target" = "../skills" ]; then
      return 0
    fi
    printf 'change: %s\n' "$linkrel"
    if [ "$write" = "1" ]; then
      rm -f "$dest"
      mkdir -p "$(dirname "$dest")" "$repo/skills"
      ln -s ../skills "$dest"
      git -C "$repo" add -- "$linkrel"
    fi
    return 0
  fi
  if [ ! -e "$dest" ] || [ ! -d "$dest" ]; then
    printf 'change: %s\n' "$linkrel"
    if [ "$write" = "1" ]; then
      if [ -e "$dest" ]; then
        if git -C "$repo" ls-files --error-unmatch -- "$linkrel" >/dev/null 2>&1; then
          git -C "$repo" rm -q -- "$linkrel"
        else
          rm -f "$dest"
        fi
      fi
      mkdir -p "$(dirname "$dest")" "$repo/skills"
      ln -s ../skills "$dest"
      git -C "$repo" add -- "$linkrel"
    fi
    return 0
  fi
  conflict=0
  moves=$(mktemp)
  : > "$moves"
  tracked=0
  if git -C "$repo" ls-files -- "$linkrel" | grep -q .; then
    tracked=1
  fi
  if [ "$tracked" -eq 0 ]; then
    unsafe=0
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      if [ -L "$f" ]; then
        unsafe=1
        break
      fi
      rel="${f#"$dest"/}"
      if [ -f "$repo/skills/$rel" ] && cmp -s "$f" "$repo/skills/$rel"; then
        continue
      fi
      want=$(skill_link_hash "skills/$rel")
      if [ -n "$want" ] && [ "$(os_sha "$f")" = "$want" ]; then
        continue
      fi
      unsafe=1
      break
    done < <(find "$dest" \( -type f -o -type l \) -print)
    if [ "$unsafe" -eq 1 ]; then
      printf 'conflict: %s (untracked; commit it first)\n' "$linkrel"
      rm -f "$moves"
      return 0
    fi
    printf 'change: %s\n' "$linkrel"
    if [ "$write" = "1" ]; then
      rm -rf "$dest"
      mkdir -p "$(dirname "$dest")" "$repo/skills"
      ln -s ../skills "$dest"
      git -C "$repo" add -- "$linkrel"
    fi
    rm -f "$moves"
    return 0
  fi
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    rel="${f#"$dest"/}"
    if [ -L "$f" ]; then
      if [ -L "$repo/skills/$rel" ] && [ "$(readlink "$f")" = "$(readlink "$repo/skills/$rel")" ]; then
        continue
      fi
      if [ ! -e "$repo/skills/$rel" ] && [ ! -L "$repo/skills/$rel" ]; then
        printf '%s\n' "$rel" >> "$moves"
        continue
      fi
      printf 'conflict: %s/%s\n' "$linkrel" "$rel"
      conflict=1
      continue
    fi
    if [ -f "$repo/skills/$rel" ] && cmp -s "$f" "$repo/skills/$rel"; then
      continue
    fi
    want=$(skill_link_hash "skills/$rel")
    if [ -n "$want" ]; then
      got=$(os_sha "$f")
      if [ "$got" = "$want" ]; then
        continue
      fi
    fi
    if [ ! -e "$repo/skills/$rel" ]; then
      printf '%s\n' "$rel" >> "$moves"
      continue
    fi
    printf 'conflict: %s/%s\n' "$linkrel" "$rel"
    conflict=1
  done < <(find "$dest" \( -type f -o -type l \) -print)
  if [ "$conflict" -eq 1 ]; then
    printf 'conflict: %s left: resolve the files above first\n' "$linkrel"
    rm -f "$moves"
    return 0
  fi
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    printf 'change: skill-moved skills/%s\n' "$rel"
    if [ "$write" = "1" ]; then
      mkdir -p "$(dirname "$repo/skills/$rel")"
      if [ -L "$dest/$rel" ]; then
        cp -Pp "$dest/$rel" "$repo/skills/$rel"
      else
        cp -p "$dest/$rel" "$repo/skills/$rel"
      fi
      git -C "$repo" add -- "skills/$rel"
    fi
  done < "$moves"
  rm -f "$moves"
  printf 'change: %s\n' "$linkrel"
  if [ "$write" != "1" ]; then
    return 0
  fi
  if git -C "$repo" ls-files -- "$linkrel" | grep -q .; then
    git -C "$repo" rm -r -q -- "$linkrel"
  fi
  if [ -d "$dest" ] && [ ! -L "$dest" ]; then
    rm -rf "$dest"
  fi
  mkdir -p "$(dirname "$dest")" "$repo/skills"
  ln -s ../skills "$dest"
  git -C "$repo" add -- "$linkrel"
}

fix_skill_links() {
  local repo=$1 write=$2
  fix_skill_link "$repo" .agents/skills "$write"
  fix_skill_link "$repo" .claude/skills "$write"
}

# A folder already at team level keeps its owner files. Add the spill names if missing.
ensure_spill_owners() {
  local root=$1 gh gitea owners
  gh="$root/.github/CODEOWNERS"
  if [ -f "$gh" ] && ! grep -q '/company-rules.md' "$gh"; then
    owners=$(awk '$1 == "/AGENTS.md" { $1=""; sub(/^ /, ""); print; exit }' "$gh")
    if [ -n "$owners" ]; then
      awk -v o="$owners" '
        $1 == "/CLAUDE.md" && !done {
          print
          print "/company-rules.md " o
          print "/area-rules.md " o
          done = 1
          next
        }
        { print }
        END {
          if (!done) {
            print "/company-rules.md " o
            print "/area-rules.md " o
          }
        }
      ' "$gh" > "$gh.tmp"
      mv "$gh.tmp" "$gh"
    fi
  fi
  gitea="$root/.gitea/CODEOWNERS"
  if [ -f "$gitea" ] && ! grep -q 'company-rules' "$gitea"; then
    owners=$(awk '$1 == "^AGENTS\\.md$" { $1=""; sub(/^ /, ""); print; exit }' "$gitea")
    if [ -n "$owners" ]; then
      awk -v o="$owners" '
        $1 == "^CLAUDE\\.md$" && !done {
          print
          print "^company-rules\\.md$ " o
          print "^area-rules\\.md$ " o
          done = 1
          next
        }
        { print }
        END {
          if (!done) {
            print "^company-rules\\.md$ " o
            print "^area-rules\\.md$ " o
          }
        }
      ' "$gitea" > "$gitea.tmp"
      mv "$gitea.tmp" "$gitea"
    fi
  fi
  if git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    if [ -f "$gh" ]; then
      git -C "$root" add -- .github/CODEOWNERS
    fi
    if [ -f "$gitea" ]; then
      git -C "$root" add -- .gitea/CODEOWNERS
    fi
  fi
}

fill_profile_one_liner() {
  local val cur
  [ -n "${ANSWERS:-}" ] && [ -f "$ANSWERS" ] || return 0
  val=$(os_answer_or one_liner "$ANSWERS" "")
  [ -n "$val" ] || return 0
  [ -f "$ROOT/company-profile.md" ] || return 0
  cur=$(os_fm_get "$ROOT/company-profile.md" summary 2>/dev/null || true)
  case "$cur" in
    '{{ONE_LINER}}')
      os_fm_set "$ROOT/company-profile.md" summary "$(os_yaml_quote "$val")"
      ;;
  esac
}

# B81: company-root files this template ships that the company lacks (OS_ROOT_FILES).
# Each one is added, with the company name filled. A company copy is never touched.
plan_root_files() {
  local f
  for f in $OS_ROOT_FILES; do
    # A team or app plan names review-rules.md on its own line (B56).
    if [ "$f" = review-rules.md ] && { [ "$LEVEL" = "team" ] || [ "$LEVEL" = "app" ]; }; then
      continue
    fi
    if [ ! -e "$ROOT/$f" ] && [ -f "$TEMPLATE/$f" ]; then
      printf 'change: add %s\n' "$f"
    fi
  done
}

add_root_files() {
  local f name
  name=$(up_company_name)
  for f in $OS_ROOT_FILES; do
    [ -f "$TEMPLATE/$f" ] || continue
    os_add_root_file "$TEMPLATE/$f" "$ROOT/$f" "$name"
  done
}

plan_skills
plan_skill_files
plan_root_files

LOGS_FOLDER_SAME=0
if [ -d "$ROOT/skills/logs-folder" ]; then
  same=1
  for f in "$ROOT"/skills/logs-folder/*; do
    [ -f "$f" ] || continue
    rel="skills/logs-folder/$(basename "$f")"
    want=$(awk -v p="$rel" '$2 == p { print $1 }' "$HASHES")
    if [ -z "$want" ] || [ "$(os_sha "$f")" != "$want" ]; then
      same=0
    fi
  done
  if [ "$same" -eq 1 ] && [ "$V0_LOGS" -eq 0 ]; then
    # Never delete the logs skill unless the logs move runs.
    printf '%s\n' "keep: skills/logs-folder (no logs branch here or on origin, so no logs move)"
  elif [ "$same" -eq 1 ]; then
    LOGS_FOLDER_SAME=1
    printf '%s\n' "change: remove-logs-folder"
  else
    printf '%s\n' "conflict: skills/logs-folder"
  fi
fi

printf '%s\n' "change: links"
printf '%s\n' "change: level-block"
if [ "$V0_LOGS" -eq 1 ]; then
  printf '%s\n' "change: logs-history"
fi
# Rules merge replaces the old stock-hash copy. A v1 file is left alone.
rules_plan_company 0
rules_maybe_attrs "$ROOT" "" 0 ""
fix_skill_links "$ROOT" 0
if [ "$LEVEL" = "team" ] || [ "$LEVEL" = "app" ]; then
  if [ -f "$ROOT/AGENTS.md" ]; then
    printf '%s\n' "change: tier-table"
  fi
  if [ ! -e "$ROOT/review-rules.md" ] && [ -f "$TEMPLATE/review-rules.md" ]; then
    printf '%s\n' "change: review-rules.md (new: the model review reads it from main)"
  fi
fi

if [ -f "$ROOT/app-link.json" ] || [ "${OS_APP_LINK:-}" = "1" ]; then
  printf '%s\n' "app-groups: needs Track K"
else
  printf '%s\n' "app-groups: not linked"
fi

if [ "$V0_LOGS" -eq 1 ]; then
  printf 'tag: logs-archive-%s\n' "$(os_today)"
  printf '%s\n' "keep: 90 days"
fi

if [ -d "$TEMPLATE/.github/scripts/tools" ]; then
  printf '%s\n' "change: .github/scripts/tools"
fi
# 0 when the area main has no review-rules.md. A local file counts when
# origin/main is not here yet. Does not fetch.
area_lacks_review_rules() {
  local area=$1
  if git -C "$area" rev-parse --verify --quiet origin/main >/dev/null 2>&1; then
    if git -C "$area" cat-file -e "origin/main:review-rules.md" 2>/dev/null; then
      return 1
    fi
    return 0
  fi
  if [ -f "$area/review-rules.md" ]; then
    return 1
  fi
  if git -C "$area" rev-parse --verify --quiet HEAD >/dev/null 2>&1 \
    && git -C "$area" cat-file -e "HEAD:review-rules.md" 2>/dev/null; then
    return 1
  fi
  return 0
}

review_rules_source() {
  if [ -f "$ROOT/review-rules.md" ]; then
    printf '%s\n' "$ROOT/review-rules.md"
    return 0
  fi
  if [ -f "$TEMPLATE/review-rules.md" ]; then
    printf '%s\n' "$TEMPLATE/review-rules.md"
    return 0
  fi
  return 1
}

# How an upgrade pull request merges. GitHub team: by the admin's bypass click, so it
# never gets auto-merge (that hides the bypass box). Forgejo team: auto-merge.
pr_merge_word() {
  if [ "$TEAM_ON" -eq 1 ] && [ "$UP_HOST" = "github" ]; then
    printf '%s\n' merge-by-hand
  else
    printf '%s\n' auto-merge
  fi
}

plan_area_scripts() {
  local area name repo slug files
  [ -d "$TEMPLATE/.github/scripts" ] || return 0
  [ -d "$ROOT/areas" ] || return 0
  slug=$(os_fm_get "$ROOT/company-profile.md" company_slug 2>/dev/null || true)
  case "$slug" in
    ""|*'{{'*) slug="" ;;
  esac
  for area in "$ROOT"/areas/*; do
    [ -d "$area" ] || continue
    name=$(basename "$area")
    if [ -n "$slug" ]; then
      repo=$(os_area_repo "$slug" "$name")
    else
      repo="areas/${name}"
    fi
    files=".github/scripts"
    if area_lacks_review_rules "$area" && review_rules_source >/dev/null; then
      files=".github/scripts review-rules.md"
    fi
    printf 'pr-plan: %s branch upgrade/scripts files %s %s\n' "$repo" "$files" "$(pr_merge_word)"
    if logs_source "$area" "areas/${name}"; then
      printf 'change: logs-history areas/%s\n' "$name"
    fi
    rules_one_area "$area" 0
    fix_skill_links "$area" 0
  done
}
plan_area_scripts

# Host on: the checks run their tools from main, so main gets them before any pull request.
plan_host_steps() {
  local area
  [ "$HOST_ON" -eq 1 ] || return 0
  if [ -z "$SLUG" ]; then
    printf '%s\n' "todo: answer slug (the company slug; repos are <slug>-os and <slug>-<area>)"
    return 0
  fi
  [ "$TEAM_ON" -eq 1 ] || return 0
  printf 'change: checks-on-main %s\n' "$(os_company_repo "$SLUG")"
  printf 'change: protect %s\n' "$(os_company_repo "$SLUG")"
  for area in "$ROOT"/areas/*; do
    [ -d "$area" ] || continue
    [ -e "$area/.git" ] || continue
    printf 'change: checks-on-main %s\n' "$(os_area_repo "$SLUG" "$(basename "$area")")"
    printf 'change: protect %s\n' "$(os_area_repo "$SLUG" "$(basename "$area")")"
  done
  if [ -z "$(os_answer_or review_vendor "${ANSWERS:-/dev/null}" "")" ]; then
    printf '%s\n' "todo: answer review_vendor (anthropic, openai, xai or openrouter) for .github/review.conf"
  fi
}
plan_host_steps

# Each upgrade branch, in the folder and on the host. An earlier run's own branch is
# replaced. Someone else's commits stop a real run, before any change.
upgrade_branch_check() {
  local dir=$1 where=$2 repo=$3 branch=$4 key=$5 side="" ok
  case "$LOCAL_FOREIGN" in
    *" ${key} "*) side=local ;;
  esac
  if [ "$HOST_ON" -eq 1 ] && [ -n "$SLUG" ] && git -C "$dir" remote get-url origin >/dev/null 2>&1; then
    if [ "$DRY" -eq 1 ]; then
      ok=0
      (os_with_git_token git -C "$dir" fetch -q --prune origin) || ok=1
    else
      ok=0
      os_with_git_token git -C "$dir" fetch -q --prune origin || ok=1
    fi
    if [ "$ok" -ne 0 ]; then
      printf 'could not fetch %s\n' "$repo" >&2
      [ "$DRY" -eq 1 ] || exit 3
    elif git -C "$dir" rev-parse -q --verify "refs/remotes/origin/${branch}" >/dev/null; then
      if upgrade_made "$dir" "refs/remotes/origin/${branch}"; then
        printf 'change: replace %s %s (an earlier upgrade run made it; its pull request is reused)\n' "$repo" "$branch"
      else
        side=${side:+both}
        side=${side:-host}
      fi
    fi
  fi
  [ -z "$side" ] || foreign_branch "$where" "$repo" "$branch" "$side"
}

preflight_upgrade_branches() {
  local area name repo=root
  [ "$HOST_ON" -eq 1 ] && [ -n "$SLUG" ] && repo=$(os_company_repo "$SLUG")
  upgrade_branch_check "$ROOT" "the company folder" "$repo" upgrade/v1 root
  for area in "$ROOT"/areas/*; do
    [ -e "$area/.git" ] || continue
    name=$(basename "$area")
    repo="areas/${name}"
    [ "$HOST_ON" -eq 1 ] && [ -n "$SLUG" ] && repo=$(os_area_repo "$SLUG" "$name")
    upgrade_branch_check "$area" "areas/${name}" "$repo" upgrade/scripts "areas/${name}"
  done
  if [ "$FOREIGN" -eq 1 ] && [ "$DRY" -eq 0 ]; then
    exit 2
  fi
}

preflight_spills 0
preflight_areas 0

if [ "$DRY" -eq 1 ]; then
  preflight_upgrade_branches
  exit 0
fi

preflight_spills 1
preflight_areas 1
preflight_upgrade_branches

if [ -n "$(git -C "$ROOT" status --porcelain)" ]; then
  os_die 2 "the company folder has uncommitted changes. Commit or stash them, then run upgrade again."
fi
if [ -e "$ROOT/memory/logs/.git" ]; then
  if [ -n "$(git -C "$ROOT/memory/logs" status --porcelain)" ]; then
    os_die 2 "memory/logs has uncommitted changes. Commit them on the logs branch, then run upgrade again."
  fi
fi

if ! git filter-repo -h >/dev/null 2>&1; then
  os_die 3 "git filter-repo is not installed"
fi



if [ "$HOST_ON" -eq 1 ]; then
  case "$SLUG" in
    ""|*'{{'*) os_die 2 "the company slug is not known. Add slug=<slug> to the answers file, then run upgrade again." ;;
  esac
fi
if [ "$TEAM_ON" -eq 1 ]; then
  os_review_command "$UP_HOST" "$UP_ORG" "$UP_HOST_URL"
  if [ "$(os_review_state)" != "key-set" ]; then
    printf '%s\n' "no review key yet: the checks fail until the admin runs the review command above"
  fi
  checks_on_main "$ROOT" "$(os_company_repo "$SLUG")"
  for area in "$ROOT"/areas/*; do
    [ -d "$area" ] || continue
    [ -e "$area/.git" ] || continue
    checks_on_main "$area" "$(os_area_repo "$SLUG" "$(basename "$area")")"
  done
  # Main now has the check tools and review-rules.md. The company upgrade branch starts
  # from it, so its pull request holds the upgrade and not what checks-on-main put on main.
  if [ "$(git -C "$ROOT" symbolic-ref --short -q HEAD || true)" = "main" ]; then
    git -C "$ROOT" merge -q --ff-only refs/remotes/origin/main >/dev/null 2>&1 || true
  fi
fi

# Save logs, drop the worktree, tag the old tip.
if [ "$V0_LOGS" -eq 1 ]; then
  if [ -d "$ROOT/memory/logs" ]; then
    if ! git -C "$ROOT" worktree remove --force "$ROOT/memory/logs"; then
      os_die 3 "could not remove the logs worktree. Upgrade stopped. The logs files are still in place."
    fi
  fi
  if ! git -C "$ROOT" rev-parse --verify "refs/tags/logs-archive-$(os_today)" >/dev/null 2>&1; then
    git -C "$ROOT" tag -a "logs-archive-$(os_today)" logs -m "Kept for 90 days. Delete this tag after 90 days."
  fi
fi

git -C "$ROOT" checkout -q -B upgrade/work main

# Rules merge is its own commit, first in the one upgrade pull request.
rules_plan_company 1
rules_maybe_attrs "$ROOT" "" 1 ""
rules_stage_rules "$ROOT"
if ! git -C "$ROOT" diff --cached --quiet; then
  rules_commit_merge "$ROOT" ""
fi

if [ "$V0_LOGS" -eq 1 ]; then
  tmp=$(mktemp -d)
  git clone --quiet --branch logs --single-branch "$ROOT" "$tmp/logs"
  # memory/logs-archive/, outside memory/logs/: a teammate's old clone has its logs
  # worktree at memory/logs/, which its main ignores. Its first plain git pull writes over
  # any ignored file in the way, so main puts nothing under memory/logs/ (sync push holds
  # logs there until the host's logs branch is deleted).
  git -C "$tmp/logs" filter-repo --to-subdirectory-filter memory/logs-archive --force
  git -C "$ROOT" remote remove logs-prefixed 2>/dev/null || true
  git -C "$ROOT" remote add logs-prefixed "$tmp/logs"
  git -C "$ROOT" fetch --quiet logs-prefixed
  git -C "$ROOT" merge --allow-unrelated-histories --no-commit logs-prefixed/logs
  git -C "$ROOT" remote remove logs-prefixed
  rm -rf "$tmp"
fi

fix_skill_links "$ROOT" 1

if [ -f "$ROOT/.gitignore" ]; then
  grep -v '^/memory/logs/$' "$ROOT/.gitignore" | grep -v 'skills/logs-folder' > "$ROOT/.gitignore.tmp" || true
  mv "$ROOT/.gitignore.tmp" "$ROOT/.gitignore"
fi

OS_VER=""
if [ -n "$ANSWERS" ]; then
  OS_VER=$(os_answer_or os_version "$ANSWERS" "")
  HOST_KIND=$(os_answer_or host "$ANSWERS" "")
  ORG=$(os_answer_or org "$ANSWERS" "")
  ENGINE=$(os_answer_or sync_engine "$ANSWERS" "")
  RUNNER=$(os_answer_or runner "$ANSWERS" "")
fi
[ -n "${OS_VER:-}" ] || OS_VER="v1.0.7.1"
case "$OS_VER" in
  *'{{'*) OS_VER="v1.0.7.1" ;;
esac

os_fm_set "$ROOT/company-profile.md" level "$LEVEL"
if [ -n "$SLUG" ]; then
  os_fm_set "$ROOT/company-profile.md" company_slug "$SLUG"
fi
fill_profile_one_liner
ensure_spill_owners "$ROOT"
if ! os_fm_get "$ROOT/company-profile.md" switches >/dev/null 2>&1; then
  os_fm_set "$ROOT/company-profile.md" switches "[]"
fi
os_fm_set "$ROOT/company-profile.md" os_version "$OS_VER"
if [ -n "${HOST_KIND:-}" ]; then
  os_fm_set "$ROOT/company-profile.md" host "$HOST_KIND"
elif [ -z "$(os_fm_get "$ROOT/company-profile.md" host 2>/dev/null || true)" ]; then
  # No host answer and none in the profile: write it like the template does.
  os_fm_set "$ROOT/company-profile.md" host none
fi
if [ -n "${ANSWERS:-}" ] && val=$(os_answer host_url "$ANSWERS"); then
  os_fm_set "$ROOT/company-profile.md" host_url "$(os_yaml_quote "$val")"
fi
if [ -n "${ORG:-}" ]; then
  os_fm_set "$ROOT/company-profile.md" org "$ORG"
fi
if [ -n "${ENGINE:-}" ]; then
  os_fm_set "$ROOT/company-profile.md" sync_engine "$(os_yaml_quote "$ENGINE")"
fi
if [ -n "${RUNNER:-}" ]; then
  os_fm_set "$ROOT/company-profile.md" runner "$RUNNER"
fi

apply_skills
if [ "$LOGS_FOLDER_SAME" -eq 1 ]; then
  rm -rf "$ROOT/skills/logs-folder"
fi
copy_skill_files
add_root_files

if [ -f "$ROOT/.gitignore" ] && ! grep -qx '/users/' "$ROOT/.gitignore"; then
  printf '\n%s\n' "/users/" >> "$ROOT/.gitignore"
fi
# library/ is the admin's private repo. Never let the company repo take it in.
if [ -f "$ROOT/.gitignore" ] && ! grep -qx '/library/' "$ROOT/.gitignore"; then
  printf '%s\n' "/library/" >> "$ROOT/.gitignore"
fi

refresh_check_tools() {
  local src
  src="$TEMPLATE/.github/scripts/tools"
  [ -d "$src" ] || return 0
  mkdir -p "$ROOT/.github/scripts"
  rm -rf "$ROOT/.github/scripts/tools"
  cp -R "$src" "$ROOT/.github/scripts/tools"
}
refresh_check_tools

# v0 kept area logs on a logs branch too, checked out at memory/logs/.
# Run before the area checkout: drop the worktree and tag the old tip.
area_logs_park() {
  local area=$1 name
  name=$(basename "$area")
  logs_source "$area" "areas/${name}" || return 0
  if [ -e "$area/memory/logs/.git" ]; then
    if ! git -C "$area" worktree remove --force "$area/memory/logs"; then
      os_die 3 "could not remove the logs worktree in areas/${name}. Upgrade stopped. The logs files are still in place."
    fi
  fi
  if ! git -C "$area" rev-parse --verify "refs/tags/logs-archive-$(os_today)" >/dev/null 2>&1; then
    git -C "$area" tag -a "logs-archive-$(os_today)" logs -m "Kept for 90 days. Delete this tag after 90 days."
  fi
}

# Then merge the logs under memory/logs-archive/ with their history, on the area branch.
area_logs_merge() {
  local area=$1 name tmp
  name=$(basename "$area")
  git -C "$area" show-ref --verify --quiet refs/heads/logs || return 0
  if git -C "$area" merge-base --is-ancestor logs HEAD 2>/dev/null; then
    return 0
  fi
  tmp=$(mktemp -d)
  git clone --quiet --branch logs --single-branch "$area" "$tmp/logs"
  git -C "$tmp/logs" filter-repo --to-subdirectory-filter memory/logs-archive --force
  git -C "$area" fetch --quiet "$tmp/logs" "logs:refs/os-upgrade/logs"
  rm -rf "$tmp"
  if git -C "$area" merge-base --is-ancestor refs/os-upgrade/logs HEAD 2>/dev/null; then
    git -C "$area" update-ref -d refs/os-upgrade/logs
    return 0
  fi
  author_env git -C "$area" merge -q --allow-unrelated-histories -m "Upgrade: logs history" refs/os-upgrade/logs
  git -C "$area" update-ref -d refs/os-upgrade/logs
  if [ -f "$area/.gitignore" ]; then
    grep -v '^/memory/logs/$' "$area/.gitignore" | grep -v 'skills/logs-folder' > "$area/.gitignore.tmp" || true
    mv "$area/.gitignore.tmp" "$area/.gitignore"
    git -C "$area" add -- .gitignore
  fi
  printf 'change: logs-history areas/%s\n' "$name"
}

# Area folders are separate repos. /areas/ is gitignored in the company repo.
# Commit the scripts in each area repo and open a pull request. Never git add them here.
# Pull requests that will not merge by themselves. upgrade: ok only when there are none.
HAND=""
pr_merge_path() {
  local repo=$1 number=$2 too_large=${3:-0}
  # B58: the review reads the rules merge now. If it fails on a change the body explains,
  # the admin needs the way past before asking. A pull request too large to read already
  # has its own override line.
  if [ "$TEAM_ON" -eq 1 ] && [ "$too_large" -eq 0 ]; then
    os_override_line "$repo" "$number" "v1 upgrade: the release's rules text, with the company's own lines kept"
  fi
  if [ "$TEAM_ON" -ne 1 ]; then
    # Solo: no protection and no auto-merge. The person merges.
    HAND="${HAND:+${HAND}, }${repo} ${number}"
    return 0
  fi
  if [ "$UP_HOST" = "github" ]; then
    # The admin wrote it and it changes rules files. The admin merges it by hand. A reused
    # pull request may still have auto-merge on from an earlier run, and it would merge by
    # itself (B38). Turn that off.
    # Say "will not merge by itself" only when that is true.
    if os_host_try auto-merge-off "$repo" "$number" >/dev/null 2>&1; then
      will='it will not merge by itself.'
    else
      will='auto-merge may still be on, so it may merge by itself: open it and click "Disable auto-merge" first.'
    fi
    printf 'merge-by-hand: %s %s: %s When lint and the secret scan pass and the model review passes (or the admin overrides it, see the override: line), the admin opens it and merges it. When the admin is the only code owner, a plain merge works. %s\n' \
      "$repo" "$number" "$will" 'If GitHub asks for a review, tick "Merge without waiting for requirements to be met (bypass rules)" and click "Bypass rules and merge".'
    HAND="${HAND:+${HAND}, }${repo} ${number}"
    return 0
  fi
  if ! os_host_try auto-merge "$repo" "$number" >/dev/null; then
    printf 'auto-merge is off on %s: pull request %s stays open until the admin merges it.\n' "$repo" "$number"
    HAND="${HAND:+${HAND}, }${repo} ${number}"
  fi
}

# Push an upgrade branch. Replace the host's copy only when an earlier upgrade run made
# it, and only if it has not moved since this run looked (force-with-lease).
push_upgrade_branch() {
  local dir=$1 where=$2 repo=$3 branch=$4 expect=""
  shift 4
  if ! os_with_git_token git -C "$dir" fetch -q --prune origin; then
    os_die 3 "could not fetch ${repo}"
  fi
  if git -C "$dir" rev-parse -q --verify "refs/remotes/origin/${branch}" >/dev/null; then
    if ! upgrade_made "$dir" "refs/remotes/origin/${branch}"; then
      foreign_branch "$where" "$repo" "$branch" host
      exit 2
    fi
    expect=$(git -C "$dir" rev-parse "refs/remotes/origin/${branch}")
  fi
  if ! os_with_git_token git -C "$dir" push "$@" --force-with-lease="refs/heads/${branch}:${expect}" \
    origin "HEAD:refs/heads/${branch}"; then
    os_die 3 "could not push ${branch} for ${repo}. The host branch changed while the upgrade ran. Run upgrade again."
  fi
  if [ -n "$expect" ]; then
    printf 'replaced: %s %s (an earlier upgrade run made it)\n' "$repo" "$branch"
  fi
}

push_area_scripts() {
  local area name repo branch pr number src rules_src
  src="$TEMPLATE/.github/scripts"
  [ -d "$src" ] || return 0
  [ -d "$ROOT/areas" ] || return 0
  case "${SLUG:-}" in
    ""|*'{{'*) return 0 ;;
  esac
  for area in "$ROOT"/areas/*; do
    [ -d "$area" ] || continue
    name=$(basename "$area")
    repo=$(os_area_repo "$SLUG" "$name")
    if [ ! -e "$area/.git" ]; then
      printf 'pr-plan: %s skipped: not a git repo\n' "$repo" >&2
      continue
    fi
    branch="upgrade/scripts"
    if ! os_with_git_token git -C "$area" fetch origin; then
      os_die 3 "could not fetch ${repo}"
    fi
    area_logs_park "$area"
    git -C "$area" checkout -q -B "$branch" origin/main
    area_logs_merge "$area"
    rules_one_area "$area" 1
    rules_stage_rules "$area"
    if ! git -C "$area" diff --cached --quiet; then
      rules_commit_merge "$area" "areas/$(basename "$area")/"
    fi
    fix_skill_links "$area" 1
    ensure_spill_owners "$area"
    mkdir -p "$area/.github"
    rm -rf "$area/.github/scripts"
    cp -R "$src" "$area/.github/scripts"
    # Add the file only when main lacks it. Never replace the director's copy.
    if ! git -C "$area" cat-file -e "origin/main:review-rules.md" 2>/dev/null; then
      if [ ! -f "$area/review-rules.md" ]; then
        rules_src=""
        if rules_src=$(review_rules_source); then
          cp "$rules_src" "$area/review-rules.md"
        fi
      fi
      if [ -f "$area/review-rules.md" ]; then
        git -C "$area" add -- review-rules.md
      fi
    fi
    git -C "$area" add -- .github/scripts
    if ! git -C "$area" diff --cached --quiet; then
      GIT_AUTHOR_NAME="${OS_GIT_NAME:-Company OS}" \
        GIT_AUTHOR_EMAIL="${OS_GIT_EMAIL:-os@localhost}" \
        GIT_COMMITTER_NAME="${OS_GIT_NAME:-Company OS}" \
        GIT_COMMITTER_EMAIL="${OS_GIT_EMAIL:-os@localhost}" \
        git -C "$area" commit -q -m "Upgrade: check scripts"
    fi
    if git -C "$area" diff --quiet origin/main..HEAD; then
      printf 'pr-plan: %s nothing to commit\n' "$repo"
      continue
    fi
    push_upgrade_branch "$area" "areas/${name}" "$repo" "$branch"
    push_logs_tags "$area" "$repo"
    area_body=$(mktemp)
    rules_pr_body "$area" origin/main "$area_body"
    pr=$(os_host open-pr "$repo" --head "$branch" --base main --title "Upgrade: check scripts" --body-file "$area_body")
    rm -f "$area_body"
    number=$(printf '%s' "$pr" | jq -r '.number // empty')
    if [ -z "$number" ]; then
      os_die 3 "could not open a pull request for ${repo}"
    fi
    printf 'pr: %s %s\n' "$repo" "$number"
    pr_merge_path "$repo" "$number"
  done
}

stage_upgrade() {
  local path
  # B56: the model review reads review-rules.md from main. A v0 company has none.
  # A file the company already has is never replaced.
  if { [ "$LEVEL" = "team" ] || [ "$LEVEL" = "app" ]; } \
    && [ ! -e "$ROOT/review-rules.md" ] && [ -f "$TEMPLATE/review-rules.md" ]; then
    cp "$TEMPLATE/review-rules.md" "$ROOT/review-rules.md"
  fi
  # shellcheck disable=SC2086
  for path in .gitignore company-profile.md AGENTS.md CLAUDE.md company-rules.md review-rules.md .gitattributes $OS_ROOT_FILES; do
    if [ -e "$ROOT/$path" ]; then
      git -C "$ROOT" add -- "$path"
    fi
  done
  if [ -e "$ROOT/.agents" ] || [ -L "$ROOT/.agents/skills" ]; then
    git -C "$ROOT" add -- .agents .claude
  fi
  if [ -d "$ROOT/skills" ]; then
    git -C "$ROOT" add -A -- skills
  fi
  if [ -d "$ROOT/.github/scripts/tools" ]; then
    git -C "$ROOT" add -- .github/scripts/tools
  fi
  if [ -d "$ROOT/memory/logs" ]; then
    git -C "$ROOT" add -f -- memory/logs
  fi
}
stage_upgrade
if git -C "$ROOT" diff --cached --quiet && [ "$V0_LOGS" -eq 0 ]; then
  if ! git -C "$ROOT" log --format='%s' main..HEAD | grep -qx 'Upgrade: rules merge'; then
    os_die 3 "upgrade had nothing to commit"
  fi
fi
if ! git -C "$ROOT" diff --cached --quiet; then
  GIT_AUTHOR_NAME="${OS_GIT_NAME:-Company OS}" \
    GIT_AUTHOR_EMAIL="${OS_GIT_EMAIL:-os@localhost}" \
    GIT_COMMITTER_NAME="${OS_GIT_NAME:-Company OS}" \
    GIT_COMMITTER_EMAIL="${OS_GIT_EMAIL:-os@localhost}" \
    git -C "$ROOT" commit -q -m "Upgrade to v1"
fi
pr_body=$(mktemp)
rules_pr_body "$ROOT" main "$pr_body"
git -C "$ROOT" checkout -q main
git -C "$ROOT" checkout -q -B upgrade/v1 main
GIT_AUTHOR_NAME="${OS_GIT_NAME:-Company OS}" \
  GIT_AUTHOR_EMAIL="${OS_GIT_EMAIL:-os@localhost}" \
  GIT_COMMITTER_NAME="${OS_GIT_NAME:-Company OS}" \
  GIT_COMMITTER_EMAIL="${OS_GIT_EMAIL:-os@localhost}" \
  git -C "$ROOT" merge --no-ff --no-edit upgrade/work -m "Upgrade to v1"
git -C "$ROOT" branch -D upgrade/work >/dev/null

# Every clone needs the snapshot tag: sync pull brings in logs pushed to the old logs
# branch after it (v0logs_catch_up). Not fatal: this computer still has the tag.
push_logs_tags() {
  local dir=$1 repo=$2 tags
  tags=$(git -C "$dir" for-each-ref --format='%(refname)' 'refs/tags/logs-archive-*')
  [ -n "$tags" ] || return 0
  # shellcheck disable=SC2086
  if ! os_with_git_token up_git_quiet -C "$dir" push -q origin $tags; then
    printf 'logs-tag: could not push the logs-archive tag to %s. Logs written to the old logs branch after this run reach main only from this computer: run skills/sync/sync.sh pull --full here after the merge.\n' "$repo"
  fi
}

if [ "$HOST_ON" -eq 1 ]; then
  push_area_scripts
  push_upgrade_branch "$ROOT" "the company folder" "$(os_company_repo "$SLUG")" upgrade/v1 --set-upstream
  push_logs_tags "$ROOT" "$(os_company_repo "$SLUG")"
  pr=$(os_host open-pr "$(os_company_repo "$SLUG")" --head upgrade/v1 --base main --title "Upgrade to v1" --body-file "$pr_body")
  number=$(printf '%s' "$pr" | jq -r '.number // empty')
  if [ -z "$number" ]; then
    os_die 3 "could not open a pull request for $(os_company_repo "$SLUG")"
  fi
  printf 'pr: %s\n' "$number"
  # The model review reads at most 100000 bytes of diff, measured as model-review.sh does
  # (B41). The stock skills make this one bigger. The way through is /override, which
  # still runs lint and the secret scan.
  too_large=0
  if [ "$TEAM_ON" -eq 1 ]; then
    review_base=$(git -C "$ROOT" merge-base refs/remotes/origin/main upgrade/v1 2>/dev/null || true)
    review_size=0
    if [ -n "$review_base" ]; then
      review_size=$(review_size "$ROOT" "${review_base}..upgrade/v1")
    fi
    if [ "$review_size" -gt 100000 ]; then
      too_large=1
      printf 'override: %s %s is too large for the model review (%s bytes, limit 100000). After lint and the secret scan pass, the admin comments on it: /override v1 upgrade: stock skills, too large for the model review\n' \
        "$(os_company_repo "$SLUG")" "$number" "$review_size"
    fi
  fi
  pr_merge_path "$(os_company_repo "$SLUG")" "$number" "$too_large"
elif [ -d "$ROOT/areas" ]; then
  # No host: still merge area rules on upgrade/scripts so the folder gets v1 rules.
  for area in "$ROOT"/areas/*; do
    [ -d "$area" ] || continue
    [ -e "$area/.git" ] || continue
    area_logs_park "$area"
    git -C "$area" checkout -q -B upgrade/scripts
    area_logs_merge "$area"
    rules_one_area "$area" 1
    rules_stage_rules "$area"
    fix_skill_links "$area" 1
    ensure_spill_owners "$area"
    if ! git -C "$area" diff --cached --quiet; then
      rules_commit_merge "$area" "areas/$(basename "$area")/"
    fi
  done
fi
rm -f "$pr_body"

# The admin's last step for the old logs branch (B61): one command per repo whose host
# has it. With a host, host.sh drop-logs lifts the v0 rule and deletes the branch.
logs_drop_commands() {
  local d out=""
  for d in $LOGS_DIRS; do
    if [ "$HOST_ON" -eq 1 ] && [ "$d" = "company" ]; then
      out="${out:+${out}; }skills/_host/host.sh drop-logs $(os_company_repo "$SLUG")"
    elif [ "$HOST_ON" -eq 1 ]; then
      out="${out:+${out}; }skills/_host/host.sh drop-logs $(os_area_repo "$SLUG" "$d")"
    elif [ "$d" = "company" ]; then
      out="${out:+${out}; }git push origin --delete logs (in the company folder)"
    else
      out="${out:+${out}; }git -C areas/${d} push origin --delete logs"
    fi
  done
  printf '%s\n' "${out:-git push origin --delete logs}"
}

if [ "$TEAM_LOGS" -eq 1 ]; then
  printf '%s\n' "teammates: in an old (v0) copy of this folder, do not run git pull. It can write over logs there. Each teammate does this instead:"
  printf '%s\n' 'teammates: 1. In the old folder, save the logs, before renaming it: git -C memory/logs add -A, git -C memory/logs commit -m "Logs: before v1", git -C memory/logs pull --rebase, git -C memory/logs push. Do the same in each areas/<name>/memory/logs. After a rename git cannot open memory/logs (its link names the old path): if the folder is already renamed, skip this step: join copies each log into the new folder.'
  printf '%s\n' "teammates: 2. After the upgrade pull requests merge and the admin runs add-teammate Part A again: rename the old folder, then join as a new teammate (add-teammate Part B; on Windows join.sh runs in Git Bash). The old logs are in memory/logs-archive/. Logs pushed after this run come in by the next full sync pull."
  printf '%s\n' "teammates: 3. Before deleting the old folder, keep its work: join.sh brings each file, commit and log in it that the host does not have into the new folder (old-folder: lines). It copies new files and logs, and sets each changed file aside, so the agent re-applies the change to the host's current text (skills/sync/sync.sh re-apply list). Never copy a whole file over: that undoes newer lines on main. join never brings a stash: redo each stash it lists here (git -C <old> stash show -p). When each stash is redone, the agent has re-applied the changes and sync has sent them, delete the old folder. A teammate who already has the v1 sync skill runs skills/sync/sync.sh pull in place of steps 1 to 3. Full steps: skills/upgrade/SKILL.md section 11."
  printf '%s\n' "admin: until the old logs branch is gone, sync push keeps logs in each folder (held), so a plain pull on an old copy can write over nothing. v0 protected that branch (no deletion), so a plain git push --delete fails. When every teammate has moved, delete it with: $(logs_drop_commands)"
fi

# B52: the folder stays on its upgrade branch until the pull request merges. Sync's pull
# moves it back to main once the branch is on the host's main.
if [ "$HOST_ON" -eq 1 ]; then
  printf '%s\n' "admin: this folder stays on upgrade/v1 (each area on upgrade/scripts) until its pull request merges. When every upgrade pull request has merged, run skills/sync/sync.sh pull in this folder: it puts the folder and each area back on main. Then run add-teammate Part A again (skills/upgrade/SKILL.md section 11)."
fi

if [ -n "$HAND" ]; then
  if [ "$TEAM_ON" -eq 1 ] && [ "$UP_HOST" = "github" ]; then
    printf '%s\n' 'admin, on GitHub: wait until the checks pass (when the model review fails one, see its override: line). Open each pull request and merge it. When you are the only code owner, a plain merge works. If GitHub asks for a review, tick "Merge without waiting for requirements to be met (bypass rules)" and click "Bypass rules and merge".'
  fi
  printf 'upgrade: open pull requests: %s. Merge each one when its checks pass.\n' "$HAND"
else
  printf '%s\n' "upgrade: ok"
fi
