import type { Restaurant } from "./types";

type MapsTarget = Pick<
  Restaurant,
  "name" | "address" | "lat" | "lng" | "google_place_id"
>;

// Opens the place itself in Google Maps (its listing, with reviews, hours and a
// Directions button) rather than jumping straight into turn-by-turn directions.
// Uses the Maps URLs "search" action: query_place_id pins the exact listing when we
// have one; query is still required, so it carries name + address as a fallback.
// Without an address, the query falls back to lat,lng. Returns null when there's
// nothing to point at, so callers can hide the button.
export function googleMapsPlaceUrl(r: MapsTarget): string | null {
  const name = r.name?.trim();
  const address = r.address?.trim();
  const placeId = r.google_place_id?.trim();
  const hasCoords = r.lat != null && r.lng != null;

  let query: string;
  if (address) {
    query = name ? `${name}, ${address}` : address;
  } else if (hasCoords) {
    query = `${r.lat},${r.lng}`;
  } else if (placeId && name) {
    query = name;
  } else {
    return null;
  }

  const params = new URLSearchParams({ api: "1", query });
  if (placeId) params.set("query_place_id", placeId);
  return `https://www.google.com/maps/search/?${params.toString()}`;
}
