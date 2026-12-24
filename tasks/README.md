# tasks/

Tickets for this repo. The factory coordinator (`~/factory/factory.sh` on the
desktop) moves each ticket through these folders; the folder is the status.

| Folder | Meaning |
|---|---|
| `backlog/` | Written, not yet scheduled. `id: TBD`; `task-new slingbase <id> --backlog` moves one to `ready/` and fills the id. |
| `ready/` | Scheduled; waiting for a worker. |
| `doing/` | Claimed. `owner` and `branch` are filled in on the task branch. |
| `done/` | Finished. Moved here by the task's own PR, so it lands with the merge. |

Each ticket is `<id>-<slug>.md` with frontmatter `id`, `title`, `owner`,
`depends-on`, `model`, `branch`.

Flow: `task-new slingbase <id> <slug> <file>` (new ticket on branch
`tasks/<id>`) → `claim-mac slingbase <id> <owner>` (worktree
`~/factory-wt/slingbase-<id>` on the Mac mini; workers run there only) →
worker implements, writes `.task-report.md`, pushes → `pr-mac slingbase <id> …`
(moves the ticket to `done/`, opens the GitHub PR) → CI (`ci`) + cross-vendor
review → `approve-pr` → `wait-pr` → `cleanup-mac slingbase <id> <branch>`.

## Backlog: the cycler port

In order (each depends on the one before, except sound, which needs only the scene). All of them
start from [docs/cycler-ios-port.md](../docs/cycler-ios-port.md).

| Ticket | What |
|---|---|
| 0017 cycler-engine | SlingCore: bodies on rails, ships that come and go |
| 0018 cycler-rules | the game's rules in pure Swift, checked against `fixtures/cycler/golden.json` |
| 0019 cycler-scene | the app opens into cycler: the picture, launching, watching |
| 0020 cycler-hand | picking and nudging probes, the probe's pill |
| 0021 cycler-building | seeds, relay stations, the sling gate, Tide's flow |
| 0022 cycler-sound | sound and haptics (after 0019) |
