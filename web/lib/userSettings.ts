import { supabase } from "./supabase";

// Account-level settings (see 0013_user_settings.sql) -- synced across every device the
// person signs in on. Each field is null when it has never been set anywhere, so callers
// keep the device's local value for it. Device-only state (map camera, filters, list
// layout) is deliberately not here.
export type ThemeSetting = "light" | "dark" | "system";

export interface UserSettings {
  lastDestinationId: string | null;
  clusteringEnabled: boolean | null;
  theme: ThemeSetting | null;
}

interface UserSettingsRow {
  last_destination_id: string | null;
  clustering_enabled: boolean | null;
  theme: ThemeSetting | null;
}

const COLUMNS: Record<keyof UserSettings, keyof UserSettingsRow> = {
  lastDestinationId: "last_destination_id",
  clusteringEnabled: "clustering_enabled",
  theme: "theme",
};

async function currentUserId(): Promise<string | null> {
  const {
    data: { session },
  } = await supabase.auth.getSession();
  return session?.user.id ?? null;
}

// Null when signed out, when the row doesn't exist yet, or when the table itself isn't
// there (migration not applied) -- every caller treats all three as "use local values".
export async function fetchUserSettings(): Promise<UserSettings | null> {
  const userId = await currentUserId();
  if (!userId) return null;
  const { data, error } = await supabase
    .from("user_settings")
    .select("last_destination_id, clustering_enabled, theme")
    .eq("user_id", userId)
    .maybeSingle();
  if (error) {
    console.warn("Couldn't load account settings, using this device's", error);
    return null;
  }
  if (!data) return null;
  const row = data as UserSettingsRow;
  return {
    lastDestinationId: row.last_destination_id,
    clusteringEnabled: row.clustering_enabled,
    theme: row.theme,
  };
}

// Upserts only the given fields, leaving the others as they are. Fire-and-forget from
// the UI's point of view: a failed save just means the next device falls back to its
// own local value, so it's logged rather than surfaced.
export async function saveUserSettings(patch: Partial<UserSettings>): Promise<void> {
  const userId = await currentUserId();
  if (!userId) return;
  const row: Record<string, unknown> = { user_id: userId };
  for (const [key, value] of Object.entries(patch)) {
    if (value !== undefined) row[COLUMNS[key as keyof UserSettings]] = value;
  }
  const { error } = await supabase.from("user_settings").upsert(row, { onConflict: "user_id" });
  if (error) console.warn("Couldn't save account settings", error);
}
