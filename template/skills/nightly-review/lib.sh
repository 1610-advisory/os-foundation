#!/bin/bash
# Shared helpers for nightly review and reports. Source this file. Do not run it.
# The mktemp function below wraps the system one. Calls with no arguments are on purpose.
# shellcheck disable=SC2119,SC2120
set -euo pipefail

# The area-is-the-company-repo check (os_area_is_company). Missing file: no area matches.
if [ -f "$(dirname "${BASH_SOURCE[0]}")/../_host/same-repo.sh" ]; then
  # shellcheck disable=SC1091
  . "$(dirname "${BASH_SOURCE[0]}")/../_host/same-repo.sh"
else
  os_area_is_company() { return 1; }
  os_area_is_company_msg() { printf 'areas/%s is the company repo.' "$1"; }
fi

# The engine runner (os_engine_argv, os_engine_spawn): the engine gets no tools. Missing file:
# the engine is refused, never run with the tools of this computer.
if [ -f "$(dirname "${BASH_SOURCE[0]}")/../_host/engine.sh" ]; then
  # shellcheck disable=SC1091
  . "$(dirname "${BASH_SOURCE[0]}")/../_host/engine.sh"
else
  os_engine_argv() { printf '%s\n' "engine: skills/_host/engine.sh is missing: refresh the skills" >&2; return 1; }
  os_engine_spawn() { return 1; }
  os_engine_error_label() { :; }
fi

# An area folder that is a second copy of the company repo: one warning line, and the
# caller skips it. Writing "into the area" would write into the company root.
nr_skip_company_area() {
  local dir=$1
  os_area_is_company "$NR_ROOT" "$dir" || return 1
  printf 'warning: skipped %s\n' "$(os_area_is_company_msg "$(basename "$dir")")" >&2
  return 0
}

nr_die() {
  printf '%s\n' "$*" >&2
  exit 1
}

# One temp folder per run: every mktemp here, and in the scripts a run starts, lands in it.
# The entry script's EXIT trap calls nr_tmp_cleanup, so a nightly run leaves nothing behind.
# A second source in the same shell keeps the first folder.
if [ -z "${NR_RUN_TMP:-}" ] || [ ! -d "$NR_RUN_TMP" ]; then
  NR_RUN_TMP=$(command mktemp -d "${TMPDIR:-/tmp}/os-nightly.XXXXXX") || nr_die "could not make a temp folder: check the free disk space"
  chmod 700 "$NR_RUN_TMP"
  export TMPDIR="$NR_RUN_TMP"
fi
# macOS mktemp ignores TMPDIR. With no template, make the file in TMPDIR (the run folder).
mktemp() {
  if [ $# -eq 0 ]; then
    command mktemp "${TMPDIR:-/tmp}/tmp.XXXXXXXX"
  elif [ $# -eq 1 ] && [ "$1" = "-d" ]; then
    command mktemp -d "${TMPDIR:-/tmp}/tmp.XXXXXXXX"
  else
    command mktemp "$@"
  fi
}
nr_tmp_cleanup() {
  rm -rf "$NR_RUN_TMP"
}
trap nr_tmp_cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

nr_have_gnu_date() {
  date -d "2020-01-01" +%Y >/dev/null 2>&1
}

nr_epoch() {
  local d=$1
  if nr_have_gnu_date; then
    date -d "${d} 12:00:00" +%s
  else
    date -j -f "%Y-%m-%d %H:%M:%S" "${d} 12:00:00" +%s
  fi
}

nr_date_from_epoch() {
  local e=$1
  if nr_have_gnu_date; then
    date -d "@${e}" +%Y-%m-%d
  else
    date -r "$e" +%Y-%m-%d
  fi
}

nr_date_add() {
  local d=$1 n=$2 e
  e=$(nr_epoch "$d")
  e=$((e + n * 86400))
  nr_date_from_epoch "$e"
}

nr_dow() {
  local d=$1
  if nr_have_gnu_date; then
    date -d "${d} 12:00:00" +%u
  else
    date -j -f "%Y-%m-%d %H:%M:%S" "${d} 12:00:00" +%u
  fi
}

nr_doy() {
  local d=$1 raw
  if nr_have_gnu_date; then
    raw=$(date -d "${d} 12:00:00" +%j)
  else
    raw=$(date -j -f "%Y-%m-%d %H:%M:%S" "${d} 12:00:00" +%j)
  fi
  printf '%d\n' "$((10#$raw))"
}

# ISO week, Monday start. Prints YYYY-Www.
nr_iso_week() {
  local d=$1 dow delta thu year doy week
  dow=$(nr_dow "$d")
  delta=$((4 - dow))
  thu=$(nr_date_from_epoch $(( $(nr_epoch "$d") + delta * 86400 )))
  year=${thu%%-*}
  doy=$(nr_doy "$thu")
  week=$(( (doy - 1) / 7 + 1 ))
  printf '%s-W%02d\n' "$year" "$week"
}

nr_week_start() {
  local d=$1 dow
  dow=$(nr_dow "$d")
  nr_date_add "$d" $((1 - dow))
}

# Monday and the next Monday of an ISO week label, such as 2026-W43.
nr_week_span() {
  local label=$1 year week jan4 dow monday start
  year=${label%%-W*}
  week=${label#*-W}
  week=$((10#$week))
  jan4="${year}-01-04"
  dow=$(nr_dow "$jan4")
  monday=$(nr_date_add "$jan4" $((1 - dow)))
  start=$(nr_date_add "$monday" $(( (week - 1) * 7 )))
  printf '%s %s\n' "$start" "$(nr_date_add "$start" 7)"
}

nr_lock() {
  local dir pid
  dir="$NR_STATE_DIR/lock"
  if mkdir "$dir" 2>/dev/null; then
    printf '%s\n' "$$" > "$dir/pid"
    NR_LOCK_DIR=$dir
    return 0
  fi
  pid=$(cat "$dir/pid" 2>/dev/null || true)
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    printf '%s\n' "another nightly run is running" >&2
    nr_why "another nightly run is running"
    exit 2
  fi
  rm -rf "$dir"
  if ! mkdir "$dir" 2>/dev/null; then
    printf '%s\n' "another nightly run is running" >&2
    nr_why "another nightly run is running"
    exit 2
  fi
  printf '%s\n' "$$" > "$dir/pid"
  NR_LOCK_DIR=$dir
}

nr_unlock() {
  if [ -n "${NR_LOCK_DIR:-}" ] && [ -d "$NR_LOCK_DIR" ]; then
    rm -rf "$NR_LOCK_DIR"
  fi
  NR_LOCK_DIR=""
}

nr_today() {
  local raw
  if [ -n "${OS_NOW:-}" ]; then
    raw=$OS_NOW
  else
    raw=$(date +%Y-%m-%d)
  fi
  printf '%s\n' "${raw%%T*}" | cut -d' ' -f1
}

nr_valid_date() {
  case "$1" in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) return 0 ;;
    *) return 1 ;;
  esac
}

nr_valid_week() {
  case "$1" in
    [0-9][0-9][0-9][0-9]-W[0-9][0-9]) return 0 ;;
    *) return 1 ;;
  esac
}

nr_profile() {
  local key=$1 bin out rc
  bin="$NR_ROOT/skills/_host/profile.sh"
  if [ ! -f "$bin" ]; then
    printf '%s\n' "host layer is missing" >&2
    nr_why "skills/_host/profile.sh is missing: refresh the skills"
    exit 2
  fi
  set +e
  out=$(bash "$bin" "$key" 2>/dev/null)
  rc=$?
  set -e
  if [ "$rc" -ne 0 ] && [ "$rc" -ne 2 ]; then
    return "$rc"
  fi
  printf '%s\n' "$out"
}

nr_switch_on() {
  local name=$1 hit
  hit=$(nr_profile switches | grep -x "$name" || true)
  # bots is the old name of the automations switch. Read it for one release.
  if [ -z "$hit" ] && [ "$name" = "automations" ]; then
    hit=$(nr_profile switches | grep -x "bots" || true)
  fi
  [ -n "$hit" ]
}

nr_state_dir() {
  local base slug
  slug=$(nr_profile company_slug | head -n 1)
  base=${XDG_CONFIG_HOME:-$HOME/.config}
  printf '%s/%s-os/state\n' "$base" "$slug"
}

nr_fm_get() {
  local file=$1 key=$2
  awk -v key="$key" '
    function strip(s) {
      gsub(/\r/, "", s)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
      return s
    }
    function unquote(s) {
      if (s ~ /^".*"$/) return substr(s, 2, length(s) - 2)
      return s
    }
    BEGIN { in_fm = 0; n = 0; mode = "" }
    /^---[[:space:]]*$/ {
      n++
      if (n == 1) { in_fm = 1; next }
      exit
    }
    !in_fm { next }
    mode == "list" {
      if ($0 ~ /^[[:space:]]*-[[:space:]]*/) {
        item = $0
        sub(/^[[:space:]]*-[[:space:]]*/, "", item)
        sub(/[[:space:]]+#.*$/, "", item)
        item = unquote(strip(item))
        if (item != "") print item
        next
      }
      exit
    }
    /^[[:space:]]*#/ { next }
    /^[[:space:]]*$/ { next }
    {
      line = $0
      sub(/[[:space:]]+#.*$/, "", line)
      if (line !~ /^[^:]+:/) next
      k = line
      sub(/:.*/, "", k)
      k = strip(k)
      if (k != key) next
      val = line
      sub(/^[^:]*:[[:space:]]*/, "", val)
      val = strip(val)
      if (val == "" || val == "|" || val == ">") { mode = "list"; next }
      if (val == "[]") exit
      if (val ~ /^\[[^]]*\]$/) {
        inner = substr(val, 2, length(val) - 2)
        nitems = split(inner, items, ",")
        for (i = 1; i <= nitems; i++) {
          item = unquote(strip(items[i]))
          if (item != "") print item
        }
        exit
      }
      print unquote(val)
      exit
    }
  ' "$file"
}

nr_person_heading() {
  awk '/^# / { sub(/^# /, ""); print; exit }' "$1"
}

# Files in each inbox/ (company and areas) older than 7 days on the review date.
# A committed file counts from its first commit, else from its file time. No edits.
nr_inbox_old() {
  local limit n=0 dir repo f rel t
  limit=$(($(nr_epoch "$NR_DATE") - 7 * 86400))
  for dir in "$NR_ROOT/inbox" "$NR_ROOT"/areas/*/inbox; do
    [ -d "$dir" ] || continue
    repo=$(dirname "$dir")
    if [ "$repo" != "$NR_ROOT" ] && os_area_is_company "$NR_ROOT" "$repo"; then continue; fi
    while IFS= read -r f; do
      case "$(basename "$f")" in
        README.md|.*) continue ;;
      esac
      rel=${f#"$repo"/}
      t=$(git -C "$repo" log --diff-filter=A --format=%ct -- "$rel" 2>/dev/null | tail -n 1 || true)
      [ -n "$t" ] || t=$(stat -c %Y "$f" 2>/dev/null || stat -f %m "$f")
      if [ "$t" -lt "$limit" ]; then
        n=$((n + 1))
      fi
    done < <(find "$dir" -type f)
  done
  printf '%s\n' "$n"
}

nr_admin_slug() {
  local f role slug
  for f in "$NR_ROOT"/people/*.md; do
    [ -f "$f" ] || continue
    role=$(nr_fm_get "$f" role | head -n 1 || true)
    if [ "$role" = "admin" ]; then
      slug=$(nr_fm_get "$f" slug | head -n 1 || true)
      if [ -n "$slug" ]; then
        printf '%s\n' "$slug"
        return 0
      fi
    fi
  done
  printf '%s\n' "admin"
}

nr_director_slug() {
  local area=$1 f role slug hit
  if [ -z "$area" ] || [ "$area" = "company" ]; then
    nr_admin_slug
    return 0
  fi
  for f in "$NR_ROOT"/people/*.md; do
    [ -f "$f" ] || continue
    role=$(nr_fm_get "$f" role | head -n 1 || true)
    [ "$role" = "director" ] || continue
    hit=$(nr_fm_get "$f" areas | grep -x "$area" || true)
    if [ -n "$hit" ]; then
      slug=$(nr_fm_get "$f" slug | head -n 1 || true)
      if [ -n "$slug" ]; then
        printf '%s\n' "$slug"
        return 0
      fi
    fi
  done
  nr_admin_slug
}

nr_slug_known() {
  local want=$1 f slug
  [ -n "$want" ] || return 1
  for f in "$NR_ROOT"/people/*.md; do
    [ -f "$f" ] || continue
    slug=$(nr_fm_get "$f" slug | head -n 1 || true)
    if [ "$slug" = "$want" ]; then
      return 0
    fi
  done
  return 1
}

nr_slug_by_email() {
  local email=$1 f got slug
  [ -n "$email" ] || return 0
  for f in "$NR_ROOT"/people/*.md; do
    [ -f "$f" ] || continue
    got=$(nr_fm_get "$f" email | head -n 1 || true)
    if [ "$got" = "$email" ]; then
      slug=$(nr_fm_get "$f" slug | head -n 1 || true)
      printf '%s\n' "$slug"
      return 0
    fi
  done
}

nr_slug_by_name() {
  local name=$1 f heading slug
  [ -n "$name" ] || return 0
  for f in "$NR_ROOT"/people/*.md; do
    [ -f "$f" ] || continue
    heading=$(nr_person_heading "$f" || true)
    slug=$(nr_fm_get "$f" slug | head -n 1 || true)
    if [ "$heading" = "$name" ] || [ "$slug" = "$name" ]; then
      printf '%s\n' "$slug"
      return 0
    fi
  done
}

nr_person_name() {
  local slug=$1 f got heading
  for f in "$NR_ROOT"/people/*.md; do
    [ -f "$f" ] || continue
    got=$(nr_fm_get "$f" slug | head -n 1 || true)
    if [ "$got" = "$slug" ]; then
      heading=$(nr_person_heading "$f" || true)
      if [ -n "$heading" ]; then
        printf '%s\n' "$heading"
      else
        printf '%s\n' "$slug"
      fi
      return 0
    fi
  done
  printf '%s\n' "$slug"
}

nr_is_rules_path() {
  local p=$1 base
  base=$(basename "$p")
  case "$base" in
    AGENTS.md|CLAUDE.md|review-rules.md|CODEOWNERS|company-rules.md|area-rules.md) return 0 ;;
  esac
  case "$p" in
    skills/*|*/skills/*|.github/*|*/.github/*|.gitea/*|*/.gitea/*|.forgejo/*|*/.forgejo/*|.claude/*|*/.claude/*|docs/CODEOWNERS|*/docs/CODEOWNERS) return 0 ;;
    automations/*/AUTOMATION.md|*/automations/*/AUTOMATION.md) return 0 ;;
  esac
  return 1
}

nr_safe_rel() {
  local p=$1
  case "$p" in
    ""|/*|..|../*|*/../*|*/..) return 1 ;;
    *$'\n'*|*'|'*) return 1 ;;
  esac
  printf '%s\n' "$p"
}

nr_ranking_line() {
  printf '%s\n' "$1" | grep -E -i -q \
    '(^|[^A-Za-z])(rank|ranks|ranked|ranking|score|scores|scored|scoring|leaderboard|rating|ratings|outperform|underperform)([^A-Za-z]|$)'
}

nr_private_line() {
  printf '%s\n' "$1" | grep -E -i -q \
    'source:[[:space:]]*private|said in a DM|in a DM|private channel|personal mailbox|from an email'
}

nr_area_of() {
  local rel=$1
  case "$rel" in
    .) printf '%s\n' "company" ;;
    areas/*) printf '%s\n' "${rel#areas/}" ;;
    *) printf '%s\n' "$rel" ;;
  esac
}

nr_rand() {
  od -An -N4 -tx1 /dev/urandom | tr -d ' \n'
}

# Why the review did not run: one line per cause. Never the model's text: it may quote notes.
nr_why() {
  printf '%s\n' "$1" >> "$NR_RUN_TMP/why"
}

# Why the last engine call failed. nr_engine_json runs in $(...), so the line goes to a file.
nr_engine_why() {
  printf '%s\n' "$1" > "$NR_RUN_TMP/engine-why"
}

# One log line with the reason, and one alarm: review-alarm holds the first failed date and
# the newest reason. sync.sh status prints it. The next run that works removes it.
nr_fail_line() {
  local why since
  if [ "${NR_LOGGED_FAIL:-0}" = "1" ]; then
    return 0
  fi
  why=$(awk 'NR > 1 { printf "; " } { printf "%s", $0 }' "$NR_RUN_TMP/why")
  mkdir -p "$(dirname "$NR_LOG")"
  printf '%s The review did not run. %s\n' "$NR_DATE" "$why" >> "$NR_LOG"
  chmod 600 "$NR_LOG"
  since=$(head -n 1 "$NR_STATE_DIR/review-alarm" 2>/dev/null || true)
  printf '%s\n%s\n' "${since:-$NR_DATE}" "$why" > "$NR_STATE_DIR/review-alarm"
  chmod 600 "$NR_STATE_DIR/review-alarm"
  NR_LOGGED_FAIL=1
  NR_FAILED=1
}

# run.sh's EXIT trap. A run that did not reach its end (a held lock, a bad profile, a crash, a
# signal) leaves the log line and the alarm too.
nr_on_exit() {
  local rc=$1 slug
  set +e
  if [ "${NR_DONE:-0}" != "1" ]; then
    [ "$rc" -ne 0 ] || rc=1
    if [ -z "${NR_STATE_DIR:-}" ]; then
      # Too early for nr_prepare: read the slug from the page itself.
      slug=$(nr_fm_get "$NR_ROOT/company-profile.md" company_slug 2>/dev/null | head -n 1)
      case "$slug" in
        ""|*[!A-Za-z0-9_-]*) ;;
        *)
          NR_STATE_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/${slug}-os/state"
          NR_LOG="$NR_STATE_DIR/review.log"
          ;;
      esac
    fi
    if [ -n "${NR_STATE_DIR:-}" ]; then
      [ -n "${NR_DATE:-}" ] || NR_DATE=$(nr_today)
      [ -s "$NR_RUN_TMP/why" ] || nr_why "the run stopped early with exit ${rc}: see the job's log"
      nr_fail_line
    fi
  fi
  nr_unlock
  [ -z "${NR_PLAN:-}" ] || rm -rf "$NR_PLAN"
  nr_tmp_cleanup
  exit "$rc"
}

nr_load_engine() {
  local engine
  engine=$(nr_profile sync_engine | head -n 1 || true)
  engine=$(printf '%s' "$engine" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
  if [ -z "$engine" ]; then
    nr_engine_why "no engine is set (sync_engine in company-profile.md)"
    return 1
  fi
  # Split on spaces (paths must not contain spaces); for claude, every tool is taken away.
  if ! os_engine_argv "$engine"; then
    nr_engine_why "the engine command is refused (sync_engine in company-profile.md)"
    return 1
  fi
  NR_ENGINE=("${OS_ENGINE_ARGV[@]}")
  return 0
}

nr_run_engine() {
  local stdin_file=$1 out=$2 err=$3 timeout pid i rc label
  timeout=${OS_ENGINE_TIMEOUT:-120}
  : > "$out"
  : > "$err"
  OS_ENGINE_ARGV=("${NR_ENGINE[@]}")
  if ! os_engine_spawn "$stdin_file" "$out" "$err"; then
    nr_engine_why "the engine could not start"
    return 1
  fi
  pid=$!
  i=0
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$i" -ge "$timeout" ]; then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      rm -rf "$OS_ENGINE_DIR"
      nr_engine_why "no answer in ${timeout} seconds (OS_ENGINE_TIMEOUT)"
      return 1
    fi
    sleep 1
    i=$((i + 1))
  done
  set +e
  wait "$pid"
  rc=$?
  set -e
  rm -rf "$OS_ENGINE_DIR"
  if [ "$rc" -ne 0 ]; then
    label=$(os_engine_error_label "$out")
    nr_engine_why "the engine stopped with exit ${rc}${label:+: $label}"
    return 1
  fi
  return 0
}

nr_engine_json() {
  local stdin_file=$1 out err line n
  out=$(mktemp)
  err=$(mktemp)
  chmod 600 "$out" "$err"
  if ! nr_load_engine || ! nr_run_engine "$stdin_file" "$out" "$err"; then
    rm -f "$out" "$err"
    return 1
  fi
  n=$(grep -c '[^[:space:]]' "$out" || true)
  if [ "$n" != "1" ]; then
    nr_engine_why "the answer was not one JSON line (it had ${n} lines)"
    rm -f "$out" "$err"
    return 1
  fi
  line=$(grep -v '^[[:space:]]*$' "$out" | head -n 1)
  if ! printf '%s' "$line" | jq -e -s 'length == 1 and (.[0] | type == "object")' >/dev/null 2>&1; then
    nr_engine_why "the answer was not one JSON object"
    rm -f "$out" "$err"
    return 1
  fi
  if ! printf '%s' "$line" | jq -e '.ok == true' >/dev/null 2>&1; then
    nr_engine_why "the answer did not say ok"
    rm -f "$out" "$err"
    return 1
  fi
  printf '%s\n' "$line"
  rm -f "$out" "$err"
}

nr_origin_name() {
  local url=$1
  url=${url%.git}
  url=${url%/}
  printf '%s\n' "${url##*/}"
}

nr_sync_base() {
  local repo=$1
  if [ "${OS_SKIP_FETCH:-}" = "1" ]; then
    printf '%s\n' "main"
    return 0
  fi
  if ! git -C "$repo" remote get-url origin >/dev/null 2>&1; then
    printf '%s\n' "main"
    return 0
  fi
  if ! nr_git_net "$repo" fetch origin main >/dev/null 2>&1; then
    return 1
  fi
  if git -C "$repo" show-ref --verify --quiet refs/remotes/origin/main; then
    printf '%s\n' "origin/main"
  else
    printf '%s\n' "main"
  fi
}

nr_saved_sha() {
  local rel=$1
  if [ ! -f "$NR_STATE" ]; then
    return 0
  fi
  jq -r --arg r "$rel" '.repos[$r] // ""' "$NR_STATE"
}

nr_save_sha() {
  local rel=$1 sha=$2 tmp
  tmp=$(mktemp)
  jq --arg r "$rel" --arg s "$sha" '.repos[$r]=$s' "$NR_STATE" > "$tmp"
  mv "$tmp" "$NR_STATE"
  chmod 600 "$NR_STATE"
}

nr_replace_repo_flags() {
  local rel=$1 array_file=$2 tmp
  tmp=$(mktemp)
  jq --arg r "$rel" --slurpfile add "$array_file" \
    '.flags = ([.flags[]? | select(.repo != $r)] + $add[0])' "$NR_STATE" > "$tmp"
  mv "$tmp" "$NR_STATE"
  chmod 600 "$NR_STATE"
}

# nr_prune_resolved REPO REL BASE
# Drop a judgment flag carried from an earlier day once its file is gone from BASE, or a commit that is not the
# review's own changed that file after the flag was raised (after its `seen` commit; a flag
# from before `seen` existed uses its date). The file was handled; if the problem is still
# there, the review of that change flags it again. Decision lines and possible leaks stay:
# an edit does not remove a leak from history.
nr_prune_resolved() {
  local repo=$1 rel=$2 base=$3 tmp drop id path seen date sha gone msg day
  [ -f "$NR_STATE" ] || return 0
  drop=$(mktemp)
  : > "$drop"
  jq -r --arg r "$rel" --arg today "$NR_DATE" '
    .flags[]? | select(.repo == $r and .kind != "decision" and .leak != true and (.date // "") < $today)
    | [.id, .path, ((.seen // "") | if . == "" then "-" else . end), ((.date // "") | if . == "" then "-" else . end)] | @tsv
  ' "$NR_STATE" | while IFS="$(printf '\t')" read -r id path seen date || [ -n "${id:-}" ]; do
    # A tab is IFS white space: read merges empty fields, so jq writes "-" for none.
    [ -n "${id:-}" ] && [ -n "${path:-}" ] || continue
    [ "$seen" != "-" ] || seen=""
    [ "$date" != "-" ] || date=""
    if ! git -C "$repo" cat-file -e "${base}:${path}" 2>/dev/null; then
      printf '%s\n' "$id" >> "$drop"
      continue
    fi
    gone=0
    if [ -n "$seen" ] && git -C "$repo" cat-file -e "${seen}^{commit}" 2>/dev/null; then
      while IFS= read -r sha; do
        [ -n "$sha" ] || continue
        msg=$(git -C "$repo" log -1 --format=%B "$sha")
        if ! printf '%s\n' "$msg" | grep '^Run-Id: review-' >/dev/null; then
          gone=1
          break
        fi
      done < <(git -C "$repo" log --format=%H "${seen}..${base}" -- ":(literal)${path}" 2>/dev/null)
    elif [ -n "$date" ]; then
      while IFS="$(printf '\t')" read -r sha day; do
        [ -n "$sha" ] || continue
        [ "$day" \> "$date" ] || continue
        msg=$(git -C "$repo" log -1 --format=%B "$sha")
        if ! printf '%s\n' "$msg" | grep '^Run-Id: review-' >/dev/null; then
          gone=1
          break
        fi
      done < <(git -C "$repo" log --format='%H%x09%cs' "$base" -- ":(literal)${path}" 2>/dev/null)
    fi
    if [ "$gone" = "1" ]; then
      printf '%s\n' "$id" >> "$drop"
    fi
  done
  if [ -s "$drop" ]; then
    tmp=$(mktemp)
    jq --arg r "$rel" --rawfile d "$drop" '
      ($d | split("\n") | map(select(length > 0))) as $ids
      | .flags = [.flags[]? | select(.repo != $r or ((.id as $i | $ids | index($i)) == null))]
    ' "$NR_STATE" > "$tmp"
    mv "$tmp" "$NR_STATE"
    chmod 600 "$NR_STATE"
  fi
  rm -f "$drop"
}

nr_was_open() {
  local id=$1
  [ -f "$NR_STATE" ] || return 1
  jq -e --arg id "$id" --arg date "$NR_DATE" \
    'any(.flags[]?; .id == $id and .date < $date)' "$NR_STATE" >/dev/null
}

nr_file_author() {
  local repo=$1 path=$2 email name slug
  email=$(git -C "$repo" log -1 --format='%ae' -- "$path" 2>/dev/null || true)
  slug=$(nr_slug_by_email "$email" || true)
  if [ -z "$slug" ]; then
    name=$(git -C "$repo" log -1 --format='%an' -- "$path" 2>/dev/null || true)
    slug=$(nr_slug_by_name "$name" || true)
  fi
  printf '%s\n' "$slug"
}

nr_pick_automation() {
  local area=$1 f automation got
  if [ -n "${OS_AUTOMATION:-}" ]; then
    printf '%s\n' "$OS_AUTOMATION"
    return 0
  fi
  automation=""
  for f in "$NR_ROOT"/automations/*/AUTOMATION.md; do
    [ -f "$f" ] || continue
    got=$(nr_fm_get "$f" area | head -n 1 || true)
    if [ -n "$area" ] && [ "$area" != "company" ] && [ "$got" = "$area" ]; then
      basename "$(dirname "$f")"
      return 0
    fi
    if [ -z "$got" ] && [ -z "$automation" ]; then
      automation=$(basename "$(dirname "$f")")
    fi
  done
  printf '%s\n' "$automation"
}

nr_load_identity() {
  local admin automation page owner name
  admin=$(nr_admin_slug)
  NR_AUTOMATION=""
  NR_OWNER=$admin
  if nr_switch_on automations; then
    automation=$(nr_pick_automation "${1:-}")
    if [ -n "$automation" ] && [ -f "$NR_ROOT/automations/$automation/AUTOMATION.md" ]; then
      NR_AUTOMATION=$automation
      page="$NR_ROOT/automations/$automation/AUTOMATION.md"
      owner=$(nr_fm_get "$page" owner | head -n 1 || true)
      if [ -n "$owner" ]; then
        NR_OWNER=$owner
      fi
      name=$(nr_fm_get "$page" name | head -n 1 || true)
      if [ -z "$name" ]; then
        name=$automation
      fi
      NR_GIT_NAME=$name
      NR_GIT_EMAIL=$(printf '%s@%s.example' "$automation" "$NR_SLUG")
      return 0
    fi
  fi
  NR_GIT_NAME=$(nr_person_name "$admin")
  NR_GIT_EMAIL=$(printf '%s@%s.example' "$admin" "$NR_SLUG")
}

nr_commit_trailers() {
  local body
  body=$(printf 'Run-Id: %s' "$NR_RUN_ID")
  if [ -n "${NR_AUTOMATION}" ]; then
    body=$(printf '%s\nAutomation-Owner: %s' "$body" "$NR_OWNER")
  fi
  printf '%s\n' "$body"
}

nr_commit_wt() {
  local wt=$1 msg=$2
  if [ -z "$(git -C "$wt" status --porcelain)" ]; then
    return 0
  fi
  git -C "$wt" add -A
  git -C "$wt" -c user.name="$NR_GIT_NAME" -c user.email="$NR_GIT_EMAIL" \
    commit -q -m "$msg" -m "$(nr_commit_trailers)"
}

nr_git_https() {
  local repo=$1 host ask token user rc
  shift
  host="$NR_ROOT/skills/_host/host.sh"
  if [ ! -f "$host" ]; then
    return 1
  fi
  set +e
  if [ -n "${NR_AUTOMATION}" ]; then
    token=$(bash "$host" get-token --automation "$NR_AUTOMATION" 2>/dev/null)
  else
    token=$(bash "$host" get-token 2>/dev/null)
  fi
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then
    return 1
  fi
  token=$(printf '%s' "$token" | tr -d '\r\n')
  if [ -z "$token" ]; then
    return 1
  fi
  ask=$(mktemp)
  chmod 700 "$ask"
  cat > "$ask" << 'EOF'
#!/bin/sh
case "$1" in
  *Username*) printf '%s\n' "${OS_GIT_USER}" ;;
  *) printf '%s\n' "${OS_GIT_TOKEN}" ;;
esac
EOF
  user=${NR_LOGIN:-git}
  if [ "$user" = "git" ] && [ -z "${OS_ARGV_SKIP_WHOAMI:-}" ]; then
    set +e
    user=$(bash "$host" whoami 2>/dev/null | jq -r '.login // "git"')
    set -e
    [ -n "$user" ] || user=git
  fi
  set +e
  OS_GIT_USER="$user" OS_GIT_TOKEN="$token" GIT_ASKPASS="$ask" GIT_TERMINAL_PROMPT=0 \
    git -C "$repo" -c credential.helper= -c http.connectTimeout=5 "$@"
  rc=$?
  set -e
  rm -f "$ask"
  unset OS_GIT_TOKEN
  token=""
  return "$rc"
}

nr_git_net() {
  local repo=$1 url
  shift
  url=$(git -C "$repo" remote get-url origin 2>/dev/null || true)
  case "$url" in
    https://*|http://*) nr_git_https "$repo" "$@" ;;
    *) git -C "$repo" "$@" ;;
  esac
}

nr_push_https() {
  nr_git_https "$1" push -u origin "$2"
}

nr_commit_slug() {
  local repo=$1 sha=$2 email name slug
  email=$(git -C "$repo" log -1 --format='%ae' "$sha" 2>/dev/null || true)
  slug=$(nr_slug_by_email "$email" || true)
  if [ -z "$slug" ]; then
    name=$(git -C "$repo" log -1 --format='%an' "$sha" 2>/dev/null || true)
    slug=$(nr_slug_by_name "$name" || true)
  fi
  if [ -z "$slug" ]; then
    printf '%s\n' "-"
  else
    printf '%s\n' "$slug"
  fi
}

nr_push_branch() {
  local wt=$1 branch=$2 url
  if [ "${OS_SKIP_PUSH:-}" = "1" ]; then
    return 0
  fi
  url=$(git -C "$wt" remote get-url origin 2>/dev/null || true)
  if [ -z "$url" ]; then
    return 1
  fi
  case "$url" in
    https://*|http://*) nr_push_https "$wt" "$branch" ;;
    *) git -C "$wt" push -u origin "$branch" ;;
  esac
}

nr_host() {
  bash "$NR_ROOT/skills/_host/host.sh" "$@"
}

nr_open_and_merge() {
  local name=$1 branch=$2 body out number
  if [ "${OS_SKIP_PUSH:-}" = "1" ]; then
    return 0
  fi
  body=$(mktemp)
  chmod 600 "$body"
  printf '%s\n' "Nightly review ${NR_DATE}." > "$body"
  set +e
  out=$(nr_host open-pr "$name" --head "$branch" --base main \
    --title "Review ${NR_DATE}" --body-file "$body" 2>/dev/null)
  local rc=$?
  set -e
  rm -f "$body"
  if [ "$rc" -ne 0 ]; then
    return 1
  fi
  number=$(printf '%s' "$out" | jq -r '.number // empty')
  if [ -z "$number" ]; then
    return 1
  fi
  printf 'pr %s %s\n' "$name" "$number"
  NR_PR_NUMBER=$number
  # Exit 0 is success, including {"auto_merge":"already"}.
  nr_host auto-merge "$name" "$number" >/dev/null
}

# Close this job's own older report pull requests in this repo, now that tonight's is open.
# One is closed only when all of these hold: its branch is review/<an earlier date> in this
# repo (not a fork), its body is this job's own ("Nightly review <that date>."), and every file
# it changes (renames counted as a delete and an add) is a daily to-decide page,
# reports/<date>-to-decide[-company].md: those are made again every night, so tonight's pull
# request replaces it. A weekly report, a fix, a folded log or any other file stays open for a
# person. It is closed, its branch is deleted only if it still points at the commit that was
# checked, and then it gets a comment saying what was done. A host or git error closes
# nothing and never fails the run.
nr_close_superseded() {
  local wt=$1 name=$2 number=$3 listing old pr head want ref sha base files f note done_branch
  [ "${OS_SKIP_PUSH:-}" != "1" ] || return 0
  listing=$(mktemp)
  old=$(mktemp)
  if ! nr_host open-prs "$name" > "$listing" 2>/dev/null; then
    rm -f "$listing" "$old"
    return 0
  fi
  jq -r --arg me "$number" --arg today "$NR_DATE" '
    .prs[]? | select((.number | tostring) != $me)
    | select(.same_repo == true)
    | select((.head_sha // "") | test("^[0-9a-f]{40}([0-9a-f]{24})?$"))
    | select((.head // "") | test("^review/[0-9]{4}-[0-9]{2}-[0-9]{2}$"))
    | (.head | ltrimstr("review/")) as $d
    | select($d < $today)
    | select(((.body // "") | gsub("\\r"; "") | sub("\\n+$"; "")) == ("Nightly review " + $d + "."))
    | [(.number | tostring), .head, .head_sha] | @tsv' "$listing" > "$old" 2>/dev/null || : > "$old"
  rm -f "$listing"
  while IFS="$(printf '\t')" read -r pr head want || [ -n "${pr:-}" ]; do
    [ -n "${pr:-}" ] && [ -n "${head:-}" ] && [ -n "${want:-}" ] || continue
    ref="refs/nr-superseded/${head#review/}"
    if ! nr_git_net "$wt" fetch -q origin "+refs/heads/${head}:${ref}" >/dev/null 2>&1; then
      continue
    fi
    sha=$(git -C "$wt" rev-parse -q --verify "${ref}^{commit}" 2>/dev/null || true)
    base=""
    files=""
    if [ -n "$sha" ]; then
      base=$(git -C "$wt" merge-base "$ref" HEAD 2>/dev/null || true)
    fi
    if [ -n "$base" ]; then
      files=$(git -C "$wt" diff --no-renames --name-only "$base" "$ref" 2>/dev/null || true)
    fi
    git -C "$wt" update-ref -d "$ref" 2>/dev/null || true
    # The branch moved since the host listed it, or nothing to compare: a person decides.
    [ "$sha" = "$want" ] || continue
    [ -n "$files" ] || continue
    f=$(printf '%s\n' "$files" | grep -Ev '^reports/[0-9]{4}-[0-9]{2}-[0-9]{2}-to-decide(-company)?\.md$' || true)
    [ -z "$f" ] || continue
    nr_host close-pr "$name" "$pr" >/dev/null 2>&1 || continue
    # Delete the branch only if it still points at the commit that was checked.
    done_branch="Its branch was kept: it changed after the check."
    if nr_git_net "$wt" push -q origin --force-with-lease="refs/heads/${head}:${sha}" \
      ":refs/heads/${head}" >/dev/null 2>&1; then
      done_branch="Its branch was deleted."
    fi
    note=$(mktemp)
    printf 'Superseded by #%s. It held only the daily to-decide pages, which the nightly review makes again every night, so it was closed. %s\n' \
      "$number" "$done_branch" > "$note"
    nr_host pr-comment "$name" "$pr" --body-file "$note" >/dev/null 2>&1 || true
    rm -f "$note"
    printf 'closed %s %s (superseded by %s)\n' "$name" "$pr" "$number"
  done < "$old"
  rm -f "$old"
  return 0
}

nr_publish() {
  local wt=$1 rel=$2 msg=$3 name url branch
  branch="review/${NR_DATE}"
  nr_commit_wt "$wt" "$msg" || return 1
  if [ "${OS_SKIP_PUSH:-}" = "1" ]; then
    return 0
  fi
  url=$(git -C "$wt" remote get-url origin 2>/dev/null || true)
  name=$(nr_origin_name "$url")
  if [ -z "$name" ]; then
    return 1
  fi
  nr_push_branch "$wt" "$branch" || return 1
  local rc=0
  NR_PR_NUMBER=""
  nr_open_and_merge "$name" "$branch" || rc=1
  # Tonight's pull request is open (even when auto-merge failed): the older report ones go.
  if [ -n "$NR_PR_NUMBER" ]; then
    nr_close_superseded "$wt" "$name" "$NR_PR_NUMBER"
  fi
  return "$rc"
}

nr_worktree_open() {
  local repo=$1 base=$2 branch=$3 wt
  wt=$(mktemp -d)
  git -C "$repo" worktree add --detach "$wt" "$base" >/dev/null 2>&1
  if git -C "$repo" show-ref --verify --quiet "refs/heads/${branch}"; then
    git -C "$wt" checkout -q "$branch"
    if ! git -C "$wt" merge -q --no-edit "$base"; then
      git -C "$repo" worktree remove --force "$wt" >/dev/null 2>&1 || true
      return 1
    fi
  else
    git -C "$wt" checkout -q -b "$branch"
  fi
  printf '%s\n' "$wt"
}

nr_worktree_close() {
  local repo=$1 wt=$2
  git -C "$repo" worktree remove --force "$wt" >/dev/null 2>&1 || rm -rf "$wt"
  git -C "$repo" worktree prune >/dev/null 2>&1 || true
}

nr_prepare() {
  local level slug
  export OS_PROFILE="$NR_ROOT/company-profile.md"
  level=$(nr_profile level | head -n 1 || true)
  if [ "$level" = "solo" ]; then
    printf '%s\n' "skipped: solo"
    NR_DONE=1
    exit 0
  fi
  if [ "$level" != "team" ] && [ "$level" != "app" ]; then
    printf '%s\n' "level is not team or app" >&2
    nr_why "level is not team or app (company-profile.md)"
    exit 2
  fi
  slug=$(nr_profile company_slug | head -n 1 || true)
  if [ -z "$slug" ]; then
    printf '%s\n' "company slug is missing" >&2
    exit 2
  fi
  NR_SLUG=$slug
  NR_STATE_DIR=$(nr_state_dir)
  mkdir -p "$NR_STATE_DIR/digests"
  chmod 700 "$NR_STATE_DIR" "$NR_STATE_DIR/digests"
  NR_STATE="$NR_STATE_DIR/review.json"
  NR_LOG="$NR_STATE_DIR/review.log"
  if [ ! -f "$NR_STATE" ]; then
    printf '%s\n' '{"repos":{},"flags":[]}' > "$NR_STATE"
    chmod 600 "$NR_STATE"
  fi
  if [ -z "${NR_DATE:-}" ]; then
    NR_DATE=$(nr_today)
  fi
  if [ -z "${NR_RUN_ID:-}" ]; then
    if [ -n "${OS_RUN_ID:-}" ]; then
      NR_RUN_ID=$OS_RUN_ID
    else
      NR_RUN_ID=$(printf 'review-%s-%s' "$NR_DATE" "$(nr_rand)")
    fi
  fi
  # Used by the scripts that source this file.
  # shellcheck disable=SC2034
  NR_FAILED=0
  NR_LOGGED_FAIL=0
  nr_load_identity
}

nr_cap() {
  if [ -n "${OS_REVIEW_CAP:-}" ]; then
    printf '%s\n' "$OS_REVIEW_CAP"
  else
    printf '%s\n' "20"
  fi
}

nr_drop_ranked() {
  local line
  while IFS= read -r line || [ -n "$line" ]; do
    if [ -z "$line" ]; then
      printf '\n'
      continue
    fi
    if nr_ranking_line "$line" || nr_private_line "$line"; then
      continue
    fi
    printf '%s\n' "$line"
  done
}
