# Template drift: how fixes move between the template and company OS repos

Status: design. Section 1 is not built. The weekly harvest (section 2) is written as a routine, not scheduled yet.

A company OS starts from `template/`. After that, two kinds of fixes appear:

- **Template fixes**: os-foundation fixes a stock file (a skill, a check script).
- **Company fixes**: a company fixes a stock file in its own repo.

Both kinds get lost today. Example: a company OS still had an old owner parse in `.github/scripts/override.sh`. The template had fixed it with `page_field`. The other way: a company fixed `skills/sync/pull.sh` in its own repo, and the template did not have the fix.

## 1. Template fixes reach company repos: a drift check, then `upgrade --refresh`

We already have the update step. `upgrade --refresh` opens one rules pull request per repo. It replaces each stock file that is exactly as some release shipped it (`stock-hashes.txt`). It keeps a file the company changed, and prints `kept: <file>`.

Two gaps cause drift:

1. Nobody runs the refresh. It runs only when a person asks.
2. A `kept:` file never gets a fix. The company changed one line, so the template fix never reaches it.

Decision: **add a drift check. Do not add a new `sync-template` skill.** A second update path would do the same work as `upgrade --refresh`, with its own bugs. The drift check is read-only and cheap. It makes the existing path run, and it fixes gap 2.

The drift check (a new `lint` finding and a `upgrade --refresh --dry-run` report line):

- For each stock file, find the release it started from: the newest line in `stock-hashes.txt` whose blob is in the file's git history in the company repo.
- `behind: <file>`: the file is as shipped, but an old release. The fix: run `upgrade --refresh`.
- `drift: <file> (from release <r>)`: the company changed the file, and the template changed it after release `<r>`. The check prints both diffs: company vs `<r>`, and `<r>` vs now.
- For a `drift:` file, the refresh may do a 3-way merge (base: release `<r>`; ours: the company; theirs: now). A clean merge goes into the refresh pull request, marked for review. A conflict stays `kept:`, with the two diffs in the pull request body.

Who runs it:

- A company linked to the 1610 OS app: the app runs the drift check each week and opens the refresh pull request. The pull request goes through the normal checks and owner approval.
- A company with a folder only: `lint` prints the `behind:` and `drift:` lines. The person runs `upgrade --refresh` when they choose.

## 2. Company fixes flow back: the weekly harvest

A company that fixes a stock file merges a rules pull request in its own repo. The weekly harvest finds these.

- A routine outside this repo (it needs access to the company repos) runs each week.
- It lists the rules and skills pull requests merged in each company OS repo in the last 7 days. Paths: `AGENTS.md`, `CLAUDE.md`, `.claude/`, `skills/`, `.github/scripts/`, `scripts/`.
- For each one, it says if the same fix is already in os-foundation `main`: `yes`, `no` or `partial`.
- It reads one company repo at a time and compares it only to the template. It never compares companies.
- The output has no names: a repo label, the pull request number, a one-line summary, and the answer.
- The app lead reads the output and opens os-foundation pull requests for the `no` and `partial` rows. The fix is written again from the description. Company files are never copied.

## 3. What is built now

- The weekly harvest (section 2), as a routine spec. It is not scheduled until the app lead reviews it.
- Section 1 is design only.
