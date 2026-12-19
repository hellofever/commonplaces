import { isTypeHue, TYPE_PALETTE } from "./colorTokens";
import type { Tag } from "./tags";

// Pin-name labels use the place's Type colour, darkened until it reaches WCAG AA
// (4.5:1) against the map's light land colour, same rule as the iOS app.
const MAP_LAND = "#f5f5f5";
const FALLBACK = "#5c6355";

function rgb(hex: string): [number, number, number] {
  const n = parseInt(hex.slice(1), 16);
  return [(n >> 16) & 255, (n >> 8) & 255, n & 255];
}

function luminance([r, g, b]: [number, number, number]) {
  const lin = (c: number) => {
    const s = c / 255;
    return s <= 0.03928 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4;
  };
  return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b);
}

export function contrast(a: string, b: string) {
  const la = luminance(rgb(a));
  const lb = luminance(rgb(b));
  return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05);
}

function toHex([r, g, b]: [number, number, number]) {
  return `#${[r, g, b].map((c) => Math.round(c).toString(16).padStart(2, "0")).join("")}`;
}

const cache = new Map<string, string>();

/** An AA-contrast text colour for a Type's map label. */
export function labelColor(tag: Tag | null | undefined): string {
  const base = isTypeHue(tag?.color) ? TYPE_PALETTE[tag.color][500] : FALLBACK;
  const hit = cache.get(base);
  if (hit) return hit;
  let c = rgb(base);
  let out = base;
  for (let i = 0; i < 20 && contrast(out, MAP_LAND) < 4.5; i++) {
    c = [c[0] * 0.92, c[1] * 0.92, c[2] * 0.92];
    out = toHex(c);
  }
  cache.set(base, out);
  return out;
}
