# The Windows builds of the tools NixOS runs, at the versions flake.lock pins.
# update-lock.sh turns this into lock.json, which adds the hashes.
{ agents, pkgs }:
let
  github =
    repo: tag: asset:
    "https://github.com/${repo}/releases/download/${tag}/${asset}";
  tool = package: url: {
    inherit (package) version;
    inherit url;
  };
  # Fails on a changed URL layout, which would otherwise pin the Linux build.
  windowsUrl =
    package: linux: windows:
    let
      url = builtins.replaceStrings [ linux ] [ windows ] package.src.url;
    in
    if url == package.src.url then throw "no ${linux} in ${url}" else url;
in
{
  claude = tool agents.claude-code (
    windowsUrl agents.claude-code "/linux-x64/claude" "/win32-x64/claude.exe"
  );
  agy = tool agents.antigravity-cli (
    windowsUrl agents.antigravity-cli "/linux-x64/cli_linux_x64.tar.gz"
      "/windows-x64/cli_windows_x64.exe"
  );
  codex = tool agents.codex (
    github "openai/codex" "rust-v${agents.codex.version}" "codex-package-x86_64-pc-windows-msvc.tar.gz"
  );
  uv = tool pkgs.uv (github "astral-sh/uv" pkgs.uv.version "uv-x86_64-pc-windows-msvc.zip");
  gh = tool pkgs.gh (
    github "cli/cli" "v${pkgs.gh.version}" "gh_${pkgs.gh.version}_windows_amd64.zip"
  );
  git = tool pkgs.git (
    github "git-for-windows/git" "v${pkgs.git.version}.windows.1"
      "Git-${pkgs.git.version}-64-bit.tar.bz2"
  );
  # A Python package: update-lock.sh locks its dependencies in vibe-requirements.txt.
  vibe = { inherit (agents.mistral-vibe) version; };
}
