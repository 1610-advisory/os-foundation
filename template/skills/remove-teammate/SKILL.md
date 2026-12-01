---
name: remove-teammate
description: Remove a person who is leaving the company (or an outside party whose work ends). Revokes their access first, archives their workspace, marks their people page, gives their automations a new owner, and lists the AI vendor seats to remove. The device helper then deletes the company folder from their computer. Team level only. Use when someone says "remove {{PERSON}}", "{{PERSON}} is leaving", "offboard {{PERSON}}", or "end access for the agency".
---

# Remove a teammate

Team level only. Read `level:` in `company-profile.md`. At `solo` there is no one to remove: say so and stop.

Only the admin runs this. It runs on the admin's computer.

How to run it:
- Ask one question at a time. Give a suggested answer with each question.
- Run the script.
- Explain the result in plain words.

The flags are in `skills/remove-teammate/CLI.md`. Use exactly those.

## 1. Questions (one at a time)

1. **Who is leaving?** Find their page in `people/`. Say their full name and slug back. Ask the admin to confirm.
2. **Their automations.** Look in `automations/*/AUTOMATION.md` for automations this person owns. None: skip this question. Automations keep running when an owner leaves: they are company infrastructure. Ask who owns them now. Suggest the `manager:` on the person's page. No manager: suggest the admin.

The script refuses to remove the last admin. If this person is the last admin, help name a new admin first.

## 2. Run it

Run `skills/remove-teammate/remove.sh --person <slug>`. Add `--new-automation-owner <slug>` when the admin named someone other than the manager. With no flag, the script uses the manager, else the admin.

After the revokes, the script asks the host what access the person still has: any pending org invite (`host.sh invites`), org membership (`host.sh org-membership`), and access on the company repo, each area repo, their workspace and the admin's library repo `<slug>-library` when it exists (`host.sh user-access`). The areas are the ones on their page, the ones checked out here, and every repo their teams grant. An area that is not checked out here still counts. Each other repo in the org counts too, so an invite on an old area is cancelled. The host can take some seconds to drop access, so the script reads again for up to about 30 seconds. An answer the host cannot give counts as still there. A pending invite counts as access: the person would get in the moment they accept. It prints `revoked:` only when nothing is left. Otherwise it lists each place that still has access and exits with an error.

If it exits with an error, tell the admin the exact message and each repo it lists. Never say access is gone unless the script printed `revoked:`. Fix the cause it names and run it once more. If it stops again, stop.

## 3. What it does, in this order

1. **Revoke first.** It removes the person from their teams, from each repo grant (the library repo too, which admins get by a direct grant) and from the org. It cancels every pending invite too, for a person who never accepted. Their sign-in no longer reaches any company repo.
   Held mode (`host_mode: held`): the org is the advisor firm's, with other companies in it. The script changes only this company's teams and repos, by their exact names (`<slug>-os`, `<slug>-library`, `<slug>-<area>`, `<slug>-user-<person>`), never another company whose slug starts the same way. The person stays in the holder org and keeps any org invite, and it prints one `org: held mode` line. Tell the admin: only the holder's owner removes a person from the holder org, by hand. The script does not check direct grants on repos that are no longer a known area of this company (`org repos: held mode, not checked`): the holder's owner checks those by hand.
2. **Workspace.** It archives their workspace repo. Only the admin can read it. The company keeps it. The admin may turn on deletion. It also closes any open pull request that added this person (`rules/*/add-<person>`), so it does not stay open and conflict, and deletes the person's sync branches (`sync/<person>/*`).
3. **People page.** It sets `left:` to today on their page in `people/`. The page stays.
4. **Automations.** Each automation they owned gets the new `owner:` in its `AUTOMATION.md`.
5. **By pull request.** The changes to `people/` and `automations/` go on one branch and one pull request. It merges by itself when the checks pass. `automations/` holds rules files, so the model review runs. On GitHub, when `automations/` changed, the admin is the author and merges it by hand. The script turns auto-merge off (an earlier run may have turned it on) and prints `merge-by-hand:`. If auto-merge could not be turned off, that line says it may merge by itself: the admin first opens it and clicks "Disable auto-merge". Then the admin waits for the green checks, opens the pull request and merges it. When the admin is the only code owner, a plain merge works. If GitHub asks for a review, they tick "Merge without waiting for requirements to be met (bypass rules)" and click "Bypass rules and merge". Nobody writes to `main`.
6. **Vendor seats.** It prints one `seat:` line per AI vendor seat listed under Connections in `architecture.md`.

Their notes and action logs stay in the areas. They are company knowledge.

## 4. Tell the admin

One line each:
- Access is gone now. Held mode: say "Repo access is removed. Holder org membership is not changed."
- The workspace is archived. Only you can read it.
- `people/` is marked. Automations have a new owner (name them). Give the `pr:` link.
- **Rotate the review key.** Anyone who could push a branch could read it. Make a new key at the vendor, set it with `skills/_host/host.sh set-secret OS_REVIEW_KEY` (the line in `add-teammate` A3; it hides the key), then delete the old key. Held mode: add `--repo <repo>` for the company repo and each area repo (`<slug>-os`, `<slug>-<area>`). Never set it on the holder org.
- **Remove these vendor seats now.** Read the printed list. The admin removes each seat in that vendor's admin page. This is the only lever on vendor memory and chat history. What a vendor keeps after that is the vendor's rule.
- **Their computer.** The device helper deletes the company folder by itself. Explain the signal below.

## The device helper

The person accepted this when they joined (`joining-terms.md`). No step is needed from them or from the admin.

- A day counts only when all three are true: the helper ran, their sign-in works, and the company repo says "no access".
- Days with the computer off or offline do not count. An expired sign-in does not count.
- After 14 counted days, the helper deletes the company folder. It warns on that computer first. If the folder holds `library/`, it deletes nothing and holds instead: library media is never pushed, so that folder is its only copy. The admin moves `library/` out first.
- So leave, holiday or a dead laptop never deletes anything. Only removed access does.
- If it ever deletes by mistake: everything pushed is on the host. Run Part B of `add-teammate` again. It takes minutes. Library media and data are never pushed, which is why the helper never deletes a folder that holds `library/`.

Copies outside the folder (agent transcripts, backups, hand copies) are the person's to delete. They agreed to that when they joined.

## Outside parties

A firm, agency or bookkeeper is removed the same way, one company at a time. They delete every copy of company data. They may keep anonymized notes on methods: no names, numbers or detail that points to the company, unless a special agreement says otherwise.

## Not in v1

App level (the 1610 OS app): the app removes the person and drives the same steps. PHI installs delete the workspace by the company's record policy. Neither is in this script yet: it prints `phi: app-level-not-in-v1`.
