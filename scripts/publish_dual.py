"""Publish one audited bundle to two independent update sources.

Local integrity failures stop both. A host failure leaves a partial receipt,
allows the other host to finish and returns a nonzero exit for the operator.
"""
import argparse
import json
from pathlib import Path
import subprocess

from gitee_api import GiteeAPI, credential
from gitee_release import GiteeRelease
from gitee_feeds import publish_feeds
from public_repository import PUBLIC_REPO, check_origin, check_repositories
from publish_macos import activate_manifest, digest, publish
from release_bundle import validate_bundle
from push_sources import git, push


def publish_dual(bundle, activate=False):
    bundle = Path(bundle).resolve()
    manifest, files = validate_bundle(bundle, PUBLIC_REPO)
    original = {path: digest(path) for path in files}
    if git("status", "--porcelain"):
        raise ValueError("Commit reviewed source before dual publication")
    check_origin(PUBLIC_REPO)
    commit = json.loads((bundle / "release-manifest.json").read_text())["sourceCommit"]
    tag = "v" + manifest["version"]
    git("merge-base", "--is-ancestor", commit, "refs/heads/main")
    if git("tag", "--list", tag):
        if git("rev-parse", tag + "^{commit}") != commit:
            raise ValueError("Local tag differs from bundle source")
    else:
        git("tag", tag, commit)
    receipt = bundle.parent / (bundle.name + "-publication.json")
    state = {"version": manifest["version"], "build": manifest["build"], "sourceCommit": commit,
             "sourceSynced": False, "githubSourceSynced": False, "giteeSourceSynced": False,
             "githubPublished": False, "giteeVerified": False, "giteeFormal": False,
             "giteeActivated": False, "githubActivated": False, "failures": {}}

    def save(**changes):
        state.update(changes)
        state["sourceSynced"] = state["githubSourceSynced"] and state["giteeSourceSynced"]
        temporary = receipt.with_suffix(".tmp")
        temporary.write_text(json.dumps(state, indent=2) + "\n")
        temporary.replace(receipt)

    save()
    for host in ("GitHub", "Gitee"):
        phase = "preflight"
        try:
            if host == "GitHub":
                subprocess.run(["gh", "auth", "status", "--hostname", "github.com"], check=True,
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=60)
                check_repositories(PUBLIC_REPO)
            else:
                gitee = GiteeAPI(credential())
                gitee.preflight()

            phase = "source"
            push(tag, host=host)
            save(**{host.lower() + "SourceSynced": True})
            # A source push can take minutes. Refuse changed inputs even after a peer failed.
            phase = "bundle"
            if any(path.is_symlink() or digest(path) != value for path, value in original.items()):
                raise ValueError("Shared release files changed during publication")
            phase = "release"
            if host == "GitHub":
                publish(bundle, PUBLIC_REPO, False)
                save(githubPublished=True)
                if activate:
                    phase = "latest"
                    activate_manifest(bundle, PUBLIC_REPO, tag)
                    save(githubActivated=True)
            else:
                mirror = GiteeRelease(gitee, bundle, manifest, files)
                mirror.stage()
                save(giteeVerified=True)
                if activate:
                    phase = "feed preflight"
                    publish_feeds(bundle, manifest, dry_run=True)
                    phase = "formal release"
                    mirror.activate()
                    save(giteeFormal=True)
                    phase = "feed push/readback"
                    publish_feeds(bundle, manifest)
                    save(giteeActivated=True)
            print(host + (" update source verified." if activate else " assets verified."), flush=True)
        except Exception as error:
            # URLs and API errors may contain credentials. Persist only bounded diagnostic fields.
            state["failures"][host] = {"phase": phase, "type": type(error).__name__}
            save()
            detail = str(error) if type(error) is ValueError else type(error).__name__
            print(f"{host} failed during {phase}: {detail}", flush=True)

    print("Publication receipt: " + str(receipt))
    print(json.dumps(state), flush=True)
    if state["failures"]:
        raise ValueError("Incomplete publication: " + ", ".join(state["failures"]) +
                         ". Retry with the same bundle.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--repo", default=PUBLIC_REPO, choices=[PUBLIC_REPO])
    parser.add_argument("--activate-manifest", action="store_true")
    args = parser.parse_args()
    try:
        publish_dual(args.bundle, args.activate_manifest)
    except (ValueError, OSError, subprocess.SubprocessError) as error:
        parser.exit(1, "Dual publication stopped: {}\n".format(error))
