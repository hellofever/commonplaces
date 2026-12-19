import type { Tag, TagKind } from "@/lib/tags";
import type { Restaurant } from "@/lib/types";

export function makeTag(name: string, kind: TagKind = "tags", overrides: Partial<Tag> = {}): Tag {
  return {
    id: `${kind}-${name}`,
    kind,
    name,
    color: null,
    icon: null,
    destination_id: null,
    created_at: "2026-01-01T00:00:00Z",
    ...overrides,
  };
}

export function makeRestaurant(overrides: Partial<Restaurant> = {}): Restaurant {
  return {
    id: overrides.name ?? "r",
    name: "Restaurant",
    primary_tag_id: null,
    lat: null,
    lng: null,
    address: null,
    phone: null,
    website: null,
    price_level: null,
    opening_hours: null,
    google_place_id: null,
    notes: null,
    photo_url: null,
    is_favourite: false,
    destination_id: "dest-1",
    listing_snapshot: null,
    listing_update: null,
    listing_checked_at: null,
    created_at: "2026-01-01T00:00:00Z",
    updated_at: "2026-01-01T00:00:00Z",
    primaryTag: null,
    types: [],
    tags: [],
    areas: [],
    photo_count: 0,
    ...overrides,
  };
}

export const names = (list: Restaurant[]) => list.map((r) => r.name);
