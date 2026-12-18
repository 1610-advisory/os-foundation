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
  local dir=$1 label=$2 path old new put="checks-on-main puts" whole="checks-on-main replaces"
  if [ "${PR_ONLY:-0}" -eq 1 ]; then
    put="the check-tools pull request puts"
    whole="the check-tools pull request replaces"
  fi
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
      printf 'replace (check tool): %s %s (changed by the company; %s this release'"'"'s copy on main, because the checks run from main)\n' "$label" "$path" "$put"
    else
      printf 'remove (check tool): %s %s (not in this release; %s all of .github/scripts on main)\n' "$label" "$path" "$whole"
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
# no push to main, no auto-merge, no /override. The checks judge a pull request with main's
# tools, so a refresh goes in steps, one pull request per run:
#   check tools: what checks-on-main would push (this release's .github/scripts and
#     checks.yml, the stock lists, review-rules.md and the owners for a main with none), in
#     parts the model review on main reads in full, each under its limit. A stock list is
#     never what lets a check tool go unread: main's review leaves out only files exactly as
#     main's own list says, and stock-current.txt goes in the last part, so no part is judged
#     by a list an earlier part of this refresh put on main. From this release on,
#     review-diff.sh never leaves out a file under .github/.
#   stock skills: the usual refresh pull request, judged by this release's checks.
# Exit 0 when this run opened (or, dry, would open) a check-tools part for the repo, or
# stopped there; exit 1 when main already has this release's tools: go on with the skills.
# The most diff bytes in one part, under the review's 100000 with room for its header line.
# OS_REFRESH_PART_LIMIT may only lower it (the tests use a small one).
REFRESH_PART_LIMIT=95000
case "${OS_REFRESH_PART_LIMIT:-}" in
  ''|*[!0-9]*) ;;
  *) [ "${#OS_REFRESH_PART_LIMIT}" -gt 5 ] || [ "$OS_REFRESH_PART_LIMIT" -ge "$REFRESH_PART_LIMIT" ] \
    || [ "$OS_REFRESH_PART_LIMIT" -lt 1000 ] || REFRESH_PART_LIMIT=$OS_REFRESH_PART_LIMIT ;;
esac
refresh_pr_only_step() {
  local dir=$1 label=$2 name head paths part branch title wt number body path size total parts unit chunks k
  local big="" hashes=0 checks=1
  name=$(basename "$(git -C "$dir" remote get-url origin)" .git)
  checks_main_has_tools "$dir" "$REFRESH_BASE" || checks=0
  if checks_replace_tools "$dir" "$REFRESH_BASE"; then
    # Name each check tool on main the company changed or added: a part replaces it.
    REFRESH_TOOLS_ON_MAIN=1
    refresh_check_tool_lines "$dir" "$label"
    REFRESH_TOOLS_ON_MAIN=0
  fi
  CHECKS_TMP=$(mktemp -d)
  # Globals: never a value left from the repo before.
  CHECKS_PUSH=1
  CHECKS_BASE=""
  checks_build "$dir" "$name"
  if [ "$CHECKS_PUSH" -eq 0 ]; then
    refresh_pr_only_done "$dir"
    return 1
  fi
  head=$(git -C "$CHECKS_TMP/main" rev-parse -q --verify HEAD 2>/dev/null || true)
  if [ -z "$head" ] || [ "$head" = "${CHECKS_BASE:-}" ]; then
    printf 'refresh: stopped in %s: could not build the check tools. Nothing was pushed.\n' "$label"
    REFRESH_FAILED=1
    refresh_pr_only_done "$dir"
    return 0
  fi
  paths=$(mktemp)
  part=$(mktemp)
  # Every path the tools change, then pack them into parts. review-diff.sh goes first: from
  # then on main's review never leaves out a check file. tools-release and stock-current.txt
  # go last: once tools-release is on main, main counts as this release (the rest of the
  # tools would not come), and the list must judge no part of the tools.
  if ! git -C "$dir" diff --quiet "$CHECKS_BASE" "$head" -- .github/scripts/review-diff.sh; then
    printf '%s\n' .github/scripts/review-diff.sh >> "$paths"
  fi
  git -C "$dir" -c core.quotepath=false diff --name-only --no-renames "$CHECKS_BASE" "$head" \
    | grep -vxF -e .github/scripts/review-diff.sh -e .github/scripts/tools-release \
      -e .github/scripts/stock-current.txt >> "$paths" || true
  for path in .github/scripts/tools-release .github/scripts/stock-current.txt; do
    if ! git -C "$dir" diff --quiet "$CHECKS_BASE" "$head" -- "$path"; then
      printf '%s\n' "$path" >> "$paths"
    fi
  done
  total=0
  parts=1
  chunks=$(mktemp -d)
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    if [ "$path" = .github/scripts/stock-hashes.txt ]; then
      # The history list only grows, and no check reads it: it goes in pieces of lines.
      if ! refresh_hashes_chunks "$dir" "$CHECKS_BASE" "$head" "$chunks"; then
        big="$path unreadable"
        break
      fi
      set --
      k=1
      while [ -f "$chunks/size.$k" ]; do
        set -- "$@" "$chunks/size.$k"
        k=$((k + 1))
      done
    else
      if ! git -C "$dir" diff --no-color --no-renames "$CHECKS_BASE" "$head" -- "$path" > "$chunks/diff"; then
        big="$path unreadable"
        break
      fi
      wc -c < "$chunks/diff" | tr -d ' ' > "$chunks/one"
      set -- "$chunks/one"
    fi
    for unit in "$@"; do
      [ -f "$unit" ] || continue
      size=$(cat "$unit")
      if [ "$size" -gt "$REFRESH_PART_LIMIT" ]; then
        big="$path $size"
        break 2
      fi
      if [ $((total + size)) -gt "$REFRESH_PART_LIMIT" ]; then
        parts=$((parts + 1))
        total=0
      fi
      total=$((total + size))
      if [ "$parts" -eq 1 ]; then
        case "${unit##*/}" in
          size.*)
            cat "$chunks/lines.${unit##*.}" >> "$chunks/take"
            hashes=1
            ;;
          *) printf '%s\n' "$path" >> "$part" ;;
        esac
      fi
    done
  done < "$paths"
  # Part 1 takes some or all of the new history lines (or only a new header): the list on
  # main plus those.
  if [ "$hashes" -eq 1 ]; then
    touch "$chunks/take"
    printf '%s\n' .github/scripts/stock-hashes.txt >> "$part"
  fi
  if [ "${big##* }" = unreadable ]; then
    printf 'refresh: stopped in %s: could not read the change to %s. Nothing was pushed.\n' "$label" "${big% *}"
    REFRESH_FAILED=1
    rm -rf "$paths" "$part" "$chunks"
    refresh_pr_only_done "$dir"
    return 0
  fi
  if [ -n "$big" ]; then
    printf 'too large: %s %s alone is %s bytes for the model review (limit 100000). --pr-only never overrides: ask the owner.\n' \
      "$label" "${big% *}" "${big##* }"
    REFRESH_FAILED=1
    rm -rf "$paths" "$part" "$chunks"
    refresh_pr_only_done "$dir"
    return 0
  fi
  title="Refresh check tools (${REFRESH_RELEASE})"
  [ "$parts" -eq 1 ] || title="Refresh check tools (${REFRESH_RELEASE}), next part (${parts} left)"
  branch="rules/${REFRESH_ME}/refresh-${REFRESH_RELEASE}-checks"
  if [ "$DRY" -eq 1 ]; then
    printf 'change: pr-only check tools %s (%s)\n' "$label" "$title"
    rm -rf "$paths" "$part" "$chunks"
    refresh_pr_only_done "$dir"
    return 0
  fi
  wt=$(os_branch_start "$dir") || { REFRESH_FAILED=1; rm -rf "$paths" "$part" "$chunks"; refresh_pr_only_done "$dir"; return 0; }
  while IFS= read -r path; do
    if [ "$path" = .github/scripts/stock-hashes.txt ]; then
      git -C "$dir" show "${CHECKS_BASE}:${path}" > "$chunks/main" 2>/dev/null || : > "$chunks/main"
      git -C "$dir" show "${head}:${path}" > "$chunks/new" || REFRESH_FAILED=1
      cat "$chunks/main" "$chunks/take" > "$chunks/have"
      refresh_hashes_join "$chunks/new" "$chunks/have" "$wt/$path" || REFRESH_FAILED=1
    elif git -C "$dir" cat-file -e "${head}:${path}" 2>/dev/null; then
      git -C "$wt" checkout -q "$head" -- "$path" || REFRESH_FAILED=1
    else
      git -C "$wt" rm -q --ignore-unmatch -- "$path" || REFRESH_FAILED=1
    fi
  done < "$part"
  # shellcheck disable=SC2046
  if [ "$REFRESH_FAILED" -ne 0 ] \
    || ! os_git_commit "$wt" "Upgrade: refresh check tools (${REFRESH_RELEASE})" $(cat "$part") >/dev/null \
    || [ "$(git -C "$wt" rev-parse HEAD)" = "$(git -C "$wt" rev-parse origin/main)" ]; then
    printf 'refresh: stopped in %s: could not build the check tools part. Nothing was pushed.\n' "$label"
    REFRESH_FAILED=1
    git -C "$dir" worktree remove --force "$wt" >/dev/null 2>&1 || true
    rm -rf "$(dirname "$wt")"
    rm -rf "$paths" "$part" "$chunks"
    refresh_pr_only_done "$dir"
    return 0
  fi
  rm -rf "$chunks"
  refresh_pr_only_done "$dir"
  body=$(mktemp)
  refresh_pr_only_body "$parts" "$part" "$checks" > "$body"
  rm -f "$paths" "$part"
  os_branch_push "$dir" "$wt" "$branch"
  number=$(os_host_try open-pr "$name" --head "$branch" --base main --title "$title" \
    --body-file "$body" | jq -r '.number // empty' || true)
  rm -f "$body"
  if [ -z "$number" ]; then
    printf 'refresh: could not open a pull request for %s (branch %s is on the host). Run again.\n' "$name" "$branch"
    REFRESH_FAILED=1
    return 0
  fi
  printf 'opened: %s %s (check tools)\n' "$name" "$number"
  refresh_pr_only_lines "$dir" "$name" "$number" "$branch" next
  return 0
}

# Cut the new lines of stock-hashes.txt (in $3, not on $2) into pieces, in order. Writes
# $4/lines.<k> (the lines) and $4/size.<k> (the bytes of diff each piece adds on top of
# the ones before it, as the review counts them). Bash 3.2: no arrays of files.
refresh_hashes_chunks() {
  local dir=$1 base=$2 head=$3 out=$4 k=1 n line size step=25
  git -C "$dir" show "${base}:.github/scripts/stock-hashes.txt" > "$out/h.main" 2>/dev/null || : > "$out/h.main"
  git -C "$dir" show "${head}:.github/scripts/stock-hashes.txt" > "$out/h.new" || return 1
  { grep -v '^#' "$out/h.new" || true; } | LC_ALL=C sort -u > "$out/h.all"
  { grep -v '^#' "$out/h.main" || true; } | LC_ALL=C sort -u > "$out/h.had"
  LC_ALL=C comm -23 "$out/h.all" "$out/h.had" > "$out/h.add"
  : > "$out/h.taken"
  : > "$out/lines.1"
  n=0
  while IFS= read -r line; do
    printf '%s\n' "$line" >> "$out/lines.$k"
    n=$((n + 1))
    [ $((n % step)) -eq 0 ] || continue
    size=$(refresh_hashes_size "$out" "$k")
    if [ "$size" -gt "$REFRESH_PART_LIMIT" ] && [ "$n" -gt "$step" ]; then
      # Too big: the last $step lines start the next piece.
      tail -n "$step" "$out/lines.$k" > "$out/h.next"
      head -n $((n - step)) "$out/lines.$k" > "$out/h.keep"
      mv "$out/h.keep" "$out/lines.$k"
      refresh_hashes_size "$out" "$k" > "$out/size.$k"
      cat "$out/lines.$k" >> "$out/h.taken"
      k=$((k + 1))
      mv "$out/h.next" "$out/lines.$k"
      n=$step
    fi
  done < "$out/h.add"
  # The last piece was not measured at its end: while it is too big, its last $step lines
  # start a new one.
  size=$(refresh_hashes_size "$out" "$k")
  n=$(grep -c . "$out/lines.$k" || true)
  while [ "$size" -gt "$REFRESH_PART_LIMIT" ] && [ "$n" -gt "$step" ]; do
    tail -n "$step" "$out/lines.$k" > "$out/h.next"
    head -n $((n - step)) "$out/lines.$k" > "$out/h.keep"
    mv "$out/h.keep" "$out/lines.$k"
    refresh_hashes_size "$out" "$k" > "$out/size.$k"
    cat "$out/lines.$k" >> "$out/h.taken"
    k=$((k + 1))
    mv "$out/h.next" "$out/lines.$k"
    size=$(refresh_hashes_size "$out" "$k")
    n=$step
  done
  printf '%s\n' "$size" > "$out/size.$k"
  rm -f "$out"/h.*
}

# The history list with the header of $1 and the lines of $2 only, in stock_union's order.
refresh_hashes_join() {
  { grep '^#' "$1" || true; { grep -v '^#' "$2" || true; } | LC_ALL=C sort -u; } > "$3"
}

# Bytes of diff piece $2 adds on top of main and the pieces before it.
refresh_hashes_size() {
  local out=$1 k=$2
  cat "$out/h.main" "$out/h.taken" > "$out/h.a0"
  refresh_hashes_join "$out/h.new" "$out/h.a0" "$out/h.a"
  cat "$out/h.a0" "$out/lines.$k" > "$out/h.b0"
  refresh_hashes_join "$out/h.new" "$out/h.b0" "$out/h.b"
  # Piece 1 also carries the header change from main's file.
  [ "$k" -ne 1 ] || cp "$out/h.main" "$out/h.a"
  git diff --no-index --no-color "$out/h.a" "$out/h.b" | wc -c | tr -d ' '
}

refresh_pr_only_done() {
  checks_done "$1"
  [ -z "$CHECKS_TMP" ] || rm -rf "$CHECKS_TMP"
  CHECKS_TMP=""
}

# After a --pr-only pull request: its size for the model review, no auto-merge, the next step.
refresh_pr_only_lines() {
  local dir=$1 name=$2 number=$3 branch=$4 next=$5 size
  size=$(review_size "$dir" "$(git -C "$dir" merge-base origin/main "origin/${branch}")..origin/${branch}")
  if [ "$size" -gt 100000 ]; then
    printf 'too large: %s %s is %s bytes for the model review (limit 100000). --pr-only never overrides: ask the owner.\n' \
      "$name" "$number" "$size"
  fi
  printf 'auto-merge: off (--pr-only). A code owner reviews and merges %s %s.\n' "$name" "$number"
  if [ -n "$next" ]; then
    printf 'next: when %s %s merges, run upgrade.sh --refresh --pr-only again.\n' "$name" "$number"
  fi
}

# The body of a check-tools part: what it changes, and what follows.
refresh_pr_only_body() {
  local parts=$1 part=$2 checks=$3
  printf 'Refresh of the check tools to template release %s, by pull request only (no lifted protection, no push to main). ' "$REFRESH_RELEASE"
  if [ "$parts" -eq 1 ]; then
    printf 'This is the whole of it. '
  else
    printf 'This is the next part; %s are left, this one included. Each is small enough for the model review to read in full. ' "$parts"
  fi
  if [ "$checks" -eq 1 ]; then
    printf 'The checks on main judge it, and they leave out no file in it that this refresh put on main. '
  else
    printf 'main has no checks yet, so no check runs on this pull request: the code owner'"'"'s review is the only one. '
  fi
  if grep -qxF .github/scripts/stock-current.txt "$part"; then
    printf 'It also brings the stock list (.github/scripts/stock-current.txt): once it is on main, the model review leaves out a file outside .github/ whose text is exactly what release %s ships there. Files under .github/ are always reviewed. ' "$REFRESH_RELEASE"
  fi
  printf 'After it merges, the next run opens the next part, then the stock skills.\n\nFiles:\n'
  sed 's/^/- /' "$part"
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
  case "$REFRESH_RELEASE" in
    *[!0-9]*) os_die 1 "this template's .github/scripts/tools-release is not a number" ;;
  esac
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
  if [ "${PR_ONLY:-0}" -eq 1 ] && [ "$REFRESH_TEAM" -ne 1 ]; then
    os_die 2 "--pr-only is for a team or app company on a host (level team or app in company-profile.md, and a host)"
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
