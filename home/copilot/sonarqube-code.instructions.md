---
name: "SonarQube Instructions"
description: "Checks code changes before pushing with SonarQube for IDE, the sonar CLI secrets scan, and server-side issue lookup using MCP with a CLI fallback. Use when changing code, reviewing SonarQube findings, or checking issues and quality gates."
---

# SonarQube instructions

Run the SonarQube checks before pushing code changes so findings can be addressed before CI runs. CI's SonarQube analysis and Quality Gate remain authoritative.

The local secret scan is `sonar analyze secrets`. `sonarqube_analyzeFile` is provided by SonarQube for IDE, not the CLI. `sonar-scanner` is the project scanner and requires project configuration; it is not a substitute for IDE findings. For server-side issue lookups, try the read-only SonarQube MCP first; the managed local server uses the CLI's Keychain login and Podman-backed stdio transport. If the MCP is unavailable, fails to start, or returns an organization-policy error, use the SonarQube CLI fallback below instead of retrying MCP.

1. For each changed source file, call `sonarqube_analyzeFile` (SonarQube for IDE), then read its findings with `problems` for that file. Findings arrive asynchronously; if only compiler errors are listed, check again. If the tool is unavailable outside VS Code, skip this step and say so.
2. Run `sonar analyze secrets <changed-files>` before committing. Do not assume the global pre-push hook covers repositories with a local `core.hooksPath` (such as Husky).
3. Before pushing, use `search_sonar_issues_in_projects` to check the latest server-side issues for touched files when MCP is available. When reviewing an existing pull request, also use `get_project_quality_gate_status` with its SonarQube PR key from `list_pull_requests`. Resolve project keys with `sonar list projects -q <repo-name>` and verify the exact match; never guess them.
   If no exact project is available for the repository (for example, it is not onboarded to the corporate SonarQube instance), skip the server-side lookup and report it as not applicable, not as a clean result. Do not guess a key or query an unrelated project. If the repository should be onboarded or access is unexpectedly missing, report the lookup as blocked instead.
4. If MCP is unavailable or policy-denied, use the CLI to check the touched files, one file per invocation:

   ```sh
   sonar list issues -p <project-key> --file '<project-relative-path>' [--branch <branch> | --pull-request <id>]
   ```

   Use `--branch` only when that branch has been analyzed by SonarQube; use `--pull-request` when reviewing an analyzed PR. The CLI requires `-p <project-key>` even if MCP has a default project. Resolve a missing key with `sonar list projects -q <repo-name>` and confirm the exact match. Do not treat an unavailable or failed CLI query as a clean result.

   When reviewing an existing pull request, use the CLI to check its gate if the MCP gate lookup is unavailable:

   ```sh
   sonar quality-gate status -p <project-key> --pull-request <sonar-pr-key> --format json
   ```

   Use the SonarQube PR key, not the Azure DevOps or GitHub PR number.

   CLI issue results describe the latest SonarQube analysis, not unpushed edits. Use the SonarQube for IDE check above for the working-tree changes, and report this limitation when relevant; the CI analysis and Quality Gate remain authoritative.
5. If checks find issues attributable to the changes, fix them and repeat before pushing, or report remaining findings and any blocked checks clearly. Distinguish existing server-side findings from findings in the current changes.
6. Never push with `--no-verify`. Do not exclude files, add allowlist entries, change issue status, or run `sonar remediate` without user approval.
