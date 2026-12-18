import { describe, expect, it } from "vitest";
import { googleMapsPlaceUrl } from "./googleMaps";

const base = {
  name: "Bar Pepe",
  address: "12 High St, London",
  lat: 51.5,
  lng: -0.12,
  google_place_id: "ChIJabc",
};

const params = (url: string | null) => new URL(url!).searchParams;

describe("googleMapsPlaceUrl", () => {
  it("uses the search action with name, address and place ID", () => {
    const url = googleMapsPlaceUrl(base);
    expect(url).toMatch(/^https:\/\/www\.google\.com\/maps\/search\/\?/);
    expect(params(url).get("api")).toBe("1");
    expect(params(url).get("query")).toBe("Bar Pepe, 12 High St, London");
    expect(params(url).get("query_place_id")).toBe("ChIJabc");
  });

  it("searches by name and address without a place ID", () => {
    const url = googleMapsPlaceUrl({ ...base, google_place_id: null });
    expect(params(url).get("query")).toBe("Bar Pepe, 12 High St, London");
    expect(params(url).has("query_place_id")).toBe(false);
  });

  it("falls back to lat,lng without an address", () => {
    const url = googleMapsPlaceUrl({ ...base, address: null, google_place_id: null });
    expect(params(url).get("query")).toBe("51.5,-0.12");
  });

  it("returns null with no address and no coordinates", () => {
    expect(
      googleMapsPlaceUrl({ ...base, address: "  ", lat: null, lng: null, google_place_id: null })
    ).toBeNull();
  });
});
