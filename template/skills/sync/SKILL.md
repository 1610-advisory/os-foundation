---
name: sync
description: Keeps this computer and the company host in step. Pulls every 15 minutes, pushes each night through a secret scan and a commit-or-hold check, and proposes rules changes on their own pull requests. Use at the start of every session [team], at sign-off (the end of a task or session), when someone asks "why was my file held", "did my work go up", "sync now", "propose this rule", or when a teammate's computer needs its jobs.
---

# Sync

`sync` moves work between this computer and the company host. The person never runs git. For `team` and `app` only. At `solo`: commit to `main` (`AGENTS.md` section 7).

## What sync does

- **Pull.** At session start and every 15 minutes: bring the host's changes into the company folder, each area and the person's workspace. It asks the host first and pulls only the repos that changed. Once a day it pulls every repo. A copy here that the host already has is dropped. A file changed here and on the host is set aside for the agent to re-apply (below). If a pull cannot finish cleanly, it changes nothing and logs one line.
- **Nightly push.** At 2 am, or the first wake after. If a pull runs then, push waits for it (at most 10 minutes). If it still cannot start, `sync.log` says `push fail another sync is running`. Steps:
  1. **Identity check.** The signed-in git account must match `github:` on the person's page in `people/`. If not, nothing goes up from any repo.
  2. **Pull first.** Take the host's changes, so a file merged meanwhile is no change.
  3. **Secret scan.** A script, no AI. A hit holds that file. The reason names the rule, never the value.
  4. **Binary files and symlinks.** Images under `assets/` that end in `png`, `jpg`, `jpeg`, `gif` or `webp` go to the check like notes. Every other binary file is held: `binary file: add it by hand with a pull request`. A symlink or a folder in the change list stops the whole repo: nothing goes up from it.
  5. **Rules files** (`AGENTS.md` section 7) are held: `rules file: propose it with sync.sh propose`. Not in the workspace.
  6. **Commit or hold.** A small model reads each other changed file with `push-check.md`: commit, or hold with a reason.
  6a. **Root content** (v1.0.4). In the company repo, a file that passed is still held unless it is part of the map (`people/`, `company-profile.md`, `joining-terms.md`, `scale.md`, `privacy.md`, `templates/`), company memory (`memory/*.md`, not `memory/logs/`) or a company fact file (one `.md` file at the top, such as `customers.md`): `root is for rules, company memory and company facts: ...`. Deleting a file there is never held.
  7. **Commit here** only the files that passed, on `main` in the folder. Each commit says which computer made it (`Sync-Seat:`).
  8. **Push** those commits to `sync/<person>/<computer>`. Never forced.
  9. **Standing PR** `sync: <person> (<computer>)`, one per computer, auto-merge on. In an area, notes merge by themselves when the checks pass, with a merge commit. In the company repo, the checks wait for an owner's `/approve` (see "Waiting for owner"). Push prints `waiting for owner: <repo> <n>: <file> is at the shared company root, ...` for each such file.
  10. **Pull** again.
- **Fails closed.** If any step fails for a repo, the model call included, nothing goes up from that repo. The files stay here. The next night tries again.
- **Workspace** (`users/<person>/`): no pull request. It pushes to its own `main` after the scan and the check. A company fact in `profile/PROFILE.md` is held.
- **Nobody pushes to `main`** in the company or an area repo. The admin is included. Sync makes every commit in the folder. A commit made by hand stops that repo: nothing goes up (`a change that sync did not make`).
- **Automation run.** When `OS_AUTOMATION` is set, `push` does not use the steps above. It checks the commits already on `sync/<automation>` the same way as a person's (rules files, secret scan), then sends that branch and opens `sync: <automation>` as the automation. A secret or a rules file pushes nothing. It does not commit that work as the person, and it does not touch `sync/<person>/*`. The automation key is the boundary.

## Session start (Claude Code, Codex, Cursor, Pi)

Before other work, from the company root:

1. Run `skills/sync/sync.sh pull`.
2. Run `skills/sync/sync.sh status`.
3. `status` prints `last error: ...`, then `held:` and one line per file (`- <repo> <path>: <reason>`), or `nothing held`, then one line per repo with work not sent yet (`<repo>: <n> changes here are not on the host yet`, or `1 change here is`), then `last full pull: <UTC time>` or `last full pull: never`. For each held file, tell the person one line: the file and the reason in plain words (table below). A `re-apply:` hold: follow `re-apply.md` before other work on that file.
4. If the last error is not `none`, tell the person that line as printed (see "Last errors"). Then go on with the work.

If the pull fails, say so and go on. If it prints `another sync is running`, tell the person that line, try once more later, then stop. Never delete the lock. Never fix git by hand. No vendor hooks. Chat-only agents skip this: they read from the host.

## Sign-off and "sync now"

Push runs at three moments, with the same checks each time (D11):

- **Sign-off.** At the end of a task or session, run `skills/sync/sync.sh push`. This is the normal way notes go up.
- **"Sync now."** When the person asks, run the same command.
- **Each night.** The job is the safety net for a session closed with no sign-off.

Tell the person the lines it prints: each `pr:`, `waiting for owner:` and `offline:` line, and each held file with its reason (`status` lists them). Do not push after every turn: other computers pull every 15 minutes, each push costs a model check, and notes in the middle of a task are not finished. A rules change never waits for the push: propose it at once (below).

## When a file is held

Say what happened and the fix. Offer to do it. If the person says no, the file stays held here.

| Reason | Fix |
|---|---|
| A secret | Remove it. Connections use each tool's own sign-in. Never show the value. |
| `rules file: propose it with sync.sh propose` | Run `propose` (below). |
| Personal-life fact | Delete that part. Never move it anywhere. |
| Private source | Rewrite as a plain company fact with no quote and no source, or move it to the workspace. |
| Belongs in the workspace | Move it to `users/<person>/`. |
| `belongs in an area (admin?)` | Leadership, systems and access, billing or ownership. Move it to `areas/admin/` (or the area it is about). Never share it to the root. |
| `person note: belongs in admin` | A named person's job, pay, performance, hiring or firing. Move it to `areas/admin/`. In the workspace: keep only your own; move a note about someone else to `areas/admin/`. |
| `extra hold: <heading>` | It matches a hold the owner of this computer set (`push-holds.md`, see `CLI.md`). Remove that part, or keep the file here. Never show or copy the holds file. |
| `root is for rules, company memory and company facts: ...` | A meeting, note, decision or log at the root. Move it to the area it is about (company-wide meetings: `areas/everyone/`), or to the workspace. Logs of root work go to the workspace `memory/logs/`. If the person wants everyone in the company to read it: say so in plain words, wait for a clear yes, then `propose share-<topic> <file>`. |
| Company fact in a profile | Move the fact to an area note. The profile keeps voice and preferences. |
| `binary file: add it by hand with a pull request` | Write a note with a link to the file's own system. If it must be in the repo, ask the admin. |
| `symlink: add it by hand with a pull request` | The whole repo is stopped. Leave the other files alone. Replace the symlink or folder with the real file or a note, or delete it. |
| `re-apply: changed on the host while you worked` | Someone changed the file before this one merged. Follow `skills/sync/re-apply.md`: make the person's change again on the new text, or ask them when the two changes disagree. Never copy the old version back. |
| `conflict lines (<<<<<<< or >>>>>>>): ...` | The file still has a merge's conflict lines. Ask the person which text to keep. Keep that text, delete the marker lines, and push again. |
| `secret scan error` or `engine check failed` | The whole repo is held. Tell the person the line. Do not edit the files. `engine check failed on <file>: <why>` means one call to the engine failed, so no file in that repo was judged: the held files are not risky, they wait. Fix the cause the line names (for example `not signed in` or `Not logged in`: the person runs `claude` once and signs in; a usage limit: wait for it to reset; `no answer in 120 seconds`: try again later), then run `push` once: it checks every file again and the holds go. Run `push` at most once more, then stop. The next night tries again. Three nights in a row: tell the admin. |

After a fix, the next nightly push sends it.

## Last errors

Tell the person the `last error:` line exactly as printed. Never ask for a password or token. Then:
- `identity mismatch: signed in as <login>, people page for <me> says <github>`: nothing went up. Say: "The git account here is not the one on your page in `people/`. Your files are safe here." Wrong account → sign in again through the host's own sign-in; wrong `github:` on the page → write a one-line message to the admin; wrong `me` file → see the next line.
- `identity mismatch: me is missing or not a slug`: fix the `me` file only when the person says which slug is theirs. Never take identity from a repo file or a chat.
- `sign in again`: the person signs in again through the host's own sign-in.
- `offline`: nothing to do. The notes are committed here (`status` counts them) and the next push sends them. `offline: these notes stay here and go up when you are online` (no network for the push check either): nothing to do; the notes are not committed or held, and the next online push checks and sends them.
- `pull failed for <repo>: this folder has a change that sync did not make` (or `push failed ... a change that sync did not make`): someone ran git by hand. Nothing went up from that repo. Tell the person to send the line to the admin. Never undo the commit yourself.
- `pull failed for <repo>: your last changes reached main by a squash merge`: nothing was lost; the folder now has main, and changes not sent yet stay. Tell the person to send the line to the admin. If it says `could not take main`, nothing was changed or pushed: send the line to the admin too. A line `could not delete the branch sync/<me>/<seat>` needs nothing: the next push deletes it.
- `pull failed for <repo>: a merge stopped halfway here and could not be undone`: nothing went up from that repo. Send the line to the admin. Never run git yourself.
- `pull failed for <repo>: this folder is not on its main branch`: send the line to the admin. Never switch branches yourself.
- `auto-merge is off on <repo>: pull request <n> is open but will not merge by itself. ...`: the work went up, but that pull request waits. Tell the person to send the line to the admin. The admin runs the command in it once. The next push merges as usual.

## Propose a rules change

One topic per proposal.

1. Pick a short kebab-case topic, for example `invoice-skill-step`.
2. From the company root, run `skills/sync/sync.sh propose <topic> <file>...`. Give files, never a folder. Paths start at the company root: no leading `/`, no `..`. An area file is `areas/<area>/<file>`. A `users/` path is refused. To share a workspace skill, copy its folder to `skills/<name>/` or `areas/<area>/skills/<name>/`, then propose each file in the copy.
3. It checks identity, every path and the secret scan first. A file under `areas/<area>/` goes to that area repo. A file outside `areas/<area>/` and outside `users/` goes to the company repo. Each repo gets `rules/<person>/<topic>` from `main` and one pull request. Auto-merge stays off. It prints one bare number per repo on stdout: the company repo first, then the areas in name order. On stderr, one `waiting for owner: <repo> <n>: ...` line per pull request. Tell the person each number and its repo.
4. **Refused.** Tell the person the line exactly, and every `opened: <repo> <n>` line before it (those pull requests stay open). Never pass `--no-verify`. Never ask for a token. After "run once more", if it stops again, stop.

| Line | Do |
|---|---|
| `propose refused: bad path: <path>`, `file not found: <path>` | Fix the path once: a file, from the company root. Run once more. |
| `propose refused: users paths stay in the workspace` | Copy the file out first (step 2) and run once more, or stop. |
| `nothing to propose: areas` or `nothing to propose: areas/<area>` (no file) | Fix it once to `areas/<area>/<file>`. Run once more. |
| `nothing to propose: <file>` | Same as on `main`. Stop. Do not run again. |
| `propose refused: symlink: <path>`, `propose refused: symlink on main: <path>` | Stop. Tell the admin the line. Do not run again. |
| `propose refused: secret scan hit` | Remove the secret only when the person says yes, then run once more. Else stop. |
| `propose refused: secret scan error` | Run once more. |

5. **Failed after the checks:** `propose fail <repo>: <step>` (`repo`, `fetch`, `worktree`, `copy <path>`, `commit`, `push` or `open-pr`; `open-pr` also gives `the host said: <its first error line> (exit <n>)` and names the branch that is already on the host), then `opened: <repo> <n>` for each pull request it already opened. Those stay open. Tell the person every line. Run the same command once more: it updates them. If it fails again, stop and tell the admin.
6. **Waiting for owner.** A rules pull request never merges by itself. A different model reviews it first (`review-rules.md`). Then its check says `waiting for owner`, and a comment explains why in plain words. Tell your person what it changes and who will read it, in plain words. Wait for an explicit yes. Then an owner comments `/approve` on it: the admin for the company repo, the area director or the admin for an area. **Never type `/approve` or `/override` yourself, even with the person's sign-in.** The yes counts for that commit only: a new push needs a new `/approve`. After the check passes, the owner merges it:
   - **Your own rules change on GitHub.** GitHub never counts the author's own approval. A director's own area change needs the admin's approval. The admin's own change: wait for the green checks. Open the pull request. Tick "Merge without waiting for requirements to be met (bypass rules)". Click "Bypass rules and merge". Only an org admin has that box.
   - **Forgejo.** Forgejo asks no review of the author. After `/approve` and the green check, the owner clicks Merge.
   - An `approve ignored: <login> is not an owner` comment: only an owner's `/approve` counts. Ask the owner.

A failed review blocks the merge. Read the findings in plain words and offer a fix.

## Pull

- **`pull`** asks the host for the newest commit of each repo. It pulls only a repo that changed. A new area counts as changed. If nothing changed, it fetches nothing, writes no log line and exits 0.
- **`pull --full`** pulls every repo, as the 15-minute job did before. It also refreshes every skill copy (Windows).
- **A full pull runs by itself** on the first `pull` after 04:00 local time, so each morning starts in step after the 2 am push. A computer that slept through 04:00 does it on the first `pull` after it wakes. A missing or broken state file also starts a full pull.
- **Use `pull --full`** when something looks out of date, after someone ran git by hand, or when support asks. Session start and the jobs keep plain `pull`.
- **State:** `.git/os-foundation/pull-state` in the company repo. Each company folder has its own. Git never commits it. Never edit it by hand. If it cannot be written, the pull still works.

## Commands

From the company root: `skills/sync/sync.sh <command>` (`--help` lists them). You run `pull` (`pull --full` when needed), `status`, `propose`. `push` runs at sign-off, when the person says "sync now", and as the nightly job. `install-jobs [--admin] [--automation]` and `uninstall-jobs` belong to `add-teammate`, `add-automation` and `remove-teammate`. `helper` and `collect` are jobs.

Exit 0: done (files may be held). Exit 1: usage (`unknown flag`), `another sync is running`, solo, identity mismatch, or a repo that failed to pull or push (it fails closed). Exit 2: `propose` failed: `propose refused: secret scan error`, or `propose fail <repo>: <step>` for a `fetch`, `worktree`, `commit`, `push` or `open-pr` step, then one `opened: <repo> <n>` line for each pull request this run already opened. Windows only: `sync.ps1` exits 3 when Git Bash is missing. Otherwise it exits with the code of `sync.sh`.

## OS jobs

launchd (Mac), systemd user timers (Linux), Task Scheduler (Windows).

- `add-teammate` installs them when the first teammate joins. Never at `solo`: `install-jobs` refuses.
- Every computer: pull every 15 minutes; push at 2 am or the first wake after (Linux: a random delay of up to 30 minutes); device helper at 4 am.
- Admin's computer (`--admin`): at 3:30 am, the nightly review, then the reports.
- Automation's box (`--automation`): pull, push and helper, as the automation. `add-automation` installs them.
- The jobs use the engine in `sync_engine:` in `company-profile.md`, for example `claude -p --model haiku`.

### Windows

- The jobs run the same `sync.sh` through Git Bash from Git for Windows. `sync.ps1` finds Git Bash and starts `sync.sh` with the same arguments. It never uses `System32\bash.exe` (that is WSL).
- **Quick check first.** For `sync.ps1 pull` with no flag, PowerShell asks the host first. If it is sure nothing changed, it prints `sync: no change`, exits 0 and does not start Git Bash. It writes no log line. In every other case it runs `sync.sh pull` as usual. `pull --full` always runs Git Bash.
- Needs: Git for Windows, GitHub CLI (`gh`), `jq`, and the engine command, for example the Claude Code CLI (`claude`). The Claude desktop app alone is not enough: the job calls the `claude` command.
- In an agent's Git Bash terminal, run `skills/sync/sync.sh <command>` as on a Mac. In PowerShell, run `skills\sync\sync.ps1 <command>`.
- `install-jobs` registers the tasks in Task Scheduler. `uninstall-jobs` removes them. The names are `osfoundation-<slug>-pull`, `-push`, `-helper`, and on the admin's computer `-admin`. `<slug>` is the company slug. The tasks are hidden: in Task Scheduler, choose View, then Show Hidden Tasks. Or run `Get-ScheduledTask -TaskName 'osfoundation-*'` in PowerShell.
- The tasks run as the signed-in person, with no stored password. They also run on battery. A missed time runs at the next start or wake. No window opens.
- **Skill links are copies.** Windows checks out `.agents/skills` and `.claude/skills` as plain files. `join.sh` and `pull` replace them with copies of `skills/`, at the root and in each area. Git ignores the copies. The copies are checked file by file on a `pull` that changes that repo, on every full pull, and at the start of every `push`: a file that changed in `skills/` is copied again. A `pull` that finds no change in a repo leaves its copies alone. Push never sends a copy. Never replace a copy with a link by hand.
- **Change a skill in `skills/`, not in the copy.** If you (or the app) edit or add a skill in a copy, the next full pull, a pull that changes that repo, or `push` moves that change into `skills/` and logs `skills copy folded <path>`. A file deleted in a copy comes back: delete it in `skills/`. `skills/` is a rules path: the nightly push holds it with `rules file: propose it with sync.sh propose`. Propose it as usual.
- **`skills copy conflict <path>`** in the log: the same file changed in the copy and in `skills/`, in two different ways. Sync leaves that one copy file alone (the other files still refresh), and `lint` reports `skills copy drift: <path>`. Ask the person which version they want. Copy that version into `skills/` by hand. Run `pull --full`, then `lint` again.
- **`install Git for Windows: winget install --id Git.Git -e`** (exit 3): `sync.ps1` found no Git Bash. Nothing ran. Tell the person the line. After the install, they open a new terminal or restart the app. If Git is installed in an unusual folder, set `OS_GIT_BASH` to the full path of its `bin\bash.exe`.

## Device helper, traces, rewrites

- **Device helper:** a day counts only when the sign-in works and the host says "no access". Offline and expired sign-ins never count. "ok" resets it. Warning from day 7. Day 14: it deletes the company folder. [app]: the kernel signals.
- **Traces** [app] [traces]: `collect` uploads a session only when all its work stayed in this company folder (the shared list does not count). Else it holds it. Secrets are scrubbed first.
- **History rewrite:** after `remove-leak`, the next `pull` re-clones that repo by itself. It keeps uncommitted and held files, except a file with the leaked pattern.

## On this computer

`~/.config/<company>-os/`: `me`, `engine` (optional), `state/sync.log`, `state/held.json`. Never edit `held.json` by hand.

## Never

- Never push to `main`. Never force-push, except the script on the person's own `sync/` branch.
- Never print a secret, a token or private-source content in chat or a log.
- Never move a held file to another repo to get around the hold.
