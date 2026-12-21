# SeaPowerTestRig

Part of the Sea Power mods workspace. **The meta folder is `E:\Project\Mods\Sea Power`**: its rules always apply to this
repo, in every session, also in worktrees and clones outside that folder. They are imported here, so every session sees them:

@E:/Project/Mods/Sea Power/CLAUDE.md
@E:/Project/Mods/CLAUDE.md

Rules for this one repo only go below; rules for all Sea Power mods go into the meta folder, never here.

## Running rig commands

Preview first when available. Check the VM name and ID, paths, network, power changes, and deletion list against the authorized task. Stop if the target changes or an input is missing. Pass `-NonInteractive` **after the script path** for authorized automation. It never grants additional permission. Omit `-Yes` to preview clean-copy operations. Execution now needs `-Yes -NonInteractive` for automation, plus the exact previewed `-VMId` for removal. Never answer prompts by piping input or weaken validation to make a run succeed. See [agent testing](docs/agent-testing.md) and [offline tests](docs/testing.md).
