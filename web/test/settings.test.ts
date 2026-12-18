import { describe, expect, it } from 'vitest';
import { decodeSettings, defaultSettings, encodeSettings } from '../src/app/tuning';
import { arcadeSettings } from '../src/app/arcadetuning';

describe('settings in the URL', () => {
  it('arcade defaults encode to nothing, against arcade defaults', () => {
    expect(encodeSettings(arcadeSettings(), arcadeSettings())).toBe('');
    expect(decodeSettings('', arcadeSettings)).toEqual(arcadeSettings());
  });

  it('arcade changes round trip, and only the changes are written', () => {
    const s = arcadeSettings();
    s.tuning.maxDv = 44;
    s.config.captureFactor = 5;
    s.rules.grazeFuel = 0;
    s.arcade!.zoomTimeMax = 4;
    const q = encodeSettings(s, arcadeSettings());
    expect(JSON.parse(decodeURIComponent(q))).toEqual({ t: { maxDv: 44 }, c: { captureFactor: 5 }, r: { grazeFuel: 0 }, a: { zoomTimeMax: 4 } });
    expect(decodeSettings(q, arcadeSettings)).toEqual(s);
  });

  it('main defaults still encode against main defaults, and old main links still decode', () => {
    expect(encodeSettings(defaultSettings())).toBe('');
    const s = defaultSettings();
    s.scenario = 'p-escape';
    s.tuning.horizonSec = 90;
    expect(decodeSettings(encodeSettings(s))).toEqual(s);
    // A link written before the scenario was left out when default.
    const old = encodeURIComponent(JSON.stringify({ s: 'haul', t: { maxDv: 30 } }));
    const d = decodeSettings(old);
    expect(d.scenario).toBe('haul');
    expect(d.tuning.maxDv).toBe(30);
    expect(d.arcade).toBeUndefined();
  });

  it('a bad preset falls back to the base', () => {
    expect(decodeSettings('%7Bnot json', arcadeSettings)).toEqual(arcadeSettings());
  });
});
