# slingbase

An iOS orbital-mechanics toy that will grow into a strategy game: fling
spacecraft around a small, deterministic solar system, preview their paths,
rewind, and watch gravity do the rest.

- Product brief: [docs/vision.md](docs/vision.md)
- Web gameplay implementation handoff: [docs/web-gameplay-build-plan.md](docs/web-gameplay-build-plan.md)
- Working agreement for agents: [AGENTS.md](AGENTS.md)
- Tickets: [tasks/](tasks/)

Swift / SwiftUI + SpriteKit, with the simulation in a standalone Swift
package (`SlingCore`). Build with `xcodegen generate`, then `scripts/ci.sh`.
