"""Create a GitHub dependency snapshot from the complete, locked agent environment."""

import datetime
import json
import os
import subprocess
import tomllib


def main() -> None:
    sbom = json.loads(
        subprocess.check_output(
            [
                "uv", "export", "--locked", "--project", "agent-env",
                "--format", "cyclonedx1.5", "--all-extras", "--all-groups",
            ],
            text=True,
            encoding="utf-8",
        )
    )
    root = sbom["metadata"]["component"]["bom-ref"]
    edges = {item["ref"]: item.get("dependsOn", []) for item in sbom["dependencies"]}
    direct = set(edges[root])
    resolved = {}
    for component in sbom["components"]:
        ref = component["bom-ref"]
        resolved[ref] = {
            "package_url": component["purl"],
            "relationship": "direct" if ref in direct else "indirect",
            "scope": "runtime",
            "dependencies": edges.get(ref, []),
        }

    # Refuse incomplete exports rather than replacing GitHub's graph with partial data.
    manifest = "agent-env/uv.lock"
    with open(manifest, "rb") as lockfile:
        locked = tomllib.load(lockfile)["package"]
    expected = {(item["name"], item["version"]) for item in locked if "registry" in item["source"]}
    exported = {(item["name"], item["version"]) for item in sbom["components"]}
    if not expected <= exported:
        raise ValueError("Dependency export omitted packages from uv.lock")
    if not resolved or not direct <= resolved.keys():
        raise ValueError("Dependency export is missing root dependencies")
    for dependency in resolved.values():
        if not set(dependency["dependencies"]) <= resolved.keys():
            raise ValueError("Dependency export contains an unresolved reference")

    snapshot = {
        "version": 0,
        "sha": os.environ["GITHUB_SHA"],
        "ref": os.environ["GITHUB_REF"],
        "job": {"correlator": "agent-env-uv-lock", "id": os.environ["GITHUB_RUN_ID"]},
        "detector": {
            "name": "uv CycloneDX export",
            "version": subprocess.check_output(["uv", "--version"], text=True, encoding="utf-8").split()[1],
            "url": "https://github.com/astral-sh/uv",
        },
        "scanned": datetime.datetime.now(datetime.UTC).isoformat(),
        "manifests": {manifest: {"name": manifest, "file": {"source_location": manifest}, "resolved": resolved}},
    }
    print(json.dumps(snapshot))


if __name__ == "__main__":
    main()
