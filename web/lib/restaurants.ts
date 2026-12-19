import {
  diffListing,
  LISTING_RECHECK_MS,
  snapshotFromDetails,
  type ListingField,
  type ListingSnapshot,
  type PlaceDetailsResponse,
} from "./listing";
import { placesFetch } from "./placesApi";
import { supabase } from "./supabase";
import type { Tag } from "./tags";
import type { Restaurant, RestaurantInput } from "./types";

// Columns named explicitly (not *) so new jsonb columns never silently join every
// download.
const RESTAURANT_SELECT = `
  id, name, primary_tag_id, lat, lng, address, phone, website, price_level, opening_hours,
  google_place_id, notes, photo_url, is_favourite, destination_id, created_at, updated_at,
  listing:restaurant_listings(pending, checked_at),
  primary_tag:tags!restaurants_primary_tag_id_fkey(id, kind, name, color, icon),
  restaurant_tags(tag:tags(id, kind, name, color, icon)),
  photo_count:restaurant_photos(count)
`;

interface RawListing {
  pending: ListingSnapshot | null;
  checked_at: string | null;
}

interface RawRestaurantRow {
  restaurant_tags?: { tag: Tag }[];
  listing?: RawListing | RawListing[] | null;
  primary_tag?: Tag | null;
  photo_count?: { count: number }[];
  [key: string]: unknown;
}

function normalize(row: RawRestaurantRow): Restaurant {
  const allTags = (row.restaurant_tags ?? []).map((rt) => rt.tag);
  const { restaurant_tags: _restaurantTags, primary_tag, photo_count, listing: rawListing, ...rest } = row;
  // One-to-one embed: an object (or null); tolerate a one-item array.
  const listing = Array.isArray(rawListing) ? rawListing[0] : rawListing;
  return {
    ...(rest as Omit<
      Restaurant,
      "primaryTag" | "types" | "tags" | "areas" | "photo_count" | "listing_pending" | "listing_checked_at"
    >),
    listing_pending: listing?.pending ?? null,
    listing_checked_at: listing?.checked_at ?? null,
    primaryTag: primary_tag ?? null,
    photo_count: photo_count?.[0]?.count ?? 0,
    types: allTags.filter((t) => t.kind === "type"),
    tags: allTags.filter((t) => t.kind === "tags"),
    areas: allTags.filter((t) => t.kind === "area"),
  };
}

export async function fetchRestaurants(destinationId: string): Promise<Restaurant[]> {
  const { data, error } = await supabase
    .from("restaurants")
    .select(RESTAURANT_SELECT)
    .eq("destination_id", destinationId)
    .order("name", { ascending: true });

  if (error) throw error;
  return (data as unknown as RawRestaurantRow[]).map(normalize);
}

/** A handful of places by id (realtime updates): the rows that still exist. */
export async function fetchRestaurantsByIds(ids: string[]): Promise<Restaurant[]> {
  const { data, error } = await supabase.from("restaurants").select(RESTAURANT_SELECT).in("id", ids);
  if (error) throw error;
  return (data as unknown as RawRestaurantRow[]).map(normalize);
}

export async function fetchRestaurantById(id: string): Promise<Restaurant> {
  const { data, error } = await supabase
    .from("restaurants")
    .select(RESTAURANT_SELECT)
    .eq("id", id)
    .single();

  if (error) throw error;
  return normalize(data as unknown as RawRestaurantRow);
}

// Full replace of a restaurant's type/tags/area join rows. Callers must pass the
// COMPLETE set of ids (all three kinds combined) -- there's one join table for all
// three kinds, so a partial list here would silently drop the other kinds. When only
// one kind is being edited (e.g. the Sheet's Tags cell), combine the new ids for that
// kind with the restaurant's existing ids for the other two before calling this.
export async function updateRestaurantTags(restaurantId: string, tagIds: string[]): Promise<void> {
  // One transactional RPC (see 0005_replace_restaurant_tags_fn.sql) rather than
  // delete-then-insert from the client, which could strip all tags if the insert failed.
  const { error } = await supabase.rpc("replace_restaurant_tags", {
    p_restaurant_id: restaurantId,
    p_tag_ids: tagIds,
  });
  if (error) throw error;
}

// Mirrors RestaurantForm's auto-pick effect (auto-assign when there's exactly one tag,
// keep the current primary if it's still selected, otherwise fall back to the first
// remaining tag) -- callers that change a restaurant's tags outside that form (e.g. the
// Sheet's Tags cell/picker) need to run this themselves, or primary_tag_id goes stale
// and the map pin falls back to its default grey/fork-knife look.
export function derivePrimaryTagId(currentPrimaryTagId: string | null, newTagIds: string[]): string | null {
  if (newTagIds.length === 0) return null;
  if (currentPrimaryTagId && newTagIds.includes(currentPrimaryTagId)) return currentPrimaryTagId;
  return newTagIds[0];
}

export async function updateRestaurantPrimaryTag(
  restaurantId: string,
  primaryTagId: string | null
): Promise<void> {
  const { error } = await supabase
    .from("restaurants")
    .update({ primary_tag_id: primaryTagId })
    .eq("id", restaurantId);
  if (error) throw error;
}

function splitInput(input: RestaurantInput) {
  const { typeIds, tagIds, areaIds, ...scalar } = input;
  const allTagIds = [...typeIds, ...tagIds, ...areaIds];
  return { scalar, allTagIds };
}

export async function insertRestaurant(input: RestaurantInput): Promise<Restaurant> {
  const { scalar, allTagIds } = splitInput(input);
  const { data, error } = await supabase.from("restaurants").insert(scalar).select().single();
  if (error) throw error;

  await updateRestaurantTags(data.id, allTagIds);
  return fetchRestaurantById(data.id);
}

export async function updateRestaurant(id: string, input: RestaurantInput): Promise<Restaurant> {
  const { scalar, allTagIds } = splitInput(input);
  const { error } = await supabase.from("restaurants").update(scalar).eq("id", id);
  if (error) throw error;

  await updateRestaurantTags(id, allTagIds);
  return fetchRestaurantById(id);
}

export async function setFavourite(id: string, value: boolean): Promise<void> {
  const { error } = await supabase.from("restaurants").update({ is_favourite: value }).eq("id", id);
  if (error) throw error;
}

// Direct scalar-field patch for inline Sheet-cell edits -- skips the tag-sync dance
// entirely since types/tags/areas aren't scalar columns.
export async function patchRestaurant(
  id: string,
  fields: Partial<
    Pick<
      RestaurantInput,
      "name" | "address" | "lat" | "lng" | "phone" | "website" | "price_level" | "notes"
    >
  >
): Promise<void> {
  const { error } = await supabase.from("restaurants").update(fields).eq("id", id);
  if (error) throw error;
}

export async function deleteRestaurants(ids: string[]): Promise<void> {
  const { error } = await supabase.from("restaurants").delete().in("id", ids);
  if (error) throw error;
}

export async function findByPlaceId(placeId: string): Promise<Restaurant | null> {
  const { data, error } = await supabase
    .from("restaurants")
    .select(RESTAURANT_SELECT)
    .eq("google_place_id", placeId)
    .maybeSingle();

  if (error) throw error;
  return data ? normalize(data as unknown as RawRestaurantRow) : null;
}

// --- Google listing tracking (0014; see lib/listing.ts) ---

/** Fetches the place's current Google listing. Throws if it can't. */
export async function fetchListing(placeId: string): Promise<ListingSnapshot> {
  const res = await placesFetch("details", { placeId });
  if (!res.ok) throw new Error("Couldn't load the Google listing.");
  return snapshotFromDetails((await res.json()) as PlaceDetailsResponse);
}

async function fetchListingSnapshot(restaurantId: string): Promise<ListingSnapshot | null> {
  const { data, error } = await supabase
    .from("restaurant_listings")
    .select("snapshot")
    .eq("restaurant_id", restaurantId)
    .maybeSingle();
  if (error) throw error;
  return (data?.snapshot as ListingSnapshot | null) ?? null;
}

export interface ListingCheckResult {
  changed: ListingField[];
  pending: ListingSnapshot | null;
  checkedAt: string;
}

/**
 * Checks a place's listing and records the result in restaurant_listings: pending is
 * set when Google's data differs from the last accepted snapshot (or, for places
 * without one yet, from the place's own fields). Kept off the restaurants row so a
 * check doesn't fire realtime updates for everyone.
 */
export async function checkListing(r: Restaurant): Promise<ListingCheckResult> {
  const checkedAt = new Date().toISOString();
  if (!r.google_place_id) return { changed: [], pending: null, checkedAt };
  const [next, baseline] = await Promise.all([fetchListing(r.google_place_id), fetchListingSnapshot(r.id)]);
  const changed = diffListing(baseline ?? r, next);
  const pending = changed.length > 0 ? next : null;
  const row: Record<string, unknown> = { restaurant_id: r.id, pending, checked_at: checkedAt };
  // First check with nothing to review: this becomes the baseline.
  if (!baseline && changed.length === 0) row.snapshot = next;
  const { error } = await supabase.from("restaurant_listings").upsert(row, { onConflict: "restaurant_id" });
  if (error) throw error;
  return { changed, pending, checkedAt };
}

/** The person reviewed this listing (applied or not): it becomes the new baseline. */
export async function acknowledgeListing(id: string, snapshot: ListingSnapshot): Promise<void> {
  const { error } = await supabase
    .from("restaurant_listings")
    .upsert(
      { restaurant_id: id, snapshot, pending: null, checked_at: new Date().toISOString() },
      { onConflict: "restaurant_id" }
    );
  if (error) throw error;
}

export function needsListingCheck(r: Restaurant): boolean {
  if (!r.google_place_id) return false;
  if (!r.listing_checked_at) return true;
  return Date.now() - new Date(r.listing_checked_at).getTime() > LISTING_RECHECK_MS;
}
