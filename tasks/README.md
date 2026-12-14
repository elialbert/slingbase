# tasks/

Tickets for this repo. The factory coordinator (`~/factory/factory.sh` on the
desktop) moves each ticket through these folders; the folder is the status.

| Folder | Meaning |
|---|---|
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
