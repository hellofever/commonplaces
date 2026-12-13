import { describe, expect, it } from "vitest";
import { makeRestaurant, makeTag, names } from "@/test/fixtures";
import { groupByFacet, isGroupByKey, isSortKey, sortRestaurants } from "./sort";

const a = makeRestaurant({
  name: "Alpha",
  price_level: 3,
  is_favourite: false,
  created_at: "2026-03-01T00:00:00Z",
  updated_at: "2026-06-01T00:00:00Z",
});
const b = makeRestaurant({
  name: "Bravo",
  price_level: null,
  is_favourite: true,
  created_at: "2026-01-01T00:00:00Z",
  updated_at: "2026-09-01T00:00:00Z",
});
const c = makeRestaurant({
  name: "Charlie",
  price_level: 1,
  is_favourite: true,
  created_at: "2026-05-01T00:00:00Z",
  updated_at: "2026-02-01T00:00:00Z",
});
const list = [b, c, a];

describe("isSortKey / isGroupByKey", () => {
  it("accepts known keys and rejects anything else", () => {
    expect(isSortKey("price-desc")).toBe(true);
    expect(isSortKey("bogus")).toBe(false);
    expect(isSortKey(null)).toBe(false);
    expect(isGroupByKey("areas")).toBe(true);
    expect(isGroupByKey("area")).toBe(false);
    expect(isGroupByKey(null)).toBe(false);
  });
});

describe("sortRestaurants", () => {
  it("does not mutate the input", () => {
    const input = [...list];
    sortRestaurants(input, "name-desc");
    expect(input).toEqual(list);
  });

  it("sorts by name both ways", () => {
    expect(names(sortRestaurants(list, "name-asc"))).toEqual(["Alpha", "Bravo", "Charlie"]);
    expect(names(sortRestaurants(list, "name-desc"))).toEqual(["Charlie", "Bravo", "Alpha"]);
  });

  it("sorts by most recently created and updated", () => {
    expect(names(sortRestaurants(list, "created-desc"))).toEqual(["Charlie", "Alpha", "Bravo"]);
    expect(names(sortRestaurants(list, "updated-desc"))).toEqual(["Bravo", "Alpha", "Charlie"]);
  });

  it("keeps unpriced restaurants last in both price directions", () => {
    expect(names(sortRestaurants(list, "price-asc"))).toEqual(["Charlie", "Alpha", "Bravo"]);
    expect(names(sortRestaurants(list, "price-desc"))).toEqual(["Alpha", "Charlie", "Bravo"]);
  });

  it("puts favourites first and keeps the existing order otherwise", () => {
    expect(names(sortRestaurants(list, "favourites-first"))).toEqual(["Bravo", "Charlie", "Alpha"]);
  });
});

describe("groupByFacet", () => {
  const inner = makeTag("Inner West", "area");
  const city = makeTag("City", "area");
  const x = makeRestaurant({ name: "X", areas: [inner, city] });
  const y = makeRestaurant({ name: "Y", areas: [city] });
  const z = makeRestaurant({ name: "Z", areas: [] });

  it("groups alphabetically, duplicates multi-value rows, and trails the empty group", () => {
    const groups = groupByFacet([z, y, x], "areas", "name-asc");
    expect(groups.map((g) => g.groupName)).toEqual(["City", "Inner West", "No area"]);
    expect(groups.map((g) => names(g.restaurants))).toEqual([["X", "Y"], ["X"], ["Z"]]);
  });

  it("attaches the backing tag, and null for the empty group", () => {
    const groups = groupByFacet([x, z], "areas", "name-asc");
    expect(groups[0].tag).toBe(city);
    expect(groups[1].tag).toBe(inner);
    expect(groups[2].tag).toBeNull();
  });

  it("applies the sort within each group", () => {
    const groups = groupByFacet([x, y], "areas", "name-desc");
    expect(names(groups[0].restaurants)).toEqual(["Y", "X"]);
  });

  it("uses the facet-specific empty label", () => {
    expect(groupByFacet([z], "types", "name-asc")[0].groupName).toBe("No type");
    expect(groupByFacet([z], "tags", "name-asc")[0].groupName).toBe("No tags");
  });

  it("omits the empty group when every row has a value", () => {
    expect(groupByFacet([x, y], "areas", "name-asc").map((g) => g.groupName)).toEqual([
      "City",
      "Inner West",
    ]);
  });

  it("returns no groups for an empty list", () => {
    expect(groupByFacet([], "tags", "name-asc")).toEqual([]);
  });
});
