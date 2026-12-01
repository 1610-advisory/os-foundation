#!/bin/bash
# Held mode (v1.1): two made-up companies in one fake holder org. Names do not collide,
# no org-wide call is made (the fake gh fails on any org PATCH or org secret call in
# the holder org), lint checks held mode, and handover works: dry run, --go, --undo,
# --archive, the CODEOWNERS rewrite. The real GitHub adapter runs against the fake gh.
set -euo pipefail

here=$(CDPATH='' cd -- "$(dirname "$0")" && pwd)
# shellcheck disable=SC1091
. "$here/../team/common.sh"
root=$(team_root)
team_need git jq python3 tar
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

HOLDER="holder-co"
export FAKE_GH_DIR="$work/gh" FAKE_GIT_ROOT="$work/git"
mkdir -p "$work/bin" "$FAKE_GH_DIR" "$FAKE_GIT_ROOT"
cat > "$work/bin/gh" << EOF
#!/bin/bash
exec python3 -I "$here/fake_gh_holder.py" "\$@"
EOF
chmod 700 "$work/bin/gh"
export PATH="$work/bin:$PATH"
export HOME="$work/home" XDG_CONFIG_HOME="$work/home/.config" OS_JOBS_DIR="$work/jobs"
export OS_GIT_NAME="Test" OS_GIT_EMAIL="test@example.test"
export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.test GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.test
mkdir -p "$HOME"
unset OS_HOST_SH OS_HOST_BIN GH_TOKEN GITHUB_TOKEN OS_HOST OS_ORG OS_HOST_URL OS_HOST_MODE OS_PROFILE OS_SLUG || true

# The holder org (Team plan, hal is an owner) and two company orgs for handover.
python3 - "$FAKE_GH_DIR/state.json" "$HOLDER" << 'PY'
import json, sys
path, holder = sys.argv[1], sys.argv[2]
org = lambda members: {"plan": "team", "members": members, "repos": {}, "teams": {}, "secrets": []}
json.dump({
    "login": "holder-admin",
    "scopes": "repo, admin:org, workflow",
    "held_orgs": [holder],
    "orgs": {
        holder: org({"holder-admin": "admin"}),
        "acme-own": org({"holder-admin": "admin", "acme-admin": "admin"}),
        "acme-own2": org({"holder-admin": "admin", "acme-admin": "admin"}),
        "acme-nope": org({"holder-admin": "admin", "acme-admin": "member"}),
    },
}, open(path, "w"))
PY

state() {
  python3 - "$FAKE_GH_DIR/state.json" "$@" << 'PY'
import json, sys
s = json.load(open(sys.argv[1]))
print(eval(sys.argv[2], {"s": s}))
PY
}

no_org_calls() {
  if [ -s "$FAKE_GH_DIR/forbidden.log" ]; then
    team_fail "$1: an org-wide call reached the holder org: $(cat "$FAKE_GH_DIR/forbidden.log")"
  fi
  if grep -E -- "--method PATCH .*orgs/${HOLDER}\$" "$FAKE_GH_DIR/gh.log" >/dev/null; then
    team_fail "$1: an org PATCH was sent"
  fi
}

# A solo company folder from the template, with one area.
make_company() {
  local slug=$1 dest="$work/$1"
  mkdir -p "$dest"
  cp -R "$root/template/." "$dest/"
  python3 - "$dest/company-profile.md" "$slug" << 'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text().replace("{{COMPANY_SLUG}}", sys.argv[2]).replace("{{COMPANY_NAME}}", "Acme Co")
p.write_text(t)
PY
  git -C "$dest" init -q -b main
  git -C "$dest" add -A
  git -C "$dest" commit -q -m "Company OS: start"
  mkdir -p "$dest/areas/marketing"
  printf '%s\n' "# marketing" > "$dest/areas/marketing/AGENTS.md"
  printf '%s\n' "Plan for spring." > "$dest/areas/marketing/plan.md"
  git -C "$dest/areas/marketing" init -q -b main
  git -C "$dest/areas/marketing" add -A
  git -C "$dest/areas/marketing" commit -q -m "Area: start"
}

answers() {
  local slug=$1 file="$work/$1.answers"
  cat > "$file" << EOF
root=$work/$slug
host=github
host_url=file://$FAKE_GIT_ROOT
host_mode=held
holder_org=$HOLDER
sync_engine=true
person.hal.name=Hal Holder
person.hal.github=holder-admin
person.hal.role=admin
person.hal.holder=true
person.hal.areas=marketing
EOF
  printf '%s\n' "$file"
}

team_on() {
  local slug=$1
  set +e
  bash "$work/$slug/skills/add-teammate/team-on.sh" --answers "$(answers "$slug")" >"$work/$slug.out" 2>"$work/$slug.err"
  rc=$?
  set -e
  [ "$rc" -eq 0 ] || team_fail "team-on $slug exit $rc: $(cat "$work/$slug.err") $(tail -5 "$work/$slug.out")"
}

# 0. The answers file is trusted: add-teammate says who may write holder=true.
# shellcheck disable=SC2016  # the backticks are text in the SKILL
grep -q 'trust `person.<slug>.holder=true` in the answers file: only the holder.s owner writes it' "$root/template/skills/add-teammate/SKILL.md" \
  || team_fail "add-teammate SKILL does not say who may write holder=true"

# 1. team-on in held mode: no org-wide call, slug names, owner on record.
make_company acme
team_on acme
no_org_calls "team-on acme"
grep -qx "org settings: held mode, not changed (they belong to the holder org ${HOLDER})" "$work/acme.out" \
  || team_fail "no held org settings line: $(grep 'org settings' "$work/acme.out")"
grep -q "review-command: OS_HOST=github OS_ORG=${HOLDER} OS_HOST_MODE=held skills/_host/host.sh set-secret OS_REVIEW_KEY --repo acme-os --repo acme-marketing " "$work/acme.out" \
  || team_fail "review command is not per repo: $(grep review-command "$work/acme.out")"
[ "$(state "sorted(s['orgs']['$HOLDER']['repos'])")" = "['acme-marketing', 'acme-os', 'acme-user-hal']" ] \
  || team_fail "acme repos: $(state "sorted(s['orgs']['$HOLDER']['repos'])")"
[ "$(state "sorted(s['orgs']['$HOLDER']['teams'])")" = "['acme-area-marketing', 'acme-company']" ] \
  || team_fail "acme teams: $(state "sorted(s['orgs']['$HOLDER']['teams'])")"
p="$work/acme/company-profile.md"
grep -qx 'host_mode: held' "$p" || team_fail "profile host_mode"
grep -qx "holder_org: ${HOLDER}" "$p" || grep -qx "holder_org: \"${HOLDER}\"" "$p" || team_fail "profile holder_org: $(grep holder_org "$p")"
grep -qx "org: ${HOLDER}" "$p" || team_fail "profile org"
grep -qx 'holder: true' "$work/acme/people/Hal Holder.md" || team_fail "hal page has no holder: true"
grep -q '^\*\*/AGENTS.md @holder-admin$' "$work/acme/.github/CODEOWNERS" || team_fail "CODEOWNERS does not name the holder's owner"

# 2. A second company in the same holder org: its own names, nothing shared.
make_company acmeb
team_on acmeb
no_org_calls "team-on acmeb"
[ "$(state "sorted(s['orgs']['$HOLDER']['teams'])")" = "['acme-area-marketing', 'acme-company', 'acmeb-area-marketing', 'acmeb-company']" ] \
  || team_fail "teams collide: $(state "sorted(s['orgs']['$HOLDER']['teams'])")"
[ "$(state "s['orgs']['$HOLDER']['teams']['acme-company']['repos']")" = "['acme-os']" ] || team_fail "acme-company grants more than acme-os"
[ "$(state "s['orgs']['$HOLDER']['teams']['acmeb-company']['repos']")" = "['acmeb-os']" ] || team_fail "acmeb-company grants more than acmeb-os"
[ "$(state "s['orgs']['$HOLDER']['teams']['acmeb-area-marketing']['repos']")" = "['acmeb-marketing']" ] || team_fail "acmeb area team"

# 2b. A slug with a "-" in it: acme-labs starts with "acme-". Its repos and teams are
# never acme's.
make_company acme-labs
team_on acme-labs
no_org_calls "team-on acme-labs"
[ "$(state "sorted(s['orgs']['$HOLDER']['teams'])")" = "['acme-area-marketing', 'acme-company', 'acme-labs-area-marketing', 'acme-labs-company', 'acmeb-area-marketing', 'acmeb-company']" ] \
  || team_fail "teams with acme-labs: $(state "sorted(s['orgs']['$HOLDER']['teams'])")"
[ "$(state "s['orgs']['$HOLDER']['teams']['acme-labs-company']['repos']")" = "['acme-labs-os']" ] || team_fail "acme-labs-company grants more than acme-labs-os"

# A held team never takes the plain name, even where a plain team grants this repo.
(
  # shellcheck disable=SC1091
  . "$root/template/skills/add-teammate/lib.sh"
  # The upgrade's review line, as upgrade.sh builds it from the profile: one --repo per
  # repo that runs the checks, never the holder org (upgrade SKILL and CLI say so).
  # shellcheck disable=SC2046
  line=$(OS_PROFILE="$work/acme/company-profile.md" os_review_command github "$HOLDER" "" $(os_held_check_repos "$work/acme" acme))
  [ "$line" = "review-command: OS_HOST=github OS_ORG=${HOLDER} OS_HOST_MODE=held skills/_host/host.sh set-secret OS_REVIEW_KEY --repo acme-os --repo acme-marketing (it asks for the key and does not show it)" ] \
    || team_fail "upgrade review line: $line"
  # shellcheck disable=SC2034  # read by os_team_names in lib.sh
  OS_HOST_MODE=held
  os_team_names acme
  [ "$(os_team_company) $(os_team_area finance)" = "acme-company acme-area-finance" ] || team_fail "held names: $(os_team_company)"
)

# 3. The review key: per repo in held mode. Never on the holder org.
host() {
  (cd "$work/acme" && bash skills/_host/host.sh "$@")
}
set +e
printf 'k-123\n' | host set-secret OS_REVIEW_KEY >"$work/s.out" 2>"$work/s.err"
rc=$?
set -e
[ "$rc" -eq 1 ] || team_fail "org secret in held mode: exit $rc"
grep -q 'held mode: an org secret is readable from every repo in the holder org' "$work/s.err" || team_fail "org secret line: $(cat "$work/s.err")"
set +e
host secret-exists OS_REVIEW_KEY >/dev/null 2>&1
rc1=$?
host org-lock >/dev/null 2>"$work/l.err"
rc2=$?
printf 'k-123\n' | host set-secret OS_REVIEW_KEY --repo acmeb-os >/dev/null 2>"$work/o.err"
rc3=$?
set -e
[ "$rc1" -eq 1 ] || team_fail "org secret-exists in held mode: exit $rc1"
if ! { [ "$rc2" -eq 1 ] && grep -q 'held mode: the org settings belong to the holder org' "$work/l.err"; }; then team_fail "org-lock in held mode: exit $rc2"; fi
if ! { [ "$rc3" -eq 1 ] && grep -q "held mode: repo acmeb-os is not one of this company's repos" "$work/o.err"; }; then team_fail "another company's repo took the key: exit $rc3"; fi
no_org_calls "secret guard"
printf 'k-123\n' | host set-secret OS_REVIEW_KEY --repo acme-os --repo acme-marketing > "$work/set.json"
[ "$(jq -c .repos "$work/set.json")" = '["acme-os","acme-marketing"]' ] || team_fail "set-secret repos: $(cat "$work/set.json")"
host secret-exists OS_REVIEW_KEY --repo acme-os --repo acme-marketing > "$work/ex.json"
[ "$(jq -c . "$work/ex.json")" = '{"exists":true,"repos":{"acme-os":true,"acme-marketing":true}}' ] || team_fail "secret-exists: $(cat "$work/ex.json")"
[ "$(state "s['orgs']['$HOLDER']['secrets']")" = "[]" ] || team_fail "a secret reached the holder org"
grep -q 'k-123' "$FAKE_GH_DIR/gh.log" && team_fail "the key is in the gh argv log"
no_org_calls "set-secret"
# acme-labs-os starts with "acme-", but it is not acme's repo.
set +e
printf 'k-123\n' | host set-secret OS_REVIEW_KEY --repo acme-labs-os >/dev/null 2>"$work/dl.err"
rc=$?
set -e
if ! { [ "$rc" -eq 1 ] && grep -q "held mode: repo acme-labs-os is not one of this company's repos" "$work/dl.err"; }; then
  team_fail "acme took the key for acme-labs-os: exit $rc $(cat "$work/dl.err")"
fi
[ "$(state "s['orgs']['$HOLDER']['repos']['acme-labs-os']['secrets']")" = "[]" ] || team_fail "a key reached acme-labs-os"
# The environment never turns held mode off, and held mode never goes on with no slug.
set +e
OS_HOST_MODE=own host org-lock >/dev/null 2>"$work/e1.err"
rc1=$?
OS_SLUG="" host secret-exists OS_REVIEW_KEY --repo acmeb-os >/dev/null 2>"$work/e2.err"
rc2=$?
set -e
if ! { [ "$rc1" -eq 1 ] && grep -q 'held mode: the org settings belong to the holder org' "$work/e1.err"; }; then
  team_fail "OS_HOST_MODE=own turned held mode off: exit $rc1 $(cat "$work/e1.err")"
fi
if ! { [ "$rc2" -eq 1 ] && grep -q "held mode: repo acmeb-os is not one of this company's repos" "$work/e2.err"; }; then
  team_fail "OS_SLUG= changed the held slug: exit $rc2 $(cat "$work/e2.err")"
fi
# The slug comes from the profile in held mode: OS_SLUG never makes acme-labs-os acme's.
set +e
OS_SLUG=acme-labs host repo-access acme-labs-os >/dev/null 2>"$work/e4.err"
rc4=$?
set -e
if ! { [ "$rc4" -eq 1 ] && grep -q "held mode: repo acme-labs-os is not one of this company's repos (acme-os" "$work/e4.err"; }; then
  team_fail "OS_SLUG=acme-labs took acme-labs-os from acme's folder: exit $rc4 $(cat "$work/e4.err")"
fi
# Held mode with no slug anywhere stops.
sed 's/^company_slug: .*/company_slug: {{COMPANY_SLUG}}/' "$work/acme/company-profile.md" > "$work/noslug-profile.md"
mkdir -p "$work/noslug/skills"
cp "$work/noslug-profile.md" "$work/noslug/company-profile.md"
cp -R "$work/acme/skills/_host" "$work/noslug/skills/_host"
set +e
(cd "$work/noslug" && OS_SLUG="" bash skills/_host/host.sh repo-access acme-os) >/dev/null 2>"$work/e5.err"
rc5=$?
set -e
if ! { [ "$rc5" -eq 1 ] && grep -q 'held mode: company_slug is not set' "$work/e5.err"; }; then
  team_fail "held mode with no slug went on: exit $rc5 $(cat "$work/e5.err")"
fi
[ "$(OS_HOST_MODE=own OS_PROFILE="$work/acme/company-profile.md" bash -c '. "$1"; os_host_mode' _ "$work/acme/skills/add-teammate/lib.sh")" = "held" ] \
  || team_fail "os_host_mode: OS_HOST_MODE=own turned held mode off"
sed 's/^host_mode=held$/host_mode=own/' "$(answers acme)" > "$work/acme-own.answers"
set +e
bash "$work/acme/skills/add-teammate/team-on.sh" --answers "$work/acme-own.answers" >/dev/null 2>"$work/e3.err"
rc3=$?
set -e
if ! { [ "$rc3" -eq 2 ] && grep -q 'only skills/handover switches it to own' "$work/e3.err"; }; then
  team_fail "team-on switched held mode off: exit $rc3 $(cat "$work/e3.err")"
fi
grep -qx 'host_mode: held' "$work/acme/company-profile.md" || team_fail "the profile left held mode"
no_org_calls "held mode from the environment"
# host_mode is read in lower case with no spaces around it: "Held" is held. Any other
# value stops (exit 1): a typo never turns the held checks off.
hm_dir() {
  mkdir -p "$work/hm-$1/skills"
  sed "s/^host_mode: .*/host_mode: $2/" "$work/acme/company-profile.md" > "$work/hm-$1/company-profile.md"
  cp -R "$work/acme/skills/_host" "$work/hm-$1/skills/_host"
}
hm_dir cap "Held"
hm_dir bad "held-mode"
hm_dir x "x"
mark=$(wc -l < "$FAKE_GH_DIR/gh.log")
set +e
(cd "$work/hm-cap" && bash skills/_host/host.sh create-repo other-os) >/dev/null 2>"$work/m1.err"
rc1=$?
(cd "$work/hm-bad" && bash skills/_host/host.sh create-repo other-os) >/dev/null 2>"$work/m2.err"
rc2=$?
(cd "$work/hm-x" && bash skills/_host/host.sh create-repo other-os) >/dev/null 2>"$work/m3.err"
rc3=$?
OS_HOST_MODE=bogus host create-repo other-os >/dev/null 2>"$work/m4.err"
rc4=$?
set -e
if ! { [ "$rc1" -eq 1 ] && grep -q "held mode: repo other-os is not one of this company's repos" "$work/m1.err"; }; then
  team_fail "host_mode: Held was not held mode: exit $rc1 $(cat "$work/m1.err")"
fi
for n in 2 3; do
  eval "rc=\$rc$n"
  if ! { [ "$rc" -eq 1 ] && grep -q 'host_mode in company-profile.md is not own or held' "$work/m$n.err"; }; then
    team_fail "a bad host_mode did not stop the host: exit $rc $(cat "$work/m$n.err")"
  fi
done
if ! { [ "$rc4" -eq 1 ] && grep -q 'OS_HOST_MODE is not own or held' "$work/m4.err"; }; then
  team_fail "a bad OS_HOST_MODE did not stop the host: exit $rc4 $(cat "$work/m4.err")"
fi
tail -n +"$((mark + 1))" "$FAKE_GH_DIR/gh.log" | grep -q 'other-os' && team_fail "a bad host_mode sent a call: $(tail -n +"$((mark + 1))" "$FAKE_GH_DIR/gh.log")"
[ "$(state "'other-os' in s['orgs']['$HOLDER']['repos']")" = "False" ] || team_fail "a bad host_mode made other-os in the holder org"
# add-teammate reads it the same way: Held is held; a bad value keeps the held checks
# on and stops the run.
# shellcheck disable=SC2016  # $1 expands in the inner shell
[ "$(OS_PROFILE="$work/hm-cap/company-profile.md" bash -c '. "$1"; os_host_mode' _ "$work/acme/skills/add-teammate/lib.sh")" = "held" ] \
  || team_fail "os_host_mode: Held is not held"
set +e
# shellcheck disable=SC2016  # $1 expands in the inner shell
m5=$(OS_PROFILE="$work/hm-bad/company-profile.md" bash -c '. "$1"; os_host_mode' _ "$work/acme/skills/add-teammate/lib.sh" 2>/dev/null)
rc5=$?
# shellcheck disable=SC2016  # $1 expands in the inner shell
OS_PROFILE="$work/hm-x/company-profile.md" bash -c '. "$1"; os_require_host_mode; echo went-on' _ "$work/acme/skills/add-teammate/lib.sh" >"$work/m6.out" 2>"$work/m6.err"
rc6=$?
set -e
if ! { [ "$rc5" -eq 1 ] && [ "$m5" = "held" ]; }; then team_fail "os_host_mode: held-mode gave ${m5}, exit $rc5"; fi
if ! { [ "$rc6" -eq 1 ] && ! grep -q went-on "$work/m6.out"; }; then team_fail "os_require_host_mode went on with host_mode x: exit $rc6"; fi
cp -R "$work/acme/skills/lint" "$work/acme/skills/add-teammate" "$work/hm-bad/skills/"
(OS_LINT_NO_HOST=1 bash "$work/hm-bad/skills/lint/lint.sh" --root "$work/hm-bad" 2>&1 || true) | grep -q 'finding: host_mode: held-mode (own or held)' \
  || team_fail "lint: no finding for host_mode: held-mode"
# A repo named as the first argument is checked the same way.
for args in "grant acmeb-os holder-x write" "revoke acme-labs-os holder-admin" "user-access acmeb-os holder-admin" \
  "archive-repo acme-labs-os" "cancel-invites holder-admin acmeb-os"; do
  set +e
  # shellcheck disable=SC2086
  host $args >/dev/null 2>"$work/p.err"
  rc=$?
  set -e
  if ! { [ "$rc" -eq 1 ] && grep -q "is not one of this company's repos" "$work/p.err"; }; then
    team_fail "held mode: ${args} reached another company's repo: exit $rc $(cat "$work/p.err")"
  fi
done
[ "$(state "s['orgs']['$HOLDER']['repos']['acmeb-os']['collaborators'].get('holder-x')")" = "None" ] || team_fail "a grant reached acmeb-os"
[ "$(state "s['orgs']['$HOLDER']['repos']['acme-labs-os']['archived']")" = "False" ] || team_fail "acme archived acme-labs-os"
host user-access acme-os holder-admin >/dev/null || team_fail "held mode: user-access on acme's own repo was refused"
# Every verb of both adapters is a row in the held verb table (an allow list), and none
# reaches acme-labs from acme's folder. The list comes from the adapters' dispatch, so a
# new verb with no row breaks this test.
held_rows=$(awk '/^host_held_guard\(\)/,/^}/' "$work/acme/skills/_host/lib.sh" \
  | grep -E '^    [a-z][a-z-]*(\|[a-z-]*)*(\)|\|\\)$' | tr -d ' )\134' | tr '|' '\n' | grep . | sort -u)
# shellcheck disable=SC2016  # $VERB is text in the sed pattern
verbs=$(for a in github forgejo; do
  sed -n '/^case "\$VERB" in$/,/^esac$/p' "$work/acme/skills/_host/${a}.sh" | sed -n 's/^  \([a-z-]*\)) .*/\1/p'
done | sort -u)
[ "$(printf '%s\n' "$verbs" | grep -c .)" -ge 30 ] || team_fail "held verbs: the adapter dispatch list is short: ${verbs}"
verb_args() {
  case "$1" in
    invites|cancel-invites) printf '%s' "holder-admin acme-labs-os" ;;
    grant) printf '%s' "acme-labs-os holder-admin write" ;;
    revoke|user-access) printf '%s' "acme-labs-os holder-admin" ;;
    auto-merge|auto-merge-off|close-pr|pr-status|pr-comment) printf '%s' "acme-labs-os 1" ;;
    open-pr) printf '%s' "acme-labs-os --head x --title t" ;;
    set-secret|secret-exists) printf '%s' "OS_REVIEW_KEY --repo acme-labs-os" ;;
    team-create|team-repos) printf '%s' "acme-labs-company" ;;
    team-add|team-remove) printf '%s' "acme-labs-company holder-admin" ;;
    delete-repo) printf '%s' "acme-labs-os --yes-test-only" ;;
    org-membership|org-remove) printf '%s' "holder-admin" ;;
    whoami|get-token|my-membership|plan-check|org-lock|org-settings|org-repos) ;;
    create-repo|repo-access|protect|unprotect|archive-repo|open-prs|drop-logs|purge-request) printf '%s' "acme-labs-os" ;;
    *) return 1 ;;
  esac
}
mark=$(wc -l < "$FAKE_GH_DIR/gh.log")
for v in $verbs; do
  printf '%s\n' "$held_rows" | grep -qx -- "$v" || team_fail "held verbs: ${v} has no row in host_held_guard"
  args=$(verb_args "$v") || team_fail "held verbs: ${v} has no case in this test"
  set +e
  # shellcheck disable=SC2086
  host "$v" $args </dev/null >/dev/null 2>"$work/v.err"
  rc=$?
  set -e
  case "$v" in
    whoami|get-token|my-membership|org-membership|plan-check) ;;
    *)
      if ! { [ "$rc" -eq 1 ] && grep -q 'held mode: ' "$work/v.err"; }; then
        team_fail "held mode: ${v} $(verb_args "$v") was not refused: exit $rc $(cat "$work/v.err")"
      fi
      ;;
  esac
done
for args in "grant acme-os team:acme-labs-company write" "revoke acme-os team:acme-labs-company" "invites holder-admin"; do
  set +e
  # shellcheck disable=SC2086
  host $args >/dev/null 2>"$work/v.err"
  rc=$?
  set -e
  if ! { [ "$rc" -eq 1 ] && grep -q 'held mode: ' "$work/v.err"; }; then
    team_fail "held mode: ${args} was not refused: exit $rc $(cat "$work/v.err")"
  fi
done
if tail -n +"$((mark + 1))" "$FAKE_GH_DIR/gh.log" | grep -E -q 'acme-labs|--method (POST|PUT|PATCH|DELETE)|-X (POST|PUT|PATCH|DELETE)'; then
  team_fail "held verbs: a call was sent: $(tail -n +"$((mark + 1))" "$FAKE_GH_DIR/gh.log" | grep -E 'acme-labs|POST|PUT|PATCH|DELETE')"
fi
no_org_calls "held verb table"
host team-repos acme-company >/dev/null || team_fail "held mode: team-repos on acme's own team was refused"
# GitHub repo and team names do not care about case: ACME-OS is acme-os, and
# ACME-LABS-OS is still the other company's repo.
for args in "repo-access ACME-OS" "protect Acme-Marketing" "team-repos ACME-Company" "user-access acme-USER-hal holder-admin"; do
  # shellcheck disable=SC2086
  HOST_DRY_RUN=1 host $args >/dev/null 2>"$work/c.err" || team_fail "held mode: ${args} was refused: $(cat "$work/c.err")"
done
for args in "repo-access ACME-LABS-OS" "protect Acme-Labs-Os" "team-repos ACME-LABS-COMPANY" "repo-access ACME-labs-marketing"; do
  set +e
  # shellcheck disable=SC2086
  HOST_DRY_RUN=1 host $args >/dev/null 2>"$work/c.err"
  rc=$?
  set -e
  if ! { [ "$rc" -eq 1 ] && grep -q 'held mode: ' "$work/c.err"; }; then
    team_fail "held mode: ${args} was taken as acme's: exit $rc $(cat "$work/c.err")"
  fi
done
# shellcheck disable=SC1091
(. "$work/acme/skills/add-teammate/lib.sh"; os_held_company_repo "$work/acme" acme ACME-Marketing && ! os_held_company_repo "$work/acme" ACME Acme-Labs-OS) \
  || team_fail "os_held_company_repo: names in another case"

# 3b. add-person in held mode: only a holder person; their page says holder: true, so
# handover never moves it. Pull requests are stubbed; every other call is the real adapter.
cat > "$work/bin/host-stub.sh" << EOF
#!/bin/bash
case "\$1" in
  open-pr) printf '%s\n' '{"number":7,"url":"http://example.test/7"}'; exit 0 ;;
  auto-merge|auto-merge-off|close-pr|pr-comment) printf '%s\n' '{"ok":true}'; exit 0 ;;
esac
exec bash "$work/acme/skills/_host/host.sh" "\$@"
EOF
chmod 700 "$work/bin/host-stub.sh"
add_person() {
  set +e
  (cd "$work/acme" && OS_HOST_SH="$work/bin/host-stub.sh" bash skills/add-teammate/add-person.sh --answers "$1") >"$work/ap.out" 2>"$work/ap.err"
  aprc=$?
  set -e
}
cat > "$work/cy.answers" << EOF
root=$work/acme
person.cy.name=Cy Company
person.cy.github=acme-cy
person.cy.role=writer
person.cy.areas=marketing
EOF
add_person "$work/cy.answers"
if ! { [ "$aprc" -eq 2 ] && grep -q 'only a holder person gets access until handover' "$work/ap.err"; }; then
  team_fail "add-person took a company person in held mode: exit $aprc $(cat "$work/ap.err")"
fi
[ "$(state "'acme-user-cy' in s['orgs']['$HOLDER']['repos']")" = "False" ] || team_fail "add-person made a workspace for a refused person"
cat > "$work/kim.answers" << EOF
root=$work/acme
person.kim.name=Kim Holder
person.kim.github=holder-kim
person.kim.role=writer
person.kim.holder=true
person.kim.areas=marketing
EOF
add_person "$work/kim.answers"
[ "$aprc" -eq 0 ] || team_fail "add-person kim exit $aprc: $(cat "$work/ap.err") $(tail -5 "$work/ap.out")"
no_org_calls "add-person"
git -C "$work/acme" fetch -q origin
git -C "$work/acme" show "origin/rules/hal/add-kim:people/Kim Holder.md" | grep -qx 'holder: true' \
  || team_fail "add-person: kim's page has no holder: true"
[ "$(state "sorted(s['orgs']['$HOLDER']['teams'])")" = "['acme-area-marketing', 'acme-company', 'acme-labs-area-marketing', 'acme-labs-company', 'acmeb-area-marketing', 'acmeb-company']" ] \
  || team_fail "add-person teams: $(state "sorted(s['orgs']['$HOLDER']['teams'])")"
[ "$(state "'holder-kim' in s['orgs']['$HOLDER']['teams']['acme-area-marketing']['members']")" = "True" ] || team_fail "kim is not on acme-area-marketing"
[ "$(state "'holder-kim' in s['orgs']['$HOLDER']['teams']['acmeb-area-marketing']['members']")" = "False" ] || team_fail "kim reached the other company's team"
git -C "$work/acme" merge -q --ff-only origin/rules/hal/add-kim
git -C "$work/acme" push -q origin main

# 3c. remove-teammate in held mode: only this company's teams and repos. Kim also works
# for the other company and stays in the holder org: that access must stay.
python3 - "$FAKE_GH_DIR/state.json" "$HOLDER" << 'PY'
import json, sys
path, holder = sys.argv[1], sys.argv[2]
s = json.load(open(path))
o = s["orgs"][holder]
o["members"]["holder-kim"] = "member"
o["repos"]["acmeb-os"]["collaborators"]["holder-kim"] = "push"
o["teams"]["acmeb-company"]["members"].append("holder-kim")
o["repos"]["acme-labs-os"]["collaborators"]["holder-kim"] = "push"
o["teams"]["acme-labs-company"]["members"].append("holder-kim")
json.dump(s, open(path, "w"))
PY
mark=$(wc -l < "$FAKE_GH_DIR/gh.log")
set +e
(cd "$work/acme" && OS_HOST_SH="$work/bin/host-stub.sh" OS_RECHECK_WAIT=0 bash skills/remove-teammate/remove.sh --person kim --date 2026-12-01) \
  >"$work/rm.out" 2>"$work/rm.err"
rmrc=$?
set -e
[ "$rmrc" -eq 0 ] || team_fail "remove kim exit $rmrc: $(cat "$work/rm.err") $(tail -5 "$work/rm.out")"
grep -qx 'remove: ok' "$work/rm.out" || team_fail "remove: no remove: ok: $(tail -5 "$work/rm.out")"
grep -qx 'revoked: kim (repo access removed; holder org membership not changed)' "$work/rm.out" \
  || team_fail "remove: held revoked line: $(grep '^revoked:' "$work/rm.out")"
grep -q "^org: held mode. holder-kim stays in the holder org ${HOLDER}" "$work/rm.out" || team_fail "remove: no held org line"
grep -qx "org repos: held mode, not checked. A direct grant on a repo that is no longer a known area of this company (not in areas/ or on a people page) is not checked: the holder's owner checks those by hand." "$work/rm.out" \
  || team_fail "remove: no held org repos line"
no_org_calls "remove-teammate"
tail -n +"$((mark + 1))" "$FAKE_GH_DIR/gh.log" | grep -E -q 'acmeb-|acme-labs-' && team_fail "remove touched another company: $(tail -n +"$((mark + 1))" "$FAKE_GH_DIR/gh.log" | grep -E 'acmeb-|acme-labs-')"
[ "$(state "s['orgs']['$HOLDER']['repos']['acme-labs-os']['collaborators'].get('holder-kim')")" = "push" ] || team_fail "remove revoked kim on acme-labs-os"
[ "$(state "'holder-kim' in s['orgs']['$HOLDER']['teams']['acme-labs-company']['members']")" = "True" ] || team_fail "remove took kim off acme-labs-company"
[ "$(state "s['orgs']['$HOLDER']['members'].get('holder-kim')")" = "member" ] || team_fail "remove took kim out of the holder org"
[ "$(state "s['orgs']['$HOLDER']['repos']['acmeb-os']['collaborators'].get('holder-kim')")" = "push" ] || team_fail "remove revoked kim on the other company's repo"
[ "$(state "'holder-kim' in s['orgs']['$HOLDER']['teams']['acmeb-company']['members']")" = "True" ] || team_fail "remove took kim off the other company's team"
[ "$(state "'holder-kim' in s['orgs']['$HOLDER']['teams']['acme-company']['members']")" = "False" ] || team_fail "kim is still on acme-company"
[ "$(state "'holder-kim' in s['orgs']['$HOLDER']['teams']['acme-area-marketing']['members']")" = "False" ] || team_fail "kim is still on acme-area-marketing"
[ "$(state "s['orgs']['$HOLDER']['repos']['acme-user-kim']['archived']")" = "True" ] || team_fail "kim's workspace is not archived"
# The host refuses the org-wide steps in held mode, before any call.
set +e
host org-remove holder-kim >/dev/null 2>"$work/or.err"
rc1=$?
host cancel-invites holder-kim >/dev/null 2>"$work/ci.err"
rc2=$?
set -e
if ! { [ "$rc1" -eq 1 ] && grep -q 'held mode: the person is in the holder org for other companies too' "$work/or.err"; }; then team_fail "org-remove in held mode: exit $rc1"; fi
if ! { [ "$rc2" -eq 1 ] && grep -q 'held mode: the org invites belong to the holder org' "$work/ci.err"; }; then team_fail "org cancel-invites in held mode: exit $rc2"; fi
no_org_calls "org-remove guard"

# 4. Lint in held mode.
lint_held() {
  (cd "$work/acme" && bash skills/lint/lint.sh --root "$work/acme" 2>&1 || true) | grep 'held' || true
}
out=$(lint_held)
[ -z "$out" ] || team_fail "lint held findings on a good folder: $out"
git -C "$work/acmeb/areas/marketing" remote set-url origin "file://$FAKE_GIT_ROOT/$HOLDER/marketing.git"
out=$( (bash "$work/acmeb/skills/lint/lint.sh" --root "$work/acmeb" 2>&1 || true) | grep 'held:' || true)
printf '%s\n' "$out" | grep -q 'held: repo marketing (areas/marketing) is not acmeb-marketing' || team_fail "lint: no slug finding: $out"
[ "$(printf '%s\n' "$out" | grep -c 'held: repo marketing')" = "1" ] || team_fail "lint: the slug finding is printed more than once: $out"
printf '%s\n' "$out" | grep -q 'held: no review key on acmeb-os, acmeb-marketing' || team_fail "lint: no repo key finding: $out"
git -C "$work/acmeb/areas/marketing" remote set-url origin "file://$FAKE_GIT_ROOT/$HOLDER/acmeb-marketing.git"
# acme-labs-marketing starts with "acme-", but it is not acme's area repo.
git -C "$work/acme/areas/marketing" remote set-url origin "file://$FAKE_GIT_ROOT/$HOLDER/acme-labs-marketing.git"
out=$( (OS_LINT_NO_HOST=1 bash "$work/acme/skills/lint/lint.sh" --root "$work/acme" 2>&1 || true) | grep 'held:' || true)
printf '%s\n' "$out" | grep -q 'held: repo acme-labs-marketing (areas/marketing) is not acme-marketing' || team_fail "lint took acme-labs-marketing as acme's: $out"
git -C "$work/acme/areas/marketing" remote set-url origin "file://$FAKE_GIT_ROOT/$HOLDER/acme-marketing.git"
# Area names that could be another company's repo or team: acme area labs-os is
# acme-labs-os, labs-marketing is acme-labs-marketing, and company gives the team
# acme-area-company (the company team of a company acme-area). The host never takes
# them, lint says so, and add-teammate refuses them.
mkdir "$work/acme/areas/labs-os" "$work/acme/areas/labs-marketing" "$work/acme/areas/company"
for args in "protect acme-labs-os" "repo-access acme-labs-marketing" "team-repos acme-area-company"; do
  set +e
  # shellcheck disable=SC2086
  host $args >/dev/null 2>"$work/r.err"
  rc=$?
  set -e
  if ! { [ "$rc" -eq 1 ] && grep -q 'held mode: ' "$work/r.err"; }; then
    team_fail "held mode: ${args} was taken as acme's from a reserved area name: exit $rc $(cat "$work/r.err")"
  fi
done
# shellcheck disable=SC1091
(. "$work/acme/skills/add-teammate/lib.sh"; ! os_held_company_repo "$work/acme" acme acme-labs-os) \
  || team_fail "os_held_company_repo took acme-labs-os from areas/labs-os"
out=$( (OS_LINT_NO_HOST=1 bash "$work/acme/skills/lint/lint.sh" --root "$work/acme" 2>&1 || true) | grep '^finding: area:' || true)
for a in labs-os labs-marketing company; do
  printf '%s\n' "$out" | grep -q "area: areas/${a} is not an allowed area name" || team_fail "lint: no finding for areas/${a}: $out"
done
rmdir "$work/acme/areas/labs-os" "$work/acme/areas/labs-marketing" "$work/acme/areas/company"
area_ok() {
  # shellcheck disable=SC2016  # $1 and $2 expand in the inner shell
  OS_HOST_MODE=$1 bash -c '. "$1"; os_area_name_ok "$2"' _ "$work/acme/skills/add-teammate/lib.sh" "$2" >/dev/null 2>&1
}
for a in os library user-x labs-os x-library x-user-y; do
  if area_ok own "$a"; then team_fail "add-teammate took area name ${a}"; fi
done
for a in labs-finance company; do
  if area_ok held "$a"; then team_fail "add-teammate took area name ${a} in held mode"; fi
  area_ok own "$a" || team_fail "add-teammate refused area name ${a} in own mode"
done
area_ok held finance || team_fail "add-teammate refused area name finance"
# A company slug acme-user: its area kim would be acme-user-kim, kim's workspace at acme.
# shellcheck disable=SC1091
(. "$work/acme/skills/add-teammate/lib.sh"; os_held_slug_bad acme-user >/dev/null && os_held_slug_bad x-user-y >/dev/null && ! os_held_slug_bad acme-users >/dev/null) \
  || team_fail "os_held_slug_bad: acme-user"
# shellcheck disable=SC2016  # $1 expands in the inner shell
(OS_ROOT="$work/acme" OS_SLUG=acme-user bash -c '. "$1"; host_company_repo acme-user-os' _ "$work/acme/skills/_host/lib.sh") \
  && team_fail "host_company_repo took a repo for the slug acme-user"
sed -i.bak '/^holder: true$/d' "$work/acmeb/people/Hal Holder.md" && rm -f "$work/acmeb/people/Hal Holder.md.bak"
out=$( (OS_LINT_NO_HOST=1 bash "$work/acmeb/skills/lint/lint.sh" --root "$work/acmeb" 2>&1 || true) | grep 'held:' || true)
printf '%s\n' "$out" | grep -q 'held: no owner on record' || team_fail "lint: no owner finding: $out"
# Each held finding is printed once, not once per lint pass.
[ "$(printf '%s\n' "$out" | grep -c 'held: no owner on record')" = "1" ] || team_fail "lint: the owner finding is printed more than once: $out"
no_org_calls "lint"

# 5. Handover. The company admin's page is a note on main (no access in the holder org).
cat > "$work/acme/people/Ada Admin.md" << 'EOF'
---
type: person
slug: ada
github: acme-admin
role: writer
areas: [marketing]
---

# Ada Admin
EOF
git -C "$work/acme" add "people/Ada Admin.md"
git -C "$work/acme" commit -q -m "People: Ada"
handover() {
  set +e
  (cd "$work/acme" && bash skills/handover/handover.sh "$@") >"$work/h.out" 2>"$work/h.err"
  hrc=$?
  set -e
}
# The admin page pushed on a branch, not merged to main: the dry run stops with one line.
git -C "$work/acme" branch -q -m main notes
git -C "$work/acme" push -q origin notes
git -C "$work/acme" branch -q main HEAD~1
handover --to-org acme-own --admin ada
if ! { [ "$hrc" -eq 2 ] && grep -qx 'people/Ada Admin.md is not on main in holder-co/acme-os: merge it first, then run this again' "$work/h.err"; }; then
  team_fail "admin page not on main: exit $hrc $(cat "$work/h.err")"
fi
git -C "$work/acme" checkout -q main
git -C "$work/acme" merge -q --ff-only notes
git -C "$work/acme" branch -q -D notes
git -C "$work/acme" push -q origin --delete notes
git -C "$work/acme" push -q origin HEAD:main
git -C "$work/acme" fetch -q origin

# Stops before any change.
git -C "$work/acme/areas/marketing" remote set-url origin "file://$FAKE_GIT_ROOT/$HOLDER/acme-labs-marketing.git"
handover --to-org acme-own --admin ada
if ! { [ "$hrc" -eq 2 ] && grep -q 'areas/marketing: repo acme-labs-marketing is not acme-marketing' "$work/h.err"; }; then
  team_fail "handover took acme-labs-marketing as acme's: exit $hrc $(cat "$work/h.err")"
fi
git -C "$work/acme/areas/marketing" remote set-url origin "file://$FAKE_GIT_ROOT/$HOLDER/acme-marketing.git"
printf 'x\n' >> "$work/acme/areas/marketing/plan.md"
handover --to-org acme-own --admin ada
if ! { [ "$hrc" -eq 2 ] && grep -q 'areas/marketing: uncommitted changes' "$work/h.err"; }; then team_fail "dirty area: exit $hrc $(cat "$work/h.err")"; fi
git -C "$work/acme/areas/marketing" checkout -q -- plan.md
handover --to-org acme-nope --admin ada
if ! { [ "$hrc" -eq 2 ] && grep -q 'acme-admin is not an owner' "$work/h.err"; }; then team_fail "admin not owner: exit $hrc $(cat "$work/h.err")"; fi
handover --to-org acme-own --admin hal
if ! { [ "$hrc" -eq 2 ] && grep -q 'hal is a holder person' "$work/h.err"; }; then team_fail "holder as admin: exit $hrc"; fi
handover --to-org acme-own --admin ada --archive
[ "$hrc" -eq 2 ] || team_fail "archive with no handover: exit $hrc"

# Dry run: every step printed, nothing made.
handover --to-org acme-own --admin ada
[ "$hrc" -eq 0 ] || team_fail "dry run exit $hrc: $(cat "$work/h.err")"
for n in 1 2 3 4 5 6 7 8; do
  grep -q "^step $n: " "$work/h.out" || team_fail "dry run has no step $n"
done
grep -q '^skip: users/hal' "$work/h.out" || team_fail "dry run does not skip the holder workspace"
grep -q 'dry run: nothing was changed' "$work/h.out" || team_fail "dry run line"
[ "$(state "sorted(s['orgs']['acme-own']['repos'])")" = "[]" ] || team_fail "dry run made repos"

# --go: a fresh copy, one commit, the company admin as owner on record.
handover --to-org acme-own --admin ada --go
[ "$hrc" -eq 0 ] || team_fail "--go exit $hrc: $(cat "$work/h.err") $(cat "$work/h.out")"
no_org_calls "handover --go"
[ "$(state "sorted(s['orgs']['acme-own']['repos'])")" = "['acme-marketing', 'acme-os']" ] \
  || team_fail "moved repos: $(state "sorted(s['orgs']['acme-own']['repos'])")"
grep -q '^team-on: acme-admin clones acme-own/acme-os' "$work/h.out" || team_fail "no team-on line"
grep -q "^manual: point the kernel's GitHub team link at acme-own" "$work/h.out" || team_fail "no kernel line"
c="$work/clone"
git clone -q "$FAKE_GIT_ROOT/acme-own/acme-os.git" "$c"
[ "$(git -C "$c" rev-list --count HEAD)" = "1" ] || team_fail "history moved"
[ "$(git -C "$c" log -1 --format=%s)" = "Handover from ${HOLDER}" ] || team_fail "commit: $(git -C "$c" log -1 --format=%s)"
grep -q '@holder-admin' "$c/.github/CODEOWNERS" "$c/.gitea/CODEOWNERS" && team_fail "CODEOWNERS still names the holder"
grep -q '^\*\*/AGENTS.md @acme-admin$' "$c/.github/CODEOWNERS" || team_fail "CODEOWNERS does not name the company admin"
[ ! -e "$c/people/Hal Holder.md" ] || team_fail "the holder page moved"
grep -qx 'role: admin' "$c/people/Ada Admin.md" || team_fail "ada is not admin on record"
grep -qx 'host_mode: own' "$c/company-profile.md" || team_fail "host_mode not own"
grep -qx 'org: acme-own' "$c/company-profile.md" || team_fail "org not switched"
grep -q 'holder-co' "$c/company-profile.md" && team_fail "the holder org is still in the profile"
m="$work/clone-m"
git clone -q "$FAKE_GIT_ROOT/acme-own/acme-marketing.git" "$m"
[ "$(git -C "$m" rev-list --count HEAD)" = "1" ] || team_fail "area history moved"
grep -q '@holder-admin' "$m/.github/CODEOWNERS" && team_fail "area CODEOWNERS still names the holder"
[ "$(state "s['orgs']['$HOLDER']['repos']['acme-os']['archived']")" = "False" ] || team_fail "--go archived the holder copy"
handover --to-org acme-own2 --admin ada --go
if ! { [ "$hrc" -eq 2 ] && grep -q 'is open: run --archive or --undo first' "$work/h.err"; }; then team_fail "second --go: exit $hrc"; fi

# --undo: the new copies are archived (never deleted), the holder copies stay.
handover --undo
[ "$hrc" -eq 0 ] || team_fail "--undo exit $hrc: $(cat "$work/h.err")"
[ "$(state "s['orgs']['acme-own']['repos']['acme-os']['archived']")" = "True" ] || team_fail "undo did not archive the new copy"
[ "$(state "'acme-os' in s['orgs']['acme-own']['repos']")" = "True" ] || team_fail "undo deleted a repo"
grep -qx 'delete: gh repo delete acme-own/acme-os' "$work/h.out" || team_fail "undo prints no delete command: $(cat "$work/h.out")"
grep -q 'gh repo delete' "$FAKE_GH_DIR/gh.log" && team_fail "undo ran a delete"
[ "$(state "s['orgs']['$HOLDER']['repos']['acme-os']['archived']")" = "False" ] || team_fail "undo touched the holder copy"
handover --to-org acme-own --admin ada
if ! { [ "$hrc" -eq 2 ] && grep -q 'acme-own/acme-os is already there' "$work/h.err"; }; then team_fail "go into used org: exit $hrc"; fi

# --go again into a clean org, then --archive: the holder copies are archived.
handover --to-org acme-own2 --admin ada --go
[ "$hrc" -eq 0 ] || team_fail "second --go exit $hrc: $(cat "$work/h.err")"
handover --undo --to-org acme-own
[ "$hrc" -eq 2 ] || team_fail "undo with the wrong org: exit $hrc"
handover --archive
[ "$hrc" -eq 0 ] || team_fail "--archive exit $hrc: $(cat "$work/h.err")"
for r in acme-os acme-marketing; do
  [ "$(state "s['orgs']['$HOLDER']['repos']['$r']['archived']")" = "True" ] || team_fail "$r not archived in the holder org"
done
[ "$(state "s['orgs']['$HOLDER']['repos']['acme-user-hal']['archived']")" = "False" ] || team_fail "the holder workspace was archived"
[ "$(state "s['orgs']['$HOLDER']['repos']['acmeb-os']['archived']")" = "False" ] || team_fail "the other company was archived"
[ "$(state "s['orgs']['$HOLDER']['repos']['acme-labs-os']['archived']")" = "False" ] || team_fail "acme-labs was archived"
handover --undo
[ "$hrc" -eq 2 ] || team_fail "undo after archive: exit $hrc"
no_org_calls "handover"
[ ! -s "$FAKE_GH_DIR/unexpected.log" ] || team_fail "unexpected gh calls: $(cat "$FAKE_GH_DIR/unexpected.log")"

printf '%s\n' "PASS: held mode"
