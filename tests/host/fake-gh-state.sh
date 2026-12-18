#!/bin/bash
# Test double for gh with state. Answers like GitHub for the create, auto-merge and whoami paths.
# FAKE_GH_DIR holds the log and state files. Never prints a real token.
set -euo pipefail

dir=${FAKE_GH_DIR:?}
printf '%s\n' "$*" >> "$dir/gh.log"
method=GET
path=""
include=0
merge=0
auto=0
while [ $# -gt 0 ]; do
  case "$1" in
    --method) method=$2; shift 2 ;;
    --input) cat > "$dir/last-input"; shift 2 ;;
    --hostname|--repo|-H) shift 2 ;;
    -i) include=1; shift ;;
    pr) shift ;;
    merge) merge=1; shift ;;
    --auto) auto=1; shift ;;
    api) shift ;;
    /*|graphql) path=$1; shift ;;
    # B74: the product sends paths with no leading slash.
    repos/*|orgs/*|user|user/*|users/*|app/*|teams/*) path=/$1; shift ;;
    *) shift ;;
  esac
done

refuse() {
  printf 'gh: %s (HTTP %s)\n' "$2" "$1" >&2
  exit 1
}

if [ "$merge" -eq 1 ]; then
  # B45: the checks are already green. --auto is refused; a plain merge works.
  if [ -f "$dir/clean" ] && [ "$auto" -eq 1 ]; then
    printf '%s\n' "GraphQL: Pull request is in clean status (enablePullRequestAutoMerge)" >&2
    exit 1
  fi
  if [ -f "$dir/clean" ] && [ -f "$dir/merge-fails" ]; then
    printf '%s\n' "GraphQL: Base branch was modified (mergePullRequest)" >&2
    exit 1
  fi
  if [ -f "$dir/auto-merge-off" ] && [ ! -f "$dir/allowed" ]; then
    printf '%s\n' "GraphQL: Auto merge is not allowed for this repository (enablePullRequestAutoMerge)" >&2
    exit 1
  fi
  exit 0
fi

if [ "$include" -eq 1 ]; then
  printf 'HTTP/2.0 200 OK\r\n'
  if [ -f "$dir/scopes" ]; then
    printf 'X-Oauth-Scopes: %s\r\n' "$(cat "$dir/scopes")"
  fi
  printf 'Content-Type: application/json\r\n\r\n'
  printf '%s\n' '{"login":"ada"}'
  exit 0
fi

case "$method $path" in
  "POST /orgs/acme/teams")
    [ ! -f "$dir/team-exists" ] || refuse 422 "Validation Failed"
    [ ! -f "$dir/team-down" ] || refuse 500 "Server Error"
    touch "$dir/team-exists"
    printf '%s\n' '{"name":"writers","slug":"writers","id":7}'
    ;;
  "GET /orgs/acme/teams/writers")
    printf '%s\n' '{"name":"writers","slug":"writers","id":7}'
    ;;
  "POST /orgs/acme/repos")
    [ ! -f "$dir/repo-exists" ] || refuse 422 "Repository creation failed."
    touch "$dir/repo-exists"
    printf '%s\n' '{"name":"acme-os","full_name":"acme/acme-os","clone_url":"https://github.com/acme/acme-os.git","private":true}'
    ;;
  "GET /repos/acme/acme-os")
    [ ! -f "$dir/repo-missing" ] || refuse 404 "Not Found"
    archived=false
    [ ! -f "$dir/archived" ] || archived=true
    printf '{"name":"acme-os","full_name":"acme/acme-os","clone_url":"https://github.com/acme/acme-os.git","private":true,"archived":%s}\n' "$archived"
    ;;
  "PATCH /repos/acme/acme-os")
    # B66: GitHub refuses any change to an archived repo.
    [ ! -f "$dir/archived" ] || refuse 403 "Repository was archived so is read-only."
    if grep -q '"archived":true' "$dir/last-input" 2>/dev/null; then
      touch "$dir/archived"
      printf '%s\n' '{"archived":true}'
      exit 0
    fi
    [ ! -f "$dir/patch-denied" ] || refuse 403 "Must have admin rights to Repository."
    touch "$dir/allowed"
    printf '%s\n' '{"allow_auto_merge":true}'
    ;;
  "GET /orgs/acme")
    # Only an org owner sees .plan and the member settings. No plan file: no plan.
    # base: default_repository_permission. member-repos: members_can_create_repositories.
    org='{"login":"acme"}'
    if [ -f "$dir/plan" ]; then
      org=$(jq -nc --arg plan "$(cat "$dir/plan")" '{login:"acme", plan:{name:$plan}}')
    fi
    if [ -f "$dir/base" ]; then
      org=$(printf '%s' "$org" | jq -c --arg b "$(cat "$dir/base")" '. + {default_repository_permission:$b}')
    fi
    if [ -f "$dir/member-repos" ]; then
      org=$(printf '%s' "$org" | jq -c --argjson m "$(cat "$dir/member-repos")" '. + {members_can_create_repositories:$m}')
    fi
    # The owner also sees the repo counts: by default the lines in repos (all private).
    # repo-count: a different total (the token sees only part of the org).
    if [ -f "$dir/base" ]; then
      n=0
      [ ! -f "$dir/repos" ] || n=$(awk 'NF { c++ } END { print c + 0 }' "$dir/repos")
      [ ! -f "$dir/repo-count" ] || n=$(cat "$dir/repo-count")
      org=$(printf '%s' "$org" | jq -c --argjson n "$n" '. + {public_repos:0, total_private_repos:$n}')
    fi
    printf '%s\n' "$org"
    ;;
  "PATCH /orgs/acme")
    [ ! -f "$dir/org-lock-denied" ] || refuse 403 "Must be an organization owner."
    if grep -q 'members_can_create_private_repositories' "$dir/last-input" 2>/dev/null; then
      refuse 422 "Validation Failed"
    fi
    jq -r '.default_repository_permission // empty' "$dir/last-input" > "$dir/base"
    jq -c '.members_can_create_repositories' "$dir/last-input" > "$dir/member-repos"
    printf '%s\n' '{"login":"acme"}'
    ;;
  "GET /orgs/acme/repos?per_page=100&page=1")
    # repos: one repo name per line. No file: an empty org.
    if [ -f "$dir/repos" ]; then
      jq -Rsc 'split("\n") | map(select(length > 0)) | map({name:.})' < "$dir/repos"
    else
      printf '%s\n' '[]'
    fi
    ;;
  "GET /user/memberships/orgs/acme")
    # role: admin (an org owner) or member. No role file: not a member (404).
    [ -f "$dir/role" ] || refuse 404 "Not Found"
    jq -nc --arg r "$(cat "$dir/role")" '{state:"active", role:$r}'
    ;;
  "GET /repos/acme/acme-os/rulesets?per_page=100&page=1")
    [ ! -f "$dir/rulesets-free" ] || refuse 403 "Upgrade to GitHub Pro or make this repository public to enable this feature."
    [ ! -f "$dir/rulesets-down" ] || refuse 502 "Server Error"
    printf '%s\n' '[]'
    ;;
  "POST /repos/acme/acme-os/rulesets")
    printf '%s\n' '{"id":1}'
    ;;
  "DELETE /repos/acme/acme-os/branches/main/protection")
    [ ! -f "$dir/classic-denied" ] || refuse 403 "Must have admin rights to Repository."
    if [ -f "$dir/classic" ]; then
      rm -f "$dir/classic"
      exit 0
    fi
    refuse 404 "Branch not protected"
    ;;
  "DELETE /repos/acme/acme-os/branches/logs/protection")
    # B61: v0 Part A protected logs on paid plans (no deletion, admins included).
    [ ! -f "$dir/logs-rule-denied" ] || refuse 403 "Must have admin rights to Repository."
    if [ -f "$dir/logs-rule" ]; then
      rm -f "$dir/logs-rule"
      exit 0
    fi
    refuse 404 "Branch not protected"
    ;;
  "GET /repos/acme/acme-os/git/ref/heads/logs")
    [ ! -f "$dir/logs-check-down" ] || refuse 500 "Server Error"
    [ -f "$dir/logs" ] || refuse 404 "Not Found"
    printf '%s\n' '{"ref":"refs/heads/logs","object":{"sha":"abc123"}}'
    ;;
  "DELETE /repos/acme/acme-os/git/refs/heads/logs")
    [ ! -f "$dir/logs-delete-down" ] || refuse 500 "Server Error"
    # Grok r5 P2: a 422 that is not "gone" (the branch stays).
    [ ! -f "$dir/logs-delete-refused" ] || refuse 422 "Validation Failed"
    [ ! -f "$dir/logs-rule" ] || refuse 422 "Cannot delete this protected branch (GH006)"
    if [ -f "$dir/logs" ]; then
      rm -f "$dir/logs"
      exit 0
    fi
    refuse 422 "Reference does not exist"
    ;;
  "GET /repos/acme/acme-os/pulls?state=open&per_page=100&page=1")
    # B40 b: open-prs gives each body. A web edit has CR LF; no body is null.
    printf '%s\n' '[{"number":4,"head":{"ref":"sync/ada","sha":"abc123","repo":{"full_name":"acme/acme-os"}},"base":{"ref":"main","repo":{"full_name":"acme/acme-os"}},"auto_merge":{"merge_method":"merge"},"body":"Ada: keep this.\r\n<!-- sync:files -->"},{"number":5,"head":{"ref":"rules/ada/x","repo":{"full_name":"mallory/acme-os"}},"body":null}]'
    ;;
  "GET /repos/acme/acme-os/pulls?state=open&head="*)
    printf '%s\n' '[{"number":4,"head":{"ref":"sync/ada"}}]'
    ;;
  "PATCH /repos/acme/acme-os/pulls/4")
    printf '%s\n' '{"number":4,"html_url":"https://github.com/acme/acme-os/pull/4"}'
    ;;
  "GET /repos/acme/acme-os/pulls/4")
    # auto-on: auto-merge is set on this pull request.
    if [ -f "$dir/auto-on" ]; then
      printf '%s\n' '{"state":"open","merged":false,"node_id":"PR_4","auto_merge":{"merge_method":"merge"},"head":{"sha":"abc123"}}'
    else
      printf '%s\n' '{"state":"open","merged":false,"node_id":"PR_4","auto_merge":null,"head":{"sha":"abc123"}}'
    fi
    ;;
  "GET /repos/acme/acme-os/pulls/4/reviews?per_page=100&page=1")
    printf '%s\n' '[]'
    ;;
  "POST graphql")
    [ ! -f "$dir/graphql-down" ] || refuse 502 "Bad Gateway"
    if grep -q disablePullRequestAutoMerge "$dir/last-input" 2>/dev/null; then
      # disable-ignored: GitHub answers 200, but auto-merge stays on.
      [ -f "$dir/disable-ignored" ] || rm -f "$dir/auto-on"
      printf '%s\n' '{"data":{"disablePullRequestAutoMerge":{"clientMutationId":null}}}'
      exit 0
    fi
    printf '%s\n' '{"data":{"repository":{"pullRequest":{"commits":{"nodes":[{"commit":{"statusCheckRollup":{"contexts":{"nodes":[{"__typename":"CheckRun","name":"checks","conclusion":"SUCCESS","status":"COMPLETED"},{"__typename":"CheckRun","name":"slow","conclusion":null,"status":"IN_PROGRESS"},{"__typename":"StatusContext","context":"model-review","state":"PENDING"}]}}}}]}}}}}'
    ;;
  "GET /repos/acme/acme-os/commits/abc123/check-runs?per_page=100&page=1")
    # Fine-grained tokens get 403 here. A gh sign-in can read it.
    [ -f "$dir/rest-checks-ok" ] || refuse 403 "Resource not accessible by personal access token"
    printf '%s\n' '{"total_count":1,"check_runs":[{"name":"checks","conclusion":"failure","status":"completed"}]}'
    ;;
  "GET /repos/acme/acme-os/commits/abc123/status?per_page=100&page=1")
    printf '%s\n' '{"statuses":[]}'
    ;;
  *)
    printf '%s\n' "unexpected gh call" >&2
    exit 1
    ;;
esac
