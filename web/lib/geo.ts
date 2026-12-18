// Widest circle Google's Places API accepts for locationBias -- also reused as the
// "am I even near this destination" radius for the map's locate-me button (see
// MapView.tsx), so the two stay in sync without duplicating the number.
export const DESTINATION_BIAS_RADIUS_METERS = 50000;

const EARTH_RADIUS_METERS = 6371000;

export function distanceMeters(a: { lat: number; lng: number }, b: { lat: number; lng: number }): number {
  const toRad = (deg: number) => (deg * Math.PI) / 180;
  const dLat = toRad(b.lat - a.lat);
  const dLng = toRad(b.lng - a.lng);
  const lat1 = toRad(a.lat);
  const lat2 = toRad(b.lat);
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(lat1) * Math.cos(lat2) * Math.sin(dLng / 2) ** 2;
  return 2 * EARTH_RADIUS_METERS * Math.asin(Math.sqrt(h));
}

// Distance from `origin` to its `count`th-nearest point (or to the farthest one when
// there are fewer than `count`) -- the radius a "show me what's near me" view needs so
// at least that many points fit around the origin. Null when there are no points.
export function nearestRadiusMeters(
  origin: { lat: number; lng: number },
  points: { lat: number; lng: number }[],
  count: number
): number | null {
  if (points.length === 0 || count < 1) return null;
  const distances = points.map((p) => distanceMeters(origin, p)).sort((a, b) => a - b);
  return distances[Math.min(count, distances.length) - 1];
}
