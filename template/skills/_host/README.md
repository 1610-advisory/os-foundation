# Host layer

Other skills call the git host through `host.sh`. They do not call `gh` or the Forgejo API.

`host.sh` reads `host`, `host_url` and `org` from `company-profile.md`. It walks up from the current directory to find that file. `OS_PROFILE` points at the file instead. `OS_HOST`, `OS_HOST_URL` and `OS_ORG` override the file.

`profile.sh <key>` prints one value from that file. A list prints one item per line. `OS_SYNC_ENGINE` overrides `sync_engine`.

Output is JSON on stdout. `get-token` is the one exception: it prints a token for git over HTTPS.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | ok |
| 1 | usage |
| 2 | not found or no access |
| 3 | host error |
| 4 | auth failed |
| 5 | offline |

`repo-access` prints `{"access":"ok"}` and exits 0, or `{"access":"no-access"}` and exits 2. Auth failure is exit 4. Offline is exit 5.

## Verbs

| Verb | Does |
|---|---|
| `whoami` | `{"login":...,"scopes":[...]}` of the signed-in account. GitHub lists the `gh` sign-in scopes. `scopes` is `null` for a fine-grained token (GitHub sends no list). Forgejo prints no `scopes`. |
| `plan-check` | GitHub: `{"plan":...}` of the org. A Free org exits 3 with one line: team setup needs GitHub Team, because rulesets on private repos need a paid plan. Only an org owner sees the plan, and team setup needs an org owner. No plan in the answer: exit 3, `Could not read the plan of the GitHub org <org>: sign in as an org owner, then run this again. Team setup needs an org owner.` Forgejo: `{"plan":null}`. |
| `create-repo <name> [--private] [--source <dir>] [--push]` | Make `<org>/<name>`, or use it when it exists. With `--source --push`, add remote `origin` and push every branch and tag. The repo is private. GitHub: turns on auto-merge (`allow_auto_merge`). A refused push exits 3 with one plain line, for example the missing `workflow` scope. |
| `repo-access <name>` | `{"access":"ok"}` or `{"access":"no-access"}` |
| `protect <name> [--check <ctx>]... [--code-owners] [--approvals 0]` | Protect `main`. See the rules below. |
| `unprotect <name>` | Lift the rule on `main` (`rule_name` or `branch_name`). Deletes that rule by its name. No matching rule: already unprotected, exit 0. `protect` restores it. GitHub: first removes a v0 classic rule on `main` (it would refuse a push too; 404 is fine), then the `main` and `rules-review` rulesets. `protect` puts the v1 rulesets back, not the classic rule. |
| `secret-exists <name> [--repo <repo>]...` | `{"exists":true}` or `{"exists":false}`. Never prints the value. With `--repo`: the repo secrets, `{"exists":<every repo has it>,"repos":{"<repo>":true}}`. |
| `user-access <repo> <user>` | `{"access":"none"\|"read"\|"write"\|"admin"\|"invited"}`. A missing user is `none`. GitHub: a pending repo invite is `invited`, because the person gets access the moment they accept. If the invite list cannot be read, it exits non-zero, never `none`. |
| `team-create <team>` | Create an org team. An existing team is ok: it prints that team. |
| `team-add <team> <user>` | Add a user to a team |
| `team-remove <team> <user>` | Remove a user from a team |
| `team-repos <team>` | The repos the team grants: `{"team":...,"exists":true,"repos":[...]}`. A missing team: `{"exists":false,"repos":[]}`. |
| `org-repos` | Every repo in the org: `{"repos":[...]}`. A list it cannot read exits non-zero. |
| `org-settings` | `{"base":"read"\|"write"\|"admin"\|"none","member_repos":true\|false,"repo_count":<n>,"owner":true\|false}`. GitHub reads `/orgs/<org>`: `base` is the base permission (`default_repository_permission`), `member_repos` is member repo creation (`members_can_create_repositories`). `owner` is true when `/user/memberships/orgs/<org>` says `admin`. `repo_count` is `public_repos` + `total_private_repos`. Only an org owner sees the settings and the count: for anyone else they are `null`. Forgejo: all are `null`, with no call. |
| `org-lock` | GitHub: set the base permission to `none` and turn off repo creation for members, in one PATCH of `/orgs/<org>`. `{"ok":true}`. It never sends a "private repos only" field: GitHub Team answers 422 for that. Needs an org owner. Forgejo: `{"ok":true,"skipped":"forgejo"}`, with no call. |
| `grant <name> <user\|team:<team>> <read\|write\|admin>` | Grant repo access |
| `revoke <name> <user\|team:<team>>` | Revoke repo access |
| `org-remove <user>` | Remove a user from the org |
| `my-membership` | The signed-in person's own membership: `{"state":"active"\|"pending"\|"none"}`. GitHub reads `/user/memberships/orgs/<org>`, which says `pending` while their invite is open. Forgejo: `active` or `none`. `join` runs it. |
| `org-membership <user>` | `{"user":...,"state":"active"\|"pending"\|"none"}`. GitHub: `pending` is an open invite. Forgejo: `active` or `none`. Any other answer exits non-zero, never `none`. |
| `invites <user> [<repo>]` | Pending invites for the user: the org's, or one repo's. `{"invites":[{"id","permission"}]}`. Forgejo has no pending invites: it adds people at once, so the list is empty. A list it cannot read exits non-zero, never an empty list. |
| `cancel-invites <user> [<repo>]` | Cancel each pending invite for the user: the org's, or one repo's. A second run is fine. `{"ok":true,"user":...,"cancelled":N}`. A list it cannot read exits non-zero. |
| `archive-repo <name>` | Archive the repo. It reads the repo first: one already archived is done (`already:true`), since GitHub refuses any change to an archived repo. |
| `open-pr <name> --head <branch> --base main --title <text> [--body-file <file>]` | Open a pull request, or update the open one from the same head. `{"number":N,"url":...}`. With no `--body-file`, an open one keeps its body. |
| `auto-merge <name> <number>` | Merge when required checks pass. Merge commit, not squash. A second call is success: `{"auto_merge":"already"}`. GitHub: when the checks are already green (`clean status`), it merges at once: `{"merge":"merged"}`. If that merge fails, it exits 3 with `pull request <n> is green: merge it`. |
| `auto-merge-off <name> <number>` | Turn auto-merge off. A pull request with none is already off: `{"auto_merge":"off"}`. `was` is `on` when auto-merge was on before the call, else `off`. GitHub reads the pull request, then turns it off by GraphQL. Forgejo cancels the scheduled merge (404: there was none). |
| `open-prs <name>` | Open pull requests: `{"prs":[{"number":n,"head":"<branch>","base":"<branch>","auto_merge":true\|false\|null,"body":"<text>"}]}`. `auto_merge` is `null` when the host cannot say (Forgejo). |
| `close-pr <name> <number>` | Close a pull request without merging it. |
| `drop-logs <name>` | The old v0 `logs` branch: lift the classic protection v0 put on it, then delete it. Only `logs`, never `main`. It reads the repo first: a repo it cannot see stops with a line that names it (exit 3). After the delete it reads the branch again: still there is exit 3, and only a branch the host confirms is gone counts (`deleted:false` when it was gone before). If the rule went and the delete then failed, the line says the old protection is already off and to run `drop-logs` again. For the admin, once every teammate has moved (upgrade `SKILL.md` section 11, step 7). |
| `pr-status <name> <number>` | `{"state","merged","checks":[{"name","state"}],"approved"}`. GitHub reads the checks through the GraphQL `statusCheckRollup`, which a fine-grained token can read (Commit statuses and Actions read). REST check-runs is the fallback. States are lower case. |
| `pr-comment <name> <number> --body-file <file>` | Comment on the pull request |
| `set-secret <name> [--repo <repo>]...` | Set an org Actions secret. The value is on stdin. With `--repo`: set it on each named repo instead, never on the org. |
| `get-token [--automation <automation>]` | Print a token for git over HTTPS |
| `purge-request <name>` | GitHub: print the support-request text. Forgejo: drop unreachable objects where the API allows it. |
| `delete-repo <name> --yes-test-only` | Tests only. Refuses unless `OS_TEST_MODE=1`. |

## Protect

GitHub writes two repository rulesets. `main` requires a pull request, zero approvals, and the check `checks`. It blocks force-push and deletion. It has no bypass. `rules-review` requires a code-owner review. The org admin role can bypass that one rule on a pull request (`bypass_mode: pull_request`), never by a direct push. GitHub never counts the author's own approval, and auto-merge does not use the bypass. So the admin's own rules change still needs the green check, and the admin merges it by hand: wait for the green checks. Open the pull request. Tick "Merge without waiting for requirements to be met (bypass rules)". Click "Bypass rules and merge". A director's own area change needs the admin's approval (both are code owners there). A live check of that bypass is Tier B. This layer does not call GitHub.

`protect` on GitHub checks the plan first. A Free org stops there, before any write, with the same line as `plan-check`. So does a hidden plan (not an org owner). A ruleset call that answers "Upgrade to GitHub Pro" gives that line too.

`protect` on GitHub also turns on auto-merge for the repo, so the standing pull request can merge by itself. A failure there is one plain line, and the verb goes on. Then it removes a classic branch rule on `main`, if one is there (a v0 repo has one: one code-owner approval). The rulesets are on first, so `main` is never unprotected. Run twice, it changes nothing.

`auto-merge` on GitHub: if the repo has auto-merge off, it turns it on and tries once more. That needs an org owner. Otherwise it fails.

Forgejo turns push off, requires the status check, and sets `block_on_official_review_requests`. It reads owners from `CODEOWNERS`, `docs/CODEOWNERS`, or `.gitea/CODEOWNERS`. It does not read `.github/CODEOWNERS`. Patterns are regular expressions, not GitHub globs. With `.gitea/CODEOWNERS` committed, Forgejo asks each named owner to review a pull request that changes an owned file. The block stops the merge until every official review request is approved. One owner's approval does not clear another name on the same line. An area file names the director and the admin (the same owners as `.github/CODEOWNERS`), so on Forgejo an area rules change needs both approvals. A notes change that touches no owned file can still merge on green checks. The result is `code_owners: request-block`. This is weaker than GitHub: a person who can merge can remove the review request.

## Tokens

Never print a token except from `get-token`. Never put a token in a URL. Debug output scrubs `Authorization` headers.

GitHub automation: `automations/<automation>/AUTOMATION.md` has `app_id`, `installation_id` and `key_path`. The key file stays outside the repo. The script signs a short JWT with `openssl` and exchanges it for an installation token.

Forgejo person: `FORGEJO_TOKEN`, or `${XDG_CONFIG_HOME:-$HOME/.config}/<slug>-os/forgejo-token`.

Forgejo automation: `token_path` in `AUTOMATION.md`, or `<config>/<slug>-os/automations/<automation>/token`.

## Dry run

`HOST_DRY_RUN=1` on GitHub prints each call as one JSON object per line and changes nothing. The object has `method`, `path` and `body`. A real run updates an existing ruleset or pull request of the same name. The dry run prints the create call so the output does not depend on live state.

`auto-merge` records `gh pr merge <number> --repo <org>/<name> --auto --merge`. That is the one GitHub verb that is not a `gh api` call. Dry-run records that same line every time. It does not know whether auto-merge is already on. A real second call exits 0 with `{"auto_merge":"already"}`: Forgejo when the merge response is 409 and the message says already scheduled, GitHub when `gh` says already enabled. Any other error is unchanged. `set-secret` records the org secret call with the value redacted. A real run uses `gh secret set` because the seal step is not in `openssl`.

## Held mode

`host_mode: held` in `company-profile.md` (or `OS_HOST_MODE=held`; each value is read in lower case with no spaces around it, so `Held` is `held`, and any value but `own` or `held` stops with exit 1, an empty one too: no `host_mode` key is `own`; `OS_HOST_MODE=own` never turns off a profile's `held`, `company_slug` in the profile always wins in held mode (`OS_SLUG` sets it only when the profile has none), and held mode with no slug stops with exit 1): the repos sit in an advisor firm's org (the holder), with other companies' repos. In held mode every adapter uses one allow list, the held verb table in `host_held_guard` (`lib.sh`). A verb that is not in the table is refused (exit 1), so a new verb is refused in held mode until it gets a row. The rows:

- Repo verbs: `create-repo`, `repo-access`, `protect`, `unprotect`, `user-access`, `grant`, `revoke`, `archive-repo`, `open-pr`, `auto-merge`, `auto-merge-off`, `open-prs`, `close-pr`, `drop-logs`, `pr-status`, `pr-comment`, `purge-request` and `delete-repo` (the first name), `invites` and `cancel-invites` (the second name: it is required in held mode, because the org invite list is the holder's), and `set-secret` and `secret-exists` (each `--repo`: it is required in held mode, because an org secret is readable from every repo in that org). The repo must be this company's repo (exit 1 if not).
- Team verbs: `team-create`, `team-add`, `team-remove` and `team-repos`, and `team:<team>` in `grant` and `revoke`. The team must be `<slug>-company` or `<slug>-area-<area>` for an area of this company (exit 1 if not).
- Org reads, which name no repo and change nothing: `whoami` and `get-token` (the signed-in account or the automation's token), `my-membership` (the caller's own membership, for join), `org-membership` (one person's state: add-teammate says when a team add sends an org invite, and handover reads the admin in the new org) and `plan-check` (protection needs the Team plan).
- Refused: `org-lock`, `org-settings`, `org-remove` and `org-repos` (the org repo list has other companies' repos in it).

A repo is this company's repo only by its exact name (in lower case: GitHub names do not care about case, so `ACME-OS` is `acme-os`): `<slug>-os`, `<slug>-library`, `<slug>-<area>` (a folder in `areas/` or an area on a people page) or `<slug>-user-<person>` (a folder in `users/` or a people page). A `<slug>-` prefix is not enough: a slug may have a `-` in it, and `acme-labs-os` starts with `acme-` too. An area name with a `-` in it, `os`, `library` or `company` never counts as an area (`acme` area `labs-os` would be `acme-labs-os`), and a slug that ends in `-user` or has `-user-` in it stops (exit 1). Nothing is sent before these checks.
