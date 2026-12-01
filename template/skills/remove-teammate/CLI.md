# remove-teammate

```
remove.sh --person <slug> [--new-automation-owner <slug>] [--root <dir>] [--date YYYY-MM-DD]
remove.sh --help
```

Revoke first. Then record the leaving. Changes to files go by pull request. Nobody writes to `main`.

The script calls the host only through `skills/_host/host.sh`. A token never appears in a child process's arguments.

## Flags

| Flag | Meaning |
|---|---|
| `--person <slug>` | Required. The person to remove. |
| `--new-automation-owner <slug>` | New owner for each automation this person owns. Default: the person's `manager:` if set, otherwise the admin. |
| `--root <dir>` | Company folder. Default: the current directory. |
| `--date YYYY-MM-DD` | Leaving date. Default: today, or `OS_NOW` when that is set (`YYYY-MM-DD`). |
| `--help` | Print usage and exit 0. |

## What it does

1. Refuses to remove the last admin (a person with `role: admin` and an empty `left:`).
2. Revoke first: `team-remove`, `revoke`, `cancel-invites` on each repo, `cancel-invites` on the org, then `org-remove`. The repos are the company repo, the workspace, each area on the person's page (`areas:`) or checked out here, each repo the company team and those area teams grant (`host.sh team-repos`), and the admin's library repo `<slug>-library` when `host.sh repo-access` finds it (admins get it by a direct grant, not a team; an answer the host cannot give is `(not checked)`). An area that is not checked out here still counts. A person who never accepted has only pending invites, and an invite is access: they get it the moment they accept. Then it checks after the fact: `host.sh invites` on the org must be empty, `host.sh org-membership` must be `none`, and `host.sh user-access` on each of those repos must be `none` (a pending repo invite is `invited`). Each repo in the org also counts (`host.sh org-repos`), so an invite on an old area is cancelled too. It prints `checking <n> repos in the org...` first: with many repos this takes minutes. An answer the host cannot give is `(not checked)`, never gone. The host can take some seconds to drop access, so a check that still shows access is read again, up to 6 times 5 seconds apart. Print `revoked:` only when all of that holds. Otherwise exit 3 and list each place that still has access, with what is left (`(write)`, `(invited)`, or `(not checked)`). `remove: ok` comes only after `revoked:`.
   Held mode (`host_mode: held`): the org is the holder's, with other companies in it. It skips `cancel-invites` on the org and `org-remove` (`host.sh` refuses both in held mode), and the org invite and org membership checks. It prints `org: held mode. <login> stays in the holder org <org> ...`. It does not read the org repo list (`host.sh` refuses `org-repos` in held mode), and it prints `org repos: held mode, not checked. A direct grant on a repo that is no longer a known area of this company (not in areas/ or on a people page) is not checked: the holder's owner checks those by hand.` Of the repos a team grants, only this company's count, by exact name: `<slug>-os`, `<slug>-library`, `<slug>-<area>` for an area in `areas/` or on a people page, `<slug>-user-<person>` for a folder in `users/` or a people page. A `<slug>-` prefix is not enough: `acme-labs-os` starts with `acme-` too. The person keeps their access to another company's repos in the holder org.
3. Archives the workspace repo `<slug>-user-<person>`. Then it closes any open pull request from `rules/*/add-<person>` on the company repo and on each area on the page (`host.sh open-prs`, `close-pr`), and prints `closed: <repo> <n>`. That pull request would otherwise stay open and conflict. A list it cannot read prints one line to close it by hand. Then it deletes the person's sync branches, `sync/<person>/*` (one per computer) and an old `sync/<person>`, in the company repo and each area the admin has here, and prints `deleted: <repo> <branch>`. Deleting a branch closes its pull request. Work not merged by then stays in the person's archived workspace and on their computer. Admin read stays through org ownership. Non-PHI workspaces are kept. PHI deletion is app level and is not in v1. The script says so.
4. Sets `left: <date>` on `people/<Name>.md`.
5. Sets `owner:` on each `automations/*/AUTOMATION.md` this person owns.
6. Takes the person out of every `CODEOWNERS` they are on, in the company repo and in each area checked out here (`.github/CODEOWNERS` and `.gitea/CODEOWNERS` both). A line where they were the only owner gets the admin instead, so no line is left with no owner. Each area that changes gets its own branch `rules/<admin>/offboard-<person>` and pull request, built the same way as the company one below (`rules-pr: <repo> <n> (.github/CODEOWNERS .gitea/CODEOWNERS)`). Each pull request body says who stops being a code owner, and that the admin stays one of every line. The owners on a line stop at the first field that starts with `#`: a comment after them stays as it was. An area it cannot fetch, or where it cannot open the pull request, gets one line, `not finished: <area>: ...`. A sync branch list it cannot read (`could not list branches in <folder>: ...`) counts too. Then the run ends `remove: not finished: <names>. The steps above are done. Run remove again for the rest.` and exits 3. `remove: ok` comes only when every part was done.

Every step is safe to run again. The workspace already archived is done. The people page keeps the `left:` date `main` already has. When a repo has nothing left to change (an earlier offboard pull request merged), it prints `already done: <repo> (main has the offboard change)`: no branch, no push, no pull request. An offboard branch an earlier run left on the host is deleted once `main` has its change (`deleted: <repo> rules/<admin>/offboard-<person> (main has its change)`); a branch with work `main` lacks is never deleted. Then it goes on to the areas.
7. Puts those file changes on branch `rules/<admin>/offboard-<person>` and opens a pull request, with a body that lists what changes and why. It commits only those files. Untracked or held files in the company folder stay out. It builds the branch in a temporary worktree on `origin/main`, never over the company folder. The company folder stays on `main` and does not get those changes until the pull request merges and the next pull brings them: a copy left in the folder would go up with the admin's own sync pull request, past that review. A second run rebuilds the branch from `origin/main`, replaces it on the host, and opens the pull request if none is open. It turns on auto-merge, like `propose`, so the pull request merges by itself when its checks pass (`auto-merge: on`). If the host refuses, it prints one line that auto-merge is off and what the admin runs. When a `AUTOMATION.md` or a `CODEOWNERS` changed on GitHub, the admin is the author of a rules change and merges it by hand. It turns auto-merge off (`host.sh auto-merge-off`; an earlier run on the same branch may have turned it on) and prints only `merge-by-hand:`: it says the pull request will not merge by itself only when auto-merge was turned off (else: click "Disable auto-merge" first); a plain merge works when the admin is the only code owner, and the bypass box is named for when GitHub asks for a review.
8. After each pull request it prints `override: <repo> <n> if the model review fails it: ... /override remove: ...`: the comment the admin posts when the review fails it and the change is only what the body says.
9. Prints a checklist of vendor seats from `architecture.md`, under the heading `Connections`. Bullets and table rows both count. That list is for the admin. It is not a daily-path step. A missing file prints that no seats are listed.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | ok |
| 1 | usage |
| 2 | refused (unknown person, last admin) |
| 3 | host or tool error |
| 4 | auth failed |

## What it prints

```
remove: ok
org repos: held mode, not checked. ...                       (held mode only)
org: held mode. <login> stays in the holder org <org> ...   (held mode only)
revoked: <slug>                        (held mode: revoked: <slug> (repo access removed; holder org membership not changed))
archived: <slug>-user-<slug>
closed: <repo> <number> (it added <slug>)   (only when one was open)
deleted: <repo> sync/<slug>/<seat>          (one per sync branch)
left: YYYY-MM-DD
automation-owner: <new-slug>
pr: <number>
auto-merge: on                         (or, on GitHub when automations/ changed:)
merge-by-hand: <repo> <number>: ...
override: <repo> <number> if the model review fails it: ...
rules-pr: <repo> <number> (.github/CODEOWNERS .gitea/CODEOWNERS)   (one per area they owned)
not finished: <area>: could not fetch <repo>, ...   (an area it could not reach; then the last line is remove: not finished: <areas> and exit 3)
phi: app-level-not-in-v1
seat: <line from Connections>
```

No tokens. No mailbox contents.
