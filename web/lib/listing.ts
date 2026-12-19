// Google listing change tracking. See supabase/migrations/0014_listing_updates.sql.
import type { OpeningPeriod } from "./types";

export interface ListingSnapshot {
  name: string;
  address: string | null;
  lat: number | null;
  lng: number | null;
  phone: string | null;
  website: string | null;
  price_level: number | null;
  opening_hours: OpeningPeriod[] | null;
  business_status: string | null;
}

export type ListingField =
  | "name"
  | "address"
  | "location"
  | "phone"
  | "website"
  | "price_level"
  | "opening_hours"
  | "business_status";

export const LISTING_FIELD_LABELS: Record<ListingField, string> = {
  name: "Name",
  address: "Address",
  location: "Map location",
  phone: "Phone",
  website: "Website",
  price_level: "Price",
  opening_hours: "Hours",
  business_status: "Status",
};

/** Re-check a place's listing when it was last checked longer ago than this. */
export const LISTING_RECHECK_MS = 30 * 24 * 60 * 60 * 1000;
/** Moves smaller than this (metres) don't count as a location change. */
const LOCATION_TOLERANCE_M = 25;

// Shape returned by /api/places/details.
export interface PlaceDetailsResponse {
  placeId: string;
  name: string;
  address: string;
  lat: number | null;
  lng: number | null;
  phone: string | null;
  website: string | null;
  priceLevel: number | null;
  openingHours: OpeningPeriod[] | null;
  primaryType: string | null;
  businessStatus: string | null;
}

export function snapshotFromDetails(d: PlaceDetailsResponse): ListingSnapshot {
  return {
    name: d.name,
    address: d.address || null,
    lat: d.lat,
    lng: d.lng,
    phone: d.phone,
    website: d.website,
    price_level: d.priceLevel,
    opening_hours: d.openingHours,
    business_status: d.businessStatus,
  };
}

function norm(value: string | null | undefined): string {
  return (value ?? "").trim().replace(/\s+/g, " ");
}

function metresBetween(aLat: number, aLng: number, bLat: number, bLng: number): number {
  const rad = Math.PI / 180;
  const x = (bLng - aLng) * rad * Math.cos(((aLat + bLat) / 2) * rad);
  const y = (bLat - aLat) * rad;
  return Math.sqrt(x * x + y * y) * 6_371_000;
}

// Hours compare by their open/close points only, in order.
function hoursKey(periods: OpeningPeriod[] | null | undefined): string {
  if (!periods || periods.length === 0) return "";
  const point = (p?: { day: number; hour: number; minute: number }) =>
    p ? `${p.day ?? 0}:${p.hour ?? 0}:${p.minute ?? 0}` : "-";
  return periods.map((p) => `${point(p.open)}>${point(p.close)}`).join("|");
}

/** Fields where `next` differs from `base`. `base` can be a snapshot or a place's own fields. */
export function diffListing(base: Omit<ListingSnapshot, "business_status"> & { business_status?: string | null }, next: ListingSnapshot): ListingField[] {
  const changed: ListingField[] = [];
  if (norm(base.name) !== norm(next.name)) changed.push("name");
  if (norm(base.address) !== norm(next.address)) changed.push("address");
  if (next.lat != null && next.lng != null) {
    if (base.lat == null || base.lng == null || metresBetween(base.lat, base.lng, next.lat, next.lng) > LOCATION_TOLERANCE_M) {
      changed.push("location");
    }
  }
  if (norm(base.phone) !== norm(next.phone)) changed.push("phone");
  if (norm(base.website) !== norm(next.website)) changed.push("website");
  if ((base.price_level ?? null) !== (next.price_level ?? null)) changed.push("price_level");
  if (hoursKey(base.opening_hours) !== hoursKey(next.opening_hours)) changed.push("opening_hours");
  // Only flag status when Google reports the place isn't operating (and it's news).
  const status = next.business_status ?? null;
  if (status && status !== "OPERATIONAL" && status !== (base.business_status ?? null)) changed.push("business_status");
  return changed;
}

export function businessStatusLabel(status: string | null | undefined): string | null {
  if (status === "CLOSED_PERMANENTLY") return "Permanently closed";
  if (status === "CLOSED_TEMPORARILY") return "Temporarily closed";
  return null;
}
