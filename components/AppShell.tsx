"use client";

import { createContext, useContext, useEffect, useRef, useState } from "react";
import { usePathname, useRouter, useSearchParams } from "next/navigation";
import type { Session } from "@supabase/supabase-js";
import { CircleNotch } from "@phosphor-icons/react";
import { supabase } from "@/lib/supabase";
import { fetchRestaurants } from "@/lib/restaurants";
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
    } = supabase.auth.onAuthStateChange((_event, s) => setSession(s));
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
  return <AuthenticatedShell key={session.user.id}>{children}</AuthenticatedShell>;
}

function AuthenticatedShell({ children }: { children: React.ReactNode }) {
  const [sheet, setSheet] = useState<SheetState>(null);
  const isAddSheet = sheet?.kind === "add" || sheet?.kind === "add-inline";
  const pathname = usePathname();
  const router = useRouter();
  const searchParams = useSearchParams();

  const [restaurants, setRestaurants] = useState<Restaurant[]>([]);
  const [lastPatchedRestaurant, setLastPatchedRestaurant] = useState<Restaurant | null>(null);
  const [types, setTypes] = useState<Tag[]>([]);
  const [tags, setTags] = useState<Tag[]>([]);
  const [areas, setAreas] = useState<Tag[]>([]);
  const [destinations, setDestinations] = useState<Destination[]>([]);
  const [restaurantsError, setRestaurantsError] = useState(false);
  const [tagsError, setTagsError] = useState(false);
  const [destinationsError, setDestinationsError] = useState(false);
  const [lastSyncedAt, setLastSyncedAt] = useState<Date | null>(null);
  // Two-stage bootstrap: destinations+types load first (no destination dependency --
  // type is one taxonomy shared by every destination), then restaurants and the active
  // destination's own tags/area load once activeDestinationId is resolved -- see the
  // effects below. initialLoadDone only flips once both stages have completed once.
  const [destinationsAndTypesLoaded, setDestinationsAndTypesLoaded] = useState(false);
  const [initialLoadDone, setInitialLoadDone] = useState(false);
  const [destinationSwitching, setDestinationSwitching] = useState(false);

  // Account-level settings (lib/userSettings.ts): undefined while loading, null when
  // there's nothing saved (or it couldn't be loaded). Refetched whenever the app comes
  // back to the foreground, so a change made on another device shows up here without a
  // reload -- clustering/appearance get applied by AccountSettingsSync; the destination
  // is only used for the initial pick below, never to yank the map mid-session.
  const [accountSettings, setAccountSettings] = useState<UserSettings | null | undefined>(undefined);
  useEffect(() => {
    let cancelled = false;
    const load = () => {
      // A hung request mustn't hold the app on its loading screen: after 4s carry on
      // with this device's values (a late response still applies when it lands).
      const timeout = setTimeout(() => {
        if (!cancelled) setAccountSettings((s) => (s === undefined ? null : s));
      }, 4000);
      fetchUserSettings()
        .then((s) => {
          if (!cancelled) setAccountSettings(s);
        })
        .finally(() => clearTimeout(timeout));
    };
    load();
    const onVisible = () => {
      if (document.visibilityState === "visible") load();
    };
    document.addEventListener("visibilitychange", onVisible);
    return () => {
      cancelled = true;
      document.removeEventListener("visibilitychange", onVisible);
    };
  }, []);

  const destinationParam = searchParams.get("destination");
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
  const [activeDestinationId, setActiveDestinationId] = useState<string | null>(null);
  const activeDestination = destinations.find((d) => d.id === activeDestinationId) ?? null;

  // Resolve the initial destination once, the first time destinations/URL/localStorage
  // give us something to work with -- mirrors the old URL-param-then-last-used-then-
  // oldest fallback chain, but only runs while nothing's been picked yet this session.
  useEffect(() => {
    // Waits for the account settings too (bounded by their 4s timeout), so the app
    // doesn't open on this device's stale destination and then jump.
    if (activeDestinationId || !destinationsAndTypesLoaded || accountSettings === undefined) return;
    const initial = destinationParam ?? fallbackDestinationId;
    // eslint-disable-next-line react-hooks/set-state-in-effect
    if (initial) setActiveDestinationId(initial);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeDestinationId, destinationsAndTypesLoaded, destinationParam, fallbackDestinationId, accountSettings]);

  // Per-destination restaurant cache, so switching back to a destination already
  // visited this session renders instantly from cache instead of waiting on a fresh
  // network round trip -- syncRestaurants still runs in the background to refresh it.
  // A ref (not state) since writing it must never itself trigger a render.
  const restaurantCacheRef = useRef<Map<string, Restaurant[]>>(new Map());
  // Same pattern for the active destination's own Tags/Area lists, now that those are
  // scoped per destination too -- see syncDestinationTags below.
  const tagsCacheRef = useRef<Map<string, Tag[]>>(new Map());
  const areasCacheRef = useRef<Map<string, Tag[]>>(new Map());
  // Lets in-flight async calls (fetch responses, Realtime callbacks) check whether the
  // destination they were fetching for is still the active one by the time they
  // resolve, so a slow response for a destination the user already switched away from
  // can't clobber what's on screen.
  const activeDestinationIdRef = useRef(activeDestinationId);
  useEffect(() => {
    activeDestinationIdRef.current = activeDestinationId;
  }, [activeDestinationId]);

  // Remember this destination as the one to land on next time (next tab switch,
  // reload, or sign-in on this device) -- runs for every change, including the
  // canonicalization effect's own first write, so it stays current even if the
  // previously-remembered destination was deleted out from under it.
  // Also saved to the account, so every other device (including the iOS Home Screen
  // app, which has its own localStorage) opens here next time.
  // Saves only when the active destination itself changes -- a refetched account value
  // (another device's newer choice, seen on foregrounding) must not be overwritten by
  // this device just for being open. The very first pick skips the save when it simply
  // came from the account.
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

  async function syncRestaurants(destinationId: string | null = activeDestinationId) {
    if (!destinationId) return;
    try {
      const data = await fetchRestaurants(destinationId);
      restaurantCacheRef.current.set(destinationId, data);
      if (destinationId === activeDestinationIdRef.current) {
        setRestaurants(data);
        setRestaurantsError(false);
      }
      setLastSyncedAt(new Date());
    } catch (err) {
      console.error(err);
      if (destinationId === activeDestinationIdRef.current) setRestaurantsError(true);
    }
  }

  // Type is one taxonomy shared by every destination -- fetched once, no destination
  // dependency.
  async function syncTypes() {
    try {
      const ty = await fetchTags("type");
      setTypes(ty);
      setTagsError(false);
      setLastSyncedAt(new Date());
    } catch (err) {
      console.error(err);
      setTagsError(true);
    }
  }

  // Tags/Area are scoped to a single destination -- mirrors syncRestaurants' cache +
  // staleness-guard pattern so a destination switch never flashes the previous
  // destination's values while the fresh fetch is in flight.
  async function syncDestinationTags(destinationId: string | null = activeDestinationId) {
    if (!destinationId) return;
    try {
      const [ta, a] = await Promise.all([fetchTags("tags", destinationId), fetchTags("area", destinationId)]);
      tagsCacheRef.current.set(destinationId, ta);
      areasCacheRef.current.set(destinationId, a);
      if (destinationId === activeDestinationIdRef.current) {
        setTags(ta);
        setAreas(a);
        setTagsError(false);
      }
      setLastSyncedAt(new Date());
    } catch (err) {
      console.error(err);
      if (destinationId === activeDestinationIdRef.current) setTagsError(true);
    }
  }

  // Combined refresh for consumers that just want "everything tag-related, current
  // destination" -- Settings' "Sync now", and Realtime tag-change handling below.
  async function syncTags() {
    await Promise.all([syncTypes(), syncDestinationTags()]);
  }

  async function syncDestinations() {
    try {
      const data = await fetchDestinations();
      setDestinations(data);
      setDestinationsError(false);
      setLastSyncedAt(new Date());
    } catch (err) {
      console.error(err);
      setDestinationsError(true);
    }
  }

  async function syncNow() {
    await Promise.all([syncRestaurants(), syncTags(), syncDestinations()]);
  }

  function patchRestaurantCache(restaurant: Restaurant) {
    setRestaurants((prev) => {
      const next = upsertByIdSortedByName(prev, restaurant);
      if (activeDestinationId) restaurantCacheRef.current.set(activeDestinationId, next);
      return next;
    });
    setLastPatchedRestaurant(restaurant);
  }

  function removeRestaurantsCache(ids: string[]) {
    const idSet = new Set(ids);
    setRestaurants((prev) => {
      const next = prev.filter((r) => !idSet.has(r.id));
      if (activeDestinationId) restaurantCacheRef.current.set(activeDestinationId, next);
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

  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect
    Promise.all([syncDestinations(), syncTypes()]).finally(() => setDestinationsAndTypesLoaded(true));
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

  useEffect(() => {
    if (!destinationsAndTypesLoaded || !activeDestinationId) return;
    // Render whatever's cached for this destination immediately (empty if we've never
    // fetched it) so a destination switch never shows the previous destination's rows
    // while the fresh fetch below is in flight -- see restaurantCacheRef/tagsCacheRef/
    // areasCacheRef above.
    // eslint-disable-next-line react-hooks/set-state-in-effect
    setRestaurants(restaurantCacheRef.current.get(activeDestinationId) ?? []);
    // eslint-disable-next-line react-hooks/set-state-in-effect
    setTags(tagsCacheRef.current.get(activeDestinationId) ?? []);
    // eslint-disable-next-line react-hooks/set-state-in-effect
    setAreas(areasCacheRef.current.get(activeDestinationId) ?? []);
    Promise.all([syncRestaurants(activeDestinationId), syncDestinationTags(activeDestinationId)]).finally(() => {
      setInitialLoadDone(true);
      setDestinationSwitching(false);
    });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [destinationsAndTypesLoaded, activeDestinationId]);

  useEffect(() => {
    const channel = supabase
      .channel("restaurant-data-sync")
      .on("postgres_changes", { event: "*", schema: "public", table: "restaurants" }, () => syncRestaurants())
      .on(
        "postgres_changes",
        { event: "*", schema: "public", table: "restaurant_tags" },
        () => syncRestaurants()
      )
      .on("postgres_changes", { event: "*", schema: "public", table: "tags" }, () => syncTags())
      .on("postgres_changes", { event: "*", schema: "public", table: "destinations" }, () => syncDestinations())
      .subscribe();
    return () => {
      supabase.removeChannel(channel);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeDestinationId]);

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
