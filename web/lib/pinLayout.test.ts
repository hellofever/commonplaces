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
});
