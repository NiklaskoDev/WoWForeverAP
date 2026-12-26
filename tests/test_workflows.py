"""Pins workflow permissions and structure: the secret scan keeps working on pull requests, and only the release
publish job can write."""
import yaml
from conftest import REPO_ROOT

SECURITY_WORKFLOW = REPO_ROOT / ".github" / "workflows" / "security.yml"


def _load_security_workflow():
    return yaml.safe_load(SECURITY_WORKFLOW.read_text(encoding="utf-8"))


def test_secrets_job_permissions_are_least_privilege():
    # gitleaks-action lists the PR's commits on pull_request events, which needs pull-requests: read.
    # Job-level permissions replace the workflow-level block, so contents: read is repeated.
    workflow = _load_security_workflow()
    assert workflow["jobs"]["secrets"].get("permissions") == {"contents": "read", "pull-requests": "read"}


def test_security_workflow_default_permissions_stay_read_only_contents():
    workflow = _load_security_workflow()
    assert workflow.get("permissions") == {"contents": "read"}


RELEASE_WORKFLOW = REPO_ROOT / ".github" / "workflows" / "release.yml"
CI_WORKFLOW = REPO_ROOT / ".github" / "workflows" / "ci.yml"
CI_SCRIPT = REPO_ROOT / "scripts" / "ci.sh"
TAG_PATTERNS = ["v[0-9]+.[0-9]+.[0-9]+", "v[0-9]+.[0-9]+.[0-9]+-pr[0-9]+"]


def _load_release_workflow():
    return yaml.safe_load(RELEASE_WORKFLOW.read_text(encoding="utf-8"))


def _step_texts(job):
    return [f"{step.get('run', '')} {step.get('uses', '')}" for step in job.get("steps", [])]


def test_release_triggers_are_version_tags_and_manual_dispatch():
    triggers = _load_release_workflow()[True]  # PyYAML reads the key `on` as boolean True
    assert set(triggers) == {"push", "workflow_dispatch"}
    assert triggers["push"]["tags"] == TAG_PATTERNS
    assert "branches" not in triggers["push"]


def test_dispatch_takes_a_required_version_and_a_mode_that_defaults_to_dry_run():
    inputs = _load_release_workflow()[True]["workflow_dispatch"]["inputs"]
    assert set(inputs) == {"version", "mode"}
    assert inputs["version"]["type"] == "string"
    assert inputs["version"]["required"] is True
    assert inputs["mode"]["type"] == "choice"
    assert inputs["mode"]["options"] == ["dry-run", "release"]
    assert inputs["mode"]["default"] == "dry-run"


CONCURRENCY_GROUP = "release-${{ inputs.version && format('v{0}', inputs.version) || github.ref_name }}"


def test_concurrency_queues_runs_of_the_same_version():
    concurrency = _load_release_workflow()["concurrency"]
    assert concurrency["group"] == CONCURRENCY_GROUP
    assert concurrency["cancel-in-progress"] is False


def _concurrency_group(version_input, ref_name):
    # Python equivalent of CONCURRENCY_GROUP: a dispatch carries the bare version, a tag push the `v`-prefixed ref.
    return f"release-{'v' + version_input if version_input else ref_name}"


def test_dispatch_and_tag_push_of_the_same_version_share_a_concurrency_group():
    dispatch = _concurrency_group("1.2.3", "main")
    tag_push = _concurrency_group("", "v1.2.3")
    assert dispatch == tag_push == "release-v1.2.3"
    assert _concurrency_group("1.2.4", "main") != tag_push


def test_release_permissions_are_read_only_except_publish():
    workflow = _load_release_workflow()
    assert workflow["permissions"] == {"contents": "read"}
    assert workflow["jobs"]["build"]["permissions"] == {"contents": "read"}
    assert workflow["jobs"]["publish"]["permissions"] == {"contents": "write"}


def test_release_job_chain_is_test_build_publish():
    jobs = _load_release_workflow()["jobs"]
    assert set(jobs) == {"test", "build", "publish"}
    assert jobs["test"]["uses"] == "./.github/workflows/ci.yml"
    assert jobs["build"]["needs"] == "test"
    assert jobs["publish"]["needs"] == "build"


def test_publish_runs_for_pushed_tags_and_release_dispatches_on_main_and_runs_no_repository_code():
    publish = _load_release_workflow()["jobs"]["publish"]
    condition = " ".join(publish["if"].split())
    assert "github.event_name == 'push' && startsWith(github.ref, 'refs/tags/v')" in condition
    for expected in ("github.event_name == 'workflow_dispatch'", "inputs.mode == 'release'",
                     "github.ref == 'refs/heads/main'"):
        assert expected in condition
    assert not any("actions/checkout" in text for text in _step_texts(publish))
    assert not any("python" in step.get("run", "") for step in publish["steps"])


def test_release_builds_with_the_same_command_as_ci():
    build_steps = _load_release_workflow()["jobs"]["build"]["steps"]
    build_commands = [step for step in build_steps if step.get("run", "").strip() == "python tools/build.py"]
    assert len(build_commands) == 1
    assert "python tools/build.py" in CI_SCRIPT.read_text(encoding="utf-8")


def test_build_steps_run_in_order():
    names = [step.get("name") for step in _load_release_workflow()["jobs"]["build"]["steps"]]
    ordered = ["Check tag against VERSION", "Check release target", "Build", "Verify artifacts", "Release notes",
               "Upload release files"]
    assert all(name in names for name in ordered)
    assert [names.index(name) for name in ordered] == sorted(names.index(name) for name in ordered)


def _build_step(name):
    return next(step for step in _load_release_workflow()["jobs"]["build"]["steps"] if step.get("name") == name)


def test_release_target_check_runs_only_for_release_dispatches_and_requires_main_and_a_new_tag():
    step = _build_step("Check release target")
    assert "github.event_name == 'workflow_dispatch'" in step["if"]
    assert "inputs.mode == 'release'" in step["if"]
    assert "refs/heads/main" in step["run"]
    assert "git ls-remote" in step["run"]
    assert step["env"]["TAG"] == "${{ steps.tag.outputs.tag }}"


def test_tag_step_validates_the_dispatch_version_before_it_becomes_an_output():
    step = _build_step("Check tag against VERSION")
    assert step["env"]["INPUT_VERSION"] == "${{ inputs.version }}"
    run = step["run"]
    assert run.index("release_check.py tag") < run.index('echo "tag=$TAG"')


def test_build_outputs_the_tag_and_the_built_commit():
    outputs = _load_release_workflow()["jobs"]["build"]["outputs"]
    assert outputs["sha"] == "${{ github.sha }}"
    assert outputs["tag"] == "${{ steps.tag.outputs.tag }}"


def test_no_run_block_interpolates_an_expression():
    # Values reach the shell through env: only, so user input (the dispatch version) cannot inject commands.
    for name, job in _load_release_workflow()["jobs"].items():
        for step in job.get("steps", []):
            assert "${{" not in step.get("run", ""), f"{name}: step '{step.get('name')}'"


def test_publish_attaches_the_built_files_to_a_verified_or_newly_created_tag():
    run = "\n".join(step.get("run", "") for step in _load_release_workflow()["jobs"]["publish"]["steps"])
    for expected in ("gh release create", "--verify-tag", '--target "$SHA"', "gh api", "HTTP 404", "already exists",
                     "release/wow_forever.apworld", "release/WoWForeverAP-$VERSION.zip",
                     "release/WoWForeverAP_Recorder-$VERSION.zip", "release/SHA256SUMS"):
        assert expected in run


def test_publish_takes_the_tag_and_commit_from_the_build_job():
    env = next(step for step in _load_release_workflow()["jobs"]["publish"]["steps"]
               if step.get("name") == "Create GitHub release")["env"]
    assert env["TAG"] == "${{ needs.build.outputs.tag }}"
    assert env["SHA"] == "${{ needs.build.outputs.sha }}"
    assert env["EVENT"] == "${{ github.event_name }}"


def test_release_has_no_docker_step():
    for job in _load_release_workflow()["jobs"].values():
        assert not any("docker" in text.lower() for text in _step_texts(job))


def test_ci_stays_callable_from_the_release_workflow():
    assert "workflow_call" in yaml.safe_load(CI_WORKFLOW.read_text(encoding="utf-8"))[True]
