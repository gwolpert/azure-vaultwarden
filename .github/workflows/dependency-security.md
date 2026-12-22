---
description: Review Vaultwarden and deployment dependencies for secure, compatible updates.
intent: Keep Vaultwarden deployments current while reducing security and upgrade risks.
on:
  schedule:
    - cron: "0 9 * * *"
  workflow_dispatch:
permissions:
  contents: read
  issues: read
  pull-requests: read
engine:
  id: copilot
  agent: dependency-security
network:
  allowed:
    - defaults
    - github
    - containers
    - aka.ms
    - packages.microsoft.com
    - pypi.org
    - files.pythonhosted.org
tools:
  bash: [echo, printf, ls, pwd, cat, head, tail, grep, wc, sort, uniq, date, yq]
  github:
    mode: gh-proxy
    toolsets: [default]
  web-fetch:
safe-outputs:
  create-pull-request:
    title-prefix: "[dependency-security] "
    draft: true
    max: 1
    protected-files:
      policy: fallback-to-issue
      exclude:
        - /README.md
    allowed-files:
      - "bicep/**"
      - "scripts/**"
      - "tests/**"
      - "docs/**"
      - "README.md"
      - "GitVersion.yml"
      - "validate.sh"
  create-issue:
    title-prefix: "[dependency-security] "
    max: 1
---

# Daily dependency security maintenance

Inspect the current default branch and open pull requests before making
changes. Check the latest stable Vaultwarden image and its release notes,
all AVM module versions and changelogs, GitHub Actions releases, and other
declared dependencies and relevant security advisories. Verify the image tag
exists in the registry. Check all intervening release notes, including
breaking changes.

The existing daily Vaultwarden update workflow may already propose an image
update. Do not duplicate an open pull request or issue for the same dependency
and target version. If a matching PR exists, leave it untouched and continue
checking unrelated dependencies.

Make at most one focused, compatible update per run, prioritizing confirmed
security fixes. Run the relevant Bicep build, regression tests, linters and
secret checks before requesting a draft PR. Include upstream evidence, test
results, unverified Azure deployment impact, and rollback considerations in
the PR. If an upgrade cannot be validated or may alter existing resources,
do not propose it as safe; report the evidence and required manual checks.

Do not edit `.github/workflows/` or grant workflow-write permissions. If an
Action needs an update, create an issue with its current and target versions,
upstream release evidence, and compatibility concerns for a maintainer to
update manually. Before creating an issue, search open issues for the same
dependency and target version. Use at most one issue per run.

Use only configured safe outputs for GitHub changes. If no actionable update
is found, or all findings already have open PRs or issues, call `noop` with a
brief reason. If required data or tools are unavailable and the task cannot
be meaningfully completed, call `report_incomplete` and describe the blocker.
