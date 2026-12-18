@AGENTS.md

# Commonplaces (web)

This file covers the Next.js app in `web/`. Repo-wide rules (layout, shared
`supabase/`, git workflow) are in the root `CLAUDE.md`; paths below are relative to `web/`.

A shared map of favourite restaurants for a small group (<5 people), organised into
destinations (e.g. "Sydney, Australia", "Mexico"). Tap a pin for details, browse as a
list or cards, or maintain everything in a spreadsheet-style grid. Add a restaurant by
searching Google Places (autofills address/phone/hours) or entering it manually.

## Tech Stack

- **Next.js 16 (App Router) + TypeScript + Tailwind v4**, no `src/` dir. Deployed to Vercel.
- **Supabase** (Postgres + Auth + RLS + Storage + Realtime) — the only write path, no
  Google Sheets integration. A spreadsheet-*feel* is provided by the in-app Sheet view
  instead (see UI structure, below), which stays schema-safe because it's still backed
  by RLS.
- **Google Maps JavaScript API** (`@vis.gl/react-google-maps`) renders the map — chosen
  over MapLibre/free tiles because it shares one API family with Places search, at
  negligible cost for <5 users (see Cost, below). Pins are Advanced Markers (needs a
  Map ID), grouped with `@googlemaps/markerclusterer`.
- **Google Places API (New)** — Text Search + Place Details — powers "search to add" and
  destination creation. Called only from server routes (`app/api/places/*/route.ts`),
  never from the browser, so the Places key never ships to the client. The routes
  require a signed-in caller: clients go through `lib/placesApi.ts` (`placesFetch`),
  whose same-origin request carries the Supabase session cookie. `proxy.ts` rejects
  signed-out `/api/*` calls with a 401, and `app/api/places/requireUser.ts` re-checks the
  cookie in the route — an unauthenticated caller can't burn Places quota.
  Search accepts an optional `bias` (circle around the active destination, radius
  `DESTINATION_BIAS_RADIUS_METERS` in `lib/geo.ts`).
- **Auth:** Supabase email/password, tied to the owner's personal email. No magic link,
  sessions are cookie-based via `@supabase/ssr`. `proxy.ts` (Next 16's renamed
  middleware) calls `getClaims()` on every request to verify/refresh the session and
  redirects signed-out visitors to `/login` (`app/login/page.tsx` → `LoginForm`, which
  returns to the `?next=` path after sign-in). Three clients: `lib/supabase.ts`
  (`createBrowserClient`, client components), `lib/supabaseServer.ts`
  (`createServerClient`, one per request, route handlers/Server Components), and the
  inline one in `proxy.ts`. `AppShell` still tracks the session client-side, for the
  per-user remount key and to bounce to `/login` if a session ends mid-visit.
  Sign-in only: there is deliberately no in-app sign-up (RLS grants full write access to
  any authenticated user, so open sign-up would mean open write access). New accounts
  are created from the Supabase dashboard, where "Allow new users to sign up" must also
  stay disabled (the Auth API is reachable with the public anon key regardless of UI).
- **UI components:** shadcn/ui (Radix-based, CLI v4 "nova" preset) — generated into
  `components/ui/` (`sheet`, `alert-dialog`, `context-menu`, `button`) with
  `components.json` + `lib/utils.ts` (`cn`). Adopted for interactive primitives only
  (sheets/dialogs/menus); plain buttons/inputs stay hand-rolled Tailwind for now. One
  local deviation from stock shadcn, preserve it when adding components: icons inside
  `components/ui/*` are swapped from lucide-react (not installed) to Phosphor.
- **Theme:** `next-themes`, toggled from Settings → General (`components/ThemeToggle.tsx`).
  Drives a `.dark` class on `<html>` (`attribute="class"` in the `ThemeProvider` in
  `app/layout.tsx`) rather than relying on `prefers-color-scheme` directly —
  `app/globals.css` has `@custom-variant dark (&:is(.dark *));` (shadcn's normal init
  default) so `dark:` utilities respond to that class; a freshly `npx shadcn add`-ed
  component's CSS edits to globals.css must not revert that to a media-query-based
  variant. "System" still resolves to the same class via `enableSystem`, it isn't a
  separate code path.
- **Colour tokens:** Type tags store one of 9 hue keys (`pink red amber yellow green teal
  cyan blue purple`, `TYPE_PALETTE` in `lib/colorTokens.ts`), not a hex value. Each hue
  resolves to different shades per context (map pin 500, pill 300/700 light/dark) via
  CSS custom properties in `app/globals.css` — use `mapColorVar`/`tagColorVar`/
  `swatchColor`, don't hardcode hex.
- **Fonts:** local `next/font/local` files in `public/fonts/` — General Sans for everything
  (`--font-general-sans`). Headings (h1–h6 and `font-heading`) use it in bold, sentence
  case -- no uppercase.
- **Icons:** `@phosphor-icons/react` — the icon library for the whole app. Import icons
  by name (e.g. `import { Star, Trash } from "@phosphor-icons/react"`) and set `weight`
  (`"regular"` | `"fill"` | `"bold"` etc.) rather than swapping components for
  filled/outline states. Per-Type map icons are chosen from `TAG_ICONS` in `lib/tags.ts`.

## Project Structure

- `app/` — `page.tsx` is the *only* real page: Map/List/Sheet are one route switched by
  `?view=` (see UI structure). `app/list/page.tsx` and `app/sheet/page.tsx` are just
  redirect shims to `/?view=list|sheet` for old bookmarks. `api/places/{search,details}/`
  is the server-only Places proxy. `login/page.tsx` is the sign-in page. `proxy.ts` (repo
  root) is the session refresh + sign-in gate (see Auth). No `src/` dir.
- `components/` — key pieces:
  - `AppShell` — auth gate, `RestaurantUIContext`, the cached data layer + Realtime
    subscription, destination state, and the shared detail/add/edit `BottomSheet`.
  - Views: `MapView` (+ `MapBottomCard`, `MapControlsDrawer`, `MapSearchExpand`),
    `ListView` (+ `ListFilters`), `SheetView`.
  - Add/edit: `AddRestaurantFlow`, `RestaurantForm`, `TagPicker`, `PlaceSearchPicker`
    (shared Places search UI, also used for destinations), `PhotoUploader`.
  - Detail: `RestaurantDetailView`, `RestaurantCardContent`, `TagPills`, `FadeImage`.
  - Chrome: `Header` (tabs, search, mobile menu with build SHA/time footer),
    `DestinationPicker` (switcher modal), `Settings` (category shell) with
    `ThemeToggle`, `DataSyncSettings`, `DestinationSettings`, `TagManager` +
    `TagManagerSection`, `MapSettings`.
  - Primitives: `BottomSheet` (thin wrapper over shadcn's Sheet, keeping the pre-shadcn
    `open`/`onClose` API; pads the bottom safe-area inset), `Dropdown`,
    `DeleteConfirmDialog`, `LoginForm`, `Logo`/`LogoSmall`.
- `components/ui/` — shadcn/ui generated components (edited copies, not vendored verbatim).
- `components/sheet/` — inline-editable cell components used only by the Sheet view
  (`EditableTextCell`, `PriceCell`, `AddressCell`, `FavStar`).
- `lib/` —
  - Data: `supabase.ts` (browser client), `supabaseServer.ts` (per-request server
    client), `supabaseEnv.ts` (URL/key with build-safe placeholders), `restaurants.ts`, `tags.ts` (taxonomy, icons,
    `suggestTagName`), `destinations.ts`, `photos.ts` (Storage + signed-URL cache),
    `sheetPrefs.ts` (per-user Sheet column layout), `types.ts`.
  - Behaviour: `useOptimisticSave.ts` (apply → write → revert-on-error hook used by
    Settings' tag/destination editors), `sort.ts` (List sort + group-by),
    `sheetSort.ts` (Sheet columns/comparators/price parsing), `search.ts`
    (`matchesQuery`), `mapFilters.ts` (`?mapTypes=`/`?mapTags=`/`?mapAreas=`),
    `hours.ts` (open/closed status from Places periods), `view.ts` (`?view=` names).
  - Location: `geocode.ts` (address → coordinates via the Places search route),
    `geo.ts` (distance + destination bias radius), `placesApi.ts` (authed fetch wrapper).
  - Export: `csv.ts`, `kml.ts`.
  - Misc: `preferences.ts` (device-local localStorage prefs: clustering on/off,
    last-active destination), `colorTokens.ts`, `utils.ts` (`cn`).
- `../supabase/migrations/` — schema source of truth (see Data model for what each adds,
  and "What to avoid" for the workflow around it).
- `next.config.ts` — bakes `NEXT_PUBLIC_BUILD_SHA`/`NEXT_PUBLIC_BUILD_TIME` in at build
  time (shown in the mobile menu footer), sets security headers, and allows a LAN IP as
  a dev origin for phone testing (`allowedDevOrigins`).

## Data model

Defined across `../supabase/migrations/`, RLS-gated to `auth.role() = 'authenticated'`
throughout (no per-row ownership; it's a shared list, not multi-tenant) — the one
exception is `sheet_column_prefs`, which is per-user.

- **`destinations`** (`0010`) — a workspace-level scope (city or country) with its own
  `google_place_id`/`lat`/`lng` (so the map can recenter on switch). Every restaurant
  has a mandatory `destination_id`; the app only ever shows/adds restaurants in the
  active destination (`fetchRestaurants(destinationId)` filters server-side). Seeded with
  "Sydney, Australia". Created/renamed/relocated/deleted from Settings → Destination.
  Replaced the old `city` tag kind, which no longer exists.
- **`tags`** + **`restaurant_tags`** (many-to-many). `tags.kind` is the `tag_kind` enum
  `'type' | 'tags' | 'area'` (`0008` renamed the old `'tag'` to `'type'` and added
  `'tags'`; `0010` dropped `'city'`):
  - **Type** (Bakery, Cafe, Casual Eats, Restaurant, Dessert seeded) — the coloured,
    iconed facet. **Global** across destinations (`destination_id` null). The app
    requires 1–3 per restaurant. `color` is a hue key (CHECK constraint, `0011`), `icon`
    a Phosphor name (`0004`).
  - **Tags** (cuisine/food labels, no seed, no colour/icon) and **Area** (required ≥1 in
    the app) — **scoped per destination** (`0012`): `destination_id` set,
    `tags_destination_scope_chk` enforces `(kind = 'type') = (destination_id is null)`.
    Uniqueness is via partial indexes: Type names unique app-wide, Tags/Area names unique
    per destination.
  - All three are user-creatable inline from `TagPicker` and editable/deletable in
    Settings → Tag Manager (usage counts via `countTagUsage`). Cardinality rules (1–3
    types, ≥1 area) live in the app, not the schema.
  - Tag replacement goes through the transactional `replace_restaurant_tags` RPC (`0005`).
- **`restaurants.primary_tag_id`** — separate FK (not part of the join) that drives the
  map pin colour; one of the restaurant's selected Types, auto-picked when there's only
  one (`derivePrimaryTagId`).
- **Location is optional** (`0008`): `lat`/`lng`/`address` are nullable. A restaurant
  with no coordinates still shows in List/Sheet, just gets no map pin.
- `google_place_id` (unique) powers duplicate detection when adding.
- `is_favourite` (`0002`) — plain boolean, set independently of the main edit form via
  `setFavourite`, so saving the form can't clobber it. Star in detail/List/Sheet.
- **`restaurant_photos`** (`0007`) — up to 10 user-uploaded photos per restaurant
  (limit enforced client-side, `MAX_RESTAURANT_PHOTOS`). Files live in the private
  `restaurant-photos` Storage bucket (8 MB, jpeg/png/webp/heic); reads use signed URLs,
  cached module-wide in `lib/photos.ts` so every view reuses the same URL (and the
  browser cache hits). `restaurants.photo_url` is separate and still unused — reserved
  for a future auto-resolved Google Places photo.
- **`sheet_column_prefs`** (`0009`) — per-user Sheet column order/hidden/widths, RLS
  scoped to `auth.uid() = user_id`.
- **Realtime** (`0006`, plus `destinations` in `0010`) — `restaurants`,
  `restaurant_tags`, `tags`, `destinations` are in the `supabase_realtime` publication.
  `restaurant_photos` and `sheet_column_prefs` are not.

Migrations: `0001_init` (schema + seed), `0002_favourites`, `0003_rename_restaurants_tag`
(data fix), `0004_tag_icons`, `0005_replace_restaurant_tags_fn`, `0006_enable_realtime`,
`0007_restaurant_photos`, `0008_type_tags_split_and_optional_location`,
`0009_sheet_column_prefs`, `0010_destinations`, `0011_type_tag_hue_colors`,
`0012_scope_area_tags_to_destination`.

## Data layer and sync

`AppShell`'s `AuthenticatedShell` loads everything once at sign-in and serves it to every
view through `RestaurantUIContext` (`restaurants`, `types`, `tags`, `areas`,
`destinations`, `activeDestination`, …) — views don't fetch on their own.

- Two-stage bootstrap: destinations + types first, then the active destination's
  restaurants + Tags/Area. Restaurants and scoped tags are cached per destination in
  refs, so switching back to a visited destination renders instantly while a background
  sync refreshes it.
- After a mutation, patch the cache from the mutation's own result
  (`patchRestaurantCache`, `removeRestaurantsCache`, `patchTagCache`,
  `patchDestinationCache`, …) rather than refetching. `lastPatchedRestaurant` lets a view
  with its own derived cache (e.g. Card thumbnails) refresh one row.
- One Realtime channel (`restaurant-data-sync`) triggers `syncRestaurants`/`syncTags`/
  `syncDestinations` on any change from another device. Settings → General has a manual
  "Sync now" with last-synced time.
- `activeDestinationId` is real React state set by `switchDestination`; the
  `?destination=` param is kept in sync best-effort only, because Next's
  `router.replace` was observed silently no-op'ing on iOS Safari. Initial pick: URL →
  last-used on this device (`preferences.ts`) → oldest destination. A full-screen
  overlay covers the switch until the new destination's data loads.
- In-flight responses check they're still for the active destination before writing, so
  a slow fetch can't clobber the screen after a switch.

## Why Supabase, not Google Sheets

Sheets has no schema enforcement, no real auth model (anyone with the edit link can
change anything), no geospatial query support, and silent-overwrite risk on concurrent
edits. Supabase gives real constraints, RLS-scoped access, and PostGIS-ready geo indexing,
for the same $0 cost at this scale.

## Cost

Google Maps Platform's Essentials tier (Maps JS SDK, Places Autocomplete/Details) is free
up to ~10,000 calls/API/month. At <5 users this should stay $0/month. Still requires a
billing account on file — set a small budget alert and restrict both API keys (HTTP
referrer for the Maps key, API restriction only for the server-only Places key).
Sheet's address auto-geocode reuses this same Places search call rather than adding a
separate Geocoding API — no new cost line to track. Supabase Storage for photos stays
within the free tier at this scale.

## UI structure

Three views behind one segmented control (Map / List / Sheet) on a **single route**,
switched by `?view=map|list|sheet`. Each view mounts on first visit and then stays
mounted; inactive ones are hidden with `invisible` (visibility:hidden), not
`display:none`, so state (map camera, scroll, Sheet selection, in-progress edits)
survives tab switches and Google Maps never hits its grey-tiles-on-reveal bug. Tab links
use `replace` so switching tabs doesn't pile up history entries (iOS edge-swipe-back).
Every view's URL params are uniquely named (`?types=` vs `?sheetTypes=` vs `?mapTypes=`)
and carried across tab switches. One shared search bar (`?q=`), one global "+ Add"
button, and a destination switcher (`DestinationPicker` modal; inside the mobile menu on
small screens).

Wireframe: https://claude.ai/code/artifact/b78f30b8-062e-4169-b6c4-0352a6ff8691

- **Map** (`components/MapView.tsx`) — Advanced Marker pins coloured/iconed by the
  primary Type; clustered via `@googlemaps/markerclusterer` (neutral cluster pins,
  toggleable per device in Settings → Map). Tapping a pin selects it and shows
  `MapBottomCard` (floating on desktop, bottom sheet on mobile), with camera moves that
  offset for the card's real rendered height. `MapControlsDrawer` floats Type/Tags/Area
  filters over the map (`?mapTypes=`/`?mapTags=`/`?mapAreas=`), and the map fits to the
  filtered set when filters change. Also: fit-all-pins reset, locate-me (two-tap zoom;
  shows "outside this destination" if you're too far away), recenter on destination
  switch, and `?place=<id>` deep links that pan to and select a restaurant (used by
  List/Sheet "Go to place"). The map div is `touch-none` so map pinch doesn't zoom the
  page.
- **List** (`components/ListView.tsx`) — browsing-oriented. Two displays (`?listLayout=`):
  rows (name + meta line, ★ for favourites) or Cards with photo thumbnails. Items capped
  at `max-w-[800px]` and centred; the toolbar stays full-width.
  - *Filter* (`ListFilters`, also reused by Sheet) — Type/Tags/Area pills (OR within a
    facet, AND across) plus favourites-only; `?types=`/`?tags=`/`?areas=`/`?fav=`.
  - *Sort* (`lib/sort.ts`, `?sort=`) — Name A–Z/Z–A, Recently added, Recently edited,
    Price, Favourites first.
  - *Group by* (`?groupBy=`) — none/Type/Tags/Area, independent of sort; renders
    sub-headings, a restaurant in several groups is duplicated under each, trailing
    "No …" group catches the rest.
  - Right-click a row for "View on map" / "Delete" (confirm dialog). Loading skeleton; a
    distinct empty state vs "no matches".
- **Sheet** (`components/SheetView.tsx`) — edit-focused spreadsheet view.
  - *Columns*: Fav, Name, Type, Tags, Area, Address, Lat, Lng, Phone, Website, Price,
    Notes, Added, Updated. Reorderable (drag headers), hideable ("Columns" menu),
    resizable, with an optional proportional-widths mode — saved per user in
    `sheet_column_prefs`. Sticky bold header.
  - *Cell editing* — text/price inline; Type/Tags/Area open a `TagPicker` popover; Fav
    toggles instantly. Added/Updated are read-only.
  - *Address* edits silently re-geocode via `lib/geocode.ts` (biased to the active
    destination); an unresolved address keeps the old coordinates and shows a warning
    icon linking to the full edit form.
  - *Filter* via the shared `ListFilters` (`?sheetTypes=`/`?sheetTags=`/`?sheetAreas=`/
    `?sheetFav=`); *sort* by clicking headers (`?sheetSort=`/`?sheetDir=`).
  - *Selection/delete* — checkboxes + Delete action bar behind a confirm dialog;
    right-click a row for "Go to place" / "Delete".
  - *Empty trailing row* — typing a Name and pressing "+" launches the Add flow with that
    text prefilled (`openAddInline`); saving drops the row in place without opening the
    detail modal.
  - *Paste* — tab-separated values pasted into a text-input cell cascade across
    following cells/rows. Type/Tags/Area paste text is comma-separated names and
    auto-creates missing ones. Can't spawn new rows.
  - *Export* — CSV and KML (`lib/csv.ts`, `lib/kml.ts`) of the current destination's
    restaurants, from the Sheet toolbar. KML imports into Google My Maps/Earth.
- **Add/Edit** (`AddRestaurantFlow` + `RestaurantForm` + `TagPicker`) — one shared flow
  for search-to-autofill (Places search biased to the active destination), "add
  manually," and editing. Save is gated on: name, 1–3 Types, ≥1 Area, and no photo
  upload in progress. Location is optional. Photos (up to 10) upload straight to Storage
  via `PhotoUploader` and are linked to the restaurant on save. Places' `primaryType`
  only *prefills the Type search box* (`suggestTagName`) — it never selects or creates a
  tag. Duplicate detection matches on `google_place_id` before the form opens. The edit
  form has a Delete button.
- **Detail** (`RestaurantDetailView`) — photo gallery, open/closed status from
  `opening_hours` (`lib/hours.ts`), tags, contact info, favourite star, edit.
- **Settings** — gear icon in `Header`, a `BottomSheet` with a category rail on desktop
  and master-detail drill-in on mobile (`components/Settings.tsx`):
  - *General* — Appearance (Light/Dark/System) + Data sync ("Sync now").
  - *Destination* — rename, relocate (via Places), delete the active destination.
  - *Tag Manager* — rename/recolour/re-icon/delete Types, Tags, Areas, with usage counts;
    edits are optimistic (`useOptimisticSave`).
  - *Map* — marker clustering on/off (device-local).

## Mobile / iOS notes

The app is used heavily on iPhone Safari; several past bugs came from this, so preserve:

- `viewportFit: "cover"` in `app/layout.tsx` — every top/bottom-anchored fixed or sticky
  element must pad with `env(safe-area-inset-top/bottom)` (Header, mobile menu,
  `BottomSheet`, `MapSearchExpand`).
- Page-wide pinch zoom is **not** disabled in the viewport (that broke fixed layout on
  iOS); the map div uses `touch-none` instead.
- Inputs must render at ≥16px to avoid iOS focus-zoom — keep that override out of a CSS
  `@layer` so Tailwind utilities can't undercut it.
- Dropdown panels must not be clipped by scrollable ancestors (see `Dropdown`).

## Known simplifications (intentional, not bugs)

- No structured opening-hours editor yet — Places autofill populates it, manual entry
  leaves it null. A proper per-day hours editor is a fast-follow.
- `restaurants.photo_url` is unused (user photos live in `restaurant_photos`).
- Destination recenter uses a fixed zoom from a single point — a country-sized
  destination looks too zoomed-in. Fixing it needs Places viewport bounds, not stored yet.
- A paste can't *originate* on Fav/Type/Tags/Area cells (not real text inputs) — only
  text-input columns can be the anchor, though a wide paste from one still reaches them.
  Sheet's "needs review" flag for a failed geocode is in-memory only.
- Sheet's empty trailing row only has its Name cell editable pre-save (plus "+"). This
  was a unilateral scope call, not a confirmed decision — flag if you want every cell
  draftable before save.
- Photo count limit (10) and Type/Area cardinality are enforced client-side only.
- No test suite (`package.json` has dev/build/start/lint only).
- Node locally is v20.14; Supabase's JS packages prefer v22+ (warning only, not blocking).

## Coding conventions

- No code comments unless they explain a non-obvious *why* (a workaround, a subtle
  invariant) — see e.g. the `primary_tag_id` and palette comments in `lib/tags.ts`/the
  migrations. Don't add comments that just restate what the code does.
- Tailwind utility-first throughout, always pairing light/dark variants (`dark:` classes)
  rather than a separate theme stylesheet.
- Shared cross-view state (auth session, cached data, active destination, open sheet)
  goes through `RestaurantUIContext` in `AppShell`, not prop-drilling or a separate
  state library. Device-local UI prefs go in `lib/preferences.ts` (localStorage +
  `useSyncExternalStore`), not Supabase.
- View-level UI state that should survive reload/sharing goes in uniquely-named URL
  params, updated with `router.replace`.
- Supabase reads/writes go through `lib/*.ts` helper functions (`fetchRestaurants`,
  `createTag`, etc.) — components don't call the Supabase client directly. After a
  write, patch the `AppShell` cache rather than refetching.

## What Claude should know

- This is **not** the Next.js you know from training data — read `@AGENTS.md` and the
  docs it points to before assuming an API/convention.
- The real security boundary is Postgres RLS. `proxy.ts` is a convenience gate (no
  logged-out flash, no anonymous Places calls), not a substitute for RLS. Follow
  Supabase's `@supabase/ssr` rules there: nothing between `createServerClient` and
  `getClaims()`, never `getSession()` in server code, and return the proxy's own
  response (or copy its cookies + cache headers onto a redirect).
- Any new table needs RLS enabled + policies in its migration, and must be added to the
  `supabase_realtime` publication if other devices should see changes live.
- New Tags/Area rows need a `destination_id`; Type rows must not have one (DB CHECK).
- `@vis.gl/react-google-maps`'s `<Map>` component silently drops its own default
  `width:100%; height:100%` styling the moment you pass it a `className` — if the map
  ever goes blank/zero-height again, check the height chain (`html`/`body`/`main` all
  need a *definite* height, not just `min-height`) before assuming it's a JS crash.
- Never hide a view with `display:none`/`hidden` in `app/page.tsx` — it breaks the map.
- Always ask before deleting anything non-trivial (files, DB rows, migrations).
- Prefer simple, boring solutions over clever ones — this is a small app for <5 people,
  not a platform.
- Don't launch the dev server and drive the UI (Playwright/chromium-cli, screenshots,
  etc.) unless asked — for a simple change, run the build/typecheck and hand it off for
  the user to try themselves; for a more in-depth or risky change, ask first whether they
  want you to test it or will verify it themselves, rather than testing automatically.

## What to avoid

- Don't install new packages without asking first.
- Don't run ad-hoc schema changes against Supabase directly (SQL editor, one-off
  `ALTER TABLE`s) — every schema change goes into a new `../supabase/migrations/NNNN_*.sql`
  file so the migration history stays the source of truth.
- Never touch, print, or commit `.env*` files (all git-ignored except `.env*.example`,
  which must only ever contain empty placeholders — see `.env.local.example`).

## Github workflow

- Never commit or push automatically — only on explicit instruction, each time.
- Before pushing: check the diff for bugs and security risks (leaked secrets, RLS gaps,
  server-only keys accidentally reachable from client code, Storage bucket policies).
- When committing, summarize what changed and why in the commit message, not just what
  files touched.

## Setup checklist

1. Copy `.env.local.example` to `.env.local` and fill in Supabase + Google keys.
2. Run every file in `../supabase/migrations/` against the Supabase project, in order
   (SQL editor or Supabase CLI). `0007` creates the `restaurant-photos` Storage bucket
   and its policies; `0006`/`0010` enable Realtime on the shared tables.
3. In Google Cloud Console: enable Maps JavaScript API + Places API (New), create a Map ID
   for Advanced Markers (set it as `NEXT_PUBLIC_GOOGLE_MAPS_MAP_ID`), restrict the two
   keys as described in `.env.local.example`.
4. Create each member's account from the Supabase dashboard (Auth → Users → Add user),
   and keep "Allow new users to sign up" disabled there — the in-app form is sign-in
   only, no invite system.
5. For testing on a phone against the dev server, add its LAN IP to
   `allowedDevOrigins` in `next.config.ts`.
