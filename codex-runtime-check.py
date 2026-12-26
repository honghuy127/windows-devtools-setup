"""Inspect the per-user Codex-managed Computer Use launch configuration.

This is a file-level diagnostic. It does not start MCP servers, read credentials,
or modify Codex's generated configuration.
"""

import json
import re
import shutil
import sys
import tomllib
from pathlib import Path


def load_config(home: Path) -> dict:
    path = home / "config.toml"
    if not path.is_file():
        return {}
    with path.open("rb") as file:
        return tomllib.load(file)


def latest_cua_manifest(home: Path) -> Path | None:
    directory = home / "plugins" / "cache" / "openai-bundled" / "unified-computer-use"
    if not directory.is_dir():
        return None
    versions = [
        path for path in directory.iterdir()
        if re.fullmatch(r"\d+(?:\.\d+)+", path.name)
        and (path / ".mcp.json").is_file()
    ]
    if not versions:
        return None
    newest = max(versions, key=lambda path: tuple(map(int, path.name.split("."))))
    return newest / ".mcp.json"


def inspect_server(server: dict, package_dir: Path) -> dict:
    if not server:
        return {"state": "not_configured"}
    if server.get("enabled") is False:
        return {"state": "disabled"}

    command = server.get("command", "")
    if not isinstance(command, str) or not command:
        return {"state": "not_configured"}

    result = {"state": "ready", "command": command, "missing": [], "old_package": []}

    def check_path(label: str, value: str) -> None:
        path = Path(value)
        if not path.is_absolute():
            return
        try:
            if not path.is_file():
                result["missing"].append(label)
        except OSError:
            result["missing"].append(label)

        # An extracted runtime under LocalAppData is also a valid Codex-managed layout.
        # Flag versioned WindowsApps references only when they point at another MSIX.
        for parent in path.parents:
            if parent.name.lower().startswith("openai.codex_") and parent.parent.name.lower() == "windowsapps":
                if str(parent).casefold() != str(package_dir).casefold():
                    result["old_package"].append(label)
                break

    command_path = Path(command)
    if command_path.is_absolute():
        check_path("command", command)
    elif not shutil.which(command):
        result["state"] = "unverified"

    env = server.get("env", {})
    for key in ("NODE_REPL_NODE_PATH", "CODEX_CLI_PATH", "CUA_REPL_NODE_REPL_PATH"):
        value = env.get(key)
        if isinstance(value, str):
            check_path(key, value)
    for argument in server.get("args", []):
        if isinstance(argument, str) and Path(argument).suffix.lower() in {".exe", ".js", ".mjs", ".cjs"}:
            check_path("launcher argument", argument)

    if result["missing"] or result["old_package"]:
        result["state"] = "stale"
    return result


def inspect_runtime(home: Path, package_dir: Path) -> dict:
    try:
        config = load_config(home)
    except (OSError, tomllib.TOMLDecodeError):
        return {"state": "unreadable_config"}

    node = inspect_server(config.get("mcp_servers", {}).get("node_repl", {}), package_dir)
    plugin = config.get("plugins", {}).get("unified-computer-use@openai-bundled", {})
    if plugin.get("enabled") is False:
        cua = {"state": "disabled"}
    else:
        manifest = latest_cua_manifest(home)
        if manifest is None:
            cua = {"state": "not_configured"}
        else:
            try:
                data = json.loads(manifest.read_text(encoding="utf-8-sig"))
                servers = data.get("mcpServers", data.get("mcp_servers", data))
                cua = inspect_server(servers.get("cua_repl", {}), package_dir)
                cua["plugin_version"] = manifest.parent.name
            except (OSError, ValueError):
                cua = {"state": "unreadable_config", "plugin_version": manifest.parent.name}

    states = {node["state"], cua["state"]}
    state = "stale" if "stale" in states else "ready" if states == {"ready"} else "attention"
    return {"state": state, "node_repl": node, "cua_repl": cua}


if __name__ == "__main__":
    print(json.dumps(inspect_runtime(Path(sys.argv[1]), Path(sys.argv[2])), ensure_ascii=True))
