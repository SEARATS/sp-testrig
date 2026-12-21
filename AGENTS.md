# SeaPowerTestRig

When preparing a release PR, drafting release notes, or publishing a version, follow the [release procedure](docs/release-process.md).

## Running rig commands

Preview first when available. Check the VM name and ID, paths, network, power changes, and deletion list against the authorized task. Stop if the target changes or an input is missing. Pass `-NonInteractive` **after the script path** for authorized automation. It never grants additional permission. Omit `-Yes` to preview clean-copy operations. Execution now needs `-Yes -NonInteractive` for automation, plus the exact previewed `-VMId` for removal. Never answer prompts by piping input or weaken validation to make a run succeed. See [agent testing](docs/agent-testing.md) and [offline tests](docs/testing.md).
