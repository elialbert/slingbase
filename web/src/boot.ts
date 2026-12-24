// Which page the address asks for. The bare page is the game: cycler (docs/toy-cycler-skimming.md). The old
// arcade and its route experiments (main.ts) are at `?x=arcade`, `?x=draft|sortie|…` and any `?p=` link.

import './style.css';

const canvas = document.getElementById('c') as HTMLCanvasElement;
const q = new URLSearchParams(location.search), x = q.get('x');

if ((x === null || x === 'cycler') && !q.has('p')) {
  // As in main.ts: a phone that was away must not have its game reloaded under it by the dev server.
  if (import.meta.hot) import.meta.hot.on('vite:ws:disconnect', () => new Promise<never>(() => {}));
  const { ToyShell } = await import('./app/toyshell');
  canvas.setAttribute('role', 'img');
  canvas.setAttribute('aria-label', 'Probes looping round a star. Pull back from the blue planet to fling one; tap a probe to steer it. Tap the blue planet to choose a seed to fling; hold the button at the bottom to unfold it into a station.');
  const shell = new ToyShell(canvas);
  const toy = new (await import('./app/cyclertoy')).CyclerToy(shell);
  Object.assign(window, { toy, shell });
} else await import('./main');
