"""Regression tests for the CI logic in .github/workflows/ci.yml.

The `run:` blocks of the `filter` step (job `changes`) and the `result` step
(job `ci-result`) are extracted from the real workflow, located by step id, and
run in throwaway git repositories. Standard library only.

Run: python3 -I .github/tests/test_ci.py
"""
import glob
import json
import os
import re
import shutil
import subprocess
import tempfile
import unittest

WORKFLOW = os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "..", "workflows", "ci.yml"
)


def extract_run(step_id):
    """Return the `run: |` block of the step whose `id:` is step_id."""
    with open(WORKFLOW, encoding="utf-8") as f:
        lines = f.read().split("\n")
    idx = None
    for i, line in enumerate(lines):
        if re.fullmatch(r"\s*(- )?id: " + re.escape(step_id), line):
            idx = i
            break
    if idx is None:
        raise AssertionError("step id %r not found in ci.yml" % step_id)
    # Step keys share the indentation of `id:` (or the `- ` prefix + 2).
    key_indent = len(lines[idx]) - len(lines[idx].lstrip()) + (
        2 if lines[idx].lstrip().startswith("- ") else 0
    )
    # Walk forward to the run key of this step, stopping at the next step.
    j = idx + 1
    while j < len(lines):
        line = lines[j]
        stripped = line.strip()
        indent = len(line) - len(line.lstrip())
        if stripped.startswith("- ") and indent < key_indent:
            break
        if indent == key_indent and stripped == "run: |":
            body = []
            k = j + 1
            while k < len(lines):
                l = lines[k]
                if l.strip() == "":
                    body.append("")
                elif len(l) - len(l.lstrip()) > key_indent:
                    body.append(l[key_indent + 2:])
                else:
                    break
                k += 1
            return "\n".join(body) + "\n"
        j += 1
    raise AssertionError("no `run: |` block for step id %r" % step_id)


def git(cwd, *args):
    subprocess.run(
        ["git", "-c", "user.name=t", "-c", "user.email=t@t", *args],
        cwd=cwd, check=True, capture_output=True,
    )


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="ci-test-")
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)

    def run_script(self, script, cwd, env, shell="bash -e"):
        out = os.path.join(self.tmp, "github_output")
        open(out, "w").close()
        full_env = {
            "PATH": os.environ["PATH"],
            "HOME": self.tmp,
            "GIT_CONFIG_NOSYSTEM": "1",
            "GITHUB_OUTPUT": out,
            **env,
        }
        script_file = os.path.join(self.tmp, "script.sh")
        with open(script_file, "w", encoding="utf-8") as f:
            f.write(script)
        proc = subprocess.run(
            shell.split() + [script_file], cwd=cwd, env=full_env,
            capture_output=True, text=True, timeout=120,
        )
        with open(out, encoding="utf-8") as f:
            outputs = dict(
                l.split("=", 1) for l in f.read().splitlines() if "=" in l
            )
        return proc, outputs


class FilterTests(Base):
    script = None

    @classmethod
    def setUpClass(cls):
        cls.script = extract_run("filter")

    def make_repo(self, base_files, changes, remote="nonexistent-remote"):
        """Base commit with base_files; HEAD = base + changes.

        changes: dict path -> content, None to delete, or ("mv", src) to move.
        Returns (repo, base_sha).
        """
        repo = os.path.join(self.tmp, "repo")
        os.makedirs(repo)
        git(repo, "init", "-q")
        git(repo, "remote", "add", "origin",
            os.path.join(self.tmp, remote))
        for p, c in base_files.items():
            self.write(repo, p, c)
        git(repo, "add", "-A")
        git(repo, "commit", "-qm", "base")
        base = subprocess.run(
            ["git", "rev-parse", "HEAD"], cwd=repo, check=True,
            capture_output=True, text=True,
        ).stdout.strip()
        for p, c in changes.items():
            if isinstance(c, tuple):
                os.makedirs(os.path.dirname(os.path.join(repo, p)),
                            exist_ok=True)
                os.rename(os.path.join(repo, c[1]), os.path.join(repo, p))
            elif c is None:
                os.remove(os.path.join(repo, p))
            else:
                self.write(repo, p, c)
        git(repo, "add", "-A")
        git(repo, "commit", "-qm", "pr", "--allow-empty")
        return repo, base

    @staticmethod
    def write(repo, path, content):
        full = os.path.join(repo, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "w", encoding="utf-8") as f:
            f.write(content)

    def check(self, changes, expected, base_files=None, shell="bash -e",
              event="pull_request"):
        base_files = base_files if base_files is not None else {"README.md": "a"}
        repo, base = self.make_repo(base_files, changes)
        proc, outputs = self.run_script(
            self.script, repo,
            {"EVENT_NAME": event, "BASE_SHA": base}, shell)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(outputs, expected, proc.stdout + proc.stderr)

    NONE = {"app": "false", "server": "false", "windows": "false"}
    APP = {"app": "true", "server": "false", "windows": "true"}
    APP_TESTS = {"app": "true", "server": "false", "windows": "false"}
    SERVER = {"app": "false", "server": "true", "windows": "false"}
    OPENAPI = {"app": "true", "server": "true", "windows": "false"}
    BOTH = {"app": "true", "server": "true", "windows": "true"}

    def test_readme_only_runs_nothing(self):
        self.check({"README.md": "b"}, self.NONE)

    def test_app_lib_runs_app(self):
        self.check({"app/lib/main.dart": "x"}, self.APP)

    def test_app_test_only_skips_windows(self):
        self.check({"app/test/a_test.dart": "x"}, self.APP_TESTS)

    def test_windows_paths_run_windows(self):
        for path in ("app/windows/runner/main.cpp",
                     "app/packages/p/lib/p.dart", "app/assets/a.png",
                     "app/pubspec.yaml", "app/pubspec.lock", "app/l10n.yaml"):
            with self.subTest(path=path):
                self.tmp = tempfile.mkdtemp(prefix="ci-test-")
                self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)
                self.check({path: "x"}, self.APP)

    def test_docs_only_runs_no_windows(self):
        self.check({"docs/architecture.md": "x"}, self.NONE)

    def test_server_runs_server(self):
        self.check({"server/main.go": "x"}, self.SERVER)

    def test_openapi_runs_both(self):
        self.check({"server/api/openapi.yaml": "x"}, self.OPENAPI)

    def test_workflow_runs_both(self):
        self.check({".github/workflows/ci.yml": "x"}, self.BOTH)

    def test_move_out_of_server_counts_as_server(self):
        self.check({"docs/x.go": ("mv", "server/x.go")}, self.SERVER,
                   base_files={"README.md": "a", "server/x.go": "package x"})

    def test_non_ascii_path_runs_app(self):
        self.check({"app/test/café_test.dart": "x"}, self.APP_TESTS)

    def test_non_ascii_path_with_spaces_and_quotes(self):
        self.check({'app/test/a "b" é\\n.dart': "x"}, self.APP_TESTS)

    def test_newline_in_path_cannot_forge_a_match(self):
        self.check({"docs/x\napp/y": "x"}, self.NONE)

    def _huge(self, shell):
        changes = {"docs/gen/f%05d.txt" % i: "x" for i in range(10000)}
        changes["app/lib/a.dart"] = "x"
        changes["server/b.go"] = "x"
        self.check(changes, self.BOTH, shell=shell)

    def test_huge_diff_bash_e(self):
        self._huge("bash -e")

    def test_huge_diff_bash_pipefail(self):
        self._huge("bash -eo pipefail")

    def test_push_runs_both_without_git(self):
        # Not even a repository: push must not touch git.
        proc, outputs = self.run_script(
            self.script, self.tmp, {"EVENT_NAME": "push", "BASE_SHA": ""})
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(outputs, self.BOTH)

    def test_manual_run_runs_both_without_git(self):
        # Actions > CI > Run workflow on main: everything, no diff.
        proc, outputs = self.run_script(
            self.script, self.tmp,
            {"EVENT_NAME": "workflow_dispatch", "BASE_SHA": ""})
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(outputs, self.BOTH)

    def test_workflow_runs_on_pull_requests_pushes_to_main_and_by_hand(self):
        with open(WORKFLOW, encoding="utf-8") as f:
            text = f.read()
        on = re.search(r"^on:\n((?:  .*\n)+)", text, re.M).group(1)
        self.assertEqual(
            re.findall(r"^  (\w+):", on, re.M),
            ["pull_request", "push", "workflow_dispatch"])
        self.assertIn("    branches: [main]\n", on)

    def test_unfetchable_base_fails_with_no_outputs(self):
        repo, _ = self.make_repo({"README.md": "a"}, {"README.md": "b"})
        proc, outputs = self.run_script(
            self.script, repo,
            {"EVENT_NAME": "pull_request", "BASE_SHA": "0" * 40},
            "bash -eo pipefail")
        self.assertNotEqual(proc.returncode, 0)
        self.assertEqual(outputs, {})

    def test_present_base_needs_no_fetch(self):
        # The remote does not exist: any fetch attempt would fail the job.
        self.check({"app/lib/a.dart": "x"}, self.APP)

    def test_missing_base_is_fetched_as_fallback(self):
        remote = os.path.join(self.tmp, "remote")
        os.makedirs(remote)
        git(remote, "init", "-q")
        self.write(remote, "server/a.go", "x")
        git(remote, "add", "-A")
        git(remote, "commit", "-qm", "base")
        base = subprocess.run(
            ["git", "rev-parse", "HEAD"], cwd=remote, check=True,
            capture_output=True, text=True).stdout.strip()
        # Clone without the base: orphan history whose HEAD differs.
        repo = os.path.join(self.tmp, "clone")
        os.makedirs(repo)
        git(repo, "init", "-q")
        git(repo, "remote", "add", "origin", remote)
        self.write(repo, "app/lib/a.dart", "x")
        git(repo, "add", "-A")
        git(repo, "commit", "-qm", "head")
        proc, outputs = self.run_script(
            self.script, repo,
            {"EVENT_NAME": "pull_request", "BASE_SHA": base},
            "bash -eo pipefail")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(outputs, self.BOTH)


class ResultTests(Base):
    @classmethod
    def setUpClass(cls):
        cls.script = extract_run("result")

    def result(self, results):
        proc, _ = self.run_script(
            self.script, self.tmp, {"RESULTS": results}, "bash -eo pipefail")
        return proc.returncode

    def test_all_skipped_passes(self):
        self.assertEqual(self.result("success skipped skipped skipped skipped skipped"), 0)

    def test_failure_fails(self):
        self.assertNotEqual(self.result("success failure skipped success success success"), 0)

    def test_cancelled_fails(self):
        self.assertNotEqual(self.result("success cancelled success success success success"), 0)

    def test_failed_changes_fails(self):
        self.assertNotEqual(self.result("failure skipped skipped skipped skipped skipped"), 0)


class AppTestShardTests(Base):
    """The app tests run on several machines, each with a slice of the files."""

    FILES = [
        "test/a_test.dart", "test/b/c_test.dart", "test/b/d_test.dart",
        "test/e_test.dart", "test/f/g/h_test.dart", "test/i_test.dart",
        "test/j_test.dart",
    ]

    @classmethod
    def setUpClass(cls):
        cls.script = extract_run("test")
        with open(WORKFLOW, encoding="utf-8") as f:
            code = f.read()
        cls.block = re.search(
            r"^  app-tests:\n(.*?)(?=^  \S|\Z)", code, re.S | re.M).group(1)

    def shards(self):
        return int(re.search(r"^          SHARDS: (\d+)$", self.block, re.M).group(1))

    def run_shard(self, index, files):
        app = os.path.join(self.tmp, "app")
        for p in files + ["test/support/helper.dart"]:
            self.write(app, p, "")
        bin_dir = os.path.join(self.tmp, "bin")
        args_file = os.path.join(self.tmp, "args-%d" % index)
        self.write(self.tmp, "bin/flutter",
                   '#!/bin/sh\nprintf "%%s\\n" "$@" > %s\n' % args_file)
        os.chmod(os.path.join(bin_dir, "flutter"), 0o755)
        proc, _ = self.run_script(
            self.script, app,
            {"SHARD": str(index), "SHARDS": str(self.shards()),
             "PATH": bin_dir + os.pathsep + os.environ["PATH"]},
            "bash -eo pipefail")
        args = None
        if os.path.exists(args_file):
            with open(args_file, encoding="utf-8") as f:
                args = f.read().splitlines()
        return proc, args

    def write(self, root, path, content):
        full = os.path.join(root, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "w", encoding="utf-8") as f:
            f.write(content)

    def test_the_matrix_runs_every_shard_once(self):
        n = self.shards()
        self.assertEqual(n, 4)
        m = re.search(r"^        shard: \[(.*)\]$", self.block, re.M)
        self.assertEqual([int(s) for s in m.group(1).split(",")], list(range(n)))
        self.assertIn("fail-fast: false", self.block)

    def test_the_shards_split_the_test_files_without_gaps_or_repeats(self):
        seen = []
        for i in range(self.shards()):
            proc, args = self.run_shard(i, self.FILES)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertEqual(args[0], "test")
            self.assertEqual(args[1], "--concurrency=4")
            self.assertTrue(args[2:], "shard %d got no files" % i)
            seen += args[2:]
        self.assertEqual(sorted(seen), sorted(self.FILES))

    def test_a_directory_named_like_a_test_is_not_passed(self):
        # flutter test expands a directory argument, so its tests would run
        # twice: once inside it and once on their own shard.
        files = self.FILES + ["test/k_test.dart/nested_test.dart"]
        seen = []
        for i in range(self.shards()):
            proc, args = self.run_shard(i, files)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            seen += args[2:]
        self.assertEqual(sorted(seen), sorted(files))

    def test_a_shard_without_files_fails_instead_of_running_everything(self):
        proc, args = self.run_shard(3, self.FILES[:2])
        self.assertNotEqual(proc.returncode, 0)
        self.assertIsNone(args)


class DcoTests(Base):
    """The `check` step of job `dco`: every non-merge commit in base..head has
    a Signed-off-by trailer, else the step fails and lists the offenders."""

    SIGNED = "Signed-off-by: A Dev <dev@example.com>"

    @classmethod
    def setUpClass(cls):
        cls.script = extract_run("dco")

    @staticmethod
    def head(repo):
        return subprocess.run(
            ["git", "rev-parse", "HEAD"], cwd=repo, check=True,
            capture_output=True, text=True).stdout.strip()

    def commit(self, repo, name, message):
        with open(os.path.join(repo, name), "w", encoding="utf-8") as f:
            f.write(name)
        git(repo, "add", "-A")
        git(repo, "commit", "-qm", message)
        return self.head(repo)

    def run_dco(self, repo, base):
        proc, _ = self.run_script(
            self.script, repo,
            {"BASE_SHA": base, "HEAD_SHA": self.head(repo)},
            "bash -eo pipefail")
        return proc

    def make_repo(self):
        repo = os.path.join(self.tmp, "repo")
        os.makedirs(repo)
        git(repo, "init", "-q", "-b", "main")
        base = self.commit(repo, "base", "base")
        return repo, base

    def test_signed_commits_pass(self):
        repo, base = self.make_repo()
        self.commit(repo, "a", "feat: a\n\n" + self.SIGNED)
        self.commit(repo, "b", "fix: b\n\nbody\n\n" + self.SIGNED)
        proc = self.run_dco(repo, base)
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)

    def test_unsigned_commit_fails_and_is_listed(self):
        repo, base = self.make_repo()
        good = self.commit(repo, "a", "feat: a\n\n" + self.SIGNED)
        bad = self.commit(repo, "b", "fix: b")
        proc = self.run_dco(repo, base)
        self.assertNotEqual(proc.returncode, 0)
        out = proc.stdout + proc.stderr
        self.assertIn(bad[:7] + " fix: b", out)
        self.assertNotIn(good[:7], out)
        self.assertIn("Signed-off-by", out)
        self.assertIn("git commit -s", out)

    def test_sign_off_in_the_body_is_not_a_trailer(self):
        repo, base = self.make_repo()
        bad = self.commit(
            repo, "a", "fix: a\n\n" + self.SIGNED + "\n\nmore text after it")
        proc = self.run_dco(repo, base)
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn(bad[:7] + " fix: a", proc.stdout + proc.stderr)

    def test_empty_sign_off_fails(self):
        repo, base = self.make_repo()
        bad = self.commit(repo, "a", "fix: a\n\nSigned-off-by:")
        proc = self.run_dco(repo, base)
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn(bad[:7] + " fix: a", proc.stdout + proc.stderr)

    def test_commits_before_the_base_are_not_checked(self):
        repo, base = self.make_repo()  # the unsigned base is out of range
        self.commit(repo, "a", "feat: a\n\n" + self.SIGNED)
        self.assertEqual(self.run_dco(repo, base).returncode, 0)

    def test_merge_commits_are_skipped(self):
        repo, base = self.make_repo()
        git(repo, "checkout", "-q", "-b", "side")
        self.commit(repo, "s", "feat: s\n\n" + self.SIGNED)
        git(repo, "checkout", "-q", "main")
        self.commit(repo, "m", "feat: m\n\n" + self.SIGNED)
        git(repo, "merge", "-q", "--no-ff", "-m", "Merge side", "side")
        # base..head holds the merge (unsigned) and the two signed commits.
        self.assertEqual(self.run_dco(repo, base).returncode, 0)

    def test_no_commits_pass(self):
        repo, base = self.make_repo()
        self.assertEqual(self.run_dco(repo, base).returncode, 0)

    def test_a_missing_range_fails(self):
        repo, _ = self.make_repo()
        self.assertNotEqual(self.run_dco(repo, "0" * 40).returncode, 0)


class DcoJobTests(unittest.TestCase):
    """The dco job runs for pull requests, like the other jobs, and gates the
    CI result."""

    @staticmethod
    def text():
        with open(WORKFLOW, encoding="utf-8") as f:
            return f.read()

    def job(self):
        block = re.search(r"^  dco:\n(.*?)(?=^  \S|\Z)", self.text(), re.S | re.M)
        self.assertIsNotNone(block, "job dco not found in ci.yml")
        return block.group(1)

    def test_runs_on_pull_requests_on_a_hosted_runner(self):
        job = self.job()
        self.assertIn("runs-on: ubuntu-latest", job)
        self.assertIn("if: github.event_name == 'pull_request'", job)

    def test_checks_the_whole_pull_request_range(self):
        job = self.job()
        self.assertIn("fetch-depth: 0", job)
        self.assertIn("github.event.pull_request.base.sha", job)
        self.assertIn("github.event.pull_request.head.sha", job)

    def test_the_ci_result_waits_for_it(self):
        self.assertRegex(self.text(), r"needs: \[[^\]]*\bdco\b[^\]]*\]")


class AppChecksTests(unittest.TestCase):
    """The analyze job covers the plugin package's pigeons/messages.dart, which
    imports pigeon: that package must have its dependencies installed first."""

    @staticmethod
    def steps(job):
        with open(WORKFLOW, encoding="utf-8") as f:
            text = f.read()
        block = re.search(r"^  %s:\n(.*?)(?=^  \S|\Z)" % re.escape(job), text, re.S | re.M)
        if block is None:
            raise AssertionError("job %r not found in ci.yml" % job)
        parts = re.split(r"^      - ", block.group(1), flags=re.M)[1:]
        return parts

    def test_package_dependencies_are_installed_before_analyze(self):
        steps = self.steps("app-checks")
        pkg = [i for i, st in enumerate(steps)
               if "working-directory: app/packages/blackholecast_audio_engine" in st
               and "run: flutter pub get" in st]
        analyze = [i for i, st in enumerate(steps) if "run: flutter analyze" in st]
        self.assertEqual(len(pkg), 1, "one package pub get step expected")
        self.assertEqual(len(analyze), 1)
        self.assertLess(pkg[0], analyze[0])


class LinuxBuildTests(unittest.TestCase):
    """The Linux build job installs its system packages before the build, only
    when the app changed, and gates the CI result."""

    @staticmethod
    def text():
        with open(WORKFLOW, encoding="utf-8") as f:
            return f.read()

    def job(self):
        block = re.search(r"^  linux-build:\n(.*?)(?=^  \S|\Z)", self.text(), re.S | re.M)
        self.assertIsNotNone(block, "job linux-build not found in ci.yml")
        return block.group(1)

    def test_runs_on_hosted_arm64_when_the_app_changed(self):
        job = self.job()
        self.assertIn("runs-on: ubuntu-24.04-arm", job)
        self.assertIn("if: needs.changes.outputs.app == 'true'", job)

    def test_installs_the_packages_with_sudo_before_the_build(self):
        job = self.job()
        install = job.index("sudo apt-get install -y")
        self.assertLess(job.index("sudo apt-get update"), install)
        self.assertLess(install, job.index("flutter build linux --debug"))
        self.assertNotIn("dpkg -s", job)
        self.assertNotIn("id -u", job)
        for package in ("clang", "cmake", "ninja-build", "pkg-config",
                        "libgtk-3-dev", "liblzma-dev", "libsecret-1-dev",
                        "libmpv-dev", "make", "libavformat-dev",
                        "libavcodec-dev", "libavutil-dev",
                        "libswresample-dev"):
            self.assertRegex(job, r"\b%s\b" % re.escape(package))

    def test_the_ci_result_waits_for_it(self):
        self.assertRegex(self.text(), r"needs: \[[^\]]*\blinux-build\b[^\]]*\]")


class WindowsBuildTests(unittest.TestCase):
    """The Windows build: both hosted architectures, only when `windows` is
    true, ClangCL checked, no credentials kept, and it gates the CI result."""

    @staticmethod
    def text():
        with open(WORKFLOW, encoding="utf-8") as f:
            return f.read()

    def job(self):
        block = re.search(r"^  windows-build:\n(.*?)(?=^  \S|\Z)", self.text(), re.S | re.M)
        self.assertIsNotNone(block, "job windows-build not found in ci.yml")
        return block.group(1)

    def test_runs_on_both_hosted_architectures_when_windows_changed(self):
        job = self.job()
        self.assertIn("needs: changes", job)
        self.assertIn("if: needs.changes.outputs.windows == 'true'", job)
        self.assertIn("fail-fast: false", job)
        self.assertIn("os: [windows-latest, windows-11-arm]", job)
        self.assertIn("runs-on: ${{ matrix.os }}", job)

    def test_builds_the_release_without_secrets(self):
        job = self.job()
        self.assertIn("flutter build windows --release", job)
        self.assertNotIn("dart-define", job)
        self.assertNotIn("secrets.", job)

    def test_checks_the_clang_component_before_the_build(self):
        job = self.job()
        check = job.index("Microsoft.VisualStudio.Component.VC.Llvm.ClangToolset")
        self.assertIn("vswhere", job)
        self.assertLess(check, job.index("flutter build windows --release"))

    def test_the_ci_result_waits_for_it(self):
        self.assertRegex(self.text(), r"needs: \[[^\]]*\bwindows-build\b[^\]]*\]")


class HostedRunnersTests(unittest.TestCase):
    """Public-repository rules: every job on a GitHub-hosted runner (no
    self-hosted label), safe triggers, read-only token, no stored credentials,
    Postgres as a service container."""

    @staticmethod
    def text():
        with open(WORKFLOW, encoding="utf-8") as f:
            return f.read()

    def code(self):
        return "\n".join(l for l in self.text().split("\n")
                         if not l.lstrip().startswith("#"))

    def runs_on(self):
        jobs = {}
        for name, body in re.findall(
                r"^  ([\w-]+):\n((?:(?:    .*)?\n)+)", self.code().split("\njobs:\n", 1)[1], re.M):
            m = re.search(r"^    runs-on: (.*)$", body, re.M)
            self.assertIsNotNone(m, "job %s has no runs-on" % name)
            jobs[name] = m.group(1).strip()
        return jobs

    def test_no_self_hosted_label_remains(self):
        self.assertNotIn("self-hosted", self.code())
        self.assertNotIn("ci-postgres", self.text())

    def test_runner_labels(self):
        self.assertEqual(self.runs_on(), {
            "changes": "ubuntu-latest",
            "codegen": "ubuntu-24.04-arm",
            "app-checks": "ubuntu-24.04-arm",
            "app-tests": "ubuntu-24.04-arm",
            "linux-build": "ubuntu-24.04-arm",
            "windows-build": "${{ matrix.os }}",
            "server": "ubuntu-24.04-arm",
            "dco": "ubuntu-latest",
            "ci-result": "ubuntu-latest",
        })

    def test_token_is_read_only_and_no_secrets_or_unsafe_trigger(self):
        code = self.code()
        self.assertRegex(code, r"(?m)^permissions:\n  contents: read\n")
        self.assertNotIn("pull_request_target", code)
        self.assertNotIn("secrets.", code)

    def test_every_checkout_drops_the_credentials(self):
        code = self.code()
        steps = re.findall(r"- uses: actions/checkout@.*\n((?:        .*\n)*)", code)
        self.assertEqual(len(steps), code.count("actions/checkout@"))
        self.assertEqual(len(steps), 8)
        for with_block in steps:
            self.assertIn("persist-credentials: false", with_block)

    def test_flutter_is_cloned_from_git_on_linux_with_caches(self):
        code = self.code()
        self.assertEqual(code.count("channel: master"), 4)
        self.assertEqual(code.count("flutter-version: 3.50.4"), 4)
        self.assertEqual(code.count("uses: actions/cache@"), 4)
        for sha in re.findall(r"uses: \S+@(\S+)", code):
            self.assertRegex(sha, r"^[0-9a-f]{40}$")
        self.assertIn("hashFiles('app/pubspec.lock')", code)

    def test_server_uses_a_postgres_service_container(self):
        block = re.search(r"^  server:\n(.*?)(?=^  \S|\Z)", self.code(), re.S | re.M).group(1)
        self.assertIn("image: postgres:17", block)
        self.assertIn("services:", block)
        self.assertIn("5432:5432", block)
        self.assertIn("--health-cmd", block)
        self.assertIn(
            "TEST_DATABASE_URL: postgres://postgres:test@localhost:5432/postgres?sslmode=disable",
            block)

    def test_app_tests_use_the_four_cpus(self):
        self.assertIn("flutter test --concurrency=4", self.code())


DEPLOY = os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "..", "workflows", "deploy.yml"
)


class DeployWorkflowTests(Base):
    """Production deploys only after CI passed on a push to main: the guards
    of .github/workflows/deploy.yml, which holds the only secret."""

    @staticmethod
    def code():
        with open(DEPLOY, encoding="utf-8") as f:
            return "\n".join(l for l in f.read().split("\n")
                             if not l.lstrip().startswith("#"))

    def test_runs_only_after_ci_completes_on_main(self):
        code = self.code()
        on = re.search(r"^on:\n((?:  .*\n)+)", code, re.M).group(1)
        self.assertEqual(re.findall(r"^  (\w+):", on, re.M), ["workflow_run"])
        self.assertIn("workflows: [CI]", on)
        self.assertIn("types: [completed]", on)
        self.assertIn("branches: [main]", on)

    def test_job_is_limited_to_successful_push_runs_of_this_repository(self):
        code = self.code()
        for cond in (
            "github.repository == 'manelrv/blackholecast'",
            "github.event.workflow_run.conclusion == 'success'",
            "github.event.workflow_run.event == 'push'",
            "github.event.workflow_run.head_branch == 'main'",
            "github.event.workflow_run.head_repository.full_name == github.repository",
        ):
            self.assertIn(cond, code)

    def test_token_permissions_concurrency_and_timeout(self):
        code = self.code()
        self.assertRegex(code, r"(?m)^permissions:\n  contents: read\n")
        self.assertRegex(
            code,
            r"(?m)^concurrency:\n  group: deploy-production\n  cancel-in-progress: false\n")
        self.assertRegex(code, r"(?m)^    timeout-minutes: \d+$")

    def test_secret_is_not_echoed_and_no_repository_code_runs(self):
        code = self.code()
        self.assertEqual(code.count("secrets."), 1)
        self.assertIn("COOLIFY_TOKEN: ${{ secrets.COOLIFY_TOKEN }}", code)
        self.assertNotIn("echo \"$COOLIFY_TOKEN", code)
        self.assertNotIn("actions/checkout", code)
        self.assertNotIn("pull_request", code)

    def test_deploys_the_production_app_through_the_api(self):
        code = self.code()
        self.assertIn("--fail-with-body", code)
        self.assertIn("n0tp4zc3p3vcg3a2dytunssn", code)
        self.assertIn("/api/v1/deploy?uuid=$APP_UUID&force=false", code)

    def test_superseded_commit_is_skipped_before_the_deploy(self):
        code = self.code()
        self.assertLess(code.index("repos/$REPO/commits/main"),
                        code.index("/api/v1/deploy"))
        # The change check, the request and the wait all need it.
        self.assertEqual(code.count("steps.head.outputs.deploy == 'true'"), 3)

    def test_server_change_check_sits_between_the_head_check_and_the_request(self):
        code = self.code()
        self.assertLess(code.index("name: Skip a superseded commit"),
                        code.index("name: Skip when the server did not change"))
        self.assertLess(code.index("name: Skip when the server did not change"),
                        code.index("name: Ask Coolify to deploy"))
        # The request and the wait run only when the change check says deploy.
        self.assertEqual(code.count("steps.changed.outputs.deploy == 'true'"), 2)
        # The Coolify token is still used by the request step only.
        step = code[code.index("name: Skip when the server did not change"):
                    code.index("name: Ask Coolify to deploy")]
        self.assertNotIn("secrets.", step)
        self.assertNotIn("COOLIFY", step)


def extract_deploy_run(step_name):
    """Return the `run: |` block of the step of deploy.yml with this name."""
    with open(DEPLOY, encoding="utf-8") as f:
        lines = f.read().split("\n")
    start = lines.index("      - name: " + step_name)
    run = next(i for i in range(start, len(lines)) if lines[i] == "        run: |")
    body = []
    for l in lines[run + 1:]:
        if l.strip() == "":
            body.append("")
        elif l.startswith("          "):
            body.append(l[10:])
        else:
            break
    return "\n".join(body) + "\n"


class DeployStepTests(Base):
    """The steps of deploy.yml run with stub curl and gh on PATH (jq is the
    real one; gh answers the head of main read after the request) and a `sleep`
    function that only advances SECONDS."""

    ASK = "Ask Coolify to deploy"
    WAIT = "Wait for production to answer"
    UUID = "dep0123456789"
    OK = '{"deployments":[{"message":"Queued","resource_uuid":"r","deployment_uuid":"%s"}]}' % UUID
    TOKEN = "12|abcDEF123"
    SHA1 = "a" * 40
    SHA2 = "b" * 40
    PROD = "c" * 40
    DECIDE = "Skip when the server did not change"

    def setUp(self):
        super().setUp()
        self.bin = os.path.join(self.tmp, "bin")
        os.mkdir(self.bin)
        self.write_stub("curl", """#!/bin/bash
echo "$*" >> "$STUB_DIR/curl_calls"
case "$*" in
  *--config*) cat > "$STUB_DIR/curl_stdin" ;;
esac
case "$*" in
  *api/v1/deploy*)
    out=""
    while [ $# -gt 0 ]; do
      if [ "$1" = --output ]; then out="$2"; fi
      shift
    done
    printf '%s\n' "$out" > "$STUB_DIR/curl_output_path"
    cp "$STUB_DIR/body" "$out"
    printf '%s' "${STUB_DEPLOY_STATUS:-200}"
    exit "${STUB_DEPLOY_RC:-0}" ;;
  *health*)
    out=""
    while [ $# -gt 0 ]; do
      if [ "$1" = --output ]; then out="$2"; fi
      shift
    done
    body="$STUB_HEALTH_BODY"
    if [ -s "$STUB_DIR/health_seq" ]; then
      body="$(head -n 1 "$STUB_DIR/health_seq")"
      tail -n +2 "$STUB_DIR/health_seq" > "$STUB_DIR/health_seq.new"
      mv "$STUB_DIR/health_seq.new" "$STUB_DIR/health_seq"
    fi
    if [ -n "$out" ] && [ "$out" != /dev/null ]; then printf '%s' "$body" > "$out"; fi
    printf '%s' "$STUB_HEALTH_CODE"
    exit "${STUB_HEALTH_RC:-0}" ;;
esac
""")
        self.write_stub("gh", """#!/bin/bash
echo "$*" >> "$STUB_DIR/gh_calls"
case "$*" in
  *compare/*)
    cat "$STUB_DIR/compare"
    exit "${STUB_COMPARE_RC:-0}" ;;
  *) echo "$STUB_MAIN_NOW" ;;
esac
""")
        with open(os.path.join(self.tmp, "bash_env"), "w") as f:
            f.write("""sleep() { echo "sleep $1 at $SECONDS" >> "$STUB_DIR/timing"; SECONDS=$((SECONDS + ${1%%.*} + ${STUB_SLEEP_EXTRA:-0})); }
curl() {
  case "$*" in
    *health*)
      echo "curl at $SECONDS $*" >> "$STUB_DIR/timing"
      SECONDS=$((SECONDS + ${STUB_CURL_TAKES:-0})) ;;
  esac
  command curl "$@"
}
""")

    def write_stub(self, name, text):
        path = os.path.join(self.bin, name)
        with open(path, "w") as f:
            f.write(text)
        os.chmod(path, 0o755)

    def run_step(self, name, body="", **env):
        with open(os.path.join(self.tmp, "body"), "w") as f:
            f.write(body)
        full = {
            "PATH": self.bin + os.pathsep + os.environ["PATH"],
            "STUB_DIR": self.tmp,
            "BASH_ENV": os.path.join(self.tmp, "bash_env"),
            "COOLIFY_TOKEN": self.TOKEN,
            "COOLIFY_URL": "https://coolify.example",
            "APP_UUID": "app-uuid",
            "GH_TOKEN": "x",
            "REPO": "o/r",
            "RUN_SHA": self.SHA1,
            "STUB_MAIN_NOW": self.SHA1,
            "STUB_HEALTH_CODE": "200",
            "STUB_HEALTH_BODY": '{"status":"ok","commit":"%s"}' % self.SHA1,
            # The step creates its temporary file in RUNNER_TEMP (bare mktemp
            # on macOS ignores TMPDIR): keep it inside the test directory.
            "RUNNER_TEMP": self.tmp,
            **env,
        }
        proc, self.outputs = self.run_script(extract_deploy_run(name), self.tmp, full)
        return proc

    def ask(self, body, **env):
        return self.run_step(self.ASK, body, **env)

    def test_empty_body_fails(self):
        proc = self.ask("")
        self.assertNotEqual(proc.returncode, 0)

    def test_empty_or_null_deployment_uuid_fails(self):
        for uuid in ('""', "null"):
            body = '{"deployments":[{"message":"Queued","deployment_uuid":%s}]}' % uuid
            self.assertNotEqual(self.ask(body).returncode, 0, uuid)
        self.assertNotEqual(self.ask('{"deployments":[]}').returncode, 0)

    def test_non_json_or_redirect_body_fails(self):
        for body in ("<html>Redirecting to /login</html>", "Found. Redirecting"):
            self.assertNotEqual(self.ask(body).returncode, 0, body)

    def test_redirect_with_a_queued_body_fails(self):
        proc = self.ask(self.OK, STUB_DEPLOY_STATUS="302")
        self.assertNotEqual(proc.returncode, 0, proc.stdout)
        self.assertIn("Coolify answered HTTP 302", proc.stdout)
        self.assertNotIn(self.UUID, proc.stdout)

    def test_removes_response_file_when_curl_fails(self):
        for status, rc in (("401", "22"), ("503", "22"), ("200", "28")):
            with self.subTest(status=status, curl_exit=rc):
                proc = self.ask(self.OK, STUB_DEPLOY_STATUS=status, STUB_DEPLOY_RC=rc)
                self.assertEqual(proc.returncode, 1)
                self.assertEqual(proc.stdout, "::error::the Coolify deploy request failed\n")
                with open(os.path.join(self.tmp, "curl_output_path")) as f:
                    path = f.read().rstrip("\n")
                self.assertTrue(path.startswith(self.tmp + os.sep), path)
                self.assertFalse(os.path.exists(path), path)

    def test_removes_response_file_after_status_and_body_checks(self):
        for status, body, rc, output in (
            ("202", self.OK, 0, "Queued (deployment %s)\n" % self.UUID),
            ("200", "{broken", 1, "::error::Coolify did not answer with a queued deployment\n"),
            ("302", self.OK, 1, "::error::Coolify answered HTTP 302\n"),
        ):
            with self.subTest(status=status, body=body):
                proc = self.ask(body, STUB_DEPLOY_STATUS=status)
                self.assertEqual((proc.returncode, proc.stdout, proc.stderr), (rc, output, ""))
                with open(os.path.join(self.tmp, "curl_output_path")) as f:
                    path = f.read().rstrip("\n")
                self.assertEqual(os.path.dirname(path), self.tmp)
                self.assertFalse(os.path.exists(path), path)

    def test_http_error_fails(self):
        proc = self.ask('{"message":"Unauthenticated."}', STUB_DEPLOY_RC="22")
        self.assertNotEqual(proc.returncode, 0)

    def test_requests_no_redirects_by_post_with_the_token_on_stdin(self):
        proc = self.ask(self.OK)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        with open(os.path.join(self.tmp, "curl_calls")) as f:
            args = f.read()
        self.assertIn("--max-redirs 0", args)
        self.assertIn("--fail-with-body", args)
        self.assertIn("--request POST", args)
        self.assertNotIn(self.TOKEN, args)
        with open(os.path.join(self.tmp, "curl_stdin")) as f:
            self.assertIn("Bearer " + self.TOKEN, f.read())

    def test_queued_answer_passes_and_prints_only_message_and_uuid(self):
        proc = self.ask(self.OK)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(proc.stdout, "Queued (deployment %s)\n" % self.UUID)
        self.assertEqual(proc.stderr, "")

    def test_token_with_a_forbidden_character_fails_without_printing_it(self):
        for token in ('12|ab"cd', "12|ab\\cd", "12|ab\ncd", ""):
            proc = self.ask(self.OK, COOLIFY_TOKEN=token)
            self.assertNotEqual(proc.returncode, 0, repr(token))
            if token:
                self.assertNotIn(token, proc.stdout + proc.stderr)
            self.assertFalse(
                os.path.exists(os.path.join(self.tmp, "curl_calls")), repr(token))

    def test_main_moved_during_the_request_warns_and_stays_green(self):
        proc = self.ask(self.OK, STUB_MAIN_NOW=self.SHA2)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("::warning::", proc.stdout)
        self.assertIn(self.SHA1, proc.stdout)
        self.assertIn(self.SHA2, proc.stdout)
        self.assertIn("before its CI passed", proc.stdout)

    def test_main_unchanged_prints_no_warning(self):
        proc = self.ask(self.OK)
        self.assertNotIn("::warning::", proc.stdout)

    def wait(self, **env):
        return self.run_step(self.WAIT, **env)

    def fail_second_mktemp(self, pattern):
        self.write_stub("mktemp", """#!/bin/bash
case "$1" in
  */%s.*) echo "cannot allocate %s file" >&2; exit 1 ;;
esac
exec /usr/bin/mktemp "$@"
""" % (pattern, pattern))

    def leftover_temp_files(self):
        return [n for n in os.listdir(self.tmp)
                if n.startswith(("health.", "health-code.", "compare."))]

    def test_change_step_cleans_up_if_second_mktemp_fails(self):
        self.fail_second_mktemp("compare")
        proc = self.run_step(self.DECIDE)
        self.assertEqual(proc.returncode, 1)
        self.assertEqual(proc.stderr, "cannot allocate compare file\n")
        self.assertEqual(self.outputs, {})
        self.assertEqual(self.leftover_temp_files(), [])

    def test_wait_step_cleans_up_if_second_mktemp_fails(self):
        self.fail_second_mktemp("health-code")
        proc = self.wait()
        self.assertEqual(proc.returncode, 1)
        self.assertEqual(proc.stderr, "cannot allocate health-code file\n")
        self.assertEqual(self.leftover_temp_files(), [])

    def health(self, commit):
        return '{"status":"ok","commit":"%s"}' % commit

    # /health documents that must never be trusted: the change check deploys
    # on each of them and the wait step never takes them for the new commit.
    def bad_health_documents(self, commit):
        return {
            "no commit field": '{"status":"ok"}',
            "dev build": self.health("dev"),
            "not JSON": "<html>ok</html>",
            "JSON array": "[]",
            "commit not a string": '{"commit":1234567}',
            "short commit": self.health(commit[:7]),
            "6 characters": self.health(commit[:6]),
            "41 characters": self.health(commit + "a"),
            "upper case": self.health(commit.upper()),
            "not hex": self.health("g" * 40),
            "trailing newline in the commit": '{"commit":"%s\\n"}' % commit,
            "embedded newline": '{"commit":"%s\\n%s"}' % (commit[:20], commit[20:]),
            "leading space": self.health(" " + commit),
            "two documents": self.health(commit) + "\n" + self.health(commit),
            "trailing garbage": self.health(commit) + " x",
            "empty": "",
            "NaN": '{"commit":"%s","x":NaN}' % commit,
            "Infinity": '{"commit":"%s","x":Infinity}' % commit,
        }

    def test_health_reporting_the_run_commit_passes(self):
        proc = self.wait()
        self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_health_200_but_curl_timed_out_fails(self):
        proc = self.wait(STUB_HEALTH_RC="28")
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn("did not report commit", proc.stdout)

    def test_health_never_200_fails_within_the_deadline(self):
        proc = self.wait(STUB_HEALTH_CODE="503")
        self.assertNotEqual(proc.returncode, 0)
        attempts = proc.stdout.count("/health answered")
        # 300 s deadline, 30 s first sleep, 10 s between attempts.
        self.assertGreaterEqual(attempts, 25)
        self.assertLessEqual(attempts, 28)
        self.assertIn("did not report commit %s within 5 minutes" % self.SHA1, proc.stdout)

    def test_old_commit_all_along_fails_at_the_deadline_naming_it(self):
        proc = self.wait(STUB_HEALTH_BODY=self.health(self.SHA2))
        self.assertEqual(proc.returncode, 1)
        attempts = proc.stdout.count("/health answered")
        self.assertGreaterEqual(attempts, 25)
        self.assertLessEqual(attempts, 28)
        self.assertIn("did not report commit %s within 5 minutes" % self.SHA1, proc.stdout)
        self.assertIn("commit %s" % self.SHA2, proc.stdout.split("::error::")[1])

    def test_waits_past_the_old_container_until_the_new_commit_answers(self):
        with open(os.path.join(self.tmp, "health_seq"), "w") as f:
            f.write("\n".join([self.health(self.SHA2)] * 3 + [self.health(self.SHA1)]) + "\n")
        proc = self.wait()
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertEqual(proc.stdout.count("/health answered"), 4)

    def test_wait_rejects_a_distinct_commit_sharing_the_7_character_prefix(self):
        other = self.SHA1[:7] + "b" * 33
        proc = self.wait(STUB_HEALTH_BODY=self.health(other))
        self.assertEqual(proc.returncode, 1, proc.stdout)
        self.assertIn("did not report commit", proc.stdout)

    def test_wait_rejects_the_7_character_prefix_of_the_run_commit(self):
        proc = self.wait(STUB_HEALTH_BODY=self.health(self.SHA1[:7]))
        self.assertEqual(proc.returncode, 1, proc.stdout)

    def test_wait_never_accepts_an_invalid_health_document(self):
        for name, body in self.bad_health_documents(self.SHA1).items():
            with self.subTest(name):
                proc = self.wait(STUB_HEALTH_BODY=body)
                self.assertEqual(proc.returncode, 1, proc.stdout)
                self.assertIn("did not report commit", proc.stdout)

    def test_wait_never_accepts_the_right_commit_without_a_200(self):
        proc = self.wait(STUB_HEALTH_CODE="503")
        self.assertEqual(proc.returncode, 1, proc.stdout)

    def test_an_expired_budget_never_starts_curl_or_sleep(self):
        # The first sleep burns the whole budget: nothing is started after it
        # (curl would get --max-time 0 or a negative one).
        proc = self.wait(STUB_SLEEP_EXTRA="400")
        self.assertEqual(proc.returncode, 1, proc.stdout)
        self.assertIn("did not report commit", proc.stdout)
        self.assertEqual(proc.stdout.count("/health answered"), 0)
        with open(os.path.join(self.tmp, "timing")) as f:
            self.assertEqual([l for l in f if l.startswith("curl")], [])

    def test_an_answer_after_the_deadline_does_not_count(self):
        # The first poll starts at 30 s and "takes" 280 s: the right commit and
        # a 200, but at 310 s.
        proc = self.wait(STUB_CURL_TAKES="280")
        self.assertEqual(proc.returncode, 1, proc.stdout)
        self.assertEqual(proc.stdout.count("/health answered"), 1)
        self.assertIn("did not report commit", proc.stdout)

    def test_curl_and_sleep_never_run_past_the_deadline(self):
        # Polls that take 4 s leave an odd remainder near the end.
        proc = self.wait(STUB_HEALTH_BODY=self.health(self.SHA2), STUB_CURL_TAKES="4")
        self.assertEqual(proc.returncode, 1, proc.stdout)
        with open(os.path.join(self.tmp, "timing")) as f:
            lines = [l.split() for l in f.read().splitlines()]
        max_times = []
        for l in lines:
            if l[0] == "sleep":
                self.assertLessEqual(int(l[3]) + int(l[1]), 300, l)
            else:
                at = int(l[2])
                limit = int(l[l.index("--max-time") + 1])
                max_times.append(limit)
                self.assertLessEqual(at + limit, 300, l)
        self.assertLess(min(max_times), 10)

    # --- the change check -------------------------------------------------

    def write_compare(self, *pages):
        data = [p.encode("utf-8") if isinstance(p, str) else p for p in pages]
        with open(os.path.join(self.tmp, "compare"), "wb") as f:
            f.write(b"\n".join(data))

    @staticmethod
    def page(status, names, **extra):
        files = [n if isinstance(n, dict) else {"filename": n, "status": "modified"} for n in names]
        return json.dumps({"status": status, "files": files, **extra})

    def decide(self, *pages, prod=None, **env):
        self.write_compare(*pages)
        prod = prod or self.PROD
        env.setdefault("STUB_HEALTH_BODY", self.health(prod))
        return self.run_step(self.DECIDE, **env)

    def assertDeploys(self, proc, why=""):
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertEqual(self.outputs.get("deploy"), "true", why + proc.stdout)
        self.assertNotIn("Skipped", proc.stdout)

    def assertSkips(self, proc, prod=None):
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertEqual(self.outputs.get("deploy"), "false", proc.stdout)
        self.assertIn("::notice::", proc.stdout)
        self.assertIn(prod or self.PROD, proc.stdout)
        self.assertIn(self.SHA1, proc.stdout)
        self.assertIn("no server change", proc.stdout)

    def test_app_only_or_site_only_changes_skip_the_deploy(self):
        for names in (
            ["app/lib/main.dart", "app/pubspec.yaml"],
            ["site/index.html"],
            ["app/a.dart", "site/b.html", "docs/c.md", ".github/workflows/ci.yml"],
            ["serverless/x.go", "tool/server/y.go"],
            [],
        ):
            with self.subTest(names):
                self.assertSkips(self.decide(self.page("ahead", names)))
        # Only the compare API is called (the Coolify token is not touched).
        with open(os.path.join(self.tmp, "curl_calls")) as f:
            self.assertNotIn("api/v1/deploy", f.read())
        self.assertFalse(os.path.exists(os.path.join(self.tmp, "curl_stdin")))

    def test_identical_commits_with_no_files_skip_the_deploy(self):
        self.assertSkips(self.decide(self.page("identical", []), prod=self.SHA1), self.SHA1)
        self.assertSkips(self.decide(json.dumps({"status": "identical"}), prod=self.SHA1), self.SHA1)

    def test_identical_is_trusted_only_when_production_runs_the_run_commit(self):
        # The status alone is not enough: the shas must be the same.
        self.assertDeploys(self.decide(self.page("identical", []), prod=self.PROD))
        self.assertDeploys(self.decide(json.dumps({"status": "identical"}), prod=self.PROD))

    def test_a_server_change_deploys(self):
        for names in (
            ["server/internal/httpapi/health.go"],
            ["app/a.dart", "server/go.mod"],
            [".github/workflows/deploy.yml"],
            [{"filename": "app/moved.go", "status": "renamed", "previous_filename": "server/old.go"}],
            [{"filename": "server/new.go", "status": "renamed", "previous_filename": "app/old.go"}],
        ):
            with self.subTest(names):
                self.assertDeploys(self.decide(self.page("ahead", names)))

    def test_only_the_first_page_is_read_and_pagination_is_not_used(self):
        self.assertSkips(self.decide(self.page("ahead", ["app/a.dart"])))
        with open(os.path.join(self.tmp, "gh_calls")) as f:
            calls = [l for l in f if "compare/" in l]
        self.assertEqual(len(calls), 1)
        self.assertNotIn("--paginate", calls[0])
        self.assertIn("compare/%s...%s" % (self.PROD, self.SHA1), calls[0])

    def test_file_count_boundary_is_300(self):
        names = ["app/%d.dart" % i for i in range(299)]
        self.assertSkips(self.decide(self.page("ahead", names)))
        self.assertDeploys(self.decide(self.page("ahead", names + ["app/last.dart"])))
        self.assertDeploys(self.decide(self.page("ahead", names + ["app/a", "app/b"])))

    def test_incomplete_or_contradictory_compare_answers_deploy(self):
        cases = {
            "identical with files": self.page("identical", ["app/a.dart"]),
            "identical with a null-less odd files": json.dumps({"status": "identical", "files": "x"}),
            "identical with different shas": self.page("identical", []),
            "ahead without files": json.dumps({"status": "ahead"}),
            "ahead with null files": json.dumps({"status": "ahead", "files": None}),
            "files not an array": json.dumps({"status": "ahead", "files": {"filename": "app/a"}}),
            "entry without filename": self.page("ahead", [{"sha": "x", "status": "added"}]),
            "entry with an empty filename": self.page("ahead", [{"filename": "", "status": "modified"}]),
            "entry without a status": self.page("ahead", [{"filename": "app/a.dart"}]),
            "entry with a non-string status": self.page("ahead", [{"filename": "app/a.dart", "status": 1}]),
            "rename with an empty previous_filename": self.page("ahead", [{"filename": "app/a", "status": "renamed", "previous_filename": ""}]),
            "NaN": '{"status":"ahead","files":[],"x":NaN}',
            "Infinity": '{"status":"ahead","files":[],"x":-Infinity}',
            "NUL byte after the document": self.page("ahead", ["app/a.dart"]) + "\0",
            "NUL byte inside a name": self.page("ahead", ["app/a\\u0000.dart"]).replace("\\u0000", "\0"),
            "a BOM": "\ufeff" + self.page("ahead", ["app/a.dart"]),
            "entry with a non-string filename": self.page("ahead", [{"filename": 5, "status": "added"}]),
            "entry not an object": json.dumps({"status": "ahead", "files": ["app/a.dart"]}),
            "rename without previous_filename": self.page("ahead", [{"filename": "app/a", "status": "renamed"}]),
            "previous_filename not a string": self.page("ahead", [{"filename": "app/a", "status": "modified", "previous_filename": 7}]),
            "one good entry and one incomplete": self.page("ahead", ["app/a.dart", {"status": "added"}]),
            "no status": json.dumps({"files": []}),
            "diverged": self.page("diverged", ["app/a.dart"]),
            "behind": self.page("behind", ["app/a.dart"]),
            "status not a string": json.dumps({"status": ["ahead"], "files": []}),
            "JSON array": "[]",
            "JSON string": '"ahead"',
            "two documents": self.page("ahead", ["app/a.dart"]) + "\n" + self.page("ahead", ["app/b.dart"]),
            "trailing garbage": self.page("ahead", ["app/a.dart"]) + " x",
            "not JSON": "<html>",
            "empty": "",
        }
        for name, page in cases.items():
            with self.subTest(name):
                self.assertDeploys(self.decide(page), name + ": ")

    def test_invalid_utf8_in_the_compare_answer_deploys(self):
        raw = b'{"status":"ahead","files":[{"filename":"app/\xff.dart","status":"added"}]}'
        self.write_compare(raw)
        self.assertDeploys(self.run_step(self.DECIDE, STUB_HEALTH_BODY=self.health(self.PROD)))

    def test_the_parser_is_the_same_text_in_both_steps_and_jq_is_not_used(self):
        def parser(name):
            code = extract_deploy_run(name)
            start = code.index("parse() {")
            return code[start:code.index("\n}\n", start)]
        self.assertEqual(parser(self.DECIDE), parser(self.WAIT))
        for name in (self.DECIDE, self.WAIT):
            code = extract_deploy_run(name)
            self.assertNotRegex(code, r"(?m)^[^#\n]*\bjq\b", name)
            self.assertIn("parse_constant=reject", code)

    def test_compare_api_error_deploys(self):
        self.assertDeploys(self.decide(self.page("ahead", ["app/a.dart"]), STUB_COMPARE_RC="1"))

    def test_an_unusable_health_answer_deploys(self):
        ahead_app = self.page("ahead", ["app/a.dart"])
        cases = {name: dict(STUB_HEALTH_BODY=body)
                 for name, body in self.bad_health_documents(self.PROD).items()}
        cases["health unreachable"] = dict(STUB_HEALTH_RC="28")
        cases["health 503"] = dict(STUB_HEALTH_CODE="503")
        cases["health 302"] = dict(STUB_HEALTH_CODE="302")
        for name, env in cases.items():
            with self.subTest(name):
                self.assertDeploys(self.decide(ahead_app, **env), name + ": ")
        # None of them reached the compare API.
        self.assertFalse(os.path.exists(os.path.join(self.tmp, "gh_calls")))

    def test_the_commit_text_of_a_bad_document_never_reaches_the_log(self):
        proc = self.decide(self.page("ahead", ["app/a.dart"]),
                           STUB_HEALTH_BODY='{"commit":"::error::x\\n::set-output"}')
        self.assertDeploys(proc)
        self.assertNotIn("set-output", proc.stdout)

    def test_no_temporary_file_is_left_behind(self):
        self.decide(self.page("ahead", ["app/a.dart"]))
        self.wait()
        left = [n for n in os.listdir(self.tmp) if n.startswith("health") and n not in ("health_seq",)]
        self.assertEqual(left, [])



class MacOSDmgScriptTests(unittest.TestCase):
    """tool/macos_dmg.sh (T20): a rejected DMG never reaches the release path."""

    def test_rejected_notarization_keeps_the_previous_dmg(self):
        script_path = os.path.join(
            os.path.dirname(WORKFLOW), "..", "..", "tool", "macos_dmg.sh")
        with open(script_path, encoding="utf-8") as f:
            script = f.read()
        tail = re.search(r"^build=[^\n]*\n(.*)\Z", script, re.M | re.S)
        self.assertIsNotNone(tail)
        self.assertIn('notarize "$candidate"', tail.group(1))
        with tempfile.TemporaryDirectory() as out:
            os.mkdir(os.path.join(out, "stage"))
            final = os.path.join(out, "BlackholeCast-0.1.2-20.dmg")
            with open(final, "wb") as f:
                f.write(b"previous validated release")
            prelude = """
set -euo pipefail
out=$PWD
app=$PWD/BlackholeCast.app
version=0.1.2
build=20
identity=unused
step() { :; }
ditto() { :; }
hdiutil() { printf '%s' 'unvalidated replacement' > "${@: -1}"; }
codesign() { :; }
notarize() { echo 'notarization rejected' >&2; return 1; }
xcrun() { return 99; }
spctl() { return 99; }
"""
            result = subprocess.run(
                ["bash", "-s"], cwd=out, input=prelude + tail.group(1),
                capture_output=True, text=True, check=False)
            self.assertEqual(result.returncode, 1, result.stderr)
            self.assertEqual(result.stderr, "notarization rejected\n")
            with open(final, "rb") as f:
                self.assertEqual(f.read(), b"previous validated release")

FLATPAK_WORKFLOW = os.path.join(os.path.dirname(WORKFLOW), "flatpak.yml")
FLATPAK_SOURCES = os.path.join(
    os.path.dirname(WORKFLOW), "..", "..", "packaging", "flatpak",
    "generated", "sources", "pubspec.json",
)


class FlatpakWorkflowTests(unittest.TestCase):
    def read_workflow(self):
        with open(FLATPAK_WORKFLOW, encoding="utf-8") as workflow:
            return workflow.read()

    def test_privileged_flathub_image_is_digest_pinned(self):
        self.assertRegex(
            self.read_workflow(),
            r"(?m)^\s+image: ghcr\.io/flathub-infra/"
            r"flatpak-github-actions(?::[\w.-]+)?@sha256:[0-9a-f]{64}$",
        )

    def test_app_plugins_trigger_the_build(self):
        workflow = self.read_workflow()
        self.assertEqual(workflow.count("- app/packages/**"), 2)

    def test_generated_pub_sources_are_pinned(self):
        with open(FLATPAK_SOURCES, encoding="utf-8") as manifest:
            sources = json.load(manifest)
        for source in sources:
            if "url" not in source:
                continue
            with self.subTest(url=source["url"], dest=source.get("dest")):
                if source["type"] == "git":
                    self.assertRegex(source.get("commit", ""), r"^[0-9a-f]{40}$")
                elif "sha512" in source:
                    self.assertRegex(source["sha512"], r"^[0-9a-f]{128}$")
                else:
                    self.assertRegex(source.get("sha256", ""), r"^[0-9a-f]{64}$")

    def test_build_is_a_matrix_of_both_architectures(self):
        # T12 of odd/tasks/v1-launch.md (S15): the check builds x86_64 and
        # aarch64 (native arm runner); the job names stay "Build (<arch>)".
        workflow = self.read_workflow()
        self.assertIn("name: Build (${{ matrix.arch }})", workflow)
        self.assertIn("runs-on: ${{ matrix.os }}", workflow)
        self.assertRegex(
            workflow,
            r"(?m)^          - os: ubuntu-latest\n            arch: x86_64\n"
            r"          - os: ubuntu-24\.04-arm\n            arch: aarch64\n",
        )
        self.assertIn("arch: ${{ matrix.arch }}", workflow)

    def test_check_has_no_secrets_and_builds_without_production_defines(self):
        workflow = "\n".join(
            line for line in self.read_workflow().split("\n")
            if not line.lstrip().startswith("#")
        )
        self.assertNotIn("secrets.", workflow)
        self.assertNotIn("DART_DEFINES_PROD_JSON", workflow)
        self.assertNotIn("pull_request_target", workflow)
        self.assertRegex(workflow, r"(?m)^permissions:\n  contents: read\n")
        self.assertRegex(
            workflow,
            r"printf '\{\}' > packaging/flatpak/dart_defines\.json",
        )

    def test_both_manifests_read_the_defines_file_next_to_them(self):
        # The build is offline: the defines reach it as a `file` source
        # (dart_defines.json, written by CI, empty `{}` unless it is a release).
        root = os.path.join(os.path.dirname(WORKFLOW), "..", "..", "packaging", "flatpak")
        for manifest in ("flatpak-flutter.yml", "com.blackholecast.BlackholeCast.yml"):
            with self.subTest(manifest=manifest):
                with open(os.path.join(root, manifest), encoding="utf-8") as f:
                    text = f.read()
                self.assertIn(
                    "flutter build linux --release --no-pub"
                    " --dart-define-from-file=../dart_defines.json",
                    text,
                )
                self.assertRegex(
                    text, r"(?m)^      - type: file\n        path: dart_defines\.json$"
                )
                self.assertNotIn("dart_defines.prod", text)

    def test_linux_app_id_is_one_id_flathub_accepts(self):
        # T11 of odd/tasks/v1-launch.md: the GTK application id, the Flatpak
        # app id, its file names, the AppStream id and the MPRIS desktop entry
        # are one id, and Flathub refuses ids ending in .desktop, .app, .linux.
        root = os.path.join(os.path.dirname(WORKFLOW), "..", "..")
        packaging = os.path.join(root, "packaging", "flatpak")

        def read(*parts):
            with open(os.path.join(root, *parts), encoding="utf-8") as f:
                return f.read()

        app_id = re.search(
            r'set\(APPLICATION_ID "([^"]+)"\)', read("app", "linux", "CMakeLists.txt")
        ).group(1)
        self.assertNotRegex(app_id, r"\.(desktop|app|linux)$")
        self.assertIn(
            f"const mprisDesktopEntry = '{app_id}';",
            read("app", "lib", "data", "player", "linux_audio.dart"),
        )
        for manifest in ("flatpak-flutter.yml", f"{app_id}.yml"):
            with self.subTest(manifest=manifest):
                text = read("packaging", "flatpak", manifest)
                self.assertRegex(text, rf"(?m)^app-id: {re.escape(app_id)}$")
                for suffix in (".desktop", ".metainfo.xml", ".png"):
                    self.assertIn(f"path: {app_id}{suffix}", text)
                self.assertCountEqual(
                    re.findall(r"(?m)^\s+- (install -Dm644 .+)$", text),
                    [
                        f"install -Dm644 ../{app_id}{suffix} /app/share/{directory}/{app_id}{suffix}"
                        for suffix, directory in (
                            (".desktop", "applications"),
                            (".metainfo.xml", "metainfo"),
                            (".png", "icons/hicolor/512x512/apps"),
                        )
                    ],
                )
        for suffix in (".desktop", ".metainfo.xml", ".png"):
            self.assertTrue(os.path.isfile(os.path.join(packaging, app_id + suffix)))
        desktop = read("packaging", "flatpak", f"{app_id}.desktop")
        self.assertIn(f"\nIcon={app_id}\n", desktop)
        self.assertIn(f"\nStartupWMClass={app_id}\n", desktop)
        metainfo = read("packaging", "flatpak", f"{app_id}.metainfo.xml")
        self.assertIn(f"<id>{app_id}</id>", metainfo)
        self.assertIn(f'<launchable type="desktop-id">{app_id}.desktop</launchable>', metainfo)
        workflow = self.read_workflow()
        self.assertIn(f"flatpak-builder-lint manifest packaging/flatpak/{app_id}.yml", workflow)
        self.assertIn(f"manifest-path: packaging/flatpak/{app_id}.yml", workflow)


FLATPAK_RELEASE_WORKFLOW = os.path.join(os.path.dirname(WORKFLOW), "flatpak-release.yml")


class FlatpakReleaseWorkflowTests(unittest.TestCase):
    """T12 (S15): release bundles need the production defines (a secret), so
    the workflow runs on a version tag or by hand, never on a pull request."""

    def read_workflow(self):
        with open(FLATPAK_RELEASE_WORKFLOW, encoding="utf-8") as workflow:
            return workflow.read()

    def job(self, name):
        text = self.read_workflow()
        block = re.search(
            r"(?ms)^  " + re.escape(name) + r":\n(.*?)(?=^  [\w-]+:\n|\Z)",
            text.split("\njobs:\n", 1)[1],
        )
        self.assertIsNotNone(block, "no job %s" % name)
        return block.group(1)

    def test_triggers_are_version_tags_and_manual_only(self):
        text = self.read_workflow()
        on_block = re.search(r"(?m)^on:\n((?:[ ]+.*\n|\n)+)", text)
        self.assertIsNotNone(on_block, "no top-level on: block")
        self.assertEqual(
            re.findall(r"(?m)^  ([a-z_]+):", on_block.group(1)),
            ["push", "workflow_dispatch"],
        )
        self.assertRegex(on_block.group(1), r"(?m)^  push:\n    tags:\n      - 'v\*'\n")
        self.assertNotIn("branches", on_block.group(1))
        code = "\n".join(l for l in text.split("\n") if not l.lstrip().startswith("#"))
        self.assertNotIn("pull_request", code)

    def test_token_is_read_only_except_on_the_release_job(self):
        text = self.read_workflow()
        self.assertRegex(text, r"(?m)^permissions:\n  contents: read\n")
        self.assertEqual(len(re.findall(r"(?m)^\s+[a-z-]+: write\s*$", text)), 1)
        self.assertRegex(self.job("release"), r"(?m)^    permissions:\n      contents: write\n")
        self.assertNotIn("contents: write", self.job("build"))
        self.assertNotIn("contents: write", self.job("tag"))

    def test_every_action_is_pinned_by_full_sha(self):
        uses = re.findall(r"(?m)^\s*(?:- )?uses: (\S+)", self.read_workflow())
        self.assertTrue(uses)
        for ref in uses:
            with self.subTest(uses=ref):
                self.assertRegex(ref, r"@[0-9a-f]{40}$")

    def test_checkout_keeps_no_credentials_and_builds_the_tag(self):
        text = self.read_workflow()
        checkouts = len(re.findall(r"uses: actions/checkout@", text))
        self.assertEqual(checkouts, 1)
        self.assertEqual(text.count("persist-credentials: false"), checkouts)
        self.assertIn("ref: refs/tags/${{ needs.tag.outputs.tag }}", text)

    def test_tag_is_validated_before_anything_uses_it(self):
        tag = self.job("tag")
        self.assertIn("TAG: ${{ inputs.tag || github.ref_name }}", tag)
        # What it accepts is run in test_valid_tag_writes_tag_and_version and
        # test_multiline_tag_is_rejected_without_writing_outputs.
        self.assertIn('echo "version=${TAG#v}" >> "$GITHUB_OUTPUT"', tag)
        # Inputs reach shell scripts through env, never interpolated.
        for line in self.read_workflow().split("\n"):
            if line.lstrip().startswith("#"):
                continue
            if "${{ inputs." in line or "${{ github.ref_name" in line:
                self.assertNotRegex(line, r"^\s+(run:|echo|gh )", line)

    def test_both_architectures_are_built_natively(self):
        build = self.job("build")
        self.assertIn("name: Bundle (${{ matrix.arch }})", build)
        self.assertRegex(
            build,
            r"(?m)^          - os: ubuntu-latest\n            arch: x86_64\n"
            r"          - os: ubuntu-24\.04-arm\n            arch: aarch64\n",
        )
        self.assertIn("arch: ${{ matrix.arch }}", build)
        self.assertRegex(
            build,
            r"(?m)^      image: ghcr\.io/flathub-infra/flatpak-github-actions"
            r"(?::[\w.-]+)?@sha256:[0-9a-f]{64}$",
        )
        self.assertIn("options: --privileged", build)
        self.assertIn("flatpak-builder-lint manifest", build)

    def test_bundles_are_named_by_version_and_arch_with_flathub_runtime_repo(self):
        build = self.job("build")
        name = "blackholecast-${{ needs.tag.outputs.version }}-${{ matrix.arch }}.flatpak"
        self.assertIn("bundle: " + name, build)
        self.assertIn("repository-url: https://dl.flathub.org/repo/flathub.flatpakrepo", build)
        self.assertIn("path: " + name, build)
        self.assertIn("name: " + name, build)
        self.assertRegex(build, r"(?m)^          upload-artifact: false$")
        # The step cache would keep the source folder with the defines.
        self.assertRegex(build, r"(?m)^          cache: false$")
        self.assertIn("retention-days: 7", build)

    def test_secret_is_only_in_the_build_job_and_never_echoed(self):
        text = self.read_workflow()
        self.assertEqual(text.count("secrets.DART_DEFINES_PROD_JSON"), 1)
        self.assertIn("secrets.DART_DEFINES_PROD_JSON", self.job("build"))
        self.assertNotIn("secrets.", self.job("release"))
        self.assertNotIn("secrets.", self.job("tag"))
        self.assertRegex(
            text,
            r"(?m)^          DART_DEFINES_PROD_JSON: \$\{\{ secrets\.DART_DEFINES_PROD_JSON \}\}$",
        )
        self.assertRegex(
            text,
            r"printf '%s' \"\$DART_DEFINES_PROD_JSON\" > packaging/flatpak/dart_defines\.json",
        )
        self.assertIn('-z "$DART_DEFINES_PROD_JSON"', text)
        self.assertIn("::error::The repository secret DART_DEFINES_PROD_JSON is empty or missing", text)
        for line in text.split("\n"):
            with self.subTest(line=line.strip()):
                if re.search(r"\$\{?DART_DEFINES_PROD_JSON", line):
                    self.assertNotRegex(line, r"\b(echo|cat|tee)\b")
        self.assertNotRegex(text, r"\bcat\b.*dart_defines")
        self.assertNotRegex(text, r"(?m)^\s*(set -[a-z]*x|run: .*-x)")
        self.assertNotIn("verbose: true", text)

    def test_defines_file_is_deleted_even_on_failure_before_the_upload(self):
        build = self.job("build")
        self.assertRegex(
            build,
            r"(?s)if: always\(\)\n\s+run: rm -f packaging/flatpak/dart_defines\.json",
        )
        self.assertLess(
            build.index("rm -f packaging/flatpak/dart_defines.json"),
            build.index("actions/upload-artifact@"),
        )
        self.assertLess(
            build.index("printf '%s' \"$DART_DEFINES_PROD_JSON\""),
            build.index("flatpak/flatpak-github-actions/flatpak-builder@"),
        )

    def test_release_is_a_draft_with_both_bundles_and_sha256_sums(self):
        release = self.job("release")
        self.assertIn("needs: [tag, build]", release)
        self.assertIn("GH_REPO: ${{ github.repository }}", release)
        self.assertIn('sha256sum "blackholecast-$VERSION-x86_64.flatpak" "blackholecast-$VERSION-aarch64.flatpak" > SHA256SUMS', release)
        self.assertIn("gh release create \"$TAG\" --draft --verify-tag", release)
        self.assertIn("gh release view \"$TAG\"", release)
        self.assertIn(
            'gh release upload "$TAG" "blackholecast-$VERSION-x86_64.flatpak"'
            ' "blackholecast-$VERSION-aarch64.flatpak" SHA256SUMS --clobber',
            release,
        )
        self.assertNotIn("actions/checkout", release)

    def test_multiline_tag_is_rejected_without_writing_outputs(self):
        # Verifier round of T12 (odd/tasks/v1-launch.md): the check matches the
        # whole tag, not any one of its lines.
        body = self.job("tag").split("        run: |\n", 1)[1]
        script = re.sub(r"(?m)^ {10}", "", body)
        for tag in ("v1.0.0\ninvalid", "invalid\nv1.0.0", "v1.0.0\n"):
            with self.subTest(tag=tag), tempfile.TemporaryDirectory() as tmp:
                output = os.path.join(tmp, "output")
                with open(output, "wb") as f:
                    f.write(b"sentinel=keep\n")
                result = subprocess.run(
                    ["bash", "-e", "-c", script],
                    env=dict(os.environ, TAG=tag, GITHUB_OUTPUT=output),
                    capture_output=True, text=True,
                )
                with open(output, "rb") as f:
                    self.assertEqual(
                        (result.returncode, result.stdout, result.stderr, f.read()),
                        (1, "::error::The tag must look like v1.0.0 "
                            "(got a different name)\n", "", b"sentinel=keep\n"),
                    )

    def test_valid_tag_writes_tag_and_version(self):
        body = self.job("tag").split("        run: |\n", 1)[1]
        script = re.sub(r"(?m)^ {10}", "", body)
        with tempfile.TemporaryDirectory() as tmp:
            output = os.path.join(tmp, "output")
            result = subprocess.run(
                ["bash", "-e", "-c", script],
                env=dict(os.environ, TAG="v1.0.0", GITHUB_OUTPUT=output),
                capture_output=True, text=True,
            )
            with open(output, encoding="utf-8") as f:
                self.assertEqual(
                    (result.returncode, f.read()),
                    (0, "tag=v1.0.0\nversion=1.0.0\n"),
                )


MSIX_WORKFLOW = os.path.join(os.path.dirname(WORKFLOW), "windows-msix.yml")


class WindowsMsixWorkflowTests(unittest.TestCase):
    """T19: the Store MSIX workflow needs a secret, so it is manual only."""

    def read_workflow(self):
        with open(MSIX_WORKFLOW, encoding="utf-8") as workflow:
            return workflow.read()

    def test_runs_only_by_hand(self):
        text = self.read_workflow()
        on_block = re.search(r"(?m)^on:\n((?:[ ]+.*\n|\n)+)", text)
        self.assertIsNotNone(on_block, "no top-level on: block")
        triggers = re.findall(r"(?m)^  ([a-z_]+):", on_block.group(1))
        self.assertEqual(triggers, ["workflow_dispatch"])

    def test_token_is_read_only(self):
        text = self.read_workflow()
        self.assertRegex(text, r"(?m)^permissions:\n  contents: read\n")
        self.assertNotRegex(text, r"(?m)^\s+[a-z-]+: write\s*$")

    def test_every_action_is_pinned_by_full_sha(self):
        uses = re.findall(r"(?m)^\s*(?:- )?uses: (\S+)", self.read_workflow())
        self.assertTrue(uses)
        for ref in uses:
            with self.subTest(uses=ref):
                self.assertRegex(ref, r"@[0-9a-f]{40}$")

    def test_checkout_keeps_no_credentials(self):
        text = self.read_workflow()
        checkouts = len(re.findall(r"uses: actions/checkout@", text))
        self.assertGreaterEqual(checkouts, 1)
        self.assertEqual(text.count("persist-credentials: false"), checkouts)

    def test_both_architectures_are_built(self):
        text = self.read_workflow()
        self.assertIn("windows-latest", text)
        self.assertIn("windows-11-arm", text)
        self.assertRegex(text, r"arch: x64")
        self.assertRegex(text, r"arch: arm64")
        self.assertIn("--architecture ${{ matrix.arch }}", text)

    def test_secret_goes_to_a_file_and_is_never_echoed(self):
        text = self.read_workflow()
        self.assertEqual(text.count("secrets.DART_DEFINES_PROD_JSON"), 1)
        self.assertRegex(
            text,
            r"(?m)^\s+DART_DEFINES_PROD_JSON: \$\{\{ secrets\.DART_DEFINES_PROD_JSON \}\}$",
        )
        self.assertRegex(
            text, r"printf '%s' \"\$DART_DEFINES_PROD_JSON\" > dart_defines\.prod\.json"
        )
        self.assertIn('-z "$DART_DEFINES_PROD_JSON"', text)
        for line in text.split("\n"):
            with self.subTest(line=line.strip()):
                if re.search(r"\$\{?DART_DEFINES_PROD_JSON", line):
                    self.assertNotRegex(line, r"\b(echo|cat|tee)\b")
        self.assertNotRegex(text, r"\bcat\b.*dart_defines")
        self.assertNotRegex(text, r"(?m)^\s*(set -[a-z]*x|run: .*-x)")

    def test_defines_file_is_deleted_even_on_failure(self):
        text = self.read_workflow()
        self.assertRegex(
            text, r"(?s)if: always\(\)\n\s+run: rm -f dart_defines\.prod\.json"
        )

    def test_store_build_flags(self):
        text = self.read_workflow()
        self.assertIn("--dart-define-from-file=dart_defines.prod.json", text)
        self.assertRegex(
            text,
            r"dart run msix:create --store --build-windows false"
            r" --architecture \$\{\{ matrix\.arch \}\} --version \"\$MSIX_VERSION\""
            r" --output-path build/msix",
        )
        self.assertIn("retention-days: 14", text)


    def version_script(self):
        block = re.search(
            r"(?m)^        id: version\n        run: \|\n((?: {10}.*\n)+)",
            self.read_workflow(),
        )
        self.assertIsNotNone(block)
        return "\n".join(line[10:] for line in block[1].splitlines())

    def run_version(self, version):
        with tempfile.TemporaryDirectory() as tmp:
            with open(os.path.join(tmp, "pubspec.yaml"), "w") as f:
                f.write(f"name: x\nversion: {version}\n")
            output = os.path.join(tmp, "output")
            proc = subprocess.run(
                ["bash", "--noprofile", "--norc", "-eo", "pipefail", "-c",
                 self.version_script()],
                cwd=tmp, env={**os.environ, "GITHUB_OUTPUT": output},
                text=True, capture_output=True, timeout=10,
            )
            written = open(output).read() if os.path.exists(output) else None
            return proc, written

    def test_store_version_is_major_minor_build_zero(self):
        # The build number is the third part, so every build raises it.
        for version, expected in (
            ("1.0.0+23", "name=1.0.0\nbuild=23\nmsix=1.0.23.0\n"),
            ("0.1.2+20", "name=0.1.2\nbuild=20\nmsix=0.1.20.0\n"),
            ("2.3.9+65535", "name=2.3.9\nbuild=65535\nmsix=2.3.65535.0\n"),
        ):
            with self.subTest(version=version):
                proc, written = self.run_version(version)
                self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
                self.assertEqual(written, expected)
                self.assertIn(expected.split("msix=")[1].strip(), proc.stdout)

    def test_store_version_rejects_invalid_input_without_outputs(self):
        for version in (
            "1.2", "1.2.3", "1.0.0+", "1.0.0+x", "1.0.0+65536", "65536.0.0+1",
            "1.65536.0+1", "1.2.3+4\nversion: 2.3.4+5",
        ):
            with self.subTest(version=version):
                proc, written = self.run_version(version)
                self.assertEqual(proc.returncode, 1)
                self.assertIn("::error::", proc.stdout)
                self.assertIsNone(written)

    def test_missing_build_number_is_named_in_the_error(self):
        proc, written = self.run_version("1.0.0")
        self.assertEqual(proc.returncode, 1)
        self.assertIn("build number", proc.stdout)
        self.assertIsNone(written)

    def test_artifact_contains_only_the_named_package(self):
        upload = self.read_workflow().split(
            "      - uses: actions/upload-artifact@", 1
        )[1]
        paths = re.findall(r"(?m)^          path: (.+)$", upload)
        self.assertEqual(paths, [
            "app/build/msix/blackholecast-${{ steps.version.outputs.msix }}"
            "-${{ matrix.arch }}.msix"
        ])

    def test_arm64_build_folder_workaround_and_clang_check(self):
        workflow = self.read_workflow()
        self.assertIn(
            'if [ "${{ matrix.arch }}" = arm64 ]; then mkdir -p '
            "build/windows/arm64/arm64; fi", workflow)
        self.assertIn("Microsoft.VisualStudio.Component.VC.Llvm.ClangToolset", workflow)

STORE = os.path.join(os.path.dirname(WORKFLOW), "..", "..", "store")

# Path pattern under store/ -> most characters allowed (len of the stripped
# file). Limits: store/README.md, store/microsoft-store/README.md and each
# store's console.
STORE_LIMITS = {
    "google-play/*/short_description.txt": 80,
    "google-play/*/full_description.txt": 4000,
    "google-play/*/release_notes.txt": 500,
    "app-store/*/name.txt": 30,
    "app-store/*/subtitle.txt": 30,
    "app-store/*/promotional_text.txt": 170,
    "app-store/*/keywords.txt": 100,
    "app-store/*/description.txt": 4000,
    "app-store/*/description_mac.txt": 4000,
    "app-store/*/whats_new.txt": 4000,
    "microsoft-store/*/description.txt": 4000,
    "microsoft-store/*/short_description.txt": 270,
    "microsoft-store/*/whats_new.txt": 1500,
}


class StoreTextLimitTests(unittest.TestCase):
    """Store texts stay within each console's limit, so a later edit cannot
    overflow a field."""

    def test_every_store_text_fits_its_limit(self):
        for pattern, limit in STORE_LIMITS.items():
            files = sorted(glob.glob(os.path.join(STORE, pattern)))
            # en-US, es-ES and ca: a renamed or missing file is a failure.
            self.assertEqual(len(files), 3, pattern)
            for path in files:
                with self.subTest(path=os.path.relpath(path, STORE)):
                    with open(path, encoding="utf-8") as text:
                        self.assertLessEqual(len(text.read().strip()), limit)

    def test_microsoft_features_and_keywords_fit(self):
        for lang in ("en-US", "es-ES", "ca"):
            base = os.path.join(STORE, "microsoft-store", lang)
            for name, lines, width in (("features.txt", 20, 200), ("keywords.txt", 7, 40)):
                with self.subTest(lang=lang, name=name):
                    with open(os.path.join(base, name), encoding="utf-8") as text:
                        rows = text.read().strip().split("\n")
                    self.assertLessEqual(len(rows), lines)
                    for row in rows:
                        self.assertLessEqual(len(row), width, row)


if __name__ == "__main__":
    unittest.main()
