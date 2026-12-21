#!/usr/bin/env python3
"""Fail when the MCP server lists of the agent clients drift apart.

Compares the servers declared for Vibe (home/vibe/config.toml), Codex
(home/codex/config.toml), agy (antigravityMcpBase in home/miguel.nix) and Claude
Code (programs.claude-code.mcpServers in home/common.nix). Claude-only
servers (home/miguel.nix) are deliberately out of scope. Runs as a flake check
(checks.*.mcp-servers); standalone usage:

    python3 scripts/check-mcp-servers.py [repo-root]   # default: the checkout holding scripts/
"""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def vibe_servers(root: Path) -> set[str]:
    text = (root / "home/vibe/config.toml").read_text()
    blocks = text.split("[[mcp_servers]]")[1:]
    return {
        match.group(1)
        for block in blocks
        if (match := re.search(r'^name = "([^"]+)"', block, re.M))
    }


def codex_servers(root: Path) -> set[str]:
    text = (root / "home/codex/config.toml").read_text()
    return set(re.findall(r"^\[mcp_servers\.([^\]]+)\]", text, re.M))


def agy_servers(root: Path) -> set[str]:
    text = (root / "home/miguel.nix").read_text()
    block = re.search(
        r"antigravityMcpBase = .*?^    mcpServers = \{\n(.*?)^    \};",
        text,
        re.S | re.M,
    )
    return set(re.findall(r"^      (\w+) = \{", block.group(1), re.M))


def claude_servers(root: Path) -> set[str]:
    # Regex-parsed rather than evaluated: building the flake to ask Nix would be
    # too heavy for a check, and a parse that stops matching fails loudly below.
    text = (root / "home/common.nix").read_text()
    block = re.search(r"^    mcpServers = \{\n(.*?)^    \};", text, re.S | re.M)
    return set(re.findall(r"^      (\w+) = \{", block.group(1), re.M))


def main() -> int:
    root = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else ROOT
    clients = {
        "vibe": vibe_servers(root),
        "codex": codex_servers(root),
        "agy": agy_servers(root),
        "claude": claude_servers(root),
    }
    union = set().union(*clients.values())
    shared = set.intersection(*clients.values())
    if union == shared:
        print(f"OK: {', '.join(sorted(shared))} declared in all {len(clients)} clients")
        return 0
    print("MCP server drift:", file=sys.stderr)
    for name, servers in sorted(clients.items()):
        if missing := sorted(union - servers):
            print(f"  {name} lacks: {', '.join(missing)}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
