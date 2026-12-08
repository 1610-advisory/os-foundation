---
name: kernel-cli
description: >
  Use the company kernel from the terminal with the `ops` command: find a named request,
  read its input, run it as yourself, behind the same locks and audit log as the app and
  the connector; and read the company knowledge base (KB: the notes your account may read) with
  `ops notes`, and the company's shared skills with `ops skills`. Use when a git user in Claude Code (or a similar agent) asks to "look up a
  customer", "add a job", "what is on my day", "run <request>", "check the CRM", "check the
  KB", "check the brain", "what do our notes say about X", "find the SOP for X", "how do we do X here", or any question about live
  records or notes outside this folder, and `level:` in company-profile.md is `app`.
---

# Kernel CLI

The kernel is the company's one door to live records (customers, jobs, datasets). The `ops` command talks to it as **you**: same sign-in, same locks, same audit log as the app screens and the AI connector. It sees nothing more than you may see.
Use it for records, and to read notes in areas that are not on this computer. Notes, SOPs and decisions are written in the area folders (markdown). Never copy records from `ops` into notes; add its key to the note's `records:` list (for example `"crm:job:J-1042"`) instead.

## 1. Check it is there

1. `company-profile.md` says `level: app` (the company has a kernel). If not, the company has no kernel: stop and say so.
2. `ops --help` runs. If not, ask the admin how to install it for this computer. Do not install it from another source.
3. Signed in: `ops commands` lists requests. If it says you are not signed in, the person runs `ops login` in their own terminal. Never ask for a token in chat, and never put a token in a file, a command line or a log.

## 2. Find, read, run

1. **Find:** `ops commands` lists every request your sign-in may call. Search it for the job (`ops commands | grep -i job`).
2. **Read:** `ops describe <name>` shows the input, the output and an example. Read it before the first call of a request in this session.
3. **Run:** `ops <name> --flag value` (flags come from the input), or `ops <name> --input '<json>'` for the whole input. Add `--output json` when you will read the answer in code.

Kinds of request:
- **read:** run it.
- **write:** say in one line what will change, then run it. Use `--dry-run` first when the change is large or you are not sure.
- **risky** (archive, merge, bulk change, sends something outside): ask the person first. The kernel may answer "waiting for approval" (exit 2). Give the person the link. Do not run it again to get around it. A built tool's `risky` request is never on the connector, and a tool write that needs approval is refused (`approval_needed`), not queued.

## 3. Read the knowledge base (notes)

The door reads notes from its own copy of the area repos. It shows the notes your account may read. From door 0.5.2 on, that is:
- the folders of the areas (and sub-areas) where you are a manager, member or viewer;
- your own workspace folder;
- every folder, if you are an owner or admin.
A folder that is in no area is for owners and admins only. On a client with health data (PHI), you also need the PHI read scope; without it the door refuses. This can differ from what you can open in git, because git access is set in a different place. An older door can show more than this.

1. `ops notes ls` lists the folders (roots) you may read. `ops notes ls <root>/<folder>` lists what is in one folder.
2. `ops notes search <words> [--root <root>] [--limit N]` finds notes. Every word must match.
3. `ops notes cat <root>/<path>` reads one note.
4. Add `--output json` when you will read the answer in code.

- If the door refuses a note or says "not found", that is the answer. Do not look for the note another way (other paths, roots, copies or another person's sign-in).
- `ops notes` lists no roots, or a folder you need is missing: ask the owner or an admin to add you to the area, or to link the folder to an area. `ops notes` is not a command: this door is older, so read the area folders on this computer.
- To change a note, edit it in the area folder on this computer and let the normal sync push it. The door does not write notes yet.
- When you use a note from the door in an answer, give its path. Do not copy a whole note into another area.

### Shared skills

Skills are how this company does a kind of task (for example a quote follow-up). The door shows the skills of the company, of your areas and of your workspace, with the same access as notes (door 0.5.3 and later).

1. `ops skills ls [<root>]` lists the skills you may read.
2. `ops skills cat <root>/<name>` reads one. Read it before you do that kind of task, and follow it.
3. `ops notes cat <root>/skills/<name>/<file>` reads a file that the skill names.

- "No skills you may read yet" is an answer, not an error.
- `ops skills` is read only. To change a skill, edit it in the area folder on this computer.
- `ops skills` is not a command: this door is older. Use the skills on this computer.

## 4. Exit codes

| Code | Means | Do |
|---|---|---|
| 0 | Done, or a preview | Report the result. |
| 2 | Waiting for approval | Give the link. Stop. |
| 3 | Bad input | Read `ops describe <name>` and fix the input. |
| 4 | Not signed in, or not allowed | Sign-in: the person runs `ops login`. Not allowed: say so. Never try another way in. |
| 5 | Conflict (someone changed the record) | Read the record again, then ask. |
| 1 | Other | Show the error line. Do not retry in a loop. |

## 5. Rules

- A refusal is the answer. Do not look for the record another way (a copy, an export, another person's sign-in).
- Never paste record lists, personal details or exports into notes, chat logs or commits. Quote only what the person needs, and give the "as of" time.
- For one request that changes many records, ask first, even if it is not marked risky.
- Retry a write only with the same `--idempotency-key`, so it does not run twice.
- A request you need is missing: say so, and say which tool should own it. Do not work around it with direct file access.
