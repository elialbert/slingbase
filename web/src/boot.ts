// Which page the address asks for: `?x=cycler` and `?x=breathe` are toys with a page of their own; everything
// else is the arcade and its route experiments (main.ts).

import './style.css';

const canvas = document.getElementById('c') as HTMLCanvasElement;
const x = new URLSearchParams(location.search).get('x');

if (x === 'cycler' || x === 'breathe') {
  // As in main.ts: a phone that was away must not have its game reloaded under it by the dev server.
  if (import.meta.hot) import.meta.hot.on('vite:ws:disconnect', () => new Promise<never>(() => {}));
  const { ToyShell } = await import('./app/toyshell');
  canvas.setAttribute('role', 'img');
  canvas.setAttribute('aria-label', x === 'cycler' ? 'Probes looping round a star. Pull back from the blue planet to fling one.' : 'A ship orbiting a star. Drag anywhere to thrust.');
  const shell = new ToyShell(canvas);
  const toy = x === 'cycler' ? new (await import('./app/cyclertoy')).CyclerToy(shell) : new (await import('./app/breathetoy')).BreatheToy(shell);
  Object.assign(window, { toy, shell });
} else await import('./main');
