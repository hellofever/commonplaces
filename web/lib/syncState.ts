import { supabase } from "./supabase";

// What the server has now, as small hashes (supabase/migrations/0015_sync_state.sql).
// The app compares them with the versions it saved alongside each download and only
// downloads what differs: a few hundred bytes instead of a destination's places.
export interface SyncState {
  places: Record<string, string>;
  tags: string | null;
  destinations: string | null;
  settings: string | null;
}

/** Null when it can't be fetched; callers then fall back to downloading everything. */
export async function fetchSyncState(): Promise<SyncState | null> {
  const { data, error } = await supabase.rpc("sync_state");
  if (error || !data) return null;
  return data as SyncState;
}

/** Places embed tag names and colours, so a tag edit also makes them stale. */
export function placesVersion(state: SyncState, destinationId: string): string {
  return `${state.places[destinationId] ?? "none"}/${state.tags ?? ""}`;
}

export function settingsVersion(state: SyncState): string {
  return state.settings ?? "none";
}

// The versions this browser's saved copy matches (see lib/localCache.ts).
export interface SavedVersions {
  destinations?: string;
  types?: string;
  settings?: string;
  places: Record<string, string | undefined>;
  destinationTags: Record<string, string | undefined>;
}
