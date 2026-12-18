
import { defaultConfig } from '/home/eli/Projects/slingbase/web/src/sim/config';
import { elements } from '/home/eli/Projects/slingbase/web/src/sim/kepler';
import { defaultRules } from '/home/eli/Projects/slingbase/web/src/game/rules';
import { defaultParams, system2 } from '/home/eli/Projects/slingbase/web/src/game/scenarios';
{
  const vm = Number(process.env.VM ?? 600);
  const b = system2(defaultConfig(), defaultParams(), defaultRules(), 'sandbox', '');
  const w = b.world.reduced([]);
  void vm;
  const el = (id: number) => { const p = w.body(id)!; return elements(100000, p.x, p.y, p.vx, p.vy); };
  let minD = Infinity;
  for (let t = 0; t <= 20000; t += 500) {
    const P = w.body(8)!, V = w.body(7)!;
    const e8 = el(8), e7 = el(7);
    console.log(t, 'pell a', e8.a.toFixed(1), 'e', e8.e.toFixed(3), 'ves a', e7.a.toFixed(1), 'e', e7.e.toFixed(3), 'atlas a', el(5).a.toFixed(1), 'minD', minD.toFixed(1));
    for (let k = 0; k < 500 * 2; k++) { w.advance(60); const P2 = w.body(8)!, V2 = w.body(7)!; minD = Math.min(minD, Math.hypot(P2.x - V2.x, P2.y - V2.y)); }
    void P; void V;
  }
}
