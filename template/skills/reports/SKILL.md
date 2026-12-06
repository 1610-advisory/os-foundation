---
name: reports
description: Director and admin reports. A daily "to decide" page per area (only when there is something to decide), a weekly "what happened" page per area, and a weekly company page for the admin in the owners' area. Shows actions and plain counts, never workspace content, and never ranks people. Use when someone asks "what happened this week", "what do I need to decide", "where is my report", "send me the report", or to run a report by hand.
---

# Reports

A report saves the director the reading. It shows nothing the director could not already read in the area.

This skill is for `team` and `app`. At `team` an OS job runs it on the admin's computer each night, right after the nightly review. [app]: a tool timer or standing agent runs it (planned).

## The three reports

| Report | When | File |
|---|---|---|
| To decide | Daily, only when not empty | `reports/YYYY-MM-DD-to-decide.md` in each area |
| Company to decide | Daily, only when the company repo has flags | `reports/YYYY-MM-DD-to-decide-company.md` in the owners' area |
| What happened | Weekly | `reports/YYYY-Www.md` in each area that had work that week |
| Company page | Weekly, for the admin | `reports/YYYY-Www-company.md` in the owners' area |

Weeks are ISO weeks that start on Monday, such as `2026-W43`. The job runs each night and rewrites the week's pages. On a Monday it writes the week that just ended. From Tuesday it writes the current week.

**The company pages never go at the company root.** Everyone reads the root. The company pages go in the owners' area: `areas/admin/` by default, or the area that `report_area:` in `company-profile.md` names. They go by that area's own `review/<date>` pull request, like any area report. If that area is not checked out on the admin's computer, the job writes no company page. It prints `reports: company pages not written: areas/<area> is not checked out here. ...` and exits 2. Check out the area, or set `report_area:`.

**To decide** lists what needs a person in that area: the nightly review's flags, and rules branches not yet merged. One line each. If the review did not run, it says `The review did not run.` Nothing to decide: no file that day. A line never carries an amount of money: any amount in a flag shows as `[amount]`.

**What happened** has these sections, in this order:
1. **Per person:** actions and results, from the logs and merged commits. People are in slug order, never by how much they did.
2. **New facts and skill changes:** the paths added or changed that week, as links, and a count. Not the note text.
3. **Stuck work:** project files under `projects/` whose status is fail. If none, one line says so.
4. **Contradictions:** review flags that say two notes disagree. Path and summary only. If none, one line says so.
5. **Counts:** commits merged, people with actions, and log files.

**Company page** has plain counts per area, one row for each area checked out, a quiet area too (zeros). An area the job could not read says `not read`. When no area has work yet that week, the page says `No area work yet this week.` It does not copy area sentences.

**Rules changes waiting** lists each `rules/*` branch once, by name, even when it is both local and on `origin`. A branch whose changes are already on `main` is not listed, also when it was merged by squash or rebase.

## How it runs

- The job runs `skills/reports/run.sh` from the company root. With no flags it writes the day's to-decide files and the week's pages.
- By hand, every run writes the to-decide files for the date (today, or `--date YYYY-MM-DD`). It also writes the weekly pages for that date's week, or for `--week YYYY-Www`. Only `--daily` without `--week` skips the weekly pages. There is no week-only run.
- The script gathers the facts. A small model (`report-prompt.md`) only picks which action and result sentences to keep, word for word. The counts are the script's, not the model's.
- If the model fails, the page still has the facts and the line `The summary did not run.`
- It writes as an area-scoped identity: the company automation when `automations` is on, else the admin's agent. Every commit carries a `Run-Id:` line.
- It writes on the branch `review/<date>` with auto-merge on. Reports are notes: no person approves them first.

## What a report may show

Only what the area already holds: merged commits and logs on `main`, project status files, the nightly review's flags, and open rules branches. A `Possible leak:` flag never goes into a report: it stays in the admin's digest.

About a person, a report shows **what they did** (actions and results) and **plain counts**. Nothing more.

A report never shows:
- Workspace content (`users/`), drafts or the profile (`profile/PROFILE.md`).
- Traces, chat history or the AI's thinking.
- How a person works: habits, style, speed, hours.
- Private-source content, or any line marked `source: private`. "Replied to a customer email" is fine. What the email said is not.
- Scores, ranks, "top" or "least active" lists, or any comparison of people. The script drops any line with a ranking word.

If you write or edit a report by hand, the same rules apply.

## Format

- Markdown is the default (`format: markdown` in the front matter).
- With the `mdx-reports` switch on: `format: mdx`, and the body may use only these components: `Callout`, `Table`, `Chart`, `CodeBlock`. Chart data sits inline in the file. No imports. No scripts. A company with no app sees the data as text. [app]: the app draws it with the company theme.

## Delivery

The file is the report. This job does not send it anywhere.

A director may want a copy by email, Slack or Teams. If that tool is already connected (`connect-tool` writes it in `architecture.md`), the company page names the channel. Send a copy only when the director asked for it: a short summary and a link to the file. Ask first before the first send (`AGENTS.md` section 10). If no tool is connected, say the report is in the file and offer `connect-tool`.

## When a person asks

- **"What do I need to decide?"** Read today's to-decide file for their area. No file means nothing to decide.
- **"What happened this week?"** Read the weekly file. Answer from it. Link the sources.
- **"Who is most active?" or "how much does X use the AI?"** Say no plainly: reports never compare or rank people. Offer the plain counts for the area.

## Never

- Never read `users/`, `profile/`, traces or another area to write a report.
- Never rank, score or compare people.
- Never quote a private source, a workspace note, a profile or a secret.
