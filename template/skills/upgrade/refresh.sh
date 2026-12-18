#!/bin/bash
# upgrade.sh --refresh: bring a v1 company's stock skills and checks to this template.
# Sourced by upgrade.sh. Bash 3.2.
#
# A stock file is one the template ships under skills/ or .github/. The company's copy is
# replaced only when it is exactly a stock text of some release (stock-hashes.txt: git
# blob id and path of every such file the template ever had). A copy the company changed
# is kept and listed for the admin. Company skills of its own are never in the list, so
# they are never touched. One rules pull request per repo, from main: the company repo
# gets skills/ and .github/, each area repo gets .github/.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  printf '%s\n' "Source this file from upgrade.sh." >&2
  exit 1
fi
# shellcheck disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/rename.sh"

# The company name for a root file the template ships (B81): the answers file, then the
# profile's first heading, else "Company".
up_company_name() {
  local name=""
  if [ -n "${ANSWERS:-}" ] && [ -f "$ANSWERS" ]; then
    name=$(os_answer_or company_name "$ANSWERS" "")
  fi
  [ -n "$name" ] || name=$(os_company_name "$ROOT/company-profile.md")
  case "$name" in
    ""|*'{{'*) name="Company" ;;
  esac
  printf '%s' "$name"
}

# Stock paths for one repo kind, from the template folder, one per line.
refresh_stock_paths() {
  local kind=$1
  (
    cd "$TEMPLATE" || exit 1
    if [ "$kind" = "root" ]; then
      find skills .github -type f
    else
      find .github -type f
    fi
  ) | grep -v '/\.DS_Store$' | LC_ALL=C sort
}

# Paths in the repo's main that a refresh may remove: the same folders as above.
# -z: a company skill named with an accent is never quoted.
refresh_repo_paths() {
  local dir=$1 kind=$2 path
  if [ "$kind" = "root" ]; then
    set -- skills .github
  else
    set -- .github
  fi
  while IFS= read -r -d '' path; do
    printf '%s\n' "$path"
  done < <(git -C "$dir" ls-tree -r -z --name-only "$REFRESH_BASE" -- "$@")
}

refresh_known() {
  grep -Fxq -- "$1 $2" "$REFRESH_HASHES"
}

# A file checks-on-main replaces in this run (REFRESH_TOOLS_ON_MAIN=1): one in
# .github/scripts, or the checks workflow. Those are the checks, not company content.
refresh_check_tool() {
  [ "${REFRESH_TOOLS_ON_MAIN:-0}" -eq 1 ] || return 1
  case "$1" in
    .github/scripts/*|.github/workflows/checks.yml) return 0 ;;
  esac
  return 1
}

# Before checks-on-main: name each check tool on main the company changed or added. The
# run replaces or removes it, so the run says so and never calls it kept.
refresh_check_tool_lines() {
  local dir=$1 label=$2 path old new
  while IFS= read -r -d '' path; do
    refresh_check_tool "$path" || continue
    old=$(git -C "$dir" rev-parse -q --verify "${REFRESH_BASE}:${path}" 2>/dev/null || true)
    refresh_known "$old" "$path" && continue
    case "$path" in
      .github/scripts/stock-current.txt|.github/scripts/stock-hashes.txt) continue ;;
    esac
    if [ -f "$TEMPLATE/$path" ]; then
      new=$(git hash-object -- "$TEMPLATE/$path")
      [ "$old" != "$new" ] || continue
      printf 'replace (check tool): %s %s (changed by the company; checks-on-main puts this release'"'"'s copy on main, because the checks run from main)\n' "$label" "$path"
    else
      printf 'remove (check tool): %s %s (not in this release; checks-on-main replaces all of .github/scripts on main)\n' "$label" "$path"
    fi
  done < <(git -C "$dir" ls-tree -r -z --name-only "$REFRESH_BASE" -- .github/scripts .github/workflows/checks.yml)
}

# Sort one repo's stock files into add, replace, remove and kept (changed by the company).
# Writes four lists in $3.
refresh_plan() {
  local dir=$1 kind=$2 out=$3 path new old
  : > "$out/add"
  : > "$out/replace"
  : > "$out/remove"
  : > "$out/kept"
  refresh_stock_paths "$kind" > "$out/stock"
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    # The check tools go on main by checks-on-main, not by this pull request.
    refresh_check_tool "$path" && continue
    new=$(git hash-object -- "$TEMPLATE/$path")
    old=$(git -C "$dir" rev-parse -q --verify "${REFRESH_BASE}:${path}" 2>/dev/null || true)
    if [ "$old" = "$new" ]; then
      continue
    fi
    case "$path" in
      .github/scripts/stock-current.txt|.github/scripts/stock-hashes.txt)
        # Generated lists, never "changed by the company" (round 6). A team's go on main
        # with the check tools (checks-on-main, which keeps main's older entries); a solo
        # folder takes this release's.
        if [ "${REFRESH_TEAM:-0}" -ne 1 ]; then
          if [ -n "$old" ]; then
            printf '%s\n' "$path" >> "$out/replace"
          else
            printf '%s\n' "$path" >> "$out/add"
          fi
        fi
        continue
        ;;
    esac
    if [ -z "$old" ]; then
      printf '%s\n' "$path" >> "$out/add"
    elif refresh_known "$old" "$path"; then
      printf '%s\n' "$path" >> "$out/replace"
    else
      printf '%s\n' "$path" >> "$out/kept"
    fi
  done < "$out/stock"
  # B81: a company-root file this template ships and main lacks is new. One that is there
  # is the company's, edited or not: never replaced, never listed as kept.
  if [ "$kind" = "root" ]; then
    for path in $OS_ROOT_FILES; do
      [ -f "$TEMPLATE/$path" ] || continue
      if ! git -C "$dir" cat-file -e "${REFRESH_BASE}:${path}" 2>/dev/null; then
        printf '%s\n' "$path" >> "$out/add"
      fi
    done
  fi
  # A stock file this release dropped, still exactly as shipped: it goes too.
  refresh_repo_paths "$dir" "$kind" | while IFS= read -r path; do
    [ -n "$path" ] || continue
    grep -Fxq -- "$path" "$out/stock" && continue
    refresh_check_tool "$path" && continue
    old=$(git -C "$dir" rev-parse -q --verify "${REFRESH_BASE}:${path}" 2>/dev/null || true)
    if [ -n "$old" ] && refresh_known "$old" "$path"; then
      printf '%s\n' "$path" >> "$out/remove"
    fi
  done
}

# Write the plan into a work folder: copy each new text with its mode, remove the dropped.
refresh_apply() {
  local wt=$1 plan=$2 path
  cat "$plan/add" "$plan/replace" | while IFS= read -r path; do
    [ -n "$path" ] || continue
    case " $OS_ROOT_FILES " in
      *" $path "*)
        os_fill_root_file "$TEMPLATE/$path" "$wt/$path" "$REFRESH_NAME"
        continue
        ;;
    esac
    mkdir -p "$wt/$(dirname "$path")"
    cp "$TEMPLATE/$path" "$wt/$path"
    if [ -x "$TEMPLATE/$path" ]; then
      chmod 755 "$wt/$path"
    else
      chmod 644 "$wt/$path"
    fi
  done
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    git -C "$wt" rm -q -- "$path"
  done < "$plan/remove"
}

refresh_paths_args() {
  cat "$1/add" "$1/replace" "$1/remove"
  rename_paths "$1"
}

# Why a fetch failed, in one plain line (B59). Only a network error is "could not reach".
refresh_fetch_fail() {
  local label=$1 err=$2 first
  first=$({ grep -m 1 -E '^(fatal|error):' "$err" || head -n 1 "$err"; } | sed 's#://[^/@]*@#://#g')
  if grep -qiE 'could not resolve host|failed to connect|couldn.t connect|connection (timed out|refused)|network is unreachable|operation timed out' "$err"; then
    printf 'refresh: could not reach the host for %s. Nothing was changed there.\n' "$label"
  elif grep -qiE 'authentication failed|permission denied|could not read username|returned error: 40[13]|repository not found|not found' "$err"; then
    printf 'refresh: the host refused the sign-in or the repo for %s (git: %s). Nothing was changed there.\n' "$label" "$first"
  else
    printf 'refresh: the host answered, but the fetch for %s failed (git: %s). Nothing was changed there.\n' "$label" "$first"
  fi
}

refresh_one() {
  local dir=$1 kind=$2 label=$3 plan n kept wt name branch pr number path size err
  plan=$(mktemp -d)
  REFRESH_BASE=main
  if [ "$HOST_ON" -eq 1 ]; then
    # --prune: a branch the host deleted (an old sync/<me> beside sync/<me>/<seat>) would
    # otherwise stop the fetch (B59).
    err=$(mktemp)
    if ! os_with_git_token up_git_err "$err" -C "$dir" fetch -q --prune origin; then
      refresh_fetch_fail "$label" "$err"
      rm -f "$err"
      REFRESH_FAILED=1
      rm -rf "$plan"
      return 0
    fi
    rm -f "$err"
    REFRESH_BASE=origin/main
    # The old v0 logs branch still on the host (round 6): the admin line names drop-logs.
    if git -C "$dir" rev-parse -q --verify refs/remotes/origin/logs >/dev/null 2>&1; then
      REFRESH_LOGS="${REFRESH_LOGS:+${REFRESH_LOGS}; }skills/_host/host.sh drop-logs $(basename "$(git -C "$dir" remote get-url origin)" .git)"
    fi
  fi
  # Team: the checks job runs main's tools, so this release's tools and stock list go on
  # main first, by the upgrade's own path (protection lifted for that one push, then back
  # on). The pull request is then judged by them, and only skills/ is left in it.
  REFRESH_TOOLS_ON_MAIN=0
  if [ "$REFRESH_TEAM" -eq 1 ] && [ "${PR_ONLY:-0}" -eq 1 ]; then
    # --pr-only: steps 1 and 2 are their own pull requests. Step 3 (below) once both merged.
    if refresh_pr_only_step "$dir" "$label"; then
      rm -rf "$plan"
      return 0
    fi
  elif [ "$REFRESH_TEAM" -eq 1 ]; then
    if checks_replace_tools "$dir" "$REFRESH_BASE"; then
      REFRESH_TOOLS_ON_MAIN=1
      refresh_check_tool_lines "$dir" "$label"
    fi
    if [ "$DRY" -eq 1 ]; then
      printf 'change: checks-on-main %s\n' "$label"
      automerge_would_pause "$(basename "$(git -C "$dir" remote get-url origin)" .git)"
    else
      checks_on_main "$dir" "$(basename "$(git -C "$dir" remote get-url origin)" .git)"
    fi
  fi
  refresh_plan "$dir" "$kind" "$plan"
  # v1.0.8: bots becomes automations (rename.sh). A repo with both folders stops here.
  if ! rename_plan "$dir" "$kind" "$plan"; then
    printf 'refresh: stopped in %s: it has both bots/ and automations/. Move each bots/<name>/ into automations/<name>/ by hand (BOT.md becomes AUTOMATION.md), then run again. Nothing was changed there.\n' "$label"
    REFRESH_FAILED=1
    rm -rf "$plan"
    return 0
  fi
  rename_report "$dir" "$label" "$plan"
  REFRESH_RENAMED=0
  [ "$(rename_count "$plan")" -eq 0 ] || REFRESH_RENAMED=1
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    printf 'kept: %s %s (changed by the company; compare it with the template by hand)\n' "$label" "$path"
  done < "$plan/kept"
  n=$(refresh_paths_args "$plan" | grep -c . || true)
  kept=$(grep -c . "$plan/kept" || true)
  if [ "$n" -eq 0 ]; then
    printf 'refresh: %s is current (%s kept)\n' "$label" "$kept"
    rm -rf "$plan"
    return 0
  fi
  printf 'refresh: %s: %s new, %s replaced, %s removed, %s kept\n' "$label" \
    "$(grep -c . "$plan/add" || true)" "$(grep -c . "$plan/replace" || true)" \
    "$(grep -c . "$plan/remove" || true)" "$kept"
  if [ "$DRY" -eq 1 ]; then
    rm -rf "$plan"
    return 0
  fi
  if [ "$HOST_ON" -eq 0 ]; then
    # Solo: commit on main, as everything at solo is. Only these paths.
    while IFS= read -r path; do
      [ -n "$path" ] || continue
      if [ -n "$(git -C "$dir" status --porcelain -- "$path")" ]; then
        printf 'refresh: stopped in %s: %s has a change not committed. Commit or undo it, then run again.\n' "$label" "$path"
        REFRESH_FAILED=1
        rm -rf "$plan"
        return 0
      fi
    done < <(refresh_paths_args "$plan"; rename_dirty_paths "$plan")
    refresh_apply "$dir" "$plan"
    rename_apply "$dir" "$plan"
    # shellcheck disable=SC2046
    os_git_commit "$dir" "Upgrade: refresh stock skills and checks (${REFRESH_RELEASE})" $(refresh_paths_args "$plan") >/dev/null
    printf 'committed: %s\n' "$label"
    rm -rf "$plan"
    return 0
  fi
  name=$(basename "$(git -C "$dir" remote get-url origin)" .git)
  branch="rules/${REFRESH_ME}/refresh-${REFRESH_RELEASE}"
  wt=$(os_branch_start "$dir") || { REFRESH_FAILED=1; rm -rf "$plan"; return 0; }
  refresh_apply "$wt" "$plan"
  rename_apply "$wt" "$plan"
  # shellcheck disable=SC2046
  os_git_commit "$wt" "Upgrade: refresh stock skills and checks (${REFRESH_RELEASE})" $(refresh_paths_args "$plan") >/dev/null
  os_branch_push "$dir" "$wt" "$branch"
  refresh_body > "$plan/body"
  pr=$(os_host_try open-pr "$name" --head "$branch" --base main \
    --title "Refresh stock skills and checks (${REFRESH_RELEASE})" --body-file "$plan/body" || true)
  number=$(printf '%s' "$pr" | jq -r '.number // empty')
  if [ -z "$number" ]; then
    printf 'refresh: could not open a pull request for %s (branch %s is on the host). Run again.\n' "$name" "$branch"
    REFRESH_FAILED=1
    rm -rf "$plan"
    return 0
  fi
  printf 'opened: %s %s\n' "$name" "$number"
  refresh_close_older "$name" "$number" "$branch"
  if [ "$REFRESH_TEAM" -eq 1 ] && [ "${PR_ONLY:-0}" -eq 1 ]; then
    refresh_pr_only_lines "$dir" "$name" "$number" "$branch" ""
    rm -rf "$plan"
    return 0
  fi
  if [ "$REFRESH_TEAM" -eq 1 ]; then
    size=$(review_size "$dir" "$(git -C "$dir" merge-base origin/main "origin/${branch}")..origin/${branch}")
    if [ "$size" -gt 100000 ]; then
      printf 'override: %s %s is too large for the model review (%s bytes, limit 100000). After lint and the secret scan pass, the admin comments on it: /override refresh: stock skills, too large for the model review\n' \
        "$name" "$number" "$size"
    else
      os_override_line "$name" "$number" "refresh: the release's stock skills and checks"
    fi
  fi
  os_auto_merge_line "$name" "$number"
  rm -rf "$plan"
}

# --pr-only (#102). Some companies take every change by pull request: no lifted protection,
# no push to main. The checks judge a pull request with main's tools, so a refresh goes in
# three pull requests, one per run, each one judged by what the one before put on main:
#   1. stock lists: only .github/scripts/stock-current.txt and stock-hashes.txt (main's
#      older entries kept), when main has older check tools and another list. With them on
#      main, the model review leaves out every file that is exactly this release's stock
#      text, the new check tools too.
#   2. check tools: what checks-on-main would push (this release's .github/scripts and
#      checks.yml, the stock list union, review-rules.md if main has none), as a pull request.
#   3. stock skills: the usual refresh pull request, judged by this release's checks.
# Exit 0 when this run opened (or, dry, would open) step 1 or 2 for the repo, or stopped
# there; exit 1 when main already has this release's tools and lists: go on with step 3.
refresh_pr_only_step() {
  local dir=$1 label=$2 name step branch title wt number main_cur new_cur body
  name=$(basename "$(git -C "$dir" remote get-url origin)" .git)
  new_cur=$(git hash-object -- "$TEMPLATE/.github/scripts/stock-current.txt")
  main_cur=$(git -C "$dir" rev-parse -q --verify "${REFRESH_BASE}:.github/scripts/stock-current.txt" 2>/dev/null || true)
  if checks_main_has_tools "$dir" "$REFRESH_BASE" && checks_replace_tools "$dir" "$REFRESH_BASE" \
    && [ "$main_cur" != "$new_cur" ]; then
    step=1
  else
    CHECKS_TMP=$(mktemp -d)
    checks_build "$dir" "$name"
    if [ "$CHECKS_PUSH" -eq 0 ]; then
      checks_done "$dir"
      rm -rf "$CHECKS_TMP"
      CHECKS_TMP=""
      return 1
    fi
    step=2
  fi
  if [ "$step" -eq 1 ]; then
    title="Refresh step 1 of 3: stock lists (${REFRESH_RELEASE})"
    branch="rules/${REFRESH_ME}/refresh-${REFRESH_RELEASE}-list"
  else
    title="Refresh step 2 of 3: check tools (${REFRESH_RELEASE})"
    branch="rules/${REFRESH_ME}/refresh-${REFRESH_RELEASE}-checks"
  fi
  if [ "$DRY" -eq 1 ]; then
    printf 'change: pr-only step %s %s (%s)\n' "$step" "$label" "$title"
    if [ "$step" -eq 2 ]; then
      checks_done "$dir"
      rm -rf "$CHECKS_TMP"
      CHECKS_TMP=""
    fi
    return 0
  fi
  if [ "$step" -eq 1 ]; then
    wt=$(os_branch_start "$dir") || { REFRESH_FAILED=1; return 0; }
    cp "$TEMPLATE/.github/scripts/stock-current.txt" "$wt/.github/scripts/stock-current.txt"
    # The stock list only grows: main's older entries stay (as checks-on-main does).
    body=$(mktemp)
    cp "$wt/.github/scripts/stock-hashes.txt" "$body" 2>/dev/null || : > "$body"
    stock_union "$TEMPLATE/.github/scripts/stock-hashes.txt" "$body" "$wt/.github/scripts/stock-hashes.txt"
    rm -f "$body"
    os_git_commit "$wt" "Upgrade: refresh step 1, the stock lists (${REFRESH_RELEASE})" \
      .github/scripts/stock-current.txt .github/scripts/stock-hashes.txt >/dev/null
  else
    wt="$CHECKS_TMP/main"
    git -C "$wt" commit -q --amend -m "Upgrade: refresh step 2, the check tools (${REFRESH_RELEASE})"
  fi
  os_branch_push "$dir" "$wt" "$branch"
  CHECKS_TMP=""
  body=$(mktemp)
  refresh_pr_only_body "$step" > "$body"
  number=$(os_host_try open-pr "$name" --head "$branch" --base main --title "$title" \
    --body-file "$body" 2>/dev/null | jq -r '.number // empty' || true)
  rm -f "$body"
  if [ -z "$number" ]; then
    printf 'refresh: could not open a pull request for %s (branch %s is on the host). Run again.\n' "$name" "$branch"
    REFRESH_FAILED=1
    return 0
  fi
  printf 'opened: %s %s (step %s of 3)\n' "$name" "$number" "$step"
  refresh_pr_only_lines "$dir" "$name" "$number" "$branch" "$step"
  return 0
}

# After a --pr-only pull request: its size for the model review, no auto-merge, the next step.
refresh_pr_only_lines() {
  local dir=$1 name=$2 number=$3 branch=$4 step=$5 size
  size=$(review_size "$dir" "$(git -C "$dir" merge-base origin/main "origin/${branch}")..origin/${branch}")
  if [ "$size" -gt 100000 ]; then
    printf 'too large: %s %s is %s bytes for the model review (limit 100000). --pr-only never overrides: split it, or ask the owner.\n' \
      "$name" "$number" "$size"
  fi
  printf 'auto-merge: off (--pr-only). A code owner reviews and merges %s %s.\n' "$name" "$number"
  if [ -n "$step" ]; then
    printf 'next: when %s %s merges, run upgrade.sh --refresh --pr-only again.\n' "$name" "$number"
  fi
}

refresh_pr_only_body() {
  case "$1" in
    1)
      printf 'Refresh step 1 of 3 to template release %s, by pull request only: this changes only the stock lists in .github/scripts: stock-current.txt (this release'"'"'s stock file texts) and stock-hashes.txt (every release'"'"'s; it only grows). The checks read stock-current.txt from main to leave exactly-stock files out of the model review, so the next steps (the check tools, then the stock skills) are judged by their real changes only. No check behaviour changes.\n' "$REFRESH_RELEASE"
      ;;
    2)
      printf 'Refresh step 2 of 3 to template release %s, by pull request only: this release'"'"'s check tools (.github/scripts and .github/workflows/checks.yml) and the stock list (it only grows), as checks-on-main would put them on main. Files exactly as this release ships them are left out of the model review. Step 3, the stock skills, is then judged by these checks.\n' "$REFRESH_RELEASE"
      ;;
  esac
}

# This person's refresh pull request for an older release, still open, is replaced by the
# new one: close it, with a comment that names the new one. Another person's is left.
refresh_close_older() {
  local name=$1 number=$2 branch=$3 prs n head rel body prefix
  prefix=${branch%refresh-*}refresh-
  prs=$(os_host_try open-prs "$name" 2>/dev/null) || return 0
  printf '%s' "$prs" | jq -r '(.prs // [])[] | "\(.number) \(.head)"' | while read -r n head; do
    case "$head" in
      "$prefix"*) ;;
      *) continue ;;
    esac
    [ "$head" != "$branch" ] && [ "$n" != "$number" ] || continue
    rel=${head#"$prefix"}
    case "$rel" in
      ''|*[!0-9]*) continue ;;
    esac
    [ "$rel" -lt "$REFRESH_RELEASE" ] || continue
    body=$(mktemp)
    printf 'Replaced by #%s (release %s). Closed by upgrade.sh --refresh.\n' "$number" "$REFRESH_RELEASE" > "$body"
    os_host_try pr-comment "$name" "$n" --body-file "$body" >/dev/null 2>&1 || true
    rm -f "$body"
    if os_host_try close-pr "$name" "$n" >/dev/null 2>&1; then
      printf 'closed: %s %s (refresh for release %s; replaced by %s)\n' "$name" "$n" "$rel" "$number"
    else
      printf 'could not close %s %s (an older refresh): close it by hand\n' "$name" "$n"
    fi
  done
}

# The body says what changed, in one line, for the review.
refresh_body() {
  printf 'Refresh of the stock skills and checks to template release %s. Only files that were exactly as shipped are replaced; files the company changed are kept.\n' "$REFRESH_RELEASE"
  if [ "${REFRESH_RENAMED:-0}" -eq 1 ]; then
    printf '\nRename (v1.0.8): a company bot is now called an automation. bots/<name>/BOT.md moves to automations/<name>/AUTOMATION.md with its files, and its keys type: bot, bot: and bot_user: become type: automation, automation: and host_user:. The switch bots becomes automations. The stock CODEOWNERS line and the stock path name in AGENTS.md, CLAUDE.md and review-rules.md name the new path. The same owners and the same rules apply. No rule changes its meaning. A person'"'"'s own bots in their workspace are not touched.\n'
  fi
}

upgrade_refresh() {
  local area cfg
  REFRESH_HASHES="$TEMPLATE/.github/scripts/stock-hashes.txt"
  [ -f "$REFRESH_HASHES" ] || os_die 1 "this template has no .github/scripts/stock-hashes.txt: use a newer os-foundation"
  REFRESH_RELEASE=$(tr -d '[:space:]' < "$TEMPLATE/.github/scripts/tools-release" 2>/dev/null || true)
  [ -n "$REFRESH_RELEASE" ] || os_die 1 "this template has no .github/scripts/tools-release"
  cfg=$(os_config_dir "$SLUG")
  REFRESH_ME=$(tr -d '[:space:]' < "$cfg/me" 2>/dev/null || true)
  [ -n "$REFRESH_ME" ] || REFRESH_ME=$(os_admin_slug_from_pages "$ROOT" || true)
  case "$REFRESH_ME" in
    ''|*[!a-z0-9-]*) os_die 2 "refresh: who runs this? Write your slug in ${cfg}/me" ;;
  esac
  REFRESH_TEAM=0
  if [ "$HOST_ON" -eq 1 ]; then
    case "$(os_fm_get "$ROOT/company-profile.md" level 2>/dev/null || true)" in
      team|app) REFRESH_TEAM=1 ;;
    esac
  fi
  REFRESH_FAILED=0
  REFRESH_RENAMED=0
  REFRESH_LOGS=""
  REFRESH_NAME=$(up_company_name)
  refresh_one "$ROOT" root "the company folder"
  for area in "$ROOT"/areas/*; do
    [ -e "$area/.git" ] || continue
    refresh_one "$area" area "areas/$(basename "$area")"
  done
  if [ -n "$REFRESH_LOGS" ] && [ "$REFRESH_TEAM" -eq 1 ]; then
    printf 'admin: the old v0 logs branch is still on the host, so sync push keeps new logs in each folder (held). v0 protected it (no deletion), so a plain git push --delete fails. When every teammate has moved off their v0 folder (skills/upgrade/SKILL.md section 11), delete it with: %s\n' "$REFRESH_LOGS"
  fi
  if [ "$REFRESH_FAILED" -ne 0 ]; then
    return 3
  fi
  if [ "$DRY" -eq 1 ]; then
    printf '%s\n' "refresh: dry run, nothing changed"
  else
    printf '%s\n' "refresh: ok. Teammates get the new files with their next pull, once each pull request merges."
  fi
}
