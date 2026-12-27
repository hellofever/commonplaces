// Where names go beside pins, and which pins stack, from zoom 15 (same rules as the
// iOS map). Pure maths on screen positions so it can be tested; MapView feeds it the
// pins on screen each time the map stops moving.

/** A pin's anchor (the point on the map) in screen pixels. */
export interface PinPoint {
  id: string;
  x: number;
  y: number;
  name: string;
  selected: boolean;
}

export interface PinStack {
  ids: string[];
  x: number;
  y: number;
}

export type SelectedLabelSide = "below" | "right" | "left";

export interface PinLayout {
  labels: Record<string, "right" | "left">;
  /** Where the selected pin's name goes (below unless that covers a dot, in focus mode). */
  selectedLabel: SelectedLabelSide;
  stacks: PinStack[];
  /** Pins drawn as part of a stack instead of on their own. */
  stacked: Set<string>;
}

export const EMPTY_LAYOUT: PinLayout = { labels: {}, selectedLabel: "below", stacks: [], stacked: new Set() };

// Pins are 32px circles sitting on their anchor; two closer than this overlap enough
// to be hard to tap apart, so they stack.
const STACK_DISTANCE = 24;
const PIN = 32;
const LABEL_GAP = 4;
// Focus mode (a place selected and centred): every other pin shrinks to a dot this size,
// sitting on its anchor like the pin did.
export const DOT = 12;
// The selected pin is drawn at 2.25x (72px, same as iOS), growing up from its anchor.
export const SELECTED_SCALE = 2.25;
export const LABEL_MAX_WIDTH = 110;

type Box = { left: number; top: number; right: number; bottom: number };

function overlaps(a: Box, b: Box) {
  return a.left < b.right && b.left < a.right && a.top < b.bottom && b.top < a.bottom;
}

function pinBox(x: number, y: number, scale = 1): Box {
  const s = PIN * scale;
  return { left: x - s / 2, top: y - s, right: x + s / 2, bottom: y };
}

// Where the selected pin's name fits: below it, else to its right, else its left
// (else below anyway).
function selectedLabelBoxes(p: PinPoint, width: number, height: number): [SelectedLabelSide, Box][] {
  const half = (PIN * SELECTED_SCALE) / 2;
  const midY = p.y - half;
  return [
    ["below", { left: p.x - width / 2, top: p.y + LABEL_GAP, right: p.x + width / 2, bottom: p.y + LABEL_GAP + height }],
    ["right", { left: p.x + half + LABEL_GAP, top: midY - height / 2, right: p.x + half + LABEL_GAP + width, bottom: midY + height / 2 }],
    ["left", { left: p.x - half - LABEL_GAP - width, top: midY - height / 2, right: p.x - half - LABEL_GAP, bottom: midY + height / 2 }],
  ];
}

// Focus mode: no stacks and no other names, just a dot per place. Only the selected
// pin's name is placed, away from the dots.
function layoutFocus(points: PinPoint[], measure: (name: string) => { width: number; height: number }): PinLayout {
  const selected = points.find((p) => p.selected);
  let selectedLabel: SelectedLabelSide = "below";
  if (selected) {
    const dots: Box[] = points
      .filter((p) => !p.selected)
      .map((p) => ({ left: p.x - DOT / 2, top: p.y - DOT, right: p.x + DOT / 2, bottom: p.y }));
    const { width, height } = measure(selected.name);
    const free = selectedLabelBoxes(selected, width, height).find(([, box]) => !dots.some((d) => overlaps(d, box)));
    if (free) selectedLabel = free[0];
  }
  return { labels: {}, selectedLabel, stacks: [], stacked: new Set() };
}

export function layoutPins(
  points: PinPoint[],
  measure: (name: string) => { width: number; height: number },
  focus = false
): PinLayout {
  if (focus) return layoutFocus(points, measure);
  // Stacks first: the selected pin always stays on its own.
  const stacks: PinStack[] = [];
  const stacked = new Set<string>();
  const singles: PinPoint[] = [];
  const pool = [...points].sort((a, b) => a.name.localeCompare(b.name));
  const taken = new Set<string>();
  for (const p of pool) {
    if (taken.has(p.id)) continue;
    if (p.selected) {
      taken.add(p.id);
      singles.push(p);
      continue;
    }
    const group = pool.filter(
      (q) => !taken.has(q.id) && !q.selected && Math.hypot(q.x - p.x, q.y - p.y) < STACK_DISTANCE
    );
    group.forEach((q) => taken.add(q.id));
    if (group.length > 1) {
      const x = group.reduce((sum, q) => sum + q.x, 0) / group.length;
      const y = group.reduce((sum, q) => sum + q.y, 0) / group.length;
      stacks.push({ ids: group.map((q) => q.id), x, y });
      group.forEach((q) => stacked.add(q.id));
    } else {
      singles.push(p);
    }
  }

  // Everything drawn is an obstacle for labels: pins, stacks, and the selected pin
  // (1.5x) with its name underneath.
  const occupied: Box[] = [];
  for (const p of singles) {
    if (p.selected) {
      occupied.push(pinBox(p.x, p.y, SELECTED_SCALE));
      const { width, height } = measure(p.name);
      occupied.push(selectedLabelBoxes(p, width, height)[0][1]);
    } else {
      occupied.push(pinBox(p.x, p.y));
    }
  }
  for (const s of stacks) occupied.push(pinBox(s.x, s.y));

  // Then names, greedily: right of the pin if it fits, else left, else none.
  const labels: Record<string, "right" | "left"> = {};
  for (const p of singles) {
    if (p.selected) continue;
    const { width, height } = measure(p.name);
    const midY = p.y - PIN / 2;
    const right: Box = {
      left: p.x + PIN / 2 + LABEL_GAP,
      top: midY - height / 2,
      right: p.x + PIN / 2 + LABEL_GAP + width,
      bottom: midY + height / 2,
    };
    const left: Box = {
      left: p.x - PIN / 2 - LABEL_GAP - width,
      top: midY - height / 2,
      right: p.x - PIN / 2 - LABEL_GAP,
      bottom: midY + height / 2,
    };
    for (const [side, box] of [["right", right], ["left", left]] as const) {
      if (!occupied.some((o) => overlaps(o, box))) {
        labels[p.id] = side;
        occupied.push(box);
        break;
      }
    }
  }
  return { labels, selectedLabel: "below", stacks, stacked };
}
