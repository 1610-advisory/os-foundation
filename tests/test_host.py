"""Host layer contracts: profile reader, GitHub dry-run fixtures, token hygiene.

Run: python3 -m unittest discover -s tests -v
"""
import json
import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
HOST = ROOT / "template" / "skills" / "_host" / "host.sh"
PROFILE = ROOT / "template" / "skills" / "_host" / "profile.sh"
LIB = ROOT / "template" / "skills" / "_host"
FIXTURES = ROOT / "tests" / "host" / "fixtures" / "github"
COMPANY = ROOT / "tests" / "host" / "fixtures" / "company" / "company-profile.md"
BODY = ROOT / "tests" / "host" / "fixtures" / "pr-body.txt"
VERBS = [
    "whoami",
    "plan-check",
    "org-settings",
    "org-lock",
    "create-repo",
    "repo-access",
    "protect",
    "unprotect",
    "secret-exists",
    "user-access",
    "team-create",
    "team-add",
    "team-remove",
    "team-repos",
    "org-repos",
    "grant",
    "revoke",
    "org-remove",
    "org-membership",
    "my-membership",
    "invites",
    "cancel-invites",
    "archive-repo",
    "open-pr",
    "auto-merge",
    "auto-merge-off",
    "open-prs",
    "close-pr",
    "drop-logs",
    "pr-status",
    "pr-comment",
    "set-secret",
    "get-token",
    "purge-request",
    "delete-repo",
]


def run(args, env=None, stdin=None):
    merged = os.environ.copy()
    merged.update(env or {})
    return subprocess.run(
        [str(HOST), *args],
        input=stdin,
        text=True,
        capture_output=True,
        env=merged,
        check=False,
    )


def github_env(**extra):
    env = {
        "HOST_DRY_RUN": "1",
        "OS_HOST": "github",
        "OS_ORG": "acme",
        "OS_HOST_URL": "",
        "OS_SLUG": "acme",
        "OS_PROFILE": str(COMPANY),
    }
    env.update(extra)
    return env


def loads(text):
    lines = [line for line in text.splitlines() if line.strip()]
    return [json.loads(line) for line in lines]


class ProfileTests(unittest.TestCase):
    def test_walks_up_and_reads_a_value(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "company-profile.md").write_text(
                "---\ncompany_slug: acme\nhost: forgejo\nswitches:\n  - automations\n  - traces\n---\n\n"
            )
            nested = root / "areas" / "finance"
            nested.mkdir(parents=True)
            env = os.environ.copy()
            env.pop("OS_PROFILE", None)
            env.pop("OS_HOST", None)
            proc = subprocess.run(
                [str(PROFILE), "company_slug"],
                cwd=nested,
                text=True,
                capture_output=True,
                check=False,
                env=env,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertEqual(proc.stdout.strip(), "acme")
            listed = subprocess.run(
                [str(PROFILE), "switches"],
                cwd=nested,
                text=True,
                capture_output=True,
                check=False,
                env=env,
            )
            self.assertEqual(listed.stdout.splitlines(), ["automations", "traces"])

    def test_env_override_and_missing_key(self):
        env = os.environ.copy()
        env["OS_HOST"] = "github"
        env["OS_PROFILE"] = str(COMPANY)
        proc = subprocess.run(
            [str(PROFILE), "host"],
            text=True,
            capture_output=True,
            check=False,
            env=env,
        )
        self.assertEqual(proc.stdout.strip(), "github")
        missing = subprocess.run(
            [str(PROFILE), "not_a_key"],
            text=True,
            capture_output=True,
            check=False,
            env={**os.environ, "OS_PROFILE": str(COMPANY)},
        )
        self.assertEqual(missing.returncode, 2)

    def test_comment_forms_do_not_leak_into_values(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "company-profile.md"
            path.write_text(
                "---\n"
                "switches: [] # none yet\n"
                "areas: [automations, traces] # on\n"
                "notes: # list\n"
                "items:\n"
                "  - automations # keep\n"
                "\n"
                "  # skipped\n"
                "  - traces\n"
                "---\n"
            )
            env = os.environ.copy()
            for key in ("OS_HOST", "OS_HOST_URL", "OS_ORG", "OS_SYNC_ENGINE"):
                env.pop(key, None)
            env["OS_PROFILE"] = str(path)

            def read(key):
                proc = subprocess.run(
                    [str(PROFILE), key],
                    text=True,
                    capture_output=True,
                    env=env,
                    check=False,
                )
                self.assertEqual(proc.returncode, 0, proc.stderr)
                return proc.stdout.splitlines()

            self.assertEqual(read("switches"), [])
            self.assertEqual(read("areas"), ["automations", "traces"])
            self.assertEqual(read("notes"), [])
            self.assertEqual(read("items"), ["automations", "traces"])

    def test_strips_quotes_and_comments(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "company-profile.md"
            path.write_text(
                '---\nhost: forgejo # local\nhost_url: "http://localhost:3310"\nswitches: []\n---\n'
            )
            env = os.environ.copy()
            env.pop("OS_HOST", None)
            env.pop("OS_HOST_URL", None)
            env["OS_PROFILE"] = str(path)
            host = subprocess.run(
                [str(PROFILE), "host"], text=True, capture_output=True, env=env, check=False
            )
            url = subprocess.run(
                [str(PROFILE), "host_url"], text=True, capture_output=True, env=env, check=False
            )
            switches = subprocess.run(
                [str(PROFILE), "switches"], text=True, capture_output=True, env=env, check=False
            )
            self.assertEqual(host.stdout.strip(), "forgejo")
            self.assertEqual(url.stdout.strip(), "http://localhost:3310")
            self.assertEqual(switches.stdout, "")
            self.assertEqual(switches.returncode, 0)


class GithubDryRunTests(unittest.TestCase):
    def assert_fixture(self, name, args, env=None, stdin=None):
        proc = run(args, github_env(**(env or {})), stdin=stdin)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        got = loads(proc.stdout)
        want = loads((FIXTURES / name).read_text())
        self.assertEqual(got, want)
        return proc

    def test_every_verb_matches_its_fixture(self):
        secret = "not-a-real-secret"
        cases = [
            ("whoami.jsonl", ["whoami"], None),
            ("plan-check.jsonl", ["plan-check"], None),
            ("org-settings.jsonl", ["org-settings"], None),
            ("org-lock.jsonl", ["org-lock"], None),
            ("create-repo.jsonl", ["create-repo", "acme-os", "--private"], None),
            ("repo-access.jsonl", ["repo-access", "acme-os"], None),
            ("protect.jsonl", ["protect", "acme-os", "--approvals", "0", "--code-owners"], None),
            ("unprotect.jsonl", ["unprotect", "acme-os"], None),
            ("secret-exists.jsonl", ["secret-exists", "OS_REVIEW_KEY"], None),
            ("user-access.jsonl", ["user-access", "acme-os", "ada"], None),
            ("team-create.jsonl", ["team-create", "writers"], None),
            ("team-add.jsonl", ["team-add", "writers", "ada"], None),
            ("team-remove.jsonl", ["team-remove", "writers", "ada"], None),
            ("team-repos.jsonl", ["team-repos", "acme-company"], None),
            ("org-repos.jsonl", ["org-repos"], None),
            ("grant-user.jsonl", ["grant", "acme-os", "ada", "write"], None),
            ("grant-team.jsonl", ["grant", "acme-os", "team:writers", "read"], None),
            ("revoke-user.jsonl", ["revoke", "acme-os", "ada"], None),
            ("revoke-team.jsonl", ["revoke", "acme-os", "team:writers"], None),
            ("org-remove.jsonl", ["org-remove", "ada"], None),
            ("org-membership.jsonl", ["org-membership", "ada"], None),
            ("my-membership.jsonl", ["my-membership"], None),
            ("invites.jsonl", ["invites", "ada"], None),
            ("cancel-invites-repo.jsonl", ["cancel-invites", "ada", "acme-os"], None),
            ("archive-repo.jsonl", ["archive-repo", "acme-os"], None),
            (
                "open-pr.jsonl",
                ["open-pr", "acme-os", "--head", "sync/ada", "--base", "main", "--title", "sync: ada", "--body-file", str(BODY)],
                None,
            ),
            ("auto-merge.jsonl", ["auto-merge", "acme-os", "12"], None),
            ("auto-merge-off.jsonl", ["auto-merge-off", "acme-os", "12"], None),
            ("open-prs.jsonl", ["open-prs", "acme-os"], None),
            ("close-pr.jsonl", ["close-pr", "acme-os", "12"], None),
            ("drop-logs.jsonl", ["drop-logs", "acme-os"], None),
            ("pr-status.jsonl", ["pr-status", "acme-os", "12"], None),
            ("pr-comment.jsonl", ["pr-comment", "acme-os", "12", "--body-file", str(BODY)], None),
            ("set-secret.jsonl", ["set-secret", "OS_REVIEW_KEY"], secret),
            ("get-token.jsonl", ["get-token"], None),
            ("get-token-automation.jsonl", ["get-token", "--automation", "helper"], None),
            ("delete-repo.jsonl", ["delete-repo", "acme-os", "--yes-test-only"], None),
        ]
        for name, args, stdin in cases:
            extra = {"OS_TEST_MODE": "1"} if name.startswith("delete") else {}
            proc = self.assert_fixture(name, args, extra, stdin)
            if stdin:
                self.assertNotIn(stdin, proc.stdout)
                self.assertNotIn(stdin, proc.stderr)

    def test_purge_request_text(self):
        proc = run(["purge-request", "acme-os"], github_env())
        self.assertEqual(proc.returncode, 0, proc.stderr)
        got = json.loads(proc.stdout)
        want = json.loads((FIXTURES / "purge-request.json").read_text())
        self.assertEqual(got, want)
        self.assertIn("https://github.com/acme/acme-os", got["text"])
        self.assertEqual(got["url"], "https://support.github.com/contact")

    def test_protect_ruleset_shape(self):
        calls = loads((FIXTURES / "protect.jsonl").read_text())
        # Plan first (a Free org stops before any write). Rulesets, then auto-merge on,
        # then the v0 classic rule goes. Main is never unprotected.
        self.assertEqual([(call["method"], call["path"]) for call in calls], [
            ("GET", "/orgs/acme"),
            ("POST", "/repos/acme/acme-os/rulesets"),
            ("POST", "/repos/acme/acme-os/rulesets"),
            ("PATCH", "/repos/acme/acme-os"),
            ("DELETE", "/repos/acme/acme-os/branches/main/protection"),
        ])
        self.assertEqual(calls[3]["body"], {"allow_auto_merge": True})
        main = calls[1]["body"]
        review = calls[2]["body"]
        main_rules = {rule["type"]: rule for rule in main["rules"]}
        self.assertEqual(main["name"], "main")
        self.assertNotIn("bypass_actors", main)
        self.assertFalse(main_rules["pull_request"]["parameters"]["require_code_owner_review"])
        self.assertEqual(main_rules["pull_request"]["parameters"]["required_approving_review_count"], 0)
        self.assertEqual(
            main_rules["required_status_checks"]["parameters"]["required_status_checks"],
            [{"context": "checks"}],
        )
        self.assertIn("non_fast_forward", main_rules)
        self.assertIn("deletion", main_rules)
        self.assertEqual(review["name"], "rules-review")
        self.assertTrue(review["rules"][0]["parameters"]["require_code_owner_review"])
        self.assertEqual(review["bypass_actors"], [
            {"actor_type": "OrganizationAdmin", "bypass_mode": "pull_request"}
        ])
        self.assertNotIn("actor_id", review["bypass_actors"][0])

    def test_check_override_replaces_the_default(self):
        proc = run(["protect", "acme-os", "--check", "lint"], github_env())
        self.assertEqual(proc.returncode, 0, proc.stderr)
        calls = loads(proc.stdout)[1:]
        checks = calls[0]["body"]["rules"][1]["parameters"]["required_status_checks"]
        self.assertEqual(checks, [{"context": "lint"}])
        self.assertEqual(calls[1]["body"]["name"], "rules-review")

    def test_ghes_hostname_is_recorded(self):
        proc = run(["whoami"], github_env(OS_HOST_URL="https://git.example.com"))
        self.assertEqual(proc.returncode, 0, proc.stderr)
        call = loads(proc.stdout)[0]
        self.assertEqual(call["hostname"], "git.example.com")

    def test_dry_run_does_not_push(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp) / "src"
            repo.mkdir()
            subprocess.check_call(["git", "init", "-b", "main"], cwd=repo, stdout=subprocess.DEVNULL)
            proc = run(
                ["create-repo", "acme-os", "--private", "--source", str(repo), "--push"],
                github_env(),
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertFalse((repo / ".git" / "config").read_text().find("[remote \"origin\"]") >= 0)
            self.assertEqual(loads(proc.stdout)[0]["path"], "/orgs/acme/repos")

    def test_delete_refuses_without_the_test_flag(self):
        refused = run(["delete-repo", "acme-os", "--yes-test-only"], github_env())
        self.assertEqual(refused.returncode, 1)
        self.assertIn("OS_TEST_MODE", refused.stderr)
        no_flag = run(["delete-repo", "acme-os"], github_env(OS_TEST_MODE="1"))
        self.assertEqual(no_flag.returncode, 1)


class GithubSecondRunTests(unittest.TestCase):
    """Live GitHub paths against a fake gh with state. A second run must not fail."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)
        gh = self.dir / "bin" / "gh"
        gh.parent.mkdir()
        gh.write_text((ROOT / "tests" / "host" / "fake-gh-state.sh").read_text())
        gh.chmod(0o755)
        self.env = github_env(HOST_DRY_RUN="", FAKE_GH_DIR=str(self.dir))
        self.env["PATH"] = str(gh.parent) + os.pathsep + os.environ.get("PATH", "")

    def tearDown(self):
        self.tmp.cleanup()

    def flag(self, name):
        (self.dir / name).touch()

    def calls(self):
        return (self.dir / "gh.log").read_text().splitlines()

    FREE_LINE = (
        "This GitHub org is on the Free plan. Team setup needs GitHub Team "
        "(rulesets for private repos). Upgrade the plan, then run this again."
    )

    def set_plan(self, name):
        (self.dir / "plan").write_text(name)

    def writes(self):
        return [c for c in self.calls() if any(f"--method {m} " in c for m in ("POST", "PUT", "PATCH", "DELETE"))]

    def test_plan_check_free_org_stops(self):
        self.set_plan("free")
        proc = run(["plan-check"], self.env)
        self.assertEqual(proc.returncode, 3, proc.stdout + proc.stderr)
        self.assertEqual(proc.stderr.strip(), self.FREE_LINE)

    OWNER_LINE = (
        "Could not read the plan of the GitHub org acme: sign in as an org owner, then run this again. "
        "Team setup needs an org owner."
    )

    def org(self, base=None, member_repos=None, role=None):
        if base is not None:
            (self.dir / "base").write_text(base)
        if member_repos is not None:
            (self.dir / "member-repos").write_text(json.dumps(member_repos))
        if role is not None:
            (self.dir / "role").write_text(role)

    def test_org_settings_owner_sees_both_settings(self):
        self.org(base="read", member_repos=True, role="admin")
        proc = run(["org-settings"], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(json.loads(proc.stdout), {"base": "read", "member_repos": True, "repo_count": 0, "owner": True})
        self.assertEqual(self.writes(), [])

    def test_org_settings_repo_count_is_public_plus_private(self):
        # Review 1: team-on trusts the repo list only when it has this many names.
        self.org(base="read", member_repos=True, role="admin")
        (self.dir / "repos").write_text("acme-os\nacme-sales\n")
        proc = run(["org-settings"], self.env)
        self.assertEqual(json.loads(proc.stdout)["repo_count"], 2)
        (self.dir / "repo-count").write_text("5")
        proc = run(["org-settings"], self.env)
        self.assertEqual(json.loads(proc.stdout)["repo_count"], 5)

    def test_org_settings_locked_keeps_false(self):
        self.org(base="none", member_repos=False, role="admin")
        proc = run(["org-settings"], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(json.loads(proc.stdout), {"base": "none", "member_repos": False, "repo_count": 0, "owner": True})

    def test_org_settings_not_owner_prints_nulls(self):
        # A member sees no settings. A person with no membership is not an owner either.
        self.org(role="member")
        proc = run(["org-settings"], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(json.loads(proc.stdout), {"base": None, "member_repos": None, "repo_count": None, "owner": False})
        (self.dir / "role").unlink()
        proc = run(["org-settings"], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(json.loads(proc.stdout)["owner"], False)

    def test_org_lock_sends_no_private_only_field(self):
        self.org(base="write", member_repos=True, role="admin")
        proc = run(["org-lock"], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(json.loads(proc.stdout), {"ok": True})
        sent = json.loads((self.dir / "last-input").read_text())
        self.assertEqual(sent, {"default_repository_permission": "none", "members_can_create_repositories": False})
        self.assertNotIn("private", json.dumps(sent))
        after = run(["org-settings"], self.env)
        self.assertEqual(json.loads(after.stdout), {"base": "none", "member_repos": False, "repo_count": 0, "owner": True})

    def test_org_lock_refused_exits_non_zero(self):
        self.flag("org-lock-denied")
        proc = run(["org-lock"], self.env)
        self.assertEqual(proc.returncode, 2, proc.stdout + proc.stderr)
        self.assertNotIn('"ok"', proc.stdout)

    def test_forgejo_org_settings_and_lock_make_no_call(self):
        # 127.0.0.1:9 answers nothing: a call would fail.
        env = {
            "OS_HOST": "forgejo", "OS_HOST_URL": "http://127.0.0.1:9", "OS_ORG": "acme",
            "OS_SLUG": "acme", "OS_PROFILE": str(COMPANY), "FORGEJO_TOKEN": "fj-not-a-real-token",
        }
        settings = run(["org-settings"], env)
        self.assertEqual(settings.returncode, 0, settings.stderr)
        self.assertEqual(json.loads(settings.stdout), {"base": None, "member_repos": None, "repo_count": None, "owner": None})
        lock = run(["org-lock"], env)
        self.assertEqual(lock.returncode, 0, lock.stderr)
        self.assertEqual(json.loads(lock.stdout), {"ok": True, "skipped": "forgejo"})

    def test_plan_check_paid_plan_is_ok(self):
        self.set_plan("team")
        proc = run(["plan-check"], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(json.loads(proc.stdout), {"plan": "team"})

    def test_hidden_plan_stops_before_any_write(self):
        # Only an org owner sees the plan. Team setup needs an owner anyway.
        proc = run(["plan-check"], self.env)
        self.assertEqual(proc.returncode, 3, proc.stdout + proc.stderr)
        self.assertEqual(proc.stderr.strip(), self.OWNER_LINE)
        proc = run(["protect", "acme-os", "--code-owners", "--approvals", "0"], self.env)
        self.assertEqual(proc.returncode, 3, proc.stdout + proc.stderr)
        self.assertEqual(proc.stderr.strip(), self.OWNER_LINE)
        self.assertEqual(self.writes(), [])

    def test_protect_on_free_org_stops_before_any_write(self):
        self.set_plan("free")
        proc = run(["protect", "acme-os", "--code-owners", "--approvals", "0"], self.env)
        self.assertEqual(proc.returncode, 3, proc.stdout + proc.stderr)
        self.assertIn(self.FREE_LINE, proc.stderr)
        self.assertEqual(self.writes(), [])

    def test_protect_ruleset_403_names_the_free_plan(self):
        # The plan reads paid, but the first ruleset call says Free. Same line.
        self.set_plan("team")
        self.flag("rulesets-free")
        proc = run(["protect", "acme-os", "--code-owners", "--approvals", "0"], self.env)
        self.assertEqual(proc.returncode, 3, proc.stdout + proc.stderr)
        self.assertIn(self.FREE_LINE, proc.stderr)
        self.assertEqual(self.writes(), [])

    def test_unprotect_lifts_the_classic_rule_first(self):
        # Item 25: a v0 classic rule would refuse the upgrade push. It goes before the rulesets.
        self.flag("classic")
        proc = run(["unprotect", "acme-os"], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(json.loads(proc.stdout), {"ok": True, "name": "acme-os"})
        self.assertFalse((self.dir / "classic").exists())
        self.assertIn("--method DELETE repos/acme/acme-os/branches/main/protection", self.writes()[0])
        # No classic rule (404): still fine.
        proc = run(["unprotect", "acme-os"], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_unprotect_says_main_is_open_when_it_stops_after_the_classic_rule(self):
        # Round 3 (40): the classic rule is gone, then the ruleset list fails. Never silent.
        self.flag("classic")
        self.flag("rulesets-down")
        proc = run(["unprotect", "acme-os"], self.env)
        self.assertEqual(proc.returncode, 3, proc.stdout + proc.stderr)
        self.assertIn(
            "PROTECTION IS OFF on acme-os: run skills/_host/host.sh protect acme-os --code-owners --approvals 0",
            proc.stderr,
        )
        # No classic rule was there: the rulesets were never touched, so main is not open.
        proc = run(["unprotect", "acme-os"], self.env)
        self.assertNotEqual(proc.returncode, 0)
        self.assertNotIn("PROTECTION IS OFF", proc.stderr)

    def test_unprotect_stops_when_the_classic_rule_stays(self):
        self.flag("classic-denied")
        proc = run(["unprotect", "acme-os"], self.env)
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn("could not remove the old classic rule on acme-os main: sign in as an org owner", proc.stderr)
        self.assertNotIn("rulesets", " ".join(self.calls()))

    def test_drop_logs_lifts_the_v0_rule_then_deletes_the_branch(self):
        # B61: a plain push --delete fails with GH006 while the v0 rule is on.
        self.flag("logs-rule")
        self.flag("logs")
        proc = run(["drop-logs", "acme-os"], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(json.loads(proc.stdout), {"ok": True, "name": "acme-os", "branch": "logs", "deleted": True})
        writes = self.writes()
        self.assertIn("--method DELETE repos/acme/acme-os/branches/logs/protection", writes[0])
        self.assertIn("--method DELETE repos/acme/acme-os/git/refs/heads/logs", writes[1])
        self.assertFalse(any("branches/main" in w for w in writes))
        # A second run: rule and branch already gone, still fine.
        proc = run(["drop-logs", "acme-os"], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(json.loads(proc.stdout)["deleted"], False)

    def test_drop_logs_proves_the_branch_is_gone(self):
        # Grok r5 P2: a missing repo is not "deleted:false".
        self.flag("repo-missing")
        proc = run(["drop-logs", "acme-os"], self.env)
        self.assertEqual(proc.returncode, 3, proc.stdout + proc.stderr)
        self.assertIn("no repo acme/acme-os that this sign-in can see: check the name", proc.stderr)
        self.assertEqual(self.writes(), [])
        (self.dir / "repo-missing").unlink()
        # A 422 that leaves the branch there is not done either.
        self.flag("logs")
        self.flag("logs-delete-refused")
        proc = run(["drop-logs", "acme-os"], self.env)
        self.assertEqual(proc.returncode, 3, proc.stdout + proc.stderr)
        self.assertIn("the logs branch is still on acme-os. Run skills/_host/host.sh drop-logs acme-os again.", proc.stderr)
        self.assertNotIn('"ok"', proc.stdout)
        (self.dir / "logs-delete-refused").unlink()
        # The branch check itself fails: not done.
        self.flag("logs-check-down")
        (self.dir / "logs").unlink()
        proc = run(["drop-logs", "acme-os"], self.env)
        self.assertEqual(proc.returncode, 3, proc.stdout + proc.stderr)
        self.assertIn("could not check that the logs branch is gone on acme-os", proc.stderr)

    def test_drop_logs_says_the_rule_is_off_when_the_delete_fails(self):
        # Grok r5 P3: the rule went, then the delete failed: say so, and run it again.
        self.flag("logs-rule")
        self.flag("logs")
        self.flag("logs-delete-down")
        proc = run(["drop-logs", "acme-os"], self.env)
        self.assertEqual(proc.returncode, 3, proc.stdout + proc.stderr)
        self.assertIn(
            "could not delete the logs branch on acme-os. The old protection on logs is already off: "
            "run skills/_host/host.sh drop-logs acme-os again.",
            proc.stderr,
        )
        (self.dir / "logs-delete-down").unlink()
        proc = run(["drop-logs", "acme-os"], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(json.loads(proc.stdout)["deleted"], True)

    def test_archive_repo_twice_is_done(self):
        # B66: GitHub refuses a change to an archived repo. Already archived is done.
        proc = run(["archive-repo", "acme-os"], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertTrue((self.dir / "archived").exists())
        proc = run(["archive-repo", "acme-os"], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(json.loads(proc.stdout), {"ok": True, "name": "acme-os", "archived": True, "already": True})
        self.assertEqual(sum("--method PATCH" in w and w.endswith(" repos/acme/acme-os") for w in self.writes()), 1)

    def test_drop_logs_stops_when_the_rule_stays(self):
        self.flag("logs-rule")
        self.flag("logs-rule-denied")
        self.flag("logs")
        proc = run(["drop-logs", "acme-os"], self.env)
        self.assertEqual(proc.returncode, 3, proc.stdout + proc.stderr)
        self.assertIn("could not lift the old protection on acme-os logs: sign in as an org owner", proc.stderr)
        self.assertTrue((self.dir / "logs").exists())

    def test_auto_merge_off_checks_the_outcome(self):
        # Round 4 (B38-GQL): off only when a second read shows no auto-merge.
        proc = run(["auto-merge-off", "acme-os", "4"], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        # #69: "was" says what the caller turns back on later.
        self.assertEqual(json.loads(proc.stdout)["was"], "off")
        self.flag("auto-on")
        proc = run(["auto-merge-off", "acme-os", "4"], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(json.loads(proc.stdout)["was"], "on")
        self.assertFalse((self.dir / "auto-on").exists())
        self.flag("auto-on")
        self.flag("disable-ignored")
        proc = run(["auto-merge-off", "acme-os", "4"], self.env)
        self.assertEqual(proc.returncode, 3, proc.stdout)
        self.assertEqual(proc.stderr.strip(), "auto-merge is still on for pull request 4")

    def test_open_prs_gives_each_body(self):
        # B40 b: sync reads the open pull request's body, to keep a person's lines.
        proc = run(["open-prs", "acme-os"], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(
            json.loads(proc.stdout),
            {
                "prs": [
                    {"number": 4, "head": "sync/ada", "base": "main", "auto_merge": True,
                     "body": "Ada: keep this.\r\n<!-- sync:files -->", "head_sha": "abc123", "same_repo": True},
                    # A fork's pull request: the head is in another repo.
                    {"number": 5, "head": "rules/ada/x", "base": None, "auto_merge": False, "body": "",
                     "head_sha": None, "same_repo": False},
                ]
            },
        )

    def test_auto_merge_on_a_green_pull_request_merges_it(self):
        # B45: GitHub refuses auto-merge when the checks are already green. Merge it now.
        self.flag("clean")
        proc = run(["auto-merge", "acme-os", "4"], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(json.loads(proc.stdout)["merge"], "merged")
        self.assertTrue(any("pr merge 4" in c and "--auto" not in c for c in self.calls()))
        self.flag("merge-fails")
        proc = run(["auto-merge", "acme-os", "4"], self.env)
        self.assertEqual(proc.returncode, 3, proc.stdout)
        self.assertEqual(proc.stderr.strip(), "pull request 4 is green: merge it")

    def test_open_pr_keeps_the_body_without_a_body_file(self):
        # B40: a later push gives no body. The one on the pull request stays. A new one replaces it.
        args = ["open-pr", "acme-os", "--head", "sync/ada", "--base", "main", "--title", "sync: ada"]
        proc = run(args, self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(json.loads(proc.stdout)["number"], 4)
        self.assertEqual(json.loads((self.dir / "last-input").read_text()), {"title": "sync: ada"})
        proc = run(args + ["--body-file", str(BODY)], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        got = json.loads((self.dir / "last-input").read_text())
        self.assertEqual(got["body"], BODY.read_text().rstrip("\n"))

    def test_admin_rules_pr_path_is_the_bypass_on_a_pull_request(self):
        # Item 24: the admin's own rules PR. The admin cannot approve it (GitHub never counts
        # the author). OrganizationAdmin may bypass rules-review on a pull request only: no
        # direct push. The main ruleset (the check) has no bypass. The docs name the click.
        self.set_plan("team")
        proc = run(["protect", "acme-os", "--code-owners", "--approvals", "0"], github_env())
        calls = loads(proc.stdout)
        bodies = {c["body"]["name"]: c["body"] for c in calls if c["method"] == "POST"}
        self.assertEqual(bodies["rules-review"]["bypass_actors"], [
            {"actor_type": "OrganizationAdmin", "bypass_mode": "pull_request"}
        ])
        self.assertNotIn("bypass_actors", bodies["main"])
        click = 'tick "merge without waiting for requirements to be met (bypass rules)"'
        for doc in ("template/skills/upgrade/SKILL.md", "template/skills/sync/SKILL.md", "template/skills/_host/README.md"):
            self.assertIn(click, (ROOT / doc).read_text().lower(), doc)
        self.assertIn(click, (ROOT / "template/skills/upgrade/upgrade.sh").read_text().lower())

    def test_protect_on_paid_org_works(self):
        self.set_plan("team")
        proc = run(["protect", "acme-os", "--code-owners", "--approvals", "0"], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(json.loads(proc.stdout)["rulesets"], ["main", "rules-review"])

    def test_team_create_twice_is_ok(self):
        first = run(["team-create", "writers"], self.env)
        self.assertEqual(first.returncode, 0, first.stderr)
        second = run(["team-create", "writers"], self.env)
        self.assertEqual(second.returncode, 0, second.stderr)
        self.assertEqual(json.loads(second.stdout), {"name": "writers", "slug": "writers", "id": 7})
        self.assertNotIn("host error", second.stderr)

    def test_team_create_other_error_still_fails(self):
        self.flag("team-down")
        proc = run(["team-create", "writers"], self.env)
        self.assertEqual(proc.returncode, 3, proc.stdout + proc.stderr)
        self.assertIn("host error", proc.stderr)

    def test_create_repo_twice_is_ok_and_turns_on_auto_merge(self):
        first = run(["create-repo", "acme-os", "--private"], self.env)
        self.assertEqual(first.returncode, 0, first.stderr)
        second = run(["create-repo", "acme-os", "--private"], self.env)
        self.assertEqual(second.returncode, 0, second.stderr)
        self.assertEqual(json.loads(second.stdout)["name"], "acme-os")
        patches = [c for c in self.calls() if "--method PATCH" in c and c.endswith(" repos/acme/acme-os")]
        self.assertEqual(len(patches), 2)

    def test_create_repo_auto_merge_denied_is_one_line(self):
        self.flag("patch-denied")
        proc = run(["create-repo", "acme-os", "--private"], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("could not turn on auto-merge for acme-os", proc.stderr)

    def test_auto_merge_turns_the_setting_on_and_retries(self):
        self.flag("auto-merge-off")
        proc = run(["auto-merge", "acme-os", "4"], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        merges = [c for c in self.calls() if c.startswith("pr merge")]
        self.assertEqual(len(merges), 2)

    def test_auto_merge_off_and_no_admin_fails(self):
        self.flag("auto-merge-off")
        self.flag("patch-denied")
        proc = run(["auto-merge", "acme-os", "4"], self.env)
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn("could not turn on auto-merge", proc.stderr)

    def test_whoami_reports_scopes(self):
        (self.dir / "scopes").write_text("repo, read:org, workflow")
        proc = run(["whoami"], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(json.loads(proc.stdout), {"login": "ada", "scopes": ["repo", "read:org", "workflow"]})
        (self.dir / "scopes").unlink()
        proc = run(["whoami"], self.env)
        self.assertEqual(json.loads(proc.stdout), {"login": "ada", "scopes": None})

    def test_pr_status_reads_checks_through_graphql(self):
        proc = run(["pr-status", "acme-os", "4"], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        got = json.loads(proc.stdout)
        self.assertEqual(got["state"], "open")
        self.assertEqual(got["checks"], [
            {"name": "checks", "state": "success"},
            {"name": "slow", "state": "in_progress"},
            {"name": "model-review", "state": "pending"},
        ])
        self.assertFalse([c for c in self.calls() if "check-runs" in c])

    def test_pr_status_falls_back_to_rest(self):
        self.flag("graphql-down")
        self.flag("rest-checks-ok")
        proc = run(["pr-status", "acme-os", "4"], self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(json.loads(proc.stdout)["checks"], [{"name": "checks", "state": "failure"}])
        (self.dir / "rest-checks-ok").unlink()
        denied = run(["pr-status", "acme-os", "4"], self.env)
        self.assertNotEqual(denied.returncode, 0)

    def test_refused_push_is_a_host_error_with_a_plain_line(self):
        real_git = subprocess.check_output(["bash", "-c", "command -v git"], text=True).strip()
        fake_git = self.dir / "bin" / "git"
        fake_git.write_text(
            "#!/bin/bash\n"
            "for a in \"$@\"; do\n"
            "  if [ \"$a\" = push ]; then\n"
            "    echo ' ! [remote rejected] main -> main (refusing to allow a Personal Access Token"
            " to create or update workflow `.github/workflows/checks.yml` without `workflow` scope)' >&2\n"
            "    exit 1\n"
            "  fi\n"
            "done\n"
            f"exec {real_git} \"$@\"\n"
        )
        fake_git.chmod(0o755)
        src = self.dir / "src"
        src.mkdir()
        subprocess.check_call([real_git, "init", "-q", "-b", "main", str(src)])
        (src / "a.md").write_text("a\n")
        subprocess.check_call([real_git, "-C", str(src), "add", "a.md"])
        subprocess.check_call(
            [real_git, "-C", str(src), "-c", "user.name=t", "-c", "user.email=t@example.test", "commit", "-q", "-m", "a"]
        )
        proc = run(["create-repo", "acme-os", "--private", "--source", str(src), "--push"], self.env)
        self.assertEqual(proc.returncode, 3, proc.stdout + proc.stderr)
        self.assertIn("the sign-in cannot write workflow files", proc.stderr)


class TokenAndUsageTests(unittest.TestCase):
    def test_readme_lists_every_verb(self):
        text = (LIB / "README.md").read_text()
        for verb in VERBS:
            self.assertIn(f"`{verb}", text)

    def test_scripts_do_not_log_tokens(self):
        for path in LIB.glob("*.sh"):
            text = path.read_text()
            # One set -x is allowed: host_xtrace_restore gives back the caller's own
            # xtrace after a secret is out of every variable (round 3, P2).
            if path.name == "lib.sh":
                restore = re.search(r"^host_xtrace_restore\(\) \{\n(.*?)^\}\n", text, re.S | re.M)
                self.assertIsNotNone(restore)
                self.assertEqual(restore.group(1).count("set -x"), 1)
                text = text.replace(restore.group(0), "")
            self.assertNotIn("set -x", text)
            self.assertNotIn("curl -v", text)
            self.assertNotIn("?token=", text)
            self.assertNotIn("token=${", text)
            self.assertNotIn("token=$token", text)

    def test_usage_and_unknown_host(self):
        help_proc = run(["--help"], {"OS_HOST": "none"})
        self.assertEqual(help_proc.returncode, 0)
        self.assertIn("whoami", help_proc.stdout)
        none = run(["whoami"], {"OS_HOST": "none", "OS_ORG": "acme"})
        self.assertEqual(none.returncode, 1)
        unknown = run(["nope"], github_env())
        self.assertEqual(unknown.returncode, 1)

    def test_auto_merge_already_is_success(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            curl = root / "curl"
            curl.write_text(
                "#!/bin/bash\n"
                "cfg=\n"
                "while [ $# -gt 0 ]; do\n"
                "  if [ \"$1\" = \"--config\" ]; then cfg=$2; shift 2; continue; fi\n"
                "  shift\n"
                "done\n"
                "out=$(sed -n 's/^output = \"\\(.*\\)\"/\\1/p' \"$cfg\")\n"
                "printf '%s\\n' \"$FAKE_CURL_BODY\" > \"$out\"\n"
                "printf '%s' \"${FAKE_CURL_CODE:-409}\"\n"
            )
            curl.chmod(0o755)
            env = {
                "OS_HOST": "forgejo",
                "OS_HOST_URL": "http://127.0.0.1:9",
                "OS_ORG": "acme",
                "OS_SLUG": "acme",
                "FORGEJO_TOKEN": "fj-not-a-real-token",
                "PATH": str(root) + os.pathsep + os.environ.get("PATH", ""),
                "FAKE_CURL_CODE": "409",
                "FAKE_CURL_BODY": '{"message":"Pull request merge was already scheduled"}',
            }
            ok = run(["auto-merge", "acme-os", "4"], env)
            self.assertEqual(ok.returncode, 0, ok.stderr)
            self.assertEqual(json.loads(ok.stdout)["auto_merge"], "already")
            self.assertNotIn("fj-not-a-real-token", ok.stdout + ok.stderr)
            env["FAKE_CURL_BODY"] = '{"message":"branch is protected"}'
            other = run(["auto-merge", "acme-os", "4"], env)
            self.assertEqual(other.returncode, 3, other.stdout + other.stderr)
            self.assertNotIn("already", other.stdout)

            gh = root / "gh"
            gh.write_text(
                "#!/bin/bash\n"
                "printf '%s\\n' \"$FAKE_GH_MSG\" >&2\n"
                "exit 1\n"
            )
            gh.chmod(0o755)
            genv = github_env(HOST_DRY_RUN="", PATH=str(root) + os.pathsep + os.environ.get("PATH", ""))
            genv["FAKE_GH_MSG"] = "Auto merge is already enabled"
            enabled = run(["auto-merge", "acme-os", "4"], genv)
            self.assertEqual(enabled.returncode, 0, enabled.stderr)
            self.assertEqual(json.loads(enabled.stdout)["auto_merge"], "already")
            genv["FAKE_GH_MSG"] = "not permitted"
            denied = run(["auto-merge", "acme-os", "4"], genv)
            self.assertNotEqual(denied.returncode, 0)
            self.assertNotIn("already", denied.stdout)

    def test_forgejo_offline_hides_the_token(self):
        token = "fj-test-token-not-real"
        proc = run(
            ["repo-access", "acme-os"],
            {
                "OS_HOST": "forgejo",
                "OS_HOST_URL": "http://127.0.0.1:9",
                "OS_ORG": "acme",
                "OS_SLUG": "acme",
                "FORGEJO_TOKEN": token,
            },
        )
        self.assertEqual(proc.returncode, 5, proc.stderr)
        self.assertNotIn(token, proc.stdout)
        self.assertNotIn(token, proc.stderr)
        self.assertIn("offline", proc.stdout)

    def test_app_jwt_is_signed_and_not_printed(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            key = root / "helper.pem"
            subprocess.check_call(
                ["openssl", "genrsa", "-out", str(key), "2048"],
                stderr=subprocess.DEVNULL,
            )
            (root / "company-profile.md").write_text(
                "---\ncompany_slug: acme\nhost: github\norg: acme\n---\n"
            )
            automation = root / "automations" / "helper"
            automation.mkdir(parents=True)
            (automation / "AUTOMATION.md").write_text(
                f"---\napp_id: 100\ninstallation_id: 200\nkey_path: {key}\n---\n"
            )
            log = root / "gh.log"
            envlog = root / "gh.env"
            fake = ROOT / "tests" / "host" / "fake-gh.sh"
            env = github_env(HOST_DRY_RUN="", OS_PROFILE=str(root / "company-profile.md"))
            gh = root / "gh"
            gh.write_text(fake.read_text())
            gh.chmod(0o755)
            env["PATH"] = str(root) + os.pathsep + env.get("PATH", os.environ.get("PATH", ""))
            env["FAKE_GH_LOG"] = str(log)
            env["FAKE_GH_ENV"] = str(envlog)
            proc = run(["get-token", "--automation", "helper"], env)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertEqual(proc.stdout.strip(), "test-install-token")
            self.assertNotIn("PRIVATE KEY", proc.stderr)
            self.assertNotIn(key.read_text().splitlines()[1], proc.stdout + proc.stderr)
            recorded = log.read_text()
            jwt = envlog.read_text().strip()
            self.assertNotIn(jwt, recorded)
            self.assertNotIn("Authorization:", recorded)
            self.assertEqual(jwt.count("."), 2)
            header, payload, sig = jwt.split(".")
            self.assertNotIn(jwt, proc.stdout)
            import base64

            def decode(part):
                return base64.urlsafe_b64decode(part + "=" * (-len(part) % 4))

            body = json.loads(decode(payload))
            self.assertEqual(body["iss"], 100)
            self.assertGreater(body["exp"], body["iat"])
            pub = root / "helper.pub"
            subprocess.check_call(
                ["openssl", "rsa", "-in", str(key), "-pubout", "-out", str(pub)],
                stderr=subprocess.DEVNULL,
            )
            signing = root / "signing.txt"
            signing.write_bytes(f"{header}.{payload}".encode())
            sig_file = root / "sig.bin"
            sig_file.write_bytes(decode(sig))
            verify = subprocess.run(
                ["openssl", "dgst", "-sha256", "-verify", str(pub), "-signature", str(sig_file), str(signing)],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(verify.returncode, 0, verify.stderr)
            self.assertIn("Verified OK", verify.stdout)

    def test_forgejo_argv_hides_token_and_secret(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            log = root / "curl.log"
            curl = root / "curl"
            curl.write_text((ROOT / "tests" / "host" / "fake-curl.sh").read_text())
            curl.chmod(0o755)
            token = "fj-argv-token-value"
            secret = "secret-value-not-in-argv"
            env = {
                "OS_HOST": "forgejo",
                "OS_HOST_URL": "http://127.0.0.1:9",
                "OS_ORG": "acme",
                "OS_SLUG": "acme",
                "FORGEJO_TOKEN": token,
                "PATH": str(root) + os.pathsep + os.environ.get("PATH", ""),
                "FAKE_CURL_LOG": str(log),
            }
            access = run(["repo-access", "acme-os"], env)
            self.assertNotEqual(access.returncode, 0)
            argv = log.read_text()
            self.assertNotIn(token, argv)
            self.assertNotIn("Authorization", argv)
            log.write_text("")
            hidden = run(["set-secret", "OS_REVIEW_KEY"], env, stdin=secret)
            self.assertNotEqual(hidden.returncode, 0)
            argv = log.read_text()
            self.assertNotIn(secret, argv)
            self.assertNotIn(token, argv)

    def test_team_lookup_and_failed_secret_leave_no_temp_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            private = root / "tmp"
            private.mkdir()
            log = root / "argv.log"
            curl = root / "curl"
            awk = root / "awk"
            curl.write_text((ROOT / "tests" / "host" / "fake-curl.sh").read_text())
            awk.write_text((ROOT / "tests" / "host" / "fake-awk.sh").read_text())
            curl.chmod(0o755)
            awk.chmod(0o755)
            token = "fj-argv-token-value"
            secret = "secret-value-not-in-argv"
            env = {
                "OS_HOST": "forgejo",
                "OS_HOST_URL": "http://127.0.0.1:9",
                "OS_ORG": "acme",
                "OS_SLUG": "acme",
                "FORGEJO_TOKEN": token,
                "TMPDIR": str(private),
                "PATH": str(root) + os.pathsep + os.environ.get("PATH", ""),
                "FAKE_CURL_LOG": str(log),
                "FAKE_ARGV_LOG": str(log),
            }
            looked = run(["team-add", "writers", "ada"], env)
            self.assertNotEqual(looked.returncode, 0)
            hidden = run(["set-secret", "OS_REVIEW_KEY"], env, stdin=secret)
            self.assertNotEqual(hidden.returncode, 0)
            self.assertEqual(list(private.iterdir()), [])
            argv = log.read_text()
            self.assertNotIn(secret, argv)
            self.assertNotIn(token, argv)



class SetSecretPromptTests(unittest.TestCase):
    """v1.0.2: set-secret at a terminal asks with no echo; a pipe still works; empty fails."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.got = self.root / "gh-stdin"
        gh = self.root / "gh"
        gh.write_text('#!/bin/sh\ncat > "$FAKE_GH_STDIN"\nprintf \'%s\\n\' "$*" > "$FAKE_GH_STDIN.argv"\n')
        gh.chmod(0o755)
        self.env = {
            "OS_HOST": "github", "OS_ORG": "acme", "OS_HOST_URL": "", "OS_SLUG": "acme",
            "OS_PROFILE": str(COMPANY), "HOST_DRY_RUN": "",
            "PATH": str(self.root) + os.pathsep + os.environ.get("PATH", ""),
            "FAKE_GH_STDIN": str(self.got),
        }

    def test_terminal_prompt_hides_the_value(self):
        import pty
        import select
        import time

        secret = "typed-secret-value-42"
        env = os.environ.copy()
        env.update(self.env)
        pid, fd = pty.fork()
        if pid == 0:
            os.execve(str(HOST), [str(HOST), "set-secret", "OS_REVIEW_KEY"], env)
        seen = b""

        def read_for(seconds, until=None):
            nonlocal seen
            end = time.time() + seconds
            while time.time() < end:
                ready, _, _ = select.select([fd], [], [], 0.1)
                if ready:
                    try:
                        chunk = os.read(fd, 1024)
                    except OSError:
                        return
                    if not chunk:
                        return
                    seen += chunk
                    if until and until in seen:
                        return

        read_for(10, b"OS_REVIEW_KEY: ")
        self.assertIn(b"OS_REVIEW_KEY: ", seen)
        # Type as a person does, a moment after the prompt. bash turns echo off only
        # once the prompt has been read off the terminal (TCSADRAIN).
        read_for(1.0)
        os.write(fd, secret.encode() + b"\r")
        read_for(10)
        done, status = os.waitpid(pid, os.WNOHANG)
        if not done:
            os.kill(pid, 9)
            _, status = os.waitpid(pid, 0)
        os.close(fd)
        self.assertNotEqual(done, 0, "set-secret did not finish after the value and Enter: " + repr(seen))
        self.assertEqual(os.waitstatus_to_exitcode(status), 0, seen)
        self.assertNotIn(secret.encode(), seen)
        self.assertEqual(self.got.read_text(), secret)
        self.assertIn("secret set OS_REVIEW_KEY --org acme", (self.root / "gh-stdin.argv").read_text())

    def test_pipe_still_works_and_empty_fails(self):
        piped = run(["set-secret", "OS_REVIEW_KEY"], self.env, stdin="piped-value")
        self.assertEqual(piped.returncode, 0, piped.stderr)
        self.assertEqual(self.got.read_text(), "piped-value")
        self.assertNotIn("piped-value", piped.stdout + piped.stderr)
        self.got.unlink()
        empty = run(["set-secret", "OS_REVIEW_KEY"], self.env, stdin=" \n")
        self.assertEqual(empty.returncode, 1)
        self.assertEqual(empty.stderr, "OS_REVIEW_KEY is empty: nothing was set\n")
        self.assertFalse(self.got.exists())

    def _pty_run(self, argv, env, secret):
        import pty
        import select
        import time

        pid, fd = pty.fork()
        if pid == 0:
            os.execve(argv[0], argv, env)
        seen = b""
        sent = False
        prompted = None
        end = time.time() + 15
        while time.time() < end:
            ready, _, _ = select.select([fd], [], [], 0.1)
            if ready:
                try:
                    chunk = os.read(fd, 1024)
                except OSError:
                    break
                if not chunk:
                    break
                seen += chunk
            if prompted is None and b"OS_REVIEW_KEY: " in seen:
                prompted = time.time()
            # Type a moment after the prompt, as a person does (see the test above).
            if not sent and prompted is not None and time.time() - prompted >= 1.0:
                os.write(fd, secret.encode() + b"\r")
                sent = True
        done, status = os.waitpid(pid, os.WNOHANG)
        if not done:
            os.kill(pid, 9)
            _, status = os.waitpid(pid, 0)
        os.close(fd)
        return sent, os.waitstatus_to_exitcode(status), seen

    def test_xtrace_never_prints_the_value(self):
        # Round 3, P2: under bash -x or an inherited SHELLOPTS=xtrace, the value
        # was traced by printf '%s' "$value" (and by the Forgejo body).
        secret = "xtrace-secret-value-77"
        traced = dict(self.env, SHELLOPTS="xtrace")
        # A pipe, with xtrace inherited by host.sh and the adapter.
        piped = run(["set-secret", "OS_REVIEW_KEY"], traced, stdin=secret)
        self.assertEqual(piped.returncode, 0, piped.stderr)
        self.assertIn("+ ", piped.stderr, "xtrace was not on")
        self.assertNotIn(secret, piped.stdout + piped.stderr)
        self.assertEqual(self.got.read_text(), secret)
        self.got.unlink()
        # A terminal, with bash -x on the adapter itself.
        env = os.environ.copy()
        env.update(self.env)
        sent, code, seen = self._pty_run(
            ["/bin/bash", "-x", str(LIB / "github.sh"), "set-secret", "OS_REVIEW_KEY"], env, secret)
        self.assertTrue(sent, seen)
        self.assertEqual(code, 0, seen)
        self.assertIn(b"+ ", seen, "xtrace was not on")
        self.assertNotIn(secret.encode(), seen)
        self.assertEqual(self.got.read_text(), secret)
        # A terminal through host.sh, with xtrace inherited.
        self.got.unlink()
        env["SHELLOPTS"] = "xtrace"
        sent, code, seen = self._pty_run([str(HOST), "set-secret", "OS_REVIEW_KEY"], env, secret)
        self.assertTrue(sent, seen)
        self.assertEqual(code, 0, seen)
        self.assertNotIn(secret.encode(), seen)
        self.assertEqual(self.got.read_text(), secret)
        # Forgejo puts the value in a request body: that is not traced either.
        curl = self.root / "curl"
        curl.write_text(
            "#!/bin/bash\n"
            "cfg=\n"
            "while [ $# -gt 0 ]; do\n"
            "  if [ \"$1\" = \"--config\" ]; then cfg=$2; shift 2; continue; fi\n"
            "  shift\n"
            "done\n"
            "data=$(sed -n 's/^data-binary = \"@\\(.*\\)\"/\\1/p' \"$cfg\")\n"
            "[ -z \"$data\" ] || cp \"$data\" \"$FAKE_GH_STDIN.body\"\n"
            "printf '%s' 201\n"
        )
        curl.chmod(0o755)
        fj = dict(traced, OS_HOST="forgejo", OS_HOST_URL="http://127.0.0.1:9", FORGEJO_TOKEN="fj-not-a-real-token")
        forgejo = run(["set-secret", "OS_REVIEW_KEY"], fj, stdin=secret)
        self.assertEqual(forgejo.returncode, 0, forgejo.stderr)
        self.assertIn("+ ", forgejo.stderr, "xtrace was not on")
        self.assertNotIn(secret, forgejo.stdout + forgejo.stderr)
        self.assertEqual(json.loads((self.root / "gh-stdin.body").read_text()), {"data": secret})


class GhApiPathTests(unittest.TestCase):
    """B74: Git Bash (MSYS) rewrites an argument that starts with / into a Windows path,
    so gh.exe got C:/Program Files/Git/repos/... No gh api path may start with /."""

    def test_only_the_wrapper_runs_gh_api(self):
        # Every gh api call goes through host_gh_api, which drops the leading slash.
        for path in [LIB / "github.sh", ROOT / "template" / ".github" / "scripts" / "tools" / "host" / "github.sh"]:
            lines = [l.strip() for l in path.read_text().splitlines()
                     if "gh api" in l and not l.strip().startswith("#")]
            self.assertEqual(lines, ['gh api --hostname "$GH_HOSTNAME" "$@" "$path"', 'gh api "$@" "$path"'], path)
            self.assertIn("local path=${1#/}", path.read_text())
        for path in (ROOT / "template").rglob("*.sh"):
            if path.name == "github.sh" and path.parent.name in ("_host", "host"):
                continue
            for line in path.read_text().splitlines():
                if line.strip().startswith("#"):
                    continue
                self.assertNotRegex(line, r"(^|[\s;|&(])gh\s+api\b", f"{path}: {line}")

    def test_no_verb_sends_a_path_that_starts_with_a_slash(self):
        # Run every verb for real against a fake gh that logs its argv, one line per arg.
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            log = root / "argv.log"
            gh = root / "gh"
            gh.write_text(
                "#!/bin/bash\n"
                'printf "%s\\n" "CALL" "$@" >> "$FAKE_GH_ARGV"\n'
                'cat > /dev/null 2>&1 < /dev/null\n'
                'case "$*" in *" -i "*|*" -i") printf "HTTP/2 200\\r\\nx-oauth-scopes: repo\\r\\n\\r\\n{\\"login\\":\\"ada\\"}\\n" ;;\n'
                '*) printf "%s\\n" "{}" ;; esac\n')
            gh.chmod(0o755)
            body = root / "body.txt"
            body.write_text("body\n")
            env = {
                "OS_HOST": "github", "OS_ORG": "acme", "OS_HOST_URL": "", "OS_SLUG": "acme",
                "OS_PROFILE": str(COMPANY), "HOST_DRY_RUN": "",
                "PATH": str(root) + os.pathsep + os.environ.get("PATH", ""),
                "FAKE_GH_ARGV": str(log),
            }
            cases = [
                ["whoami"], ["plan-check"], ["org-settings"], ["org-lock"], ["repo-access", "acme-os"], ["unprotect", "acme-os"],
                ["protect", "acme-os", "--approvals", "0", "--code-owners"],
                ["secret-exists", "OS_REVIEW_KEY"], ["user-access", "acme-os", "ada"],
                ["team-create", "writers"], ["team-add", "writers", "ada"], ["team-remove", "writers", "ada"],
                ["team-repos", "acme-company"], ["org-repos"], ["grant", "acme-os", "ada", "write"],
                ["grant", "acme-os", "team:writers", "read"], ["revoke", "acme-os", "ada"],
                ["org-remove", "ada"], ["org-membership", "ada"], ["my-membership"], ["invites", "ada"],
                ["cancel-invites", "ada", "acme-os"], ["archive-repo", "acme-os"],
                ["open-pr", "acme-os", "--head", "sync/ada", "--base", "main", "--title", "t", "--body-file", str(body)],
                ["open-prs", "acme-os"], ["close-pr", "acme-os", "12"], ["drop-logs", "acme-os"],
                ["pr-status", "acme-os", "12"], ["pr-comment", "acme-os", "12", "--body-file", str(body)],
                ["create-repo", "acme-os", "--private"],
            ]
            for args in cases:
                try:
                    subprocess.run([str(HOST), *args], env={**os.environ, **env}, text=True,
                                   capture_output=True, timeout=30, check=False)
                except subprocess.TimeoutExpired:
                    self.fail(f"{args[0]} did not finish")
            calls = [c.strip().splitlines() for c in log.read_text().split("CALL\n") if c.strip()]
            api = [c for c in calls if c and c[0] == "api"]
            self.assertGreaterEqual(len(api), len(cases), "too few gh api calls were made")
            for call in api:
                for arg in call:
                    self.assertFalse(arg.startswith("/"), f"gh api path starts with /: {call}")
            paths = {c[-1] for c in api}
            self.assertIn("user", paths)
            self.assertIn("repos/acme/acme-os", paths)

if __name__ == "__main__":
    unittest.main()
