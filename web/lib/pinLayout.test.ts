import { describe, expect, it } from "vitest";
import { layoutPins, type PinPoint } from "./pinLayout";

const measure = () => ({ width: 60, height: 16 });
const pin = (id: string, x: number, y: number, selected = false): PinPoint => ({ id, x, y, name: id, selected });

describe("layoutPins", () => {
  it("labels a lone pin on its right", () => {
    expect(layoutPins([pin("a", 100, 100)], measure).labels).toEqual({ a: "right" });
  });

  it("moves a name to the left when the right is taken", () => {
    const layout = layoutPins([pin("a", 100, 100), pin("b", 170, 100)], measure);
    expect(layout.labels.a).toBe("left");
    expect(layout.labels.b).toBe("right");
    const layout2 = layoutPins([pin("a", 100, 100), pin("b", 240, 100)], measure);
    expect(layout2.labels).toEqual({ a: "right", b: "right" });
  });

  it("stacks overlapping pins but never the selected one", () => {
    const layout = layoutPins([pin("a", 100, 100), pin("b", 110, 105), pin("c", 105, 100, true)], measure);
    expect(layout.stacks).toHaveLength(1);
    expect(layout.stacks[0].ids.sort()).toEqual(["a", "b"]);
    expect(layout.stacked.has("c")).toBe(false);
    expect(layout.labels.c).toBeUndefined();
  });

  it("focus mode: no stacks or names, selected name moves off a dot below it", () => {
    const clear = layoutPins([pin("s", 100, 100, true), pin("a", 300, 300), pin("b", 304, 302)], measure, true);
    expect(clear.stacks).toHaveLength(0);
    expect(clear.labels).toEqual({});
    expect(clear.selectedLabel).toBe("below");
    const blocked = layoutPins([pin("s", 100, 100, true), pin("a", 100, 118)], measure, true);
    expect(blocked.selectedLabel).toBe("right");
    const both = layoutPins([pin("s", 100, 100, true), pin("a", 100, 118), pin("b", 150, 80)], measure, true);
    expect(both.selectedLabel).toBe("left");
  });
});
