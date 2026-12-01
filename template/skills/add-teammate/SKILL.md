---
name: add-teammate
description: Turn on the team level and give teammates access to the company OS and only the areas they should see. Part A on the admin's computer, Part B on each teammate's. Use when someone says "add a teammate", "give {{PERSON}} access", "share this with my team", "set up {{PERSON}}'s computer", or a hand-off message sends a teammate here.
---

# Add a teammate

Access works by repo. A teammate gets the company repo, their own private workspace, and only the area repos they should see. **Part A** runs on the admin's computer: the first time it turns on the team level; later it adds one person. **Part B** runs on the teammate's computer.

For each part: ask one question at a time, with a suggested answer. Write the answers file (flags and keys: `skills/add-teammate/CLI.md`). Run the script. Explain the result in plain words. Never put a password, token or key in the answers file or in the chat.

**Held mode.** An advisor firm may hold the company's repos in its own GitHub org until the company buys the OS. Only the advisor's people see them, and team setup changes nothing org-wide there. At handover, `skills/handover/SKILL.md` moves a fresh copy to the company's own org.

## Part A — on the admin's computer

### A1. Check first

1. Read `level:` in `company-profile.md`. `solo`: go on. `team` or `app`: go to A6.
2. The script refuses a synced folder (iCloud Drive, Dropbox, OneDrive, Google Drive). Help move it first.

### A2. Questions (one at a time)

1. **Git host.** Suggest GitHub. A company may use its own Forgejo. Say plainly: there the code-owner review is weaker; a person who can merge can remove the review request.
2. **GitHub plan.** Say this plainly:
   > The team level needs a GitHub organization on the **Team plan** (paid). The Free plan cannot enforce review on private repos. On Free, any change could go into `main` with no check.

   No organization yet: help make one at github.com/organizations/new on the Team plan. Do not go on with a Free organization.
3. **Organization name.** The repos belong to the company, not to one person. Ask first: "Is this company's GitHub org its own, or is it held by an advisor's org for now?" Own: `host_mode=own`. Held: `host_mode=held`, `holder_org=<the advisor's org>`, and `org` is that org.
4. **Sign-in.** GitHub: the admin runs `gh auth login` in the browser, then `gh auth refresh -s admin:org,workflow`. `admin:org` lets setup make teams and check the org review key. `workflow` lets it push the checks workflow. Forgejo: the admin puts their token in `~/.config/{{COMPANY_SLUG}}-os/forgejo-token` (mode 600). Never you.
5. **The people.** The admin first (`role` `admin`), then each teammate: full name; slug (suggest first name, lowercase); git host username; work email; role (`director` approves rules changes in their areas, else `writer`); areas (suggest the fewest that let them do their job); manager, optional (their automations go to the manager if they leave).
6. **Area directors.** Who approves each area's rules changes? Suggest the admin.
7. **Nightly check engine.** Which AI does the admin use most? Suggest its headless command with a small model, for example `claude -p --model haiku`.
8. **Own org.** GitHub only. Does the org hold any repos that are not this company's? Yes: put `org_own=no` in the answers. Then setup never changes the org settings.
9. **Held mode only.** The admin is the advisor firm's owner: `role=admin` and `holder=true` (the owner on record until handover). Each other person is also the advisor firm's, with `holder=true`. The company's own people are not added yet. Their people pages may be written as notes. The scripts trust `person.<slug>.holder=true` in the answers file: only the holder's owner writes it, and only for a person of the advisor firm.

### A3. The review key

Every pull request gets a review by a second AI model before it merges. Ask for one key from a **second AI vendor**.

Tell the admin plainly: only the review check uses it. It sends only the pull request under review (title, body, diff), nothing else. Each review is one model call, at that vendor's normal price. It is an org secret on the git host, never a file. Anyone who can push a branch can read it: the git host works that way. So use a key made only for this review, with a spend cap, and rotate it when someone leaves.

Ask, one at a time:
1. **Which vendor is the key from?** `anthropic`, `openai`, `xai` or `openrouter`. An OpenRouter key reaches many vendors' models. With it, ask which model; the default is `openai/gpt-4o-mini`.
2. **Is that the company's own AI vendor?** No: `second-vendor` (suggested). Yes: `same-vendor`; say plainly: "Weaker review: same vendor." For `openrouter`, the vendor is the model's maker: the part before `/`.

No key at all: say plainly: "No review key: every pull request fails the model review until you add one." Nothing merges until then.

**The admin sets the key, never you.** Best before `team-on.sh` runs. On GitHub the admin's sign-in needs `admin:org` for this (A2 item 4). In their own terminal window, in the company folder, they run this line. Fill `<host>` and `<org>` (Forgejo: add `OS_HOST_URL=<url>`). It asks `OS_REVIEW_KEY:` and does not show what they type. `team-on.sh` and `upgrade` print the same line, filled in, as `review-command:`.

```
OS_HOST=<host> OS_ORG=<org> skills/_host/host.sh set-secret OS_REVIEW_KEY
```

Held mode: never set it on the holder org (every repo there could read it). Copy the `review-command:` line from `team-on.sh`: it adds `OS_HOST_MODE=held` and one `--repo <repo>` per repo.

Never run it for them, ask for the key in the chat, or read it back.

### A4. Run it

0. **Sweep before access** (first invite). For each teammate, run `skills/add-teammate/sweep.sh --person <slug> --areas <their areas>` from the company root. Show the admin the whole output once. It lists every file they will read, `look:` lines (access, billing, ownership, leadership) and `history:` lines (deleted files still in the history). Ask: "Is it fine for them to read all of this?" Move admin material to `areas/admin/` first. For a file in `history:` that must go, run `remove-leak` now: before the first teammate it is cheap (see that skill). Wait for a clear yes.
1. Write the answers file from A2 and A3, with `review_vendor` and `review_kind` (`review_model` only if the admin names one). Never the key.
2. Run `skills/add-teammate/team-on.sh --answers <file>`. It writes `.github/review.conf` (vendor, model, kind) for the review check.
3. It checks that the key exists (`host.sh secret-exists`). Read its review line to the admin as printed:
   - `no review key: every pull request fails the model review until you add one`: the admin sets the key (A3), then run `team-on.sh` again.
   - `weaker review: same vendor`: say it plainly. The key works.
   - `could not check the review key: sign in as an org owner`: the key may be set, but this sign-in cannot read org secrets. The admin runs `gh auth refresh -s admin:org`, then run `team-on.sh` again.
   - `This GitHub org is on the Free plan...`: it stopped before any change. Team setup protects private repos with rulesets, and GitHub Free has none. The admin moves the org to GitHub Team, then run it again. There is no Free-plan team mode. Solo works on any plan.
   - `org settings: base permission none, members cannot make repos (was: ...)`: GitHub only. Say it plainly: org members now see only the repos their teams give them, and cannot make repos.
   - `org settings: ask an org owner to set Base permissions to "No permission" ...`: GitHub only. Give the admin the link. An org owner sets both settings on that page. Setup went on.
   - `the gh sign-in needs admin:org and workflow`: it stopped before any change. The admin runs `gh auth refresh -s admin:org,workflow`, then run it again.
   - `push refused for <repo>: the sign-in cannot write workflow files`: same fix, then run it again. The second run pushes the repo it left empty before it protects it.
   - `invite: <login> is not an org member; adding them to <team> sends an org invite ...`: GitHub only. Tell the admin that person gets an org invite email, and must accept it before they join. No new seat if they already use one as a collaborator.
   - `me: this computer signs in as <login>, which is no person in the answers ...`: the person running it (for example an outside advisor who is an org owner) is not in the answers. Add them as a person and run it again, or write the config `me` file by hand. Until then `sync push` stops with `identity mismatch`.
4. If it stops with an error, tell the admin the exact message. Fix the cause it names (if it names `sync.sh propose`, propose those files), then run it again once. A second run changes nothing already done. If it stops again, stop. Do not say the team level is on.
5. **The library.** Only if `library/.git` exists on this computer: run step 3 of "Make it" in `library/README.md` now. That makes a private `{{COMPANY_SLUG}}-library` repo, grants it to admins only, and runs the access gate. Push only when every teammate's output is exactly `{"access":"none"}`. Any other output or any error: push nothing, stop, and tell the admin. The rest of the team level still stands.

### A5. Explain what turned on

One line each:
- **Repos.** Company and areas are private repos on the host, with history. Each person has a private workspace (that person, their AI, the admin).
- **Review.** Nobody writes to `main`, the admin included. Changes go by pull request and merge when the checks pass: secret scan, `lint`, model review. Rules files also need their code owner (area director; admin at the root). On GitHub the author's own approval never counts: a director's own area change needs the admin's approval, and the admin merges their own with the bypass box (`skills/sync/SKILL.md`). On Forgejo the author's own change merges on green checks.
- **OS jobs here.** Pull every 15 minutes, push at about 2 am, then the nightly review and reports. `level: team`.
- **Leaving.** `remove-teammate` and the device helper; `joining-terms.md` at join. `privacy.md` lists the team places.
- **Chat apps.** GitHub only: upload `company-skills` once per chat vendor account (its `SKILL.md`). Forgejo: people use a local agent.

Then show the **hand-off message** the script printed for each teammate. The admin sends it. It holds no secrets.

### A6. Add one more person later

Ask A2 items 5 and 6 for the new person. Held mode: only a person of the advisor firm, with `holder=true` (A2 item 9). First run the sweep (A4 step 0) for them, show the admin, and wait for a clear yes. Then run `skills/add-teammate/add-person.sh --answers <file>`. Their people page goes in by pull request. It waits for the admin's `/approve` (it changes the company root): tell the admin in plain words, and never type `/approve` yourself. Show the hand-off message. If it printed an `invite:` line (GitHub, a person outside the org), tell the admin: the person accepts the org invite before they join.

If `library/.git` exists on this computer: a new admin gets `skills/_host/host.sh grant {{COMPANY_SLUG}}-library <login> admin`. Anyone else gets the access gate from `library/README.md`: `skills/_host/host.sh user-access {{COMPANY_SLUG}}-library <login>` must print exactly `{"access":"none"}`. If it prints anything else, or fails, stop and tell the admin. Push nothing to the library until it passes.

A new area later: run `add-area`.

## Part B — on the teammate's computer

### B1. Tools and sign-in

1. Check `git --version` (GitHub: also `gh --version`). Missing? Help install them (Mac: `brew install git gh`).
2. **Windows.** There is no company folder yet, so the commands are here. Check each in PowerShell: `git --version`, `gh --version`, `jq --version`, `claude --version`. Install what is missing, one line each:
   ```
   winget install --id Git.Git -e
   winget install --id GitHub.cli -e
   winget install --id jqlang.jq -e
   irm https://claude.ai/install.ps1 | iex
   ```
   - Git for Windows gives Git Bash. The sync jobs run through it.
   - Say plainly: the Claude desktop app alone is not enough. Its own Claude Code is not on `PATH` and is not signed in outside the app. The nightly check calls the `claude` command, so the Claude Code CLI must be installed. The installer puts it in `%USERPROFILE%\.local\bin` and may not add that folder to `PATH`. The teammate runs `claude` once and signs in. If the company's `sync_engine:` names another tool, install that tool instead.
   - After the installs, close the terminal and open a new one, or restart the app. Then check the four commands again.
   - Home folder: in Git Bash, `git var GIT_CONFIG_GLOBAL` names git's config file. On a domain PC with `HOME` unset it can be on a network drive (for example `I:\`), and `gh auth setup-git` then fails with `could not lock config file`. The teammate sets the user environment variable `HOME` to `%USERPROFILE%` (Settings, Environment Variables, User variables) and opens a new terminal. Do not change it for them. `join.sh` checks it too (`home:` line).
   - No `winget`: send them to each vendor's download page (Git for Windows, GitHub CLI, jq, Claude Code). Stop until the four commands work.
3. GitHub: the teammate runs `gh auth login` in the browser. Then they accept the company's invites, the org invite first (`https://github.com/orgs/<org>/invitation`). Join checks it and stops with that link while the org invite is still open. If the check itself fails, join says so in one `invite:` line with the link, and goes on.

### B2. Folder and clone

1. Ask for the folder. Suggest `~/{{COMPANY_SLUG}}-os`. Refuse a synced folder. Windows: suggest the home folder (`C:\Users\<name>\{{COMPANY_SLUG}}-os`). Not `Documents` or `Desktop`: OneDrive often syncs them.
2. Clone the company repo with their own sign-in. Take the URL from `Company repo:` in the hand-off message. Never guess it:
   ```
   git clone <company repo URL> ~/{{COMPANY_SLUG}}-os
   ```
   In PowerShell, write `$HOME\{{COMPANY_SLUG}}-os` in place of `~/{{COMPANY_SLUG}}-os`. Windows PowerShell 5.1 does not expand `~` for `git`.
   Forgejo: `Host:` in the hand-off is the host address (`host_url`). The teammate puts their token in `~/.config/{{COMPANY_SLUG}}-os/forgejo-token` (mode 600) first.

### B3. The joining terms

1. Show `joining-terms.md` from the clone. Show the whole page.
   - No `joining-terms.md` in the clone: stop. Do not write terms or show other ones. Tell them: `terms: joining-terms.md is missing on main; ask the admin to run the upgrade refresh (or team-on) again, then run join again`. When the admin says it is done, run `git pull` in the clone, then start B3 again. `join.sh` stops with the same line.
2. Name the two main points: when they leave, a helper deletes the company folder (only removed access counts, never leave or an offline laptop); and they delete copies outside the folder themselves (agent transcripts, backups, hand copies).
3. Point to `privacy.md`: every place a copy of company data sits.
4. Ask: "Do you accept these terms?" Yes: go on. They accept once, now. No: stop, and tell them to talk to the admin.

### B4. Run it

Only after a yes in B3.
1. **Slug.** It is in the hand-off message. Confirm it. `host`, `host_url` and `org` come from `company-profile.md` in the clone: do not ask.
2. Write the answers file: `me=<slug>`.
3. From inside the clone, run `skills/add-teammate/join.sh --answers <file>`. It keeps the clone and goes on.
   - Windows: run it in Git Bash. Claude Code on Windows already uses Git Bash. From PowerShell, run it through Git Bash, with forward slashes in the answers path:
     ```
     & "$env:ProgramFiles\Git\bin\bash.exe" skills/add-teammate/join.sh --answers <file>
     ```
   - `join.sh` checks that the engine command (`sync_engine:`, for example `claude`) is on `PATH`. For `claude` it then makes one short call to check the sign-in. On Windows it also checks `jq` and `gh` first. Then it copies the skill links (Windows) and installs the OS jobs (Windows: registers them in Task Scheduler).
4. These lines stop it with exit 3. Install the tool, open a new terminal, and run `join.sh` again:
   - `Claude Code CLI: irm https://claude.ai/install.ps1 | iex` (Windows) or `Claude Code CLI: curl -fsSL https://claude.ai/install.sh | bash` (Mac, Linux).
   - `install jq: winget install --id jqlang.jq -e`
   - `install GitHub CLI: winget install --id GitHub.cli -e`
   - `install <tool> and put it on PATH`: the company engine is another tool. Install it.
   - `Claude Code is in ~/.local/bin, but that folder is not on PATH` (Windows: `%USERPROFILE%\.local\bin`): it is installed, but the terminal cannot find it. Help them do the step the message gives. Do not change `PATH` for them. Then they open a new terminal and run `join.sh` again.
   - `sign in once: run claude, sign in, then /exit`: the CLI is not signed in. The teammate runs `claude`, signs in, types `/exit`, then runs `join.sh` again.
5. On any other error, tell them the exact message. `your workspace <repo> is not reachable: ask the admin`: stop; the join is not done; the admin checks that repo and its grant. Any other error: fix the cause it names and run it once more. If it stops again, stop and send the message to the admin.

### B5. Explain the result

One line each:
- **Folders.** The company folder, `users/<slug>/` (their workspace) and their areas. A `skipped:` area is one they cannot read. That is correct.
- **Who they are.** `~/.config/{{COMPANY_SLUG}}-os/me` names them. The nightly push checks it against their git sign-in.
- **OS jobs.** Pull every 15 minutes, push at about 2 am. Notes go up by themselves. A held file stays here; the next session says why. Windows: they are Task Scheduler tasks named `osfoundation-<company slug>-pull`, `-push` and `-helper`, run through Git Bash with no window (`skills/sync/SKILL.md`, "Windows").
- **Profile.** `users/<slug>/profile/PROFILE.md` holds their voice and preferences. Claude Code, Codex, Pi (and Cursor, with a rules file) load it in every session, read-only. Their AI keeps it current.
- **Terms.** `terms: proposed`: their yes goes on their people page by pull request. Join's push prints that pull request's link (`pr: <url>`). Each later `sync.sh push` prints its link the same way.
- **Where to start.** "For {{AREA_SLUG}} work, open your agent in `~/{{COMPANY_SLUG}}-os/areas/{{AREA_SLUG}}/`. General work: `~/{{COMPANY_SLUG}}-os/`."
- **Grok users only.** The Grok CLI reads none of a folder's rules until the person trusts that folder. Ask them to start `grok` once in the company folder and once in each area folder, and say yes to trust. Check: `grok inspect --json` in that folder shows `"projectTrusted": true`. Skip this when they do not use Grok.

### B6. Phone access and an orchestrator (optional)

Ask once: "Do you want to use Claude from your phone, with a session that stays alive on this computer?"
- Yes: run `skills/remote-setup/SKILL.md` on this computer. It installs Herdr, starts the company session with Remote Control on, keeps the computer awake, starts again after a restart, and ends with its own pass or fail check. Do not set up Remote Control here by hand.
- After remote-setup passes, offer the orchestrator once: "Do you want one always-on session that starts and checks your other sessions for you?" Yes: run `skills/orchestrator/SKILL.md`, section 1. It uses the session that remote-setup made.
- No: skip both. They can ask for either later ("set up remote", "set up my orchestrator").

## Rules for this skill

- Nobody writes to `main`, the admin included. Never write or say otherwise.
- No step after setup needs a person in the daily path.
