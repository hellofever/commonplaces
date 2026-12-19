import { describe, expect, it } from "vitest";
import { contrast, labelColor } from "./labelColor";
import { TYPE_HUES } from "./colorTokens";
import type { Tag } from "./tags";

describe("labelColor", () => {
  it("meets AA against the map for every Type hue", () => {
    for (const hue of TYPE_HUES) {
      const tag = { id: hue, kind: "type", name: hue, color: hue, icon: null } as unknown as Tag;
      expect(contrast(labelColor(tag), "#f5f5f5")).toBeGreaterThanOrEqual(4.5);
    }
  });

  it("falls back for places without a Type", () => {
    expect(contrast(labelColor(null), "#f5f5f5")).toBeGreaterThanOrEqual(4.5);
  });
});
