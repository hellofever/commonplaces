"use client";

import { createContext, useContext, useEffect, useRef, useState } from "react";
import { usePathname, useRouter, useSearchParams } from "next/navigation";
import type { Session } from "@supabase/supabase-js";
import { CircleNotch } from "@phosphor-icons/react";
import { supabase } from "@/lib/supabase";
import { fetchRestaurants, fetchRestaurantsByIds } from "@/lib/restaurants";
import { clearAllCaches, readCache, writeCache } from "@/lib/localCache";
import {
  fetchSyncState,
  placesVersion,
  settingsVersion,
  type SavedVersions,
  type SyncState,
} from "@/lib/syncState";
import { fetchTags, type Tag, type TagKind } from "@/lib/tags";
import { fetchDestinations, type Destination } from "@/lib/destinations";
import { getLastDestinationId, setLastDestinationId } from "@/lib/preferences";
import { fetchUserSettings, saveUserSettings, type UserSettings } from "@/lib/userSettings";
import type { Restaurant } from "@/lib/types";
import { Header } from "./Header";
import { BottomSheet } from "./BottomSheet";
import { RestaurantDetailView } from "./RestaurantDetailView";
import { AddRestaurantFlow } from "./AddRestaurantFlow";
import { AccountSettingsSync } from "./AccountSettingsSync";

type SheetState =
  | { kind: "detail"; restaurant: Restaurant }
  | { kind: "add" }
  | { kind: "edit"; restaurant: Restaurant }
  | { kind: "add-inline"; initialQuery: string; onSaved: (restaurant: Restaurant) => void }
  | null;

interface RestaurantUIContextValue {
  openDetail: (restaurant: Restaurant) => void;
  openEdit: (restaurant: Restaurant) => void;
  openAdd: () => void;
  // Used by the Sheet view's empty-row "+" button: runs the normal search/manual Add
  // flow, but the caller decides what happens on save instead of always opening the
  // detail view -- the Sheet just drops the new row into place, no modal popup.
  openAddInline: (initialQuery: string, onSaved: (restaurant: Restaurant) => void) => void;

  // Cached data, loaded once at login and kept in sync via cache patches + Realtime
  // invalidation (see AuthenticatedShell below) rather than refetched by each consumer.
  restaurants: Restaurant[];
  types: Tag[];
  tags: Tag[];
  areas: Tag[];
  restaurantsError: boolean;
  tagsError: boolean;
  lastSyncedAt: Date | null;

  // Destinations scope the whole app -- restaurants are fetched filtered to
  // activeDestinationId (see fetchRestaurants), not client-side. activeDestinationId
  // is real state set directly by switchDestination (see below), with the ?destination=
  // URL param kept in sync as a best-effort side effect for shareability/reload-safety
  // -- it's not the source of truth, since Next's router.replace has been observed to
  // silently no-op on some iOS Safari sessions.
  destinations: Destination[];
  activeDestinationId: string | null;
  activeDestination: Destination | null;
  destinationsError: boolean;
  // True from the moment switchDestination commits to a different id until that
  // destination's restaurants/tags finish loading (see the effect below) -- drives the
  // full-screen loading overlay so a switch never shows a flash of the previous
  // destination's pins/empty state while the new one's fetch is in flight.
  destinationSwitching: boolean;
  switchDestination: (id: string | null) => void;

  // Force a full refetch of a domain -- used by Settings' "Sync now" button and by
  // Realtime event handlers. Falls back to serving stale cached data on failure.
  syncNow: () => Promise<void>;
  syncRestaurants: () => Promise<void>;
  syncTags: () => Promise<void>;
  syncDestinations: () => Promise<void>;

  // Patch the cache directly from a mutation's own return value/known new state --
  // the default path after a create/update/delete, so most mutations don't need a
  // round trip back to Supabase just to see their own effect reflected everywhere.
  patchRestaurantCache: (restaurant: Restaurant) => void;
  removeRestaurantsCache: (ids: string[]) => void;
  // A fresh object reference every time patchRestaurantCache runs (add, edit, or a
  // favourite toggle) -- lets a view with its own derived per-restaurant cache (e.g.
  // List Card display's photo thumbnails, which aren't part of the Restaurant type)
  // refresh just that one restaurant instead of waiting on the next full reload. Plain
  // `restaurants` array identity isn't enough for this: patching an already-cached
  // restaurant (an edit, not an add) produces a new array but the same id set, so a
  // consumer keyed on ids alone would never notice the patch.
  lastPatchedRestaurant: Restaurant | null;
  patchTagCache: (tag: Tag) => void;
  removeTagFromCache: (kind: TagKind, id: string) => void;
  patchDestinationCache: (destination: Destination) => void;
  removeDestinationFromCache: (id: string) => void;
}

const RestaurantUIContext = createContext<RestaurantUIContextValue | null>(null);

export function useRestaurantUI() {
  const ctx = useContext(RestaurantUIContext);
  if (!ctx) throw new Error("useRestaurantUI must be used within AppShell");
  return ctx;
}

function Loading() {
  return (
    <div className="flex flex-1 items-center justify-center text-sm text-black/50 dark:text-white/50">
      Loading…
    </div>
  );
}

// z-[60]: above every BottomSheet (z-50, see BottomSheet.tsx) so it covers a
// still-closing sheet's transition instead of racing it.
function DestinationSwitchOverlay() {
  return (
    <div className="fixed inset-0 z-[60] flex items-center justify-center bg-white/60 dark:bg-black/60">
      <div className="flex h-20 w-20 items-center justify-center rounded-2xl bg-white shadow-lg dark:bg-zinc-900">
        <CircleNotch size={28} weight="bold" className="animate-spin text-black/50 dark:text-white/50" />
      </div>
    </div>
  );
}

function upsertByIdSortedByName<T extends { id: string; name: string }>(list: T[], item: T): T[] {
  const next = list.filter((x) => x.id !== item.id);
  next.push(item);
  next.sort((a, b) => a.name.localeCompare(b.name));
  return next;
}

// Destinations sort oldest-first (not alphabetically) so the original/default
// destination stays first -- see activeDestinationId's fallback below.
function upsertByIdSortedByCreatedAt<T extends { id: string; created_at: string }>(
  list: T[],
  item: T
): T[] {
  const next = list.filter((x) => x.id !== item.id);
  next.push(item);
  next.sort((a, b) => a.created_at.localeCompare(b.created_at));
  return next;
}

// proxy.ts is the real gate: a signed-out request never reaches a page other than
// /login. This client-side session is still tracked for the per-user remount key below
// and to bounce to /login when a session ends mid-visit (sign-out, revoked refresh).
export function AppShell({ children }: { children: React.ReactNode }) {
  const [session, setSession] = useState<Session | null | undefined>(undefined);
  const pathname = usePathname();
  const router = useRouter();
  const onLoginPage = pathname === "/login";

  useEffect(() => {
    supabase.auth.getSession().then(({ data }) => setSession(data.session));
    const {
      data: { subscription },
    } = supabase.auth.onAuthStateChange((event, s) => {
      // The saved copy of the data belongs to the account: drop it on sign-out.
      if (event === "SIGNED_OUT") clearAllCaches();
      setSession(s);
    });
    return () => subscription.unsubscribe();
  }, []);

  useEffect(() => {
    if (session === null && !onLoginPage) router.replace("/login");
  }, [session, onLoginPage, router]);

  if (onLoginPage) return <>{children}</>;
  if (!session) return <Loading />;

  // Keyed by session.user.id so a different user signing in on the same browser
  // (shared device) always mounts a fresh AuthenticatedShell instance instead of
  // reusing one whose cache belongs to the previous account.
  return (
    <AuthenticatedShell key={session.user.id} userId={session.user.id}>
      {children}
    </AuthenticatedShell>
  );
}

// What the last visit saved for this account (lib/localCache.ts), read once on mount.
interface SavedStart {
  destinations: Destination[] | null;
  types: Tag[] | null;
  // undefined: never saved. null: saved, and the account has no settings row.
  settings: UserSettings | null | undefined;
  syncedAt: string | null;
  versions: SavedVersions;
}

function readSavedStart(userId: string): SavedStart {
  const settings = readCache<{ value: UserSettings | null }>(userId, "settings");
  return {
    destinations: readCache<Destination[]>(userId, "destinations"),
    types: readCache<Tag[]>(userId, "types"),
    settings: settings ? settings.value : undefined,
    syncedAt: readCache<string>(userId, "syncedAt"),
    versions: readCache<SavedVersions>(userId, "versions") ?? { places: {}, destinationTags: {} },
  };
}

// Same order as the initial pick below: URL, account, this device, oldest.
function pickStartDestination(start: SavedStart, destinationParam: string | null): string | null {
  const list = start.destinations ?? [];
  const exists = (id: string | null | undefined): id is string => !!id && list.some((d) => d.id === id);
  if (exists(destinationParam)) return destinationParam;
  if (exists(start.settings?.lastDestinationId)) return start.settings!.lastDestinationId;
  const local = getLastDestinationId();
  if (exists(local)) return local;
  return list[0]?.id ?? null;
}

function AuthenticatedShell({ userId, children }: { userId: string; children: React.ReactNode }) {
  const [sheet, setSheet] = useState<SheetState>(null);
  const isAddSheet = sheet?.kind === "add" || sheet?.kind === "add-inline";
  const pathname = usePathname();
  const router = useRouter();
  const searchParams = useSearchParams();
  const destinationParam = searchParams.get("destination");

  // With a saved copy, everything below starts from it and the map shows at once; the
  // network only fills in what changed (see checkForChanges).
  const [start] = useState(() => {
    const saved = readSavedStart(userId);
    const destinationId = saved.destinations && saved.types ? pickStartDestination(saved, destinationParam) : null;
    const places = destinationId ? readCache<Restaurant[]>(userId, `places:${destinationId}`) : null;
    const destinationTags = destinationId
      ? readCache<{ tags: Tag[]; areas: Tag[] }>(userId, `tags:${destinationId}`)
      : null;
    return { saved, destinationId, places, destinationTags };
  });

  const [restaurants, setRestaurants] = useState<Restaurant[]>(start.places ?? []);
  const [lastPatchedRestaurant, setLastPatchedRestaurant] = useState<Restaurant | null>(null);
  const [types, setTypes] = useState<Tag[]>(start.saved.types ?? []);
  const [tags, setTags] = useState<Tag[]>(start.destinationTags?.tags ?? []);
  const [areas, setAreas] = useState<Tag[]>(start.destinationTags?.areas ?? []);
  const [destinations, setDestinations] = useState<Destination[]>(start.saved.destinations ?? []);
  const [restaurantsError, setRestaurantsError] = useState(false);
  const [tagsError, setTagsError] = useState(false);
  const [destinationsError, setDestinationsError] = useState(false);
  const [lastSyncedAt, setLastSyncedAt] = useState<Date | null>(
    start.saved.syncedAt ? new Date(start.saved.syncedAt) : null
  );
  // Two-stage bootstrap: destinations+types first, then the active destination's
  // places and tags once activeDestinationId is resolved. Both are already done when
  // the saved copy has them.
  const [destinationsAndTypesLoaded, setDestinationsAndTypesLoaded] = useState(
    Boolean(start.saved.destinations && start.saved.types)
  );
  const [initialLoadDone, setInitialLoadDone] = useState(Boolean(start.destinationId && start.places));
  const [destinationSwitching, setDestinationSwitching] = useState(false);

  // Account-level settings (lib/userSettings.ts): undefined while loading, null when
  // there's nothing saved (or it couldn't be loaded). Clustering/appearance get applied
  // by AccountSettingsSync; the destination is only used for the initial pick below,
  // never to yank the map mid-session.
  const [accountSettings, setAccountSettings] = useState<UserSettings | null | undefined>(start.saved.settings);

  // Versions of the saved copy (lib/syncState.ts), kept in a ref and mirrored to storage.
  const versionsRef = useRef<SavedVersions>(start.saved.versions);
  function saveVersions(change: (v: SavedVersions) => void) {
    change(versionsRef.current);
    writeCache(userId, "versions", versionsRef.current);
  }

  function markSynced() {
    const now = new Date();
    setLastSyncedAt(now);
    writeCache(userId, "syncedAt", now.toISOString());
  }

  async function loadSettings(state: SyncState | null) {
    const s = await fetchUserSettings();
    setAccountSettings(s);
    writeCache(userId, "settings", { value: s });
    saveVersions((v) => {
      v.settings = state ? settingsVersion(state) : undefined;
    });
  }

  // First visit only (nothing saved): a hung settings request mustn't hold the app on
  // its loading screen, so after 4s carry on with this device's values.
  useEffect(() => {
    if (start.saved.settings !== undefined) return;
    let cancelled = false;
    const timeout = setTimeout(() => {
      if (!cancelled) setAccountSettings((s) => (s === undefined ? null : s));
    }, 4000);
    fetchSyncState()
      .then((state) => loadSettings(state))
      .finally(() => clearTimeout(timeout));
    return () => {
      cancelled = true;
      clearTimeout(timeout);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  // Falls back to the last destination this account was on (any device), then this
  // device's own last one, then the oldest -- each only if that id still refers to a
  // destination that exists (it may have been deleted since, or nothing's saved yet).
  const accountDestinationId = accountSettings?.lastDestinationId ?? null;
  const lastDestinationId = getLastDestinationId();
  const exists = (id: string | null): id is string => !!id && destinations.some((d) => d.id === id);
  const fallbackDestinationId =
    (exists(accountDestinationId)
      ? accountDestinationId
      : exists(lastDestinationId)
        ? lastDestinationId
        : destinations[0]?.id) ?? null;
  // Real state, not derived from the URL every render -- switchDestination (below)
  // sets this directly so a switch can never get stuck on a URL update that silently
  // fails to commit. Observed directly on an iOS Safari session: raw
  // history.replaceState works fine, but Next's router.replace no-ops after a fresh
  // page load until some unrelated history mutation "wakes" the router back up --
  // after which it works again until the next reload. Rather than chase that, the app
  // no longer depends on the URL update succeeding at all.
  const [activeDestinationId, setActiveDestinationId] = useState<string | null>(start.destinationId);
  const activeDestination = destinations.find((d) => d.id === activeDestinationId) ?? null;

  // Resolve the initial destination once, the first time destinations/URL/localStorage
  // give us something to work with (already done when the saved copy had one).
  useEffect(() => {
    // Waits for the account settings too (bounded by their 4s timeout), so the app
    // doesn't open on this device's stale destination and then jump.
    if (activeDestinationId || !destinationsAndTypesLoaded || accountSettings === undefined) return;
    const initial = destinationParam ?? fallbackDestinationId;
    // eslint-disable-next-line react-hooks/set-state-in-effect
    if (initial) setActiveDestinationId(initial);
  }, [activeDestinationId, destinationsAndTypesLoaded, destinationParam, fallbackDestinationId, accountSettings]);

  // Per-destination caches, so switching back to a destination already visited renders
  // instantly. Refs (not state) since writing them must never itself trigger a render.
  const restaurantCacheRef = useRef<Map<string, Restaurant[]>>(
    new Map(start.destinationId && start.places ? [[start.destinationId, start.places]] : [])
  );
  const tagsCacheRef = useRef<Map<string, Tag[]>>(
    new Map(start.destinationId && start.destinationTags ? [[start.destinationId, start.destinationTags.tags]] : [])
  );
  const areasCacheRef = useRef<Map<string, Tag[]>>(
    new Map(start.destinationId && start.destinationTags ? [[start.destinationId, start.destinationTags.areas]] : [])
  );
  // Lets in-flight async calls (fetch responses, Realtime callbacks) check whether the
  // destination they were fetching for is still the active one by the time they
  // resolve, so a slow response for a destination the user already switched away from
  // can't clobber what's on screen.
  const activeDestinationIdRef = useRef(activeDestinationId);
  useEffect(() => {
    activeDestinationIdRef.current = activeDestinationId;
  }, [activeDestinationId]);

  // Remember this destination as the one to land on next time, here and on the account
  // (so other devices, including the iOS app, open here too). Saves only when the active
  // destination itself changes, and skips the save when it simply came from the account.
  const accountDestinationRef = useRef(accountDestinationId);
  useEffect(() => {
    accountDestinationRef.current = accountDestinationId;
  }, [accountDestinationId]);
  useEffect(() => {
    if (!activeDestinationId) return;
    setLastDestinationId(activeDestinationId);
    if (activeDestinationId === accountDestinationRef.current) return;
    void saveUserSettings({ lastDestinationId: activeDestinationId });
  }, [activeDestinationId]);

  function setPlaces(destinationId: string, rows: Restaurant[]) {
    restaurantCacheRef.current.set(destinationId, rows);
    writeCache(userId, `places:${destinationId}`, rows);
    if (destinationId === activeDestinationIdRef.current) {
      setRestaurants(rows);
      setRestaurantsError(false);
    }
  }

  // Each sync* downloads one kind of data and records which server version it matches.
  // Called without a state (Sheet edits, "Sync now"), it reads one first, so the saved
  // version can never claim more than the download has.
  async function syncRestaurants(
    destinationId: string | null = activeDestinationId,
    state?: SyncState | null
  ) {
    if (!destinationId) return;
    const s = state === undefined ? await fetchSyncState() : state;
    try {
      setPlaces(destinationId, await fetchRestaurants(destinationId));
      saveVersions((v) => {
        v.places[destinationId] = s ? placesVersion(s, destinationId) : undefined;
      });
      markSynced();
    } catch (err) {
      console.error(err);
      if (destinationId === activeDestinationIdRef.current) setRestaurantsError(true);
    }
  }

  // Realtime: a few places changed. Fetch just those rows instead of the destination.
  async function syncRestaurantRows(destinationId: string, ids: string[], state: SyncState) {
    try {
      const rows = await fetchRestaurantsByIds(ids);
      const idSet = new Set(ids);
      const next = (restaurantCacheRef.current.get(destinationId) ?? []).filter((r) => !idSet.has(r.id));
      next.push(...rows.filter((r) => r.destination_id === destinationId));
      next.sort((a, b) => a.name.localeCompare(b.name));
      setPlaces(destinationId, next);
      saveVersions((v) => {
        v.places[destinationId] = placesVersion(state, destinationId);
      });
      markSynced();
    } catch (err) {
      console.error(err);
      await syncRestaurants(destinationId, state);
    }
  }

  // Type is one taxonomy shared by every destination.
  async function syncTypes(state?: SyncState | null) {
    const s = state === undefined ? await fetchSyncState() : state;
    try {
      const ty = await fetchTags("type");
      setTypes(ty);
      writeCache(userId, "types", ty);
      saveVersions((v) => {
        v.types = s?.tags ?? undefined;
      });
      setTagsError(false);
      markSynced();
    } catch (err) {
      console.error(err);
      setTagsError(true);
    }
  }

  // Tags/Area are scoped to a single destination -- same cache + staleness guard as
  // places, so a switch never flashes the previous destination's values.
  async function syncDestinationTags(
    destinationId: string | null = activeDestinationId,
    state?: SyncState | null
  ) {
    if (!destinationId) return;
    const s = state === undefined ? await fetchSyncState() : state;
    try {
      const [ta, a] = await Promise.all([fetchTags("tags", destinationId), fetchTags("area", destinationId)]);
      tagsCacheRef.current.set(destinationId, ta);
      areasCacheRef.current.set(destinationId, a);
      writeCache(userId, `tags:${destinationId}`, { tags: ta, areas: a });
      saveVersions((v) => {
        v.destinationTags[destinationId] = s?.tags ?? undefined;
      });
      if (destinationId === activeDestinationIdRef.current) {
        setTags(ta);
        setAreas(a);
        setTagsError(false);
      }
      markSynced();
    } catch (err) {
      console.error(err);
      if (destinationId === activeDestinationIdRef.current) setTagsError(true);
    }
  }

  // Everything tag-related for the current destination (Settings, Sheet edits).
  async function syncTags(state?: SyncState | null) {
    const s = state === undefined ? await fetchSyncState() : state;
    await Promise.all([syncTypes(s), syncDestinationTags(activeDestinationIdRef.current, s)]);
  }

  async function syncDestinations(state?: SyncState | null) {
    const s = state === undefined ? await fetchSyncState() : state;
    try {
      const data = await fetchDestinations();
      setDestinations(data);
      writeCache(userId, "destinations", data);
      saveVersions((v) => {
        v.destinations = s?.destinations ?? undefined;
      });
      setDestinationsError(false);
      markSynced();
    } catch (err) {
      console.error(err);
      setDestinationsError(true);
    }
  }

  // Settings' "Sync now": download everything, whatever the versions say.
  async function syncNow() {
    const s = await fetchSyncState();
    await Promise.all([
      syncRestaurants(activeDestinationIdRef.current, s),
      syncTags(s),
      syncDestinations(s),
      loadSettings(s),
    ]);
  }

  /**
   * Asks the server what changed (a few hundred bytes) and downloads only that. Runs on
   * load, when the app comes back to the front, when live updates reconnect, and
   * (debounced) after live update events. `changedIds` are the places those events
   * named: when only a few changed, just those rows are fetched.
   */
  async function checkForChanges({ changedIds }: { changedIds?: Set<string> } = {}) {
    const state = await fetchSyncState();
    if (!state) {
      // Can't tell what changed (offline, or the check isn't available): refresh all.
      await syncNow();
      return;
    }
    const v = versionsRef.current;
    const id = activeDestinationIdRef.current;
    const jobs: Promise<void>[] = [];
    if (v.destinations !== state.destinations) jobs.push(syncDestinations(state));
    const tagsChanged = v.types !== state.tags;
    if (tagsChanged) jobs.push(syncTypes(state));
    if (id && v.destinationTags[id] !== state.tags) jobs.push(syncDestinationTags(id, state));
    if (v.settings !== settingsVersion(state)) jobs.push(loadSettings(state));
    if (id && v.places[id] !== placesVersion(state, id)) {
      const ids = changedIds ? [...changedIds] : [];
      if (ids.length > 0 && ids.length <= 5 && !tagsChanged && restaurantCacheRef.current.has(id)) {
        jobs.push(syncRestaurantRows(id, ids, state));
      } else {
        jobs.push(syncRestaurants(id, state));
      }
    }
    await Promise.all(jobs);
    markSynced();
  }
  // Realtime and visibility listeners are set up once, so they call through a ref.
  const checkForChangesRef = useRef(checkForChanges);
  useEffect(() => {
    checkForChangesRef.current = checkForChanges;
  });

  // Local edits update the screen and the saved copy straight away; the next check
  // still picks up the server's version.
  function patchRestaurantCache(restaurant: Restaurant) {
    setRestaurants((prev) => {
      const next = upsertByIdSortedByName(prev, restaurant);
      if (activeDestinationId) {
        restaurantCacheRef.current.set(activeDestinationId, next);
        writeCache(userId, `places:${activeDestinationId}`, next);
      }
      return next;
    });
    setLastPatchedRestaurant(restaurant);
  }

  function removeRestaurantsCache(ids: string[]) {
    const idSet = new Set(ids);
    setRestaurants((prev) => {
      const next = prev.filter((r) => !idSet.has(r.id));
      if (activeDestinationId) {
        restaurantCacheRef.current.set(activeDestinationId, next);
        writeCache(userId, `places:${activeDestinationId}`, next);
      }
      return next;
    });
  }

  function patchTagCache(tag: Tag) {
    const setter = { type: setTypes, tags: setTags, area: setAreas }[tag.kind];
    setter((prev) => upsertByIdSortedByName(prev, tag));
  }

  function removeTagFromCache(kind: TagKind, id: string) {
    const setter = { type: setTypes, tags: setTags, area: setAreas }[kind];
    setter((prev) => prev.filter((t) => t.id !== id));
  }

  function patchDestinationCache(destination: Destination) {
    setDestinations((prev) => upsertByIdSortedByCreatedAt(prev, destination));
  }

  function removeDestinationFromCache(id: string) {
    setDestinations((prev) => prev.filter((d) => d.id !== id));
  }

  function switchDestination(id: string | null) {
    if (id === activeDestinationId) return;
    if (id) setDestinationSwitching(true);
    setActiveDestinationId(id);
  }

  // Destinations, Types and settings: on a first visit download them; with a saved copy
  // only check whether they changed.
  useEffect(() => {
    if (start.saved.destinations && start.saved.types) {
      void fetchSyncState().then((state) => {
        if (!state) return void Promise.all([syncDestinations(null), syncTypes(null), loadSettings(null)]);
        const v = versionsRef.current;
        const jobs: Promise<void>[] = [];
        if (v.destinations !== state.destinations) jobs.push(syncDestinations(state));
        if (v.types !== state.tags) jobs.push(syncTypes(state));
        if (v.settings !== settingsVersion(state)) jobs.push(loadSettings(state));
        return Promise.all(jobs);
      });
      return;
    }
    void fetchSyncState().then((state) =>
      Promise.all([syncDestinations(state), syncTypes(state)]).finally(() => setDestinationsAndTypesLoaded(true))
    );
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  // Keep the URL's ?destination= in sync with activeDestinationId so it stays
  // shareable/reload-safe -- best-effort only (see activeDestinationId above), nothing
  // else depends on this actually committing.
  useEffect(() => {
    if (!activeDestinationId || destinationParam === activeDestinationId) return;
    const params = new URLSearchParams(searchParams.toString());
    params.set("destination", activeDestinationId);
    router.replace(`${pathname}?${params.toString()}`);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeDestinationId, destinationParam]);

  // The active destination's places and tags: shown from memory or the saved copy at
  // once (no spinner when there is one), then downloaded only if the server's version
  // differs from it.
  useEffect(() => {
    if (!destinationsAndTypesLoaded || !activeDestinationId) return;
    const id = activeDestinationId;
    const savedPlaces = restaurantCacheRef.current.get(id) ?? readCache<Restaurant[]>(userId, `places:${id}`);
    const savedTags =
      tagsCacheRef.current.has(id) && areasCacheRef.current.has(id)
        ? { tags: tagsCacheRef.current.get(id)!, areas: areasCacheRef.current.get(id)! }
        : readCache<{ tags: Tag[]; areas: Tag[] }>(userId, `tags:${id}`);
    if (savedPlaces) restaurantCacheRef.current.set(id, savedPlaces);
    if (savedTags) {
      tagsCacheRef.current.set(id, savedTags.tags);
      areasCacheRef.current.set(id, savedTags.areas);
    }
    setRestaurants(savedPlaces ?? []);
    setTags(savedTags?.tags ?? []);
    setAreas(savedTags?.areas ?? []);
    if (savedPlaces) {
      setInitialLoadDone(true);
      setDestinationSwitching(false);
    }
    void fetchSyncState()
      .then((state) => {
        const v = versionsRef.current;
        const jobs: Promise<void>[] = [];
        if (!state || !savedPlaces || v.places[id] !== placesVersion(state, id)) jobs.push(syncRestaurants(id, state));
        if (!state || !savedTags || v.destinationTags[id] !== state.tags) jobs.push(syncDestinationTags(id, state));
        return Promise.all(jobs);
      })
      .finally(() => {
        setInitialLoadDone(true);
        setDestinationSwitching(false);
      });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [destinationsAndTypesLoaded, activeDestinationId]);

  // Coming back to the front (Home Screen app above all): check what changed while
  // away. iOS drops the live connection in the background, so events are missed.
  useEffect(() => {
    let lastCheck = Date.now();
    const onVisible = () => {
      if (document.visibilityState !== "visible" || Date.now() - lastCheck < 10_000) return;
      lastCheck = Date.now();
      void checkForChangesRef.current();
    };
    document.addEventListener("visibilitychange", onVisible);
    return () => document.removeEventListener("visibilitychange", onVisible);
  }, []);

  // Live updates. Events are collected for a moment and handled as one check, since a
  // single save sends one event for the place plus one per tag. Places the events name
  // are fetched on their own; anything else goes through checkForChanges' hashes, so a
  // change in another destination costs only the check.
  useEffect(() => {
    const ids = new Set<string>();
    let unknown = false;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const schedule = (id?: string | null) => {
      if (id) ids.add(id);
      else unknown = true;
      clearTimeout(timer);
      timer = setTimeout(() => {
        const changedIds = unknown ? undefined : new Set(ids);
        ids.clear();
        unknown = false;
        void checkForChangesRef.current({ changedIds });
      }, 800);
    };
    const rowId = (p: { new: unknown; old: unknown }, key: string) =>
      ((p.new as Record<string, string> | null)?.[key] ?? (p.old as Record<string, string> | null)?.[key]) || null;
    let subscribedBefore = false;
    const channel = supabase
      .channel("restaurant-data-sync")
      .on("postgres_changes", { event: "*", schema: "public", table: "restaurants" }, (p) => schedule(rowId(p, "id")))
      .on("postgres_changes", { event: "*", schema: "public", table: "restaurant_tags" }, (p) =>
        schedule(rowId(p, "restaurant_id"))
      )
      .on("postgres_changes", { event: "*", schema: "public", table: "tags" }, () => schedule())
      .on("postgres_changes", { event: "*", schema: "public", table: "destinations" }, () => schedule())
      .subscribe((status) => {
        if (status !== "SUBSCRIBED") return;
        // A reconnect means events may have been missed while it was down.
        if (subscribedBefore) void checkForChangesRef.current();
        subscribedBefore = true;
      });
    return () => {
      clearTimeout(timer);
      supabase.removeChannel(channel);
    };
  }, []);

  if (!initialLoadDone) return <Loading />;

  function handleSaved(restaurant: Restaurant) {
    setSheet({ kind: "detail", restaurant });
    patchRestaurantCache(restaurant);
  }

  return (
    <RestaurantUIContext.Provider
      value={{
        openDetail: (r) => setSheet({ kind: "detail", restaurant: r }),
        openEdit: (r) => setSheet({ kind: "edit", restaurant: r }),
        openAdd: () => setSheet({ kind: "add" }),
        openAddInline: (initialQuery, onSaved) => setSheet({ kind: "add-inline", initialQuery, onSaved }),
        restaurants,
        lastPatchedRestaurant,
        types,
        tags,
        areas,
        restaurantsError,
        tagsError,
        lastSyncedAt,
        destinations,
        activeDestinationId,
        activeDestination,
        destinationsError,
        destinationSwitching,
        switchDestination,
        syncNow,
        syncRestaurants,
        syncTags,
        syncDestinations,
        patchRestaurantCache,
        removeRestaurantsCache,
        patchTagCache,
        removeTagFromCache,
        patchDestinationCache,
        removeDestinationFromCache,
      }}
    >
      <AccountSettingsSync settings={accountSettings} />
      <Header onAdd={() => setSheet({ kind: "add" })} />
      <main className="flex min-h-0 flex-1 flex-col">{children}</main>

      <BottomSheet
        open={sheet !== null}
        onClose={() => setSheet(null)}
        paddingClassName={sheet?.kind === "detail" ? "p-5" : "px-5"}
        // Add place on mobile is a tall sheet stopping 24px below the top safe area, so
        // a sliver of the page shows above it; desktop keeps the centred dialog.
        // Undefined falls back to BottomSheet's defaults.
        heightClassName={
          isAddSheet ? "h-[calc(100dvh-1.5rem-env(safe-area-inset-top))]! sm:h-fit!" : undefined
        }
      >
        {sheet?.kind === "detail" && (
          <RestaurantDetailView
            key={sheet.restaurant.id}
            restaurant={sheet.restaurant}
            onEdit={() => setSheet({ kind: "edit", restaurant: sheet.restaurant })}
            onClose={() => setSheet(null)}
          />
        )}
        {sheet?.kind === "add" && (
          <AddRestaurantFlow onSaved={handleSaved} onClose={() => setSheet(null)} />
        )}
        {sheet?.kind === "edit" && (
          <AddRestaurantFlow
            editing={sheet.restaurant}
            onSaved={handleSaved}
            onClose={() => setSheet(null)}
          />
        )}
        {sheet?.kind === "add-inline" && (
          <AddRestaurantFlow
            initialQuery={sheet.initialQuery}
            onSaved={(r) => {
              setSheet(null);
              sheet.onSaved(r);
            }}
            onClose={() => setSheet(null)}
          />
        )}
      </BottomSheet>

      {destinationSwitching && <DestinationSwitchOverlay />}
    </RestaurantUIContext.Provider>
  );
}
