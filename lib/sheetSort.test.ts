import { describe, expect, it } from "vitest";
import { makeRestaurant, makeTag, names } from "@/test/fixtures";
import {
  compareRestaurants,
  formatPriceLevel,
  isSheetColumn,
  parseNullableFloat,
  parsePriceLevel,
  type SheetColumn,
  type SortDirection,
} from "./sheetSort";
import type { Restaurant } from "./types";

const sortBy = (list: Restaurant[], column: SheetColumn, dir: SortDirection) =>
  names([...list].sort((x, y) => compareRestaurants(x, y, column, dir)));

describe("isSheetColumn", () => {
  it("accepts known columns only", () => {
    expect(isSheetColumn("price")).toBe(true);
    expect(isSheetColumn("city")).toBe(false);
    expect(isSheetColumn("")).toBe(false);
    expect(isSheetColumn(null)).toBe(false);
  });
});

describe("formatPriceLevel", () => {
  it("renders dollar signs, or nothing when unset", () => {
    expect(formatPriceLevel(1)).toBe("$");
    expect(formatPriceLevel(4)).toBe("$$$$");
    expect(formatPriceLevel(null)).toBe("");
    expect(formatPriceLevel(0)).toBe("");
  });
});

describe("parsePriceLevel", () => {
  it.each([
    ["$", 1],
    ["$$$$", 4],
    [" $$ ", 2],
    ["3", 3],
    ["1", 1],
  ])("parses %j as %d", (raw, expected) => {
    expect(parsePriceLevel(raw)).toBe(expected);
  });

  it.each(["", "   ", "$$$$$", "0", "5", "2.5", "abc", "$2"])("treats %j as unset", (raw) => {
    expect(parsePriceLevel(raw)).toBeNull();
  });

  it("round-trips with formatPriceLevel", () => {
    for (const level of [1, 2, 3, 4]) {
      expect(parsePriceLevel(formatPriceLevel(level))).toBe(level);
    }
  });
});

describe("parseNullableFloat", () => {
  it("parses numbers including negatives and surrounding whitespace", () => {
    expect(parseNullableFloat("-33.8688")).toBe(-33.8688);
    expect(parseNullableFloat(" 151.2 ")).toBe(151.2);
    expect(parseNullableFloat("0")).toBe(0);
  });

  it("returns null for empty or non-numeric input", () => {
    expect(parseNullableFloat("")).toBeNull();
    expect(parseNullableFloat("  ")).toBeNull();
    expect(parseNullableFloat("north")).toBeNull();
    expect(parseNullableFloat("Infinity")).toBeNull();
  });
});

describe("compareRestaurants", () => {
  const a = makeRestaurant({
    name: "Alpha",
    address: "1 Main St",
    price_level: 2,
    lat: -33.9,
    is_favourite: true,
    created_at: "2026-02-01T00:00:00Z",
    tags: [makeTag("Pizza")],
    types: [makeTag("Cafe", "type")],
  });
  const b = makeRestaurant({
    name: "Bravo",
    address: null,
    price_level: null,
    lat: null,
    created_at: "2026-01-01T00:00:00Z",
    tags: [],
    types: [makeTag("Bakery", "type"), makeTag("Cafe", "type")],
  });
  const c = makeRestaurant({
    name: "Charlie",
    address: "9 High St",
    price_level: 4,
    lat: -33.7,
    created_at: "2026-03-01T00:00:00Z",
    tags: [makeTag("Burgers"), makeTag("Pizza")],
  });
  const list = [b, c, a];

  it("sorts names both ways", () => {
    expect(sortBy(list, "name", "asc")).toEqual(["Alpha", "Bravo", "Charlie"]);
    expect(sortBy(list, "name", "desc")).toEqual(["Charlie", "Bravo", "Alpha"]);
  });

  it("keeps empty strings last in both directions", () => {
    expect(sortBy(list, "address", "asc")).toEqual(["Alpha", "Charlie", "Bravo"]);
    expect(sortBy(list, "address", "desc")).toEqual(["Charlie", "Alpha", "Bravo"]);
  });

  it("keeps unset price and coordinates last in both directions", () => {
    expect(sortBy(list, "price", "asc")).toEqual(["Alpha", "Charlie", "Bravo"]);
    expect(sortBy(list, "price", "desc")).toEqual(["Charlie", "Alpha", "Bravo"]);
    expect(sortBy(list, "lat", "asc")).toEqual(["Alpha", "Charlie", "Bravo"]);
    expect(sortBy(list, "lat", "desc")).toEqual(["Charlie", "Alpha", "Bravo"]);
  });

  it("sorts tag columns by the joined display string, empties last", () => {
    expect(sortBy(list, "tags", "asc")).toEqual(["Charlie", "Alpha", "Bravo"]);
    expect(sortBy(list, "tags", "desc")).toEqual(["Alpha", "Charlie", "Bravo"]);
    expect(sortBy(list, "type", "asc")).toEqual(["Bravo", "Alpha", "Charlie"]);
  });

  it("sorts favourites and timestamps", () => {
    expect(sortBy(list, "fav", "desc")[0]).toBe("Alpha");
    expect(sortBy(list, "added", "asc")).toEqual(["Bravo", "Alpha", "Charlie"]);
    expect(sortBy(list, "added", "desc")).toEqual(["Charlie", "Alpha", "Bravo"]);
  });

  it("treats two empty values as equal", () => {
    expect(compareRestaurants(b, makeRestaurant(), "address", "asc")).toBe(0);
    expect(compareRestaurants(b, makeRestaurant(), "price", "desc")).toBe(0);
  });
});
