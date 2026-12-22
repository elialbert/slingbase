// Sortie bookkeeping (Rules.sortie): a sortie runs from leaving home to coming
// back, on one tank. It only records what happened (fuel, time, stops, worth
// banked) for the page and the console; it changes no physics and no cargo.

/** `fuel`: left in the tank once landed. */
export interface SortieStop { body: number; step: number; ore: number; fuel: number }

export interface Sortie {
  n: number;
  home: number;
  start: number;
  /** Fuel in the tank when it left. */
  fuel0: number;
  stops: SortieStop[];
}

export interface SortieRecord extends Sortie {
  end: number;
  result: 'home' | 'crash';
  /** Δv spent from departure to the end, landings included. */
  fuel: number;
  ore: number;
  worth: number;
}

/** Finished sorties kept (the newest). */
const KEEP = 50;

export interface SortieState {
  current: Sortie | null;
  done: SortieRecord[];
  count: number;
}

export const newSorties = (): SortieState => ({ current: null, done: [], count: 0 });

const cloneSortie = <T extends Sortie>(s: T): T => ({ ...s, stops: s.stops.map((x) => ({ ...x })) });

export function cloneSorties(s: SortieState): SortieState {
  return { current: s.current ? cloneSortie(s.current) : null, done: s.done.map(cloneSortie), count: s.count };
}

export function beginSortie(s: SortieState, home: number, step: number, fuel: number) {
  s.current = { n: ++s.count, home, start: step, fuel0: fuel, stops: [] };
}

export function endSortie(s: SortieState, step: number, result: SortieRecord['result'], fuelLeft: number, ore: number, worth: number) {
  const c = s.current;
  if (!c) return;
  s.done.push({ ...c, end: step, result, fuel: c.fuel0 - fuelLeft, ore, worth });
  if (s.done.length > KEEP) s.done.shift();
  s.current = null;
}
