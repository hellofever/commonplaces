import { describe, expect, it } from "vitest";
import { diffListing, type ListingSnapshot } from "./listing";

const base: ListingSnapshot = {
  name: "Cafe Uno",
  address: "1 Main St, Sydney",
  lat: -33.87,
  lng: 151.21,
  phone: "+61 2 9999 0000",
  website: "https://cafeuno.example",
  price_level: 2,
  opening_hours: [{ open: { day: 1, hour: 8, minute: 0 }, close: { day: 1, hour: 15, minute: 0 } }],
  business_status: "OPERATIONAL",
};

describe("diffListing", () => {
  it("reports nothing for identical data, ignoring whitespace", () => {
    expect(diffListing(base, { ...base, name: " Cafe  Uno " })).toEqual([]);
  });

  it("ignores tiny location moves but flags real ones", () => {
    expect(diffListing(base, { ...base, lat: base.lat! + 0.0001 })).toEqual([]);
    expect(diffListing(base, { ...base, lat: base.lat! + 0.001 })).toEqual(["location"]);
  });

  it("flags hours, phone and price changes", () => {
    const next = {
      ...base,
      phone: null,
      price_level: 3,
      opening_hours: [{ open: { day: 1, hour: 9, minute: 0 }, close: { day: 1, hour: 15, minute: 0 } }],
    };
    expect(diffListing(base, next)).toEqual(["phone", "price_level", "opening_hours"]);
  });

  it("flags closure only when it's new", () => {
    const closed = { ...base, business_status: "CLOSED_PERMANENTLY" };
    expect(diffListing(base, closed)).toEqual(["business_status"]);
    expect(diffListing(closed, closed)).toEqual([]);
  });
});
