---
name: add-area
description: Add an area of the business (marketing, finance, sales, operations, people/HR, apps, or any other) to this company OS as its own git repo, so access can be split later. Use when someone says "add sales", "set up an area for operations", "I'm taking over HR", or during setup.
---

# Add an area

An area is a folder under `areas/` that is **its own git repo**. The company repo ignores `areas/`, so area files never enter the shared history. That is what lets the admin later give one person marketing and not finance.

Folders organize work; areas control access. If the same people will see everything, a sub-folder inside an existing area is enough. Ask: "Will anyone see this who should not see {{EXISTING_AREA}}, or the other way round?" If no, suggest a sub-folder instead.

Run this from the company root.

## 1. Name

Offer the usual list: **marketing, finance, sales, operations, people (HR), apps, everyone**, or other. A customer portal is a tool: it gets its own repo and one record in the apps area (add `apps` first). Its code never goes in the company OS folder. **everyone** [team] holds company-wide meetings and shared tools; every person gets it and the admin directs it. Company facts and memory stay at the root, not in `everyone`. `admin` (leadership, systems and access, the OS build) comes with setup: owners and the advisor only.

Pick a slug: lowercase, hyphens (`customer-service`). If `areas/{{AREA_SLUG}}/` exists, stop and ask. Never `os`, `user-<anything>`, or the name of the admin's private source repo: the area repo is `{{COMPANY_SLUG}}-{{AREA_SLUG}}`, and those names belong to the company repo, the workspaces and that private repo. Suggest `<name>-team` instead. `team-on.sh` refuses them too.

An area is never the company repo. If the person wants to use a repo that already exists for the area, check its URL first: `skills/_host/same-repo.sh --url . <url>`. Exit 2 means it is the company repo (an `https://` and a `git@host:` address of one repo count as the same): stop, tell the person the line it printed, and do not clone it. The company repo is already the root.

## 2. Build it

1. Copy `skills/add-area/templates/_area/` to `areas/{{AREA_SLUG}}/`, hidden files included (`cp -R skills/add-area/templates/_area/. areas/{{AREA_SLUG}}/`). The copy keeps two committed links, `.agents/skills` and `.claude/skills`, both pointing to `../skills`. No link step is needed. If either arrived as a plain file from a file-by-file copy, replace it with the link. Windows (symlinks off): leave the plain files and see step 4. Never make a real symlink there.
2. If `skills/add-area/templates/{{AREA_SLUG}}/` exists (admin, marketing, finance, apps, everyone), copy it on top. Its files replace the generic ones.
3. Replace placeholders in every new file: `{{AREA_NAME}}` (for example "Marketing"), `{{AREA_SLUG}}`, `{{COMPANY_NAME}}`, `{{COMPANY_SLUG}}`, `{{DATE}}` (today, YYYY-MM-DD).
4. Make it a repo: `git -C areas/{{AREA_SLUG}} init -b main`, then commit everything with the message `{{AREA_NAME}} area: start`. **Windows:** before that commit, write each link as a git link entry. A plain file would reach Mac users as a file, not a link. In Git Bash, in `areas/{{AREA_SLUG}}/`:
   ```
   for P in .claude/skills .agents/skills; do git update-index --add --cacheinfo 120000,$(printf '%s' ../skills | git hash-object -w --stdin),$P; done
   ```
   Then commit. Then run `skills/sync/sync.sh pull` from the company root: it makes the local skill copies. Check with `git -C areas/{{AREA_SLUG}} rev-parse --show-toplevel` that the answer is the area folder, not the company folder.
   Then run `skills/_host/same-repo.sh . areas/{{AREA_SLUG}}`. Exit 2 means the folder is a copy of the company repo: stop, and tell the admin the line it printed. `team-on.sh`, the nightly review and reports refuse or skip such a folder, and `lint` reports it.
5. Check the pointer line near the top of the new `AGENTS.md` (and in `CLAUDE.md`): company skills are in `../../skills/`; if that folder is missing, read them from the company repo on the host. The template has it. Do not copy company skills into the area.
6. Logs need no setup: they are per-person files in the area's `memory/logs/`, committed like any file.

## 3. Three questions

Ask one at a time, each with a suggested answer, and write the answers into "What this area does" in the new `AGENTS.md`:

1. What does this area produce each week or month? (posts, reports, invoices, quotes)
2. Which tools does it use?
3. What does "done well" look like?

For each recurring output, offer to write a skill for it later (`write-skill`). Do not write them all now.

## 4. Team level

Read `level:` in `company-profile.md`. At `solo`, skip this step: the area stays a local repo until `add-teammate`.

At `team`, the area must also get its place on the host. The scripts do it. Never call the host yourself.
1. Ask who directs this area (approves its rules changes). Suggest the admin.
2. Ask who may read and write it. Suggest the fewest people. `admin`: the owners only (and the advisor).
3. Write an answers file for `skills/add-teammate/team-on.sh` (keys in `skills/add-teammate/CLI.md`). It must hold everything a first run needs, or the script refuses it:
   - `host`, `host_url`, `org` and `sync_engine` from `company-profile.md`,
   - `review_vendor` and `review_kind` from `.github/review.conf`,
   - the full `person.<slug>.*` block for **every** person in `people/` (not only the new ones), with `{{AREA_SLUG}}` added to `.areas` of each person who gets it,
   - every `area.<area>.director` already in use, plus `area.{{AREA_SLUG}}.director`.
4. Run `skills/add-teammate/team-on.sh --answers <file>`. A second run changes only what is missing. It pushes the area repo with its history, makes the area's team, writes its `CODEOWNERS` files (the director and the admin, in both files), adds the checks, and protects `main`.
5. If it stops with an error: tell the admin the exact message. Do not say the area is on the host. Fix the cause it names and run it once more. If it stops again, stop.
6. Each person who got the area runs `join.sh` on their own computer, from the company folder, with its own answers file: one line, `me=<their slug>`. It clones only the new area. Never reuse the `team-on.sh` answers file for `join.sh`.

## 5. Record it

- Add the area to the "Areas:" line in the company `AGENTS.md`. Solo: commit that in the company repo. [team]: this is a rules file, so propose it with `skills/sync/sync.sh propose add-area-{{AREA_SLUG}} AGENTS.md`.
- [app] Areas and kernel units are one list. The area's slug is its unit in the company kernel (the `admin` area too). Tell the admin to add the unit with the same slug, so its tools, datasets and locks match the area. Never make a unit with no area, or an area with no unit.
- `datasets.md` starts empty. Fill a line when the area gets its first tool or dataset.
- Tell the person how to open it: "For {{AREA_SLUG}} work, open your agent in `~/{{COMPANY_SLUG}}-os/areas/{{AREA_SLUG}}/`."
