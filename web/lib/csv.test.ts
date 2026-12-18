import { describe, expect, it } from "vitest";
import { makeRestaurant, makeTag } from "@/test/fixtures";
import { restaurantsToCsv } from "./csv";

const HEADER = "Fav,Name,Type,Tags,Area,Address,Phone,Price,Notes,Added";

describe("restaurantsToCsv", () => {
  it("emits only the header for an empty list", () => {
    expect(restaurantsToCsv([])).toBe(HEADER);
  });

  it("serialises a full row with CRLF line endings", () => {
    const created = "2026-04-05T10:00:00Z";
    const csv = restaurantsToCsv([
      makeRestaurant({
        name: "Alpha",
        is_favourite: true,
        types: [makeTag("Cafe", "type")],
        tags: [makeTag("Coffee")],
        areas: [makeTag("Inner West", "area")],
        address: "1 Main St",
        phone: "02 1234 5678",
        price_level: 2,
        notes: "Great",
        created_at: created,
      }),
    ]);
    const added = new Date(created).toLocaleDateString();
    expect(csv).toBe(
      `${HEADER}\r\nYes,Alpha,Cafe,Coffee,Inner West,1 Main St,02 1234 5678,$$,Great,${added}`
    );
  });

  it("renders unset fields as empty and Fav as No", () => {
    const [, row] = restaurantsToCsv([makeRestaurant({ name: "Bare" })]).split("\r\n");
    expect(row.split(",").slice(0, 9)).toEqual(["No", "Bare", "", "", "", "", "", "", ""]);
  });

  it("quotes fields containing commas, quotes or newlines", () => {
    const csv = restaurantsToCsv([
      makeRestaurant({
        name: 'Joe\'s "Best" Diner',
        tags: [makeTag("Pizza"), makeTag("Pasta")],
        address: "1 Main St, Sydney",
        notes: "line one\nline two",
      }),
    ]);
    expect(csv).toContain('"Joe\'s ""Best"" Diner"');
    expect(csv).toContain('"Pizza, Pasta"');
    expect(csv).toContain('"1 Main St, Sydney"');
    expect(csv).toContain('"line one\nline two"');
  });
});
