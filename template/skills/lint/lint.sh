#!/bin/bash
# Company folder checks. Bash 3.2. Exit 0 ok, 1 findings.
set -euo pipefail

DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck disable=SC1091
. "$DIR/../add-teammate/lib.sh"

usage() {
  cat << 'EOF'
usage: lint.sh [--ci] [--root <dir>]

Check links, copies, level, switches, rules size, placeholders, and profiles.
Exit 0 when clean. Exit 1 when there is a finding.
Without --ci, a newer-version notice and a one-time automation offer may print.
They do not change the exit code.
EOF
}

CI=0
ROOT=""
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --ci)
      CI=1
      shift
      ;;
    --root)
      [ $# -ge 2 ] || os_die 2 "missing root"
      ROOT=$2
      shift 2
      ;;
    *)
      os_die 2 "unknown argument: $1"
      ;;
  esac
done

[ -n "$ROOT" ] || ROOT=$(pwd)
[ -d "$ROOT" ] || os_die 2 "company folder is missing"
ROOT=$(cd "$ROOT" && pwd)
FINDINGS=0

os_version_newer() {
  local remote=$1 localv=$2 r1 r2 r3 l1 l2 l3 r m
  remote=${remote#v}
  localv=${localv#v}
  case "$localv" in
    ""|*"{{"*) return 1 ;;
  esac
  case "$remote" in
    *-*) return 1 ;;
  esac
  r=$(printf '%s' "$remote" | awk -F. '{ printf "%d %d %d", $1+0, $2+0, $3+0 }')
  m=$(printf '%s' "${localv%%-*}" | awk -F. '{ printf "%d %d %d", $1+0, $2+0, $3+0 }')
  # shellcheck disable=SC2086
  set -- $r
  r1=$1
  r2=$2
  r3=$3
  # shellcheck disable=SC2086
  set -- $m
  l1=$1
  l2=$2
  l3=$3
  if [ "$r1" -gt "$l1" ]; then
    return 0
  fi
  if [ "$r1" -eq "$l1" ] && [ "$r2" -gt "$l2" ]; then
    return 0
  fi
  if [ "$r1" -eq "$l1" ] && [ "$r2" -eq "$l2" ] && [ "$r3" -gt "$l3" ]; then
    return 0
  fi
  if [ "$r1" -eq "$l1" ] && [ "$r2" -eq "$l2" ] && [ "$r3" -eq "$l3" ]; then
    case "$localv" in
      *-*) return 0 ;;
    esac
  fi
  return 1
}

os_days_at_least() {
  local a=$1 b=$2 n=$3 ea eb days
  ea=$(os_epoch "$a")
  eb=$(os_epoch "$b")
  days=$(( (eb - ea) / 86400 ))
  [ "$days" -ge "$n" ]
}

finding() {
  printf 'finding: %s\n' "$1"
  FINDINGS=1
}

check_link() {
  local path=$1 expected=$2 target skills
  if [ ! -e "$path" ] && [ ! -L "$path" ]; then
    finding "link: $path is missing"
    return 0
  fi
  if [ -L "$path" ]; then
    target=$(readlink "$path")
    if [ "$target" != "$expected" ]; then
      finding "link: $path points to $target, not $expected"
      return 0
    fi
    if ! (cd "$(dirname "$path")" && cd "$target") >/dev/null 2>&1; then
      finding "link: $path target is missing"
    fi
    return 0
  fi
  if [ -d "$path" ]; then
    if ! (cd "$(dirname "$path")" && cd "$expected") >/dev/null 2>&1; then
      finding "skills copy drift: $path"
      return 0
    fi
    skills=$(cd "$(dirname "$path")" && cd "$expected" && pwd)
    if ! diff -rq "$path" "$skills" >/dev/null 2>&1; then
      finding "skills copy drift: $path"
    fi
    return 0
  fi
  finding "link: $path is not a link"
}

check_link "$ROOT/.agents/skills" "../skills"
check_link "$ROOT/.claude/skills" "../skills"

if [ -d "$ROOT/areas" ]; then
  for area in "$ROOT"/areas/*; do
    [ -d "$area" ] || continue
    [ -f "$area/AGENTS.md" ] || continue
    base=$(basename "$area")
    check_link "$area/.agents/skills" "../skills"
    check_link "$area/.claude/skills" "../skills"
    if [ -d "$area/skills" ] && [ -d "$ROOT/skills" ]; then
      for skill in "$area"/skills/*; do
        [ -d "$skill" ] || continue
        name=$(basename "$skill")
        [ -d "$ROOT/skills/$name" ] || continue
        if ! diff -rq "$skill" "$ROOT/skills/$name" >/dev/null 2>&1; then
          finding "copy: areas/${base}/skills/${name} differs"
        fi
      done
    fi
  done
fi

PROFILE="$ROOT/company-profile.md"
if [ ! -f "$PROFILE" ]; then
  finding "level: company-profile.md is missing"
else
  LEVEL=$(os_fm_get "$PROFILE" level 2>/dev/null || true)
  case "$LEVEL" in
    solo|team|app) ;;
    "") finding "level: missing" ;;
    *) finding "level: $LEVEL" ;;
  esac

  HOST=$(os_fm_get "$PROFILE" host 2>/dev/null || true)
  case "$HOST" in
    none|github|forgejo) ;;
    "") finding "host: missing (add host: none to company-profile.md, or github or forgejo)" ;;
    *) finding "host: $HOST" ;;
  esac

  # Held mode (v1.1): the repos sit in an advisor firm's org (the holder) until handover.
  HOST_MODE=$(os_fm_get "$PROFILE" host_mode 2>/dev/null || true)
  HOST_MODE=${HOST_MODE:-own}
  case "$HOST_MODE" in
    own|held) ;;
    *) finding "host_mode: $HOST_MODE (own or held)" ;;
  esac
  if [ "$HOST_MODE" = "held" ]; then
    held_slug=$(os_fm_get "$PROFILE" company_slug 2>/dev/null || true)
    held_org=$(os_unquote "$(os_fm_get "$PROFILE" org 2>/dev/null || true)")
    held_holder=$(os_unquote "$(os_fm_get "$PROFILE" holder_org 2>/dev/null || true)")
    if [ -z "$held_holder" ]; then
      finding "held: holder_org is empty in company-profile.md"
    elif [ -n "$held_org" ] && [ "$held_org" != "$held_holder" ]; then
      finding "held: org (${held_org}) is not holder_org (${held_holder})"
    fi
    # Names: every repo of this company starts with the slug, so two companies in one
    # holder org never collide.
    for d in "$ROOT" "$ROOT"/areas/* "$ROOT"/users/*; do
      [ -e "$d/.git" ] || continue
      url=$(git -C "$d" remote get-url origin 2>/dev/null || true)
      [ -n "$url" ] || continue
      name=$(basename "$url" .git)
      case "$name" in
        "${held_slug}"-*) ;;
        *) finding "held: repo ${name} (${d#"$ROOT"/}) does not start with ${held_slug}-" ;;
      esac
    done
    # Owner on record: the holder's admin, until handover.
    held_owner=0
    for page in "$ROOT"/people/*.md; do
      [ -f "$page" ] || continue
      if [ "$(os_fm_get "$page" holder 2>/dev/null || true)" = "true" ] \
        && [ "$(os_fm_get "$page" role 2>/dev/null || true)" = "admin" ]; then
        held_owner=1
      fi
    done
    if [ "$held_owner" -eq 0 ] && { [ "$LEVEL" = "team" ] || [ "$LEVEL" = "app" ]; }; then
      finding "held: no owner on record: a people page with role: admin and holder: true"
    fi
    # No org-wide change: the host scripts here must refuse org settings and org secrets.
    if [ -f "$ROOT/skills/_host/lib.sh" ] && ! grep -q 'host_held_guard' "$ROOT/skills/_host/lib.sh"; then
      finding "held: skills/_host is older than held mode and could change the holder org's settings: run the upgrade refresh"
    fi
  fi

  SWITCHES=$(os_fm_get "$PROFILE" switches 2>/dev/null || true)
  # bots is the old name of automations: allowed for one release, with a notice below.
  allowed=" automations bots traces cloud-handoff mdx-reports benchmarks "
  if [ -f "$ROOT/scale.md" ]; then
    while IFS= read -r name; do
      [ -n "$name" ] || continue
      allowed="${allowed}${name} "
    done << EOF
$(awk -F'`' '/^\| `[^`]+` \|/ { print $2 }' "$ROOT/scale.md")
EOF
  fi
  SWITCHES=$(printf '%s' "$SWITCHES" | tr -d '[]' | tr ',' ' ')
  for sw in $SWITCHES; do
    sw=$(os_trim "$sw")
    [ -n "$sw" ] || continue
    if [ "$sw" = "dream" ]; then
      finding "switch: dream"
      continue
    fi
    case "$allowed" in
      *" ${sw} "*) ;;
      *) finding "switch: $sw" ;;
    esac
  done
fi

size_file() {
  local f=$1 n
  [ -f "$f" ] || return 0
  n=$(wc -c < "$f" | tr -d ' ')
  if [ "$n" -ge 10000 ]; then
    finding "size: ${f#"$ROOT"/}"
  fi
}

size_file "$ROOT/AGENTS.md"
size_file "$ROOT/CLAUDE.md"
size_file "$ROOT/company-rules.md"
size_file "$ROOT/review-rules.md"
if [ -d "$ROOT/automations" ]; then
  for automation in "$ROOT"/automations/*/AUTOMATION.md; do
    size_file "$automation"
  done
fi
# The old name of automations/ at the company root. Never users/<person>/bots/.
for automation in "$ROOT"/bots/*/BOT.md; do
  [ -f "$automation" ] || continue
  size_file "$automation"
done
if [ -d "$ROOT/areas" ]; then
  for area in "$ROOT"/areas/*; do
    [ -d "$area" ] || continue
    size_file "$area/AGENTS.md"
    size_file "$area/CLAUDE.md"
    size_file "$area/area-rules.md"
    size_file "$area/review-rules.md"
  done
fi

# Placeholders outside skills/. Skip .github/, at the root and in each area: workflow files
# use the actions form.
# Skip library/: the admin's private repo of copies, never edited.
# Skip memory/logs-archive/: it is history from v0 and nobody edits it.
ph=$(mktemp)
find "$ROOT" -type f \
  -not -path "$ROOT/skills/*" \
  -not -path "$ROOT/library/*" \
  -not -path "$ROOT/.github/*" \
  -not -path "$ROOT/areas/*/.github/*" \
  -not -path "$ROOT/memory/logs-archive/*" \
  -not -path "$ROOT/areas/*/memory/logs-archive/*" \
  -not -path "$ROOT/.git/*" \
  -not -path "$ROOT/areas/*/.git/*" \
  -not -path "$ROOT/users/*/.git/*" \
  | while IFS= read -r f; do
    # Bracket classes, so this line is not itself a placeholder.
    if grep -q '[{][{][^}]*[}][}]' "$f" 2>/dev/null; then
      printf 'finding: placeholder: %s\n' "${f#"$ROOT"/}"
    fi
  done > "$ph" || true
if [ -s "$ph" ]; then
  cat "$ph"
  FINDINGS=1
fi
rm -f "$ph"

if [ -f "$PROFILE" ]; then
  SLUG=$(os_fm_get "$PROFILE" company_slug 2>/dev/null || true)
  CNAME=$(os_company_name "$PROFILE")
  if [ -d "$ROOT/users" ]; then
    for prof in "$ROOT"/users/*/profile/PROFILE.md; do
      [ -f "$prof" ] || continue
      hit=0
      if [ -n "$SLUG" ] && grep -q -F "$SLUG" "$prof"; then
        hit=1
      fi
      case "$CNAME" in
        ""|*'{{'*) ;;
        *)
          if grep -q -F "$CNAME" "$prof"; then
            hit=1
          fi
          ;;
      esac
      if [ "$hit" -eq 1 ]; then
        finding "profile: ${prof#"$ROOT"/}"
      fi
    done
  fi
fi

if [ "$CI" -eq 0 ] && [ -f "$PROFILE" ]; then
  OS_VER=$(os_fm_get "$PROFILE" os_version 2>/dev/null || true)
  URL=${OS_VERSION_URL:-https://1610.sh/os/version}
  remote=""
  if remote=$(curl -fsS --max-time 5 "$URL" 2>/dev/null); then
    remote=$(printf '%s' "$remote" | tr -d '\r' | head -n 1)
    case "$remote" in
      unreleased|"") ;;
      *)
        if os_version_newer "$remote" "$OS_VER"; then
          printf 'notice: a newer os-foundation version exists: %s\n' "$remote"
        fi
        ;;
    esac
  fi

  LEVEL=$(os_fm_get "$PROFILE" level 2>/dev/null || true)
  # Held mode (v1.1): the repos sit in an advisor firm's org (the holder) until handover.
  HOST_MODE=$(os_fm_get "$PROFILE" host_mode 2>/dev/null || true)
  HOST_MODE=${HOST_MODE:-own}
  case "$HOST_MODE" in
    own|held) ;;
    *) finding "host_mode: $HOST_MODE (own or held)" ;;
  esac
  if [ "$HOST_MODE" = "held" ]; then
    held_slug=$(os_fm_get "$PROFILE" company_slug 2>/dev/null || true)
    held_org=$(os_unquote "$(os_fm_get "$PROFILE" org 2>/dev/null || true)")
    held_holder=$(os_unquote "$(os_fm_get "$PROFILE" holder_org 2>/dev/null || true)")
    if [ -z "$held_holder" ]; then
      finding "held: holder_org is empty in company-profile.md"
    elif [ -n "$held_org" ] && [ "$held_org" != "$held_holder" ]; then
      finding "held: org (${held_org}) is not holder_org (${held_holder})"
    fi
    # Names: every repo of this company starts with the slug, so two companies in one
    # holder org never collide.
    for d in "$ROOT" "$ROOT"/areas/* "$ROOT"/users/*; do
      [ -e "$d/.git" ] || continue
      url=$(git -C "$d" remote get-url origin 2>/dev/null || true)
      [ -n "$url" ] || continue
      name=$(basename "$url" .git)
      case "$name" in
        "${held_slug}"-*) ;;
        *) finding "held: repo ${name} (${d#"$ROOT"/}) does not start with ${held_slug}-" ;;
      esac
    done
    # Owner on record: the holder's admin, until handover.
    held_owner=0
    for page in "$ROOT"/people/*.md; do
      [ -f "$page" ] || continue
      if [ "$(os_fm_get "$page" holder 2>/dev/null || true)" = "true" ] \
        && [ "$(os_fm_get "$page" role 2>/dev/null || true)" = "admin" ]; then
        held_owner=1
      fi
    done
    if [ "$held_owner" -eq 0 ] && { [ "$LEVEL" = "team" ] || [ "$LEVEL" = "app" ]; }; then
      finding "held: no owner on record: a people page with role: admin and holder: true"
    fi
    # No org-wide change: the host scripts here must refuse org settings and org secrets.
    if [ -f "$ROOT/skills/_host/lib.sh" ] && ! grep -q 'host_held_guard' "$ROOT/skills/_host/lib.sh"; then
      finding "held: skills/_host is older than held mode and could change the holder org's settings: run the upgrade refresh"
    fi
  fi

  SWITCHES=$(os_fm_get "$PROFILE" switches 2>/dev/null || true)
  SWITCHES=$(printf '%s' "$SWITCHES" | tr -d '[]' | tr ',' ' ')
  automations_on=0
  for sw in $SWITCHES; do
    case "$(os_trim "$sw")" in
      automations) automations_on=1 ;;
      bots)
        # The old name of the switch. It still works for one release.
        automations_on=1
        printf '%s\n' "notice: switches: bots is the old name. Change it to automations in company-profile.md. The upgrade (--refresh) does this for you."
        ;;
    esac
  done
  for automation in "$ROOT"/bots/*/BOT.md; do
    [ -f "$automation" ] || continue
    printf '%s\n' "notice: bots/ at the company root is the old name of automations/. The upgrade (--refresh) renames it."
    break
  done
  if [ "$automations_on" -eq 0 ] && [ -n "$SLUG" ]; then
    state="$(os_config_dir "$SLUG")/state"
    mkdir -p "$state"
    today=$(os_today)
    if [ ! -f "$state/lint-first-use" ]; then
      printf '%s\n' "$today" > "$state/lint-first-use"
    fi
    # lint-bot-offer is the old name of this state file. The offer never shows twice.
    if [ ! -f "$state/lint-automation-offer" ] && [ ! -f "$state/lint-bot-offer" ]; then
      first=$(tr -d '\r\n' < "$state/lint-first-use")
      if os_days_at_least "$first" "$today" 14; then
        printf '%s\n' "offer: You have used this OS for two weeks. An automation can run jobs for you. Ask to add one."
        printf '%s\n' "$today" > "$state/lint-automation-offer"
      fi
    fi
  fi
fi

# Grok CLI: an untrusted folder loads none of its rules files. A notice, not a finding:
# trust is set on each computer, not in the repo. Only where grok is installed.
if [ "$CI" -eq 0 ] && [ -z "${OS_LINT_NO_GROK:-}" ] && os_have grok && os_have jq; then
  for d in "$ROOT" "$ROOT"/areas/*; do
    [ -d "$d" ] && [ -e "$d/.git" ] || continue
    trusted=$( (cd "$d" && grok inspect --json 2>/dev/null) | jq -r '.projectTrusted' 2>/dev/null || true)
    if [ "$trusted" = "false" ]; then
      rel=${d#"$ROOT"/}
      [ "$d" != "$ROOT" ] || rel="the company folder"
      printf 'notice: grok: %s is not trusted, so Grok reads none of its rules there. Start grok in that folder once and trust it.\n' "$rel"
    fi
  done
fi

# GitHub org settings: base permission "No permission", and members cannot make repos.
# Not with --ci: the check job's token cannot read them. Only an org owner sees them, so
# a person who is not an owner, or offline, gets one notice, not a finding.
if [ "$CI" -eq 0 ] && [ -z "${OS_LINT_NO_HOST:-}" ] && [ -f "$PROFILE" ] && os_have jq; then
  org_level=$(os_fm_get "$PROFILE" level 2>/dev/null || true)
  org_host=$(os_fm_get "$PROFILE" host 2>/dev/null || true)
  org_mode=$(os_fm_get "$PROFILE" host_mode 2>/dev/null || true)
  if [ "$org_mode" = "held" ]; then
    # The org settings are the holder's. Check instead that each repo has its own review
    # key: no org secret is used in held mode.
    if { [ "$org_level" = "team" ] || [ "$org_level" = "app" ]; } && org_bin=$(os_find_host "$ROOT" "$DIR"); then
      held_args=()
      while IFS= read -r r; do
        [ -n "$r" ] && held_args+=(--repo "$r")
      done << EOF
$(os_held_check_repos "$ROOT" "$(os_fm_get "$PROFILE" company_slug 2>/dev/null || true)")
EOF
      if held_json=$(OS_PROFILE="$PROFILE" OS_HOST_MODE=held bash "$org_bin" secret-exists OS_REVIEW_KEY ${held_args[@]+"${held_args[@]}"} 2>/dev/null); then
        held_missing=$(printf '%s' "$held_json" | jq -r '[.repos // {} | to_entries[] | select(.value != true) | .key] | join(", ")' 2>/dev/null || true)
        if [ -n "$held_missing" ]; then
          finding "held: no review key on ${held_missing}. Set it on each repo, never on the holder org: skills/_host/host.sh set-secret OS_REVIEW_KEY --repo <repo>"
        fi
      else
        printf '%s\n' "notice: held: could not read the repo review keys (sign in as a repo admin, or you are offline)"
      fi
    fi
  elif { [ "$org_level" = "team" ] || [ "$org_level" = "app" ]; } && [ "$org_host" = "github" ]; then
    org_name=$(os_fm_get "$PROFILE" org 2>/dev/null || true)
    org_url=$(os_fm_get "$PROFILE" host_url 2>/dev/null || true)
    org_page="${org_url:-https://github.com}"
    org_page="${org_page%/}/organizations/${org_name}/settings/member_privileges"
    org_base=unknown
    org_member=unknown
    if [ -n "$org_name" ] && org_bin=$(os_find_host "$ROOT" "$DIR") \
      && org_json=$(OS_PROFILE="$PROFILE" OS_HOST=github OS_ORG="$org_name" OS_HOST_URL="$org_url" \
        bash "$org_bin" org-settings 2>/dev/null); then
      org_base=$(printf '%s' "$org_json" | jq -r 'if (.base | type) == "string" then .base else "unknown" end' 2>/dev/null || printf 'unknown')
      org_member=$(printf '%s' "$org_json" | jq -r 'if .member_repos == true then "on" elif .member_repos == false then "off" else "unknown" end' 2>/dev/null || printf 'unknown')
    fi
    if [ "$org_base" = "unknown" ] || [ "$org_member" = "unknown" ]; then
      printf 'notice: org settings: could not read them (sign in as an org owner, or you are offline). An org owner checks them: %s\n' "$org_page"
    else
      if [ "$org_base" != "none" ]; then
        finding "org settings: base permission is ${org_base}, not \"No permission\": ${org_page}"
      fi
      if [ "$org_member" = "on" ]; then
        finding "org settings: members can make repos. Turn it off: ${org_page}"
      fi
    fi
  fi
fi

if [ "$FINDINGS" -ne 0 ]; then
  exit 1
fi
exit 0
