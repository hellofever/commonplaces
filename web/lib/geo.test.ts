import { describe, expect, it } from "vitest";
import { distanceMeters, nearestRadiusMeters } from "./geo";

const origin = { lat: 51.5, lng: -0.12 };
// Points due north at increasing distances (~111m per 0.001 deg of latitude).
const north = (i: number) => ({ lat: origin.lat + i * 0.001, lng: origin.lng });

describe("nearestRadiusMeters", () => {
  it("returns the distance to the countth-nearest point, regardless of input order", () => {
    const points = [5, 1, 12, 3, 10, 2, 8, 4, 11, 6, 9, 7].map(north);
    expect(nearestRadiusMeters(origin, points, 10)).toBeCloseTo(distanceMeters(origin, north(10)));
  });

  it("falls back to the farthest point when there are fewer than count", () => {
    const points = [1, 3, 2].map(north);
    expect(nearestRadiusMeters(origin, points, 10)).toBeCloseTo(distanceMeters(origin, north(3)));
  });

  it("is null with no points", () => {
    expect(nearestRadiusMeters(origin, [], 10)).toBeNull();
  });
});
