import { describe, expect, it } from "vitest";
import { makeRestaurant, makeTag } from "@/test/fixtures";
import { restaurantsToKml } from "./kml";

const placemarkCount = (kml: string) => kml.match(/<Placemark>/g)?.length ?? 0;

describe("restaurantsToKml", () => {
  it("wraps placemarks in a KML document", () => {
    const kml = restaurantsToKml([]);
    expect(kml.startsWith('<?xml version="1.0" encoding="UTF-8"?>')).toBe(true);
    expect(kml).toContain('<kml xmlns="http://www.opengis.net/kml/2.2">');
    expect(kml).toContain("<name>Commonplaces</name>");
    expect(placemarkCount(kml)).toBe(0);
  });

  it("drops rows missing either coordinate", () => {
    const kml = restaurantsToKml([
      makeRestaurant({ name: "Both", lat: -33.8, lng: 151.2 }),
      makeRestaurant({ name: "NoLat", lat: null, lng: 151.2 }),
      makeRestaurant({ name: "NoLng", lat: -33.8, lng: null }),
      makeRestaurant({ name: "Zero", lat: 0, lng: 0 }),
    ]);
    expect(placemarkCount(kml)).toBe(2);
    expect(kml).toContain("<name>Both</name>");
    expect(kml).toContain("<name>Zero</name>");
    expect(kml).not.toContain("NoLat");
    expect(kml).not.toContain("NoLng");
  });

  it("writes coordinates as lng,lat,0", () => {
    const kml = restaurantsToKml([makeRestaurant({ lat: -33.8688, lng: 151.2093 })]);
    expect(kml).toContain("<coordinates>151.2093,-33.8688,0</coordinates>");
  });

  it("builds the description from non-empty fields joined by <br>", () => {
    const kml = restaurantsToKml([
      makeRestaurant({
        lat: 1,
        lng: 2,
        types: [makeTag("Cafe", "type")],
        tags: [makeTag("Coffee")],
        areas: [makeTag("City", "area")],
        address: "1 Main St",
        phone: null,
        price_level: 3,
        notes: "",
      }),
    ]);
    expect(kml).toContain("<description>Cafe, Coffee<br>City<br>1 Main St<br>$$$</description>");
  });

  it("escapes XML special characters in name and description", () => {
    const kml = restaurantsToKml([
      makeRestaurant({ name: `Tom & Jerry's <"Grill">`, notes: "a < b & c", lat: 1, lng: 2 }),
    ]);
    expect(kml).toContain("<name>Tom &amp; Jerry&apos;s &lt;&quot;Grill&quot;&gt;</name>");
    expect(kml).toContain("<description>a &lt; b &amp; c</description>");
  });
});
