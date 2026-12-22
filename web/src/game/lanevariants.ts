// Lane alternatives and launch loads (docs/web-gameplay-build-plan.md, stage 5):
// which taught trips are kept when none is better on both fuel and time, and
// how much ore fits beside a loop's fuel. Pure; rules.ts applies them.

/** Two measurements closer than this are equal: rounding in the last digits, not a balance rule. */
export const METRIC_EPS = 1e-6;

/** What a lane is judged on: total Δv with the landing, and flight time in steps. Lower is better. */
export interface Metrics { id: number; dv: number; flight: number }

/** `a` is no worse than `b` on both. */
export const noWorse = (a: Metrics, b: Metrics): boolean => a.dv <= b.dv + METRIC_EPS && a.flight <= b.flight + METRIC_EPS;

/**
 * The lanes to keep of `have` (one from→to group) once `cand` is learned, by id. An equal or
 * better older lane keeps its place and `cand` is dropped; lanes `cand` beats go. More than `max`
 * left: the cheapest, the fastest, then the oldest stay. A bound on how many, not a claim they
 * are the best three.
 */
export function mergeLanes(have: readonly Metrics[], cand: Metrics, max: number): number[] {
  if (have.some((h) => noWorse(h, cand))) return have.map((h) => h.id);
  let keep = [...have.filter((h) => !noWorse(cand, h)), cand].sort((a, b) => a.id - b.id);
  if (keep.length > max) {
    const least = (f: (m: Metrics) => number) => keep.reduce((b, m) => (f(m) < f(b) ? m : b));
    const ids = new Set<number>();
    for (const m of [least((x) => x.dv), least((x) => x.flight), ...keep]) if (ids.size < max) ids.add(m.id);
    keep = keep.filter((m) => ids.has(m.id));
  }
  return keep.map((m) => m.id);
}

export interface LoadRules { bayUnits: number; fuelSpace: number; cargoCap: number }

/** Ore that fits beside `fuel` Δv in the launch bay. */
export function payloadFor(r: LoadRules, fuel: number): number {
  return Math.min(r.cargoCap, Math.floor(Math.max(0, r.bayUnits - r.fuelSpace * fuel) + 1e-9));
}
