"use client";

import { memo, useCallback, useEffect, useMemo, useRef, useState, type RefObject } from "react";
import { APIProvider, Map, AdvancedMarker, useMap, useAdvancedMarkerRef } from "@vis.gl/react-google-maps";
import { MarkerClusterer, type Cluster, type Renderer } from "@googlemaps/markerclusterer";
import { Compass, Funnel, GpsFix, Target, Warning } from "@phosphor-icons/react";
import { PHOSPHOR_ICON_MAP, tagIcon, tagMapColor } from "@/lib/tags";
import { useClusteringEnabled } from "@/lib/preferences";
import { DESTINATION_BIAS_RADIUS_METERS, distanceMeters, nearestRadiusMeters } from "@/lib/geo";
import { useRestaurantUI } from "./AppShell";
import { MapControlsDrawer } from "./MapControlsDrawer";
import { MapBottomCard } from "./MapBottomCard";
import { DestinationButton } from "./DestinationButton";
import { DoubleTapDragZoom } from "./DoubleTapDragZoom";
import { matchesFilters } from "./ListFilters";
import type { Restaurant } from "@/lib/types";
import type { Destination } from "@/lib/destinations";

// Shared zoom for both "pan to a selected pin" and "locate me" -- street scale
// (~4m/px, so a phone-width viewport spans roughly 1.5km). Exported so
// MapBottomCard's "Locate on map" button (re-centering on the already-selected
// restaurant, e.g. after the user pans away) can re-run the same camera move as
// a marker click, rather than a second hand-rolled zoom constant.
export const FOCUS_ZOOM = 16;
// Fixed recenter zoom on a destination switch -- a bit wider than a single-restaurant
// focus so a whole city reads reasonably, though a country-sized destination (e.g.
// "Mexico") will still look too zoomed-in at this level. Getting that right needs
// Google's viewport bounds (not just a point), which isn't stored yet -- see the
// destinations table/Places search route if this becomes worth fixing properly.
const DESTINATION_ZOOM = 14;
// Type-safety fallback only -- AuthenticatedShell (see AppShell.tsx) never renders
// MapView until activeDestination has resolved, so this never actually surfaces.
const FALLBACK_CENTER = { lat: -33.8688, lng: 151.2093 };
// fitBounds zooms all the way to street level for a single-restaurant match (a
// zero-area box) -- cap it at roughly suburb scale instead.
const FIT_MAX_ZOOM = 16;
// Floor for ResetViewButton's fit-to-all-pins zoom -- stops the reset from swinging
// out to a country/globe view when pins are very spread out (or one has a bad
// coordinate), landing no wider than roughly a metro area.
const RESET_MIN_ZOOM = DESTINATION_ZOOM - 4;

// Imperatively pans/zooms once both the map instance and the selected restaurant are
// ready -- can't just use a smarter defaultCenter/defaultZoom, since the restaurant
// list (and therefore which one matches a `?place=` deep link) loads asynchronously
// after the Map has already mounted at its default view. Covers every way a restaurant
// becomes selected (a marker tap setting selectedId, or the deep link), not just the
// deep-link case -- RestaurantMarker's onClick used to also pan directly, but centralizing
// it here means the vertical-offset math below (see animateFocusOnRestaurant) only has
// to live in one place. Keyed on the id, not the restaurant object -- `restaurants` is
// replaced wholesale on every background refresh (see the memo comment on
// RestaurantMarker above), so keying on identity would re-pan on every unrelated poll
// while a pin stays selected.
function PanToSelectedRestaurant({
  restaurant,
  desktopCardRef,
  mobileCardRef,
}: {
  restaurant: Restaurant | null;
  desktopCardRef: RefObject<HTMLDivElement | null>;
  mobileCardRef: RefObject<HTMLDivElement | null>;
}) {
  const map = useMap();
  useEffect(() => {
    if (!map || !restaurant) return;
    // Only one of the two MapBottomCard instances is ever actually visible at a given
    // viewport width (the other is `display:none` via the hidden md:block/md:hidden
    // wrappers in MapView below, which collapses its rect to zero) -- picking whichever
    // has real height is what makes this respond to the current breakpoint.
    const desktopRect = desktopCardRef.current?.getBoundingClientRect();
    const overlayEl = desktopRect && desktopRect.height > 0 ? desktopCardRef.current : mobileCardRef.current;
    animateFocusOnRestaurant(map, restaurant, overlayEl);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [map, restaurant?.id]);
  return null;
}

// Recenters when the active destination actually changes (switching from the switcher,
// not the initial mount -- defaultCenter/defaultZoom on <Map> already placed it there,
// see MapView below). Jumps instantly rather than animating like the other camera
// moves in this file -- a destination switch is a full change of city/context, not a
// pan within the same one, so an eased tween across the intervening ocean/continent
// just reads as a slow crossfade rather than useful motion.
function RecenterOnDestinationChange({ destination }: { destination: Destination }) {
  const map = useMap();
  const isFirst = useRef(true);
  useEffect(() => {
    if (isFirst.current) {
      isFirst.current = false;
      return;
    }
    if (!map || destination.lat == null || destination.lng == null) return;
    map.moveCamera({ center: { lat: destination.lat, lng: destination.lng }, zoom: DESTINATION_ZOOM });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [map, destination.id]);
  return null;
}

// Recenters/zooms to fit every currently tag/area-filtered restaurant whenever the
// active filter set changes -- e.g. picking "Bakery" fits the map to just the
// bakeries. Keyed off a sorted id string rather than the `restaurants` array itself
// so it doesn't refire on every render (filtered is a fresh array each time). Skipped
// entirely when no tag/area filter is active, so clearing filters doesn't yank the
// viewport back to some default -- it just leaves the map where the user left it.
function FitToFilter({ active, restaurants }: { active: boolean; restaurants: GeoRestaurant[] }) {
  const map = useMap();
  const key = restaurants
    .map((r) => r.id)
    .sort()
    .join(",");
  useEffect(() => {
    if (!map || !active || restaurants.length === 0) return;
    const bounds = new google.maps.LatLngBounds();
    restaurants.forEach((r) => bounds.extend({ lat: r.lat, lng: r.lng }));
    animateFitBounds(map, bounds);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [map, active, key]);
  return null;
}

// The first view once the (async) restaurant list resolves: centred on the user, zoomed
// out just far enough to show their nearest INITIAL_NEARBY_COUNT pins (same maths as the
// locate button's "nearby" step). When location is unavailable, denied, slow, or outside
// this destination, it opens on the destination's own point at DESTINATION_ZOOM instead
// (see fitAll below). Runs at most
// once per mount (`done`), so it never fights the user's own panning afterwards, and is
// skipped when a filter is active (FitToFilter owns the fit) or the map is deep-linking
// to one place (PanToSelectedRestaurant owns it).
//
// No double jump: the camera stays on the destination's default centre while the
// location request is in flight, then makes exactly one move -- to the user, or to the
// destination if the fix doesn't arrive within INITIAL_LOCATION_TIMEOUT_MS. A fix that lands
// after the fallback has already run is ignored.
const INITIAL_NEARBY_COUNT = 20;
const INITIAL_LOCATION_TIMEOUT_MS = 4000;

function InitialView({
  restaurants,
  destination,
  skip,
  onNearby,
}: {
  restaurants: GeoRestaurant[];
  destination: Destination | null;
  skip: boolean;
  onNearby: (position: { lat: number; lng: number }) => void;
}) {
  const map = useMap();
  const done = useRef(false);
  const hasData = restaurants.length > 0;
  const latest = useRef({ restaurants, destination, onNearby });
  useEffect(() => {
    latest.current = { restaurants, destination, onNearby };
  });

  useEffect(() => {
    if (done.current || !map || skip || !hasData) return;
    done.current = true;
    let settled = false;

    // No usable location: open on the destination's own point (picked via Google search
    // when the destination was created) at the default city zoom. Only a destination
    // without stored coordinates falls back to fitting every pin.
    function fitAll() {
      if (settled || !map) return;
      settled = true;
      const dest = latest.current.destination;
      if (dest?.lat != null && dest?.lng != null) {
        animateCameraTo(map, { lat: dest.lat, lng: dest.lng, zoom: DESTINATION_ZOOM });
        return;
      }
      const bounds = new google.maps.LatLngBounds();
      latest.current.restaurants.forEach((r) => bounds.extend({ lat: r.lat, lng: r.lng }));
      animateFitBounds(map, bounds);
    }

    if (!navigator.geolocation) {
      fitAll();
      return;
    }
    const timeout = setTimeout(fitAll, INITIAL_LOCATION_TIMEOUT_MS);
    navigator.geolocation.getCurrentPosition(
      (position) => {
        if (settled || !map) return;
        clearTimeout(timeout);
        const point = { lat: position.coords.latitude, lng: position.coords.longitude };
        const { restaurants: pins, destination: dest } = latest.current;
        const outside =
          dest?.lat != null &&
          dest?.lng != null &&
          distanceMeters(point, { lat: dest.lat, lng: dest.lng }) > DESTINATION_BIAS_RADIUS_METERS;
        const radius = outside ? null : nearestRadiusMeters(point, pins, INITIAL_NEARBY_COUNT);
        if (radius == null || !map.getProjection()) {
          fitAll();
          return;
        }
        settled = true;
        fitAroundPoint(map, point, radius, null);
        latest.current.onNearby(point);
      },
      () => {
        clearTimeout(timeout);
        fitAll();
      },
      // A recent cached fix is fine for the opening view and comes back much faster.
      { enableHighAccuracy: false, maximumAge: 120_000, timeout: INITIAL_LOCATION_TIMEOUT_MS }
    );
  }, [map, skip, hasData]);
  return null;
}

// Vector maps (required here for AdvancedMarker/mapId) suspend their WebGL draw loop
// while their container is visibility:hidden (see app/page.tsx's invisible/pointer-
// events-none tab toggle) to save GPU/battery. Since the container's size never
// actually changes when it's revealed again, there's no natural resize event to snap it
// back out of that paused state, so it repaints gradually and reads as a grey flash even
// though the map instance and its camera position were never lost. Forcing a resize
// event plus explicitly restoring the last-known camera the moment the view becomes
// active again short-circuits that instead of waiting on Maps' own slow recovery.
function RestoreCameraOnShow({ active }: { active: boolean }) {
  const map = useMap();
  const camera = useRef<{ center: google.maps.LatLngLiteral; zoom: number } | null>(null);
  const wasActive = useRef(active);

  useEffect(() => {
    if (!map) return;
    const listener = map.addListener("idle", () => {
      const center = map.getCenter();
      const zoom = map.getZoom();
      if (center && zoom !== undefined) camera.current = { center: center.toJSON(), zoom };
    });
    return () => listener.remove();
  }, [map]);

  useEffect(() => {
    if (map && active && !wasActive.current) {
      google.maps.event.trigger(map, "resize");
      if (camera.current) map.moveCamera(camera.current);
    }
    wasActive.current = active;
  }, [map, active]);

  return null;
}

// Restaurants without a resolved location never reach this component or FitToFilter --
// see the `geoTagged` filter in MapView, which narrows to this type so lat/lng can stay
// non-null here without runtime assertions.
type GeoRestaurant = Restaurant & { lat: number; lng: number };

function isGeoTagged(r: Restaurant): r is GeoRestaurant {
  return r.lat != null && r.lng != null;
}

// Memoized so a MapView re-render (e.g. selecting a different pin, or any other state
// change) doesn't force every other marker to re-render too -- with dozens of pins this
// otherwise redoes real render work for markers whose own props never changed. Relies
// on MapView passing a stable `onSelect` (useCallback) and restaurant objects that are
// only ever replaced, not mutated in place (already true -- see AppShell's cache
// patchers), so the default shallow prop comparison is safe here.
const RestaurantMarker = memo(function RestaurantMarker({
  restaurant,
  isSelected,
  onSelect,
  registerMarker,
}: {
  restaurant: GeoRestaurant;
  isSelected: boolean;
  onSelect: (restaurant: Restaurant) => void;
  // Stable (see ClusteredMarkers' useCallback with empty deps) so passing it here
  // doesn't defeat this component's own React.memo.
  registerMarker: (id: string, marker: google.maps.marker.AdvancedMarkerElement | null) => void;
}) {
  const [markerRef, marker] = useAdvancedMarkerRef();

  useEffect(() => {
    registerMarker(restaurant.id, marker);
    return () => registerMarker(restaurant.id, null);
  }, [restaurant.id, marker, registerMarker]);

  const Icon = PHOSPHOR_ICON_MAP[tagIcon(restaurant.primaryTag)];
  const color = tagMapColor(restaurant.primaryTag);
  return (
    <AdvancedMarker
      ref={markerRef}
      position={{ lat: restaurant.lat, lng: restaurant.lng }}
      onClick={() => onSelect(restaurant)}
    >
      {/* Fixed-size wrapper keeps the marker's anchor point stable -- the halo and
          scale transform below are purely visual and must never grow this box, or the
          pin would appear to shift position when selected. */}
      <div className="relative flex h-8 w-8 items-center justify-center">
        {isSelected && (
          <span
            aria-hidden
            className="absolute inset-0 -z-10 -m-2 animate-ping rounded-full opacity-40 [animation-duration:2s]"
            style={{ background: color }}
          />
        )}
        <div
          className={`flex h-8 w-8 items-center justify-center rounded-full border-2 border-white shadow transition-transform duration-150 ${
            isSelected ? "scale-110" : ""
          }`}
          style={{ background: color }}
        >
          <Icon size={16} weight="bold" color="#ffffff" />
        </div>
      </div>
    </AdvancedMarker>
  );
});

// Groups RestaurantMarkers with @googlemaps/markerclusterer so dense areas collapse
// into a single cluster pin instead of every AdvancedMarker rendering individually --
// with dozens/hundreds of pins, each one recomputing its screen position on every
// camera-animation frame (see animateCameraTo) is real layout cost on mobile Safari,
// and overlapping markers also fight each other for taps. Pure client-side grouping
// math over marker objects already in memory -- no extra Maps JS or Places calls, see
// the cost discussion this was checked against.
//
// AdvancedMarker still renders as a normal React child of <Map> (so position/content
// stay React-managed) -- the clusterer is only ever given the underlying
// AdvancedMarkerElement instances via registerMarker, and independently toggles their
// map visibility to show/hide the cluster pin. The two don't fight over `.map` because
// vis.gl's <AdvancedMarker> only ever attaches once on mount; only the clusterer
// changes visibility after that.

// Flat neutral grey instead of the library's default blue/red-by-size scheme -- a
// cluster pin means "N places near here," not a category, so it shouldn't borrow a
// color that already means something specific on an individual pin (see tagMapColor).
const CLUSTER_PIN_COLOR = "#52525b";

const clusterRenderer: Renderer = {
  render(cluster) {
    const content = document.createElement("div");
    content.className =
      "flex h-9 w-9 items-center justify-center rounded-full border-2 border-white text-xs font-bold text-white shadow";
    content.style.background = CLUSTER_PIN_COLOR;
    content.textContent = String(cluster.count);
    return new google.maps.marker.AdvancedMarkerElement({
      position: cluster.position,
      content,
      zIndex: 1000 + cluster.count,
    });
  },
};

// The library's default onClusterClick just calls map.fitBounds(cluster.bounds) with no
// padding, which can leave edge markers flush against the viewport edge right after
// zooming in. Pad it out (same 32px asked for) and animate through this file's own
// animateFitBounds instead of fitBounds' instant jump, so a cluster tap feels like every
// other camera move here rather than a sudden cut.
function handleClusterClick(_event: google.maps.MapMouseEvent, cluster: Cluster, map: google.maps.Map) {
  if (!cluster.bounds) return;
  animateFitBounds(map, cluster.bounds, { padding: 32 });
}
function ClusteredMarkers({
  restaurants,
  selectedId,
  onSelect,
  enabled,
}: {
  restaurants: GeoRestaurant[];
  selectedId: string | null;
  onSelect: (restaurant: Restaurant) => void;
  // Settings > Map > "Marker clustering" (see lib/preferences.ts), device-local. MapView
  // remounts this whole component (via a `key` swap) whenever this flips, so there's
  // never a stale clusterer holding markers hidden after switching to "off" -- simpler
  // and safer than trying to un-hide already-clustered markers by hand.
  enabled: boolean;
}) {
  const map = useMap();
  const clustererRef = useRef<MarkerClusterer | null>(null);
  // globalThis.Map, not the <Map> component this file imports from
  // @vis.gl/react-google-maps under the same name.
  const markersRef = useRef<globalThis.Map<string, google.maps.marker.AdvancedMarkerElement>>(
    new globalThis.Map()
  );

  useEffect(() => {
    if (!map || !enabled) return;
    const mc = new MarkerClusterer({ map, renderer: clusterRenderer, onClusterClick: handleClusterClick });
    clustererRef.current = mc;
    // Seed it with whatever's already registered -- markers can attach their ref before
    // this effect runs (child effects commit before the parent's), so this isn't always
    // starting from empty.
    mc.addMarkers([...markersRef.current.values()]);
    return () => {
      mc.setMap(null);
      clustererRef.current = null;
    };
  }, [map, enabled]);

  // Empty deps (refs only) -- stays referentially stable across renders so passing it
  // to every RestaurantMarker never defeats that component's own React.memo. Syncs the
  // clusterer directly here (not via a separate effect keyed on the restaurant list)
  // because each AdvancedMarkerElement attaches its ref one render after its own mount
  // (useAdvancedMarkerRef flows the instance back through state) -- a parent effect keyed
  // on `restaurants` would fire once per list change, missing that later per-marker
  // attach entirely, which is exactly why the clusterer silently received zero markers
  // the first time this was wired up.
  const registerMarker = useCallback((id: string, marker: google.maps.marker.AdvancedMarkerElement | null) => {
    if (marker) markersRef.current.set(id, marker);
    else markersRef.current.delete(id);
    if (clustererRef.current) {
      clustererRef.current.clearMarkers();
      clustererRef.current.addMarkers([...markersRef.current.values()]);
    }
  }, []);

  return (
    <>
      {restaurants.map((r) => (
        <RestaurantMarker
          key={r.id}
          restaurant={r}
          isSelected={r.id === selectedId}
          onSelect={onSelect}
          registerMarker={registerMarker}
        />
      ))}
    </>
  );
}

// Rendered twice by MapView -- once pinned to its own top-left corner for desktop, once
// sized/styled to match LocateMeButton/ResetViewButton inside mobile's bottom button row
// -- rather than one responsive element, since the icon size itself (not just position)
// differs between the two and Phosphor's `size` prop can't respond to a media query.
function MapExpandButton({
  open,
  onToggle,
  hasActiveFilters,
  size = 18,
  wrapperClassName = "",
  buttonClassName = "",
}: {
  open: boolean;
  onToggle: () => void;
  hasActiveFilters: boolean;
  size?: number;
  wrapperClassName?: string;
  buttonClassName?: string;
}) {
  return (
    <span className={`relative ${wrapperClassName}`}>
      <button
        onClick={onToggle}
        aria-label={open ? "Close map controls" : "Open map controls"}
        className={`flex items-center justify-center rounded-full bg-white/90 text-black/70 shadow backdrop-blur dark:bg-black/80 dark:text-white/70 ${buttonClassName}`}
      >
        <Funnel size={size} weight="bold" />
      </button>
      {hasActiveFilters && (
        <span
          aria-hidden
          className="pointer-events-none absolute -right-0.5 -top-0.5 h-2.5 w-2.5 rounded-full bg-pink-600 ring-2 ring-white dark:ring-black"
        />
      )}
    </span>
  );
}

function easeOutCubic(t: number) {
  return 1 - Math.pow(1 - t, 3);
}

// A flat animation duration makes a short hop and a cross-town/cross-zoom jump take
// the same time -- the big ones then have to cover far more visible motion in that
// same window, which is what reads as "too fast." Duration instead scales with how
// much the camera actually has to move: pan distance in on-screen pixels (projected at
// the zoom level roughly midway between start/target, since that's what the animation
// is actually passing through) and how many zoom levels it crosses, combined into a
// single unitless "effort" score (whichever of the two is larger -- an animation only
// needs to be as long as its slower-moving dimension, not the sum of both) and mapped
// through a saturating curve rather than a hard linear clamp. A hard floor/ceiling
// clamp (the previous approach) collapses every move below the floor threshold to one
// identical duration -- and for this app, "tap a pin that's already on screen" is
// almost always below that threshold, which is exactly what read as "everything feels
// the same." The exponential curve below has no plateau: even a small nudge lands at a
// slightly different duration than a smaller or larger one, while very large jumps
// smoothly approach the ceiling instead of jumping straight to it.
const REFERENCE_PIXELS = 128;
const REFERENCE_ZOOM_LEVELS = 1;
const MIN_ANIMATION_MS = 88;
const MAX_ANIMATION_MS = 960;

function durationForEffort(effort: number) {
  return MIN_ANIMATION_MS + (MAX_ANIMATION_MS - MIN_ANIMATION_MS) * (1 - Math.exp(-effort));
}

function animationDurationFor(
  map: google.maps.Map,
  start: { lat: number; lng: number; zoom: number },
  target: { lat: number; lng: number; zoom: number }
) {
  const zoomEffort = Math.abs(target.zoom - start.zoom) / REFERENCE_ZOOM_LEVELS;
  const projection = map.getProjection();
  if (!projection) return durationForEffort(zoomEffort);

  const startPoint = projection.fromLatLngToPoint(new google.maps.LatLng(start.lat, start.lng));
  const targetPoint = projection.fromLatLngToPoint(new google.maps.LatLng(target.lat, target.lng));
  if (!startPoint || !targetPoint) return durationForEffort(zoomEffort);

  // fromLatLngToPoint returns "world coordinates" (the whole world spans 256x256
  // units, independent of zoom) -- scale by 2^zoom to get actual on-screen pixels at
  // the zoom the animation is passing through.
  const scale = Math.pow(2, (start.zoom + target.zoom) / 2);
  const pixelDistance = Math.hypot((targetPoint.x - startPoint.x) * scale, (targetPoint.y - startPoint.y) * scale);
  const panEffort = pixelDistance / REFERENCE_PIXELS;

  return durationForEffort(Math.max(panEffort, zoomEffort));
}

// panTo() alone only animates the pan, not the zoom -- there's no built-in "animate to
// zoom" method in the Maps JS API, so this hand-rolls the standard requestAnimationFrame
// + moveCamera() easing pattern from Google's own "Move Camera Easing" example instead
// of pulling in an animation library for one tween. Exported for MapBottomCard's
// "Locate on map" button -- see FOCUS_ZOOM above.
export function animateCameraTo(map: google.maps.Map, target: { lat: number; lng: number; zoom: number }) {
  const startCenter = map.getCenter();
  const startZoom = map.getZoom();
  if (!startCenter || startZoom === undefined) {
    map.moveCamera({ center: target, zoom: target.zoom });
    return;
  }
  const start = { lat: startCenter.lat(), lng: startCenter.lng(), zoom: startZoom };
  const duration = animationDurationFor(map, start, target);
  const startTime = performance.now();

  function step(now: number) {
    const t = easeOutCubic(Math.min((now - startTime) / duration, 1));
    map.moveCamera({
      center: {
        lat: start.lat + (target.lat - start.lat) * t,
        lng: start.lng + (target.lng - start.lng) * t,
      },
      zoom: start.zoom + (target.zoom - start.zoom) * t,
    });
    if (t < 1) requestAnimationFrame(step);
  }
  requestAnimationFrame(step);
}

// A plain "pan to a restaurant's coordinates" centers it in the *whole* map container --
// but MapBottomCard then overlays the bottom of that same container (see MapView below),
// so the pin ends up dead-center in a box that isn't all visible, reading as sitting too
// low. This instead centers it in the space actually left over: container height minus
// the overlay's own footprint, not "container top to overlay top" -- the latter
// undercounts whatever margin sits between the overlay's bottom and the container's
// bottom edge (desktop's card floats bottom-4 off the edge, so that gap is still visible
// map and should count; mobile's sheet sits flush at the bottom with no such gap, so
// this is a no-op there). Returns 0 (no adjustment) when there's no overlay yet to avoid
// -- `overlayEl` null, or a hidden (display:none, zero-height) card -- so a plain center
// is still correct whenever there's nothing covering the map.
function verticalCenterOffset(mapDiv: HTMLElement, overlayEl: HTMLElement | null) {
  const containerRect = mapDiv.getBoundingClientRect();
  const overlayRect = overlayEl?.getBoundingClientRect();
  if (!overlayRect || overlayRect.height === 0) return 0;

  const visibleCenterY = containerRect.top + (containerRect.height - overlayRect.height) / 2;
  const containerCenterY = containerRect.top + containerRect.height / 2;
  return containerCenterY - visibleCenterY;
}

// Combines the two: pans/zooms to a restaurant like animateCameraTo would, but shifted
// so it lands at the vertical center of whatever space is actually visible above
// `overlayEl` (MapBottomCard's rendered root -- see PanToSelectedRestaurant and
// MapBottomCard's own "Locate on map" button, the two callers) instead of the
// container's literal center. Only vertical position is adjusted -- horizontal stays
// centered as before, nothing in this app's overlay chrome eats into map width.
export function animateFocusOnRestaurant(
  map: google.maps.Map,
  restaurant: { lat: number | null; lng: number | null },
  overlayEl: HTMLElement | null
) {
  if (restaurant.lat == null || restaurant.lng == null) return;
  const target = { lat: restaurant.lat, lng: restaurant.lng, zoom: FOCUS_ZOOM };

  const offsetY = verticalCenterOffset(map.getDiv(), overlayEl);
  const projection = map.getProjection();
  if (offsetY === 0 || !projection) {
    animateCameraTo(map, target);
    return;
  }

  // Same world-coordinate/pixel conversion animationDurationFor uses, run in reverse:
  // given where we want the restaurant to render on screen (offsetY px above the
  // container's true center), solve for the map center that puts it there, instead of
  // measuring a distance between two known points.
  const restaurantPoint = projection.fromLatLngToPoint(new google.maps.LatLng(target.lat, target.lng));
  if (!restaurantPoint) {
    animateCameraTo(map, target);
    return;
  }
  const scale = Math.pow(2, FOCUS_ZOOM);
  const adjustedCenterPoint = new google.maps.Point(restaurantPoint.x, restaurantPoint.y + offsetY / scale);
  const adjustedCenter = projection.fromPointToLatLng(adjustedCenterPoint);
  if (!adjustedCenter) {
    animateCameraTo(map, target);
    return;
  }
  animateCameraTo(map, { lat: adjustedCenter.lat(), lng: adjustedCenter.lng(), zoom: FOCUS_ZOOM });
}

// The Maps JS API has no synchronous "what zoom would fitBounds pick" query -- this
// hand-rolls the standard Mercator-projection formula (the well-known getBoundsZoomLevel
// approach) so bounds-fitting camera moves (FitToFilter, InitialView, ResetViewButton)
// can animate through animateCameraTo like every other camera move here, instead of
// fitBounds's own instant jump.
function latRad(lat: number) {
  const sin = Math.sin((lat * Math.PI) / 180);
  const radX2 = Math.log((1 + sin) / (1 - sin)) / 2;
  return Math.max(Math.min(radX2, Math.PI), -Math.PI) / 2;
}

function zoomForFraction(pixelSize: number, worldSize: number, fraction: number) {
  return Math.log(pixelSize / worldSize / fraction) / Math.LN2;
}

// A zero-area (single-point) bounds has a lat/lng fraction of 0, which sends this to
// +Infinity -- callers cap the result with FIT_MAX_ZOOM (Math.min(Infinity, cap) is a
// no-op-safe way to land on the cap), matching fitBounds's own zero-area behavior.
function getBoundsZoom(bounds: google.maps.LatLngBounds, mapPx: { width: number; height: number }) {
  const WORLD_DIM = 256;
  const ne = bounds.getNorthEast();
  const sw = bounds.getSouthWest();

  const latFraction = (latRad(ne.lat()) - latRad(sw.lat())) / Math.PI;
  const lngDiff = ne.lng() - sw.lng();
  const lngFraction = (lngDiff < 0 ? lngDiff + 360 : lngDiff) / 360;

  const latZoom = zoomForFraction(mapPx.height, WORLD_DIM, latFraction);
  const lngZoom = zoomForFraction(mapPx.width, WORLD_DIM, lngFraction);

  return Math.floor(Math.min(latZoom, lngZoom));
}

// Same padding/maxZoom shape map.fitBounds() itself takes, but animates there via
// animateCameraTo instead of snapping instantly (pass `instant` to snap via moveCamera
// instead -- e.g. ResetViewButton, where a pan reads as sluggish for what's meant to be
// an immediate "snap back" action). `minZoom` is opt-in (unlike map.fitBounds(), which
// has no lower bound) -- callers whose bounds could span an unreasonably wide area (a
// stray bad coordinate, or just a very spread-out pin set) pass one to stop the camera
// from zooming out past a sensible floor.
function animateFitBounds(
  map: google.maps.Map,
  bounds: google.maps.LatLngBounds,
  {
    padding = 64,
    maxZoom = FIT_MAX_ZOOM,
    minZoom,
    instant = false,
  }: { padding?: number; maxZoom?: number; minZoom?: number; instant?: boolean } = {}
) {
  const div = map.getDiv();
  const width = div.clientWidth - padding * 2;
  const height = div.clientHeight - padding * 2;
  if (width <= 0 || height <= 0) {
    map.fitBounds(bounds, padding);
    return;
  }
  const center = bounds.getCenter();
  let zoom = Math.min(getBoundsZoom(bounds, { width, height }), maxZoom);
  if (minZoom != null) zoom = Math.max(zoom, minZoom);
  const target = { lat: center.lat(), lng: center.lng(), zoom };
  if (instant) map.moveCamera({ center: target, zoom: target.zoom });
  else animateCameraTo(map, target);
}

// Turns locate-me's active state off the moment the user manually pans the map away
// from the just-located position -- the red icon/pulsing dot are a "you're centered on
// yourself" indicator, so they stop making sense once the user drags off it. Only
// listens for `dragstart` (a user gesture), not `bounds_changed`/`zoom_changed` -- this
// file's own animateCameraTo calls drive the camera via moveCamera, not drag, so they
// never trigger this, and pinch-zooming while still centered on the point doesn't
// spuriously clear it either.
function DeactivateLocateOnDrag({ active, onInteract }: { active: boolean; onInteract: () => void }) {
  const map = useMap();
  useEffect(() => {
    if (!map || !active) return;
    const listener = map.addListener("dragstart", onInteract);
    return () => listener.remove();
  }, [map, active, onInteract]);
  return null;
}

// Locate-me button: a three-step cycle on top of free roam.
//   free    -> tap: get the browser's position, pan there at the current zoom ("centred",
//              red filled crosshair).
//   centred -> tap: zoom out until at least NEARBY_COUNT of the currently shown pins (this
//              destination, current filters) are in view, with the user kept in the middle
//              of the visible area ("nearby", red target icon).
//   nearby  -> tap: back to free roam; the camera stays where it is.
// Dragging the map from any state drops back to free roam (DeactivateLocateOnDrag above);
// zooming doesn't. One location fix per first tap, no continuous tracking -- "nearby"
// reuses the position from "centred". The mode lives in MapView (not here) because it
// also drives the "you are here" dot's pulse and is shared by the mobile and desktop
// copies of this button.
export type LocateMode = "free" | "centred" | "nearby";
const NEARBY_COUNT = 10;

function LocateMeButton({
  mode,
  disabled,
  destination,
  userLocation,
  restaurants,
  cardRef,
  onLocated,
  onModeChange,
  onOutOfArea,
  onMessage,
}: {
  mode: LocateMode;
  disabled: boolean;
  destination: Destination | null;
  userLocation: { lat: number; lng: number } | null;
  restaurants: GeoRestaurant[];
  cardRef: RefObject<HTMLDivElement | null>;
  onLocated: (position: { lat: number; lng: number }) => void;
  onModeChange: (mode: LocateMode) => void;
  onOutOfArea: () => void;
  onMessage: (message: string) => void;
}) {
  const map = useMap();
  const [locating, setLocating] = useState(false);

  function locate() {
    if (!navigator.geolocation) {
      onMessage("Location isn't available in this browser");
      return;
    }
    setLocating(true);
    navigator.geolocation.getCurrentPosition(
      (position) => {
        const point = { lat: position.coords.latitude, lng: position.coords.longitude };
        setLocating(false);
        // Same radius the Places search route biases toward (see lib/geo.ts) -- if the
        // user's actual position isn't even within that zone, centering the map there
        // would just pan away from the whole destination, so bail out instead.
        if (
          destination?.lat != null &&
          destination?.lng != null &&
          distanceMeters(point, { lat: destination.lat, lng: destination.lng }) > DESTINATION_BIAS_RADIUS_METERS
        ) {
          onOutOfArea();
          return;
        }
        if (map) animateCameraTo(map, { ...point, zoom: map.getZoom() ?? FOCUS_ZOOM });
        onLocated(point);
      },
      (error) => {
        setLocating(false);
        onMessage(
          error.code === error.PERMISSION_DENIED ? "Location access is off" : "Couldn't get your location"
        );
      },
      { enableHighAccuracy: true, timeout: 10_000 }
    );
  }

  function showNearby() {
    if (!map || !userLocation) return;
    const radius = nearestRadiusMeters(userLocation, restaurants, NEARBY_COUNT);
    if (radius == null) {
      onMessage("No places nearby");
      return;
    }
    fitAroundPoint(map, userLocation, radius, cardRef.current);
    onModeChange("nearby");
  }

  function handleClick() {
    if (mode === "free") locate();
    else if (mode === "centred") showNearby();
    else onModeChange("free");
  }

  const label =
    mode === "free" ? "Center on my location" : mode === "centred" ? "Show places near me" : "Stop following my location";

  return (
    <button
      onClick={handleClick}
      disabled={locating || disabled}
      aria-label={label}
      className={`flex h-12 w-12 items-center justify-center rounded-full shadow backdrop-blur disabled:opacity-60 ${
        mode !== "free"
          ? "bg-white/90 text-red-500 dark:bg-black/80 dark:text-red-500"
          : "bg-white/90 text-black/70 dark:bg-black/80 dark:text-white/70"
      }`}
    >
      {mode === "nearby" ? (
        <Target size={22} weight="bold" />
      ) : (
        <GpsFix
          size={22}
          weight={mode === "centred" ? "fill" : "bold"}
          className={locating ? "animate-pulse" : undefined}
        />
      )}
    </button>
  );
}

// Animates to the zoom where a circle of `radiusMeters` around `point` fits the map's
// *visible* area -- the map runs under the floating header and the bottom card/buttons,
// so those edges are padded out -- with `point` centred in that visible area (not the
// map div's own centre). Capped at FOCUS_ZOOM so a tight cluster doesn't zoom in past
// what locate-me's first tap would show.
function fitAroundPoint(
  map: google.maps.Map,
  point: { lat: number; lng: number },
  radiusMeters: number,
  card: HTMLElement | null
) {
  const proj = map.getProjection();
  const div = map.getDiv();
  if (!proj) return;
  const mapRect = div.getBoundingClientRect();
  const desktop = window.matchMedia("(min-width: 768px)").matches;
  const headerH =
    parseFloat(getComputedStyle(document.documentElement).getPropertyValue("--header-h")) || 0;
  const headerOverlap = Math.max(0, headerH - mapRect.top);
  const cardRect = card?.getBoundingClientRect();
  const cardOverlap = cardRect && cardRect.height > 0 ? Math.max(0, mapRect.bottom - cardRect.top) : 0;
  // Top: header, plus the desktop destination/filters row (16px gap + 48px buttons).
  // Bottom: the card if open, plus the corner buttons. Sides: clear the 48px buttons.
  const pad = {
    top: headerOverlap + (desktop ? 80 : 24),
    bottom: cardOverlap + 80,
    left: 64,
    right: 64,
  };
  const width = div.clientWidth - pad.left - pad.right;
  const height = div.clientHeight - pad.top - pad.bottom;
  if (width <= 0 || height <= 0) return;

  const latDelta = radiusMeters / 111_320;
  const lngDelta = radiusMeters / (111_320 * Math.cos((point.lat * Math.PI) / 180));
  const bounds = new google.maps.LatLngBounds(
    { lat: point.lat - latDelta, lng: point.lng - lngDelta },
    { lat: point.lat + latDelta, lng: point.lng + lngDelta }
  );
  const zoom = Math.min(getBoundsZoom(bounds, { width, height }), FOCUS_ZOOM);

  // Shift the camera so `point` lands in the middle of the padded area.
  const world = proj.fromLatLngToPoint(new google.maps.LatLng(point.lat, point.lng));
  if (!world) return;
  const scale = 2 ** zoom;
  const center = proj.fromPointToLatLng(
    new google.maps.Point(
      world.x - (pad.left - pad.right) / 2 / scale,
      world.y - (pad.top - pad.bottom) / 2 / scale
    )
  );
  if (!center) return;
  animateCameraTo(map, { lat: center.lat(), lng: center.lng(), zoom });
}

// Resets the camera to fit every currently loaded pin in view -- same fitBounds
// approach as InitialView's fallback/FitToFilter above, rather than recentering on the
// destination's own coordinates. Falls back to the destination's center/zoom only
// when there are no geo-tagged restaurants to fit bounds to yet.
function ResetViewButton({
  restaurants,
  destination,
}: {
  restaurants: GeoRestaurant[];
  destination: Destination | null;
}) {
  const map = useMap();

  function handleClick() {
    if (!map) return;
    if (restaurants.length > 0) {
      const bounds = new google.maps.LatLngBounds();
      restaurants.forEach((r) => bounds.extend({ lat: r.lat, lng: r.lng }));
      animateFitBounds(map, bounds, { minZoom: RESET_MIN_ZOOM, instant: true, padding: 32 });
      return;
    }
    if (destination?.lat != null && destination?.lng != null) {
      map.moveCamera({ center: { lat: destination.lat, lng: destination.lng }, zoom: DESTINATION_ZOOM });
    }
  }

  return (
    <button
      onClick={handleClick}
      aria-label="Reset map view"
      className="flex h-12 w-12 items-center justify-center rounded-full bg-white/90 text-black/70 shadow backdrop-blur dark:bg-black/80 dark:text-white/70"
    >
      <Compass size={22} weight="bold" />
    </button>
  );
}

// The "you are here" dot dropped at the last located position. Keeps rendering after
// locate-me goes inactive (`active` false) -- it's the pulse halo that turns off then,
// not the dot itself, matching RestaurantMarker's isSelected halo pattern above.
function UserLocationMarker({ position, active }: { position: { lat: number; lng: number }; active: boolean }) {
  return (
    <AdvancedMarker position={position}>
      <div className="relative flex h-4 w-4 items-center justify-center">
        {active && (
          <span
            aria-hidden
            className="absolute inset-0 -z-10 -m-2 animate-ping rounded-full bg-red-500 opacity-40 [animation-duration:2s]"
          />
        )}
        <div className="h-4 w-4 rounded-full border-2 border-white bg-red-500 shadow" />
      </div>
    </AdvancedMarker>
  );
}

export function MapView({
  isActive,
  focusPlaceId,
  typeIds = [],
  tagIds = [],
  areaIds = [],
}: {
  isActive: boolean;
  focusPlaceId?: string | null;
  typeIds?: string[];
  tagIds?: string[];
  areaIds?: string[];
}) {
  const { restaurants, restaurantsError, syncRestaurants, activeDestination } = useRestaurantUI();
  const [clusteringEnabled] = useClusteringEnabled();
  const [drawerOpen, setDrawerOpen] = useState(false);
  const desktopCardRef = useRef<HTMLDivElement | null>(null);
  const mobileCardRef = useRef<HTMLDivElement | null>(null);
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [userLocation, setUserLocation] = useState<{ lat: number; lng: number } | null>(null);
  const [locateMode, setLocateMode] = useState<LocateMode>("free");
  const locateActive = locateMode !== "free";
  const [locateOutOfArea, setLocateOutOfArea] = useState(false);
  const [locateMessage, setLocateMessage] = useState<string | null>(null);
  const handleLocated = useCallback((position: { lat: number; lng: number }) => {
    setUserLocation(position);
    setLocateMode("centred");
  }, []);
  // The opening view already did locate's "nearby" step, so the button starts there
  // (red target): one tap returns to free roam, same as after tapping through manually.
  const handleInitialNearby = useCallback((position: { lat: number; lng: number }) => {
    setUserLocation(position);
    setLocateMode("nearby");
  }, []);
  const handleLocateInteract = useCallback(() => setLocateMode("free"), []);
  const handleLocateOutOfArea = useCallback(() => {
    setLocateOutOfArea(true);
    setLocateMessage("You are located outside this destination");
  }, []);

  // Navigating away from the Map tab turns the active state off -- the "you are here"
  // dot stays put (see UserLocationMarker), it just stops pulsing and the button icon
  // stops being red until locate-me is pressed again.
  useEffect(() => {
    if (!isActive) setLocateMode("free");
  }, [isActive]);

  // The disabled "you're outside this destination" state is per-destination, not
  // permanent -- switching destinations (a plausible fix for the user's actual
  // location) re-enables the button so it gets a fresh check next click.
  // Switching destination also recenters the map, so locate-me goes back to free roam.
  useEffect(() => {
    setLocateOutOfArea(false);
    setLocateMessage(null);
    setLocateMode("free");
  }, [activeDestination?.id]);

  useEffect(() => {
    if (!locateMessage) return;
    const timeout = setTimeout(() => setLocateMessage(null), 4000);
    return () => clearTimeout(timeout);
  }, [locateMessage]);

  const focusedRestaurant = focusPlaceId
    ? (restaurants.find((r) => r.id === focusPlaceId) ?? null)
    : null;

  useEffect(() => {
    if (!focusedRestaurant) return;
    setSelectedId(focusedRestaurant.id);
    setLocateMode("free");
  }, [focusedRestaurant]);
  const selectedRestaurant = selectedId
    ? (restaurants.find((r) => r.id === selectedId) ?? null)
    : null;

  // Guards against a stale-pin flash right after switching destinations: `restaurants`
  // still holds the previous destination's rows for the moment between the camera jump
  // (RecenterOnDestinationChange, driven by activeDestination) and syncRestaurants'
  // fetch resolving with the new destination's rows.
  //
  // Memoized (rather than recomputed inline every render) so the derived arrays keep a
  // stable identity across unrelated MapView re-renders (e.g. selecting a pin) -- that
  // stability is what lets RestaurantMarker's React.memo actually skip re-rendering
  // markers whose own data hasn't changed. typeIds/tagIds/areaIds arrive as freshly
  // split arrays from app/page.tsx on every render regardless of content, so the actual
  // dependency is their joined contents, not array identity (same pattern as
  // FitToFilter's `key` below).
  const typeKey = typeIds.join(",");
  const tagKey = tagIds.join(",");
  const areaKey = areaIds.join(",");
  const scoped = useMemo(
    () => (activeDestination ? restaurants.filter((r) => r.destination_id === activeDestination.id) : restaurants),
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [restaurants, activeDestination?.id]
  );
  const filtered = useMemo(
    () => scoped.filter((r) => matchesFilters(r, { typeIds, tagIds, areaIds, favouritesOnly: false })),
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [scoped, typeKey, tagKey, areaKey]
  );
  const geoTagged = useMemo(() => filtered.filter(isGeoTagged), [filtered]);
  const filtersActive = typeIds.length > 0 || tagIds.length > 0 || areaIds.length > 0;
  // Tapping a pin pans the map to it, so locate-me drops back to free roam.
  const handleSelectMarker = useCallback((restaurant: Restaurant) => {
    setSelectedId(restaurant.id);
    setLocateMode("free");
  }, []);

  const apiKey = process.env.NEXT_PUBLIC_GOOGLE_MAPS_API_KEY;
  if (!apiKey) {
    return (
      <div className="flex flex-1 items-center justify-center p-6 text-center text-sm text-black/50 dark:text-white/50">
        Set NEXT_PUBLIC_GOOGLE_MAPS_API_KEY in .env.local to render the map.
      </div>
    );
  }

  return (
    <APIProvider apiKey={apiKey}>
      {/* isolate: Google's Maps JS SDK renders its own internal panes/overlays (tile
          layers, gesture-capture regions, marker panes) as descendants of this div with
          z-index values it assigns itself, sometimes absurdly high -- without a stacking
          context boundary here, one of those can end up painted (and, on touch devices,
          hit-tested) above sticky page chrome like Header's search bar, even though it's
          visually "just the map." isolate caps every z-index inside this subtree so
          nothing Google renders can ever escape above a sibling like Header. */}
      <div className="relative isolate min-h-0 flex-1">
        {restaurantsError && (
          <div className="absolute inset-x-0 top-[calc(var(--header-h,0px)+1rem)] z-10 mx-auto flex w-fit items-center gap-3 rounded-full bg-white/95 px-4 py-2 text-sm text-black/70 shadow dark:bg-black/85 dark:text-white/70">
            Couldn’t load places.
            <button onClick={() => syncRestaurants()} className="font-medium underline">
              Retry
            </button>
          </div>
        )}
        {/* touch-none: replaces the old page-wide viewport zoom-disable (see
            app/layout.tsx) -- scoped here instead of globally, so only this element
            tells the browser not to run its own pinch/double-tap zoom, leaving
            gestureHandling="greedy" below as the sole owner of touch gestures over the
            map without a page-level viewport vs. visual-viewport fight elsewhere. */}
        <Map
          className="h-full w-full touch-none"
          defaultCenter={
            activeDestination?.lat != null && activeDestination?.lng != null
              ? { lat: activeDestination.lat, lng: activeDestination.lng }
              : FALLBACK_CENTER
          }
          defaultZoom={DESTINATION_ZOOM}
          mapId={process.env.NEXT_PUBLIC_GOOGLE_MAPS_MAP_ID || "7a03f40461f9aed667a8cf4f"}
          gestureHandling="greedy"
          clickableIcons={false}
          mapTypeControl={false}
          fullscreenControl={false}
          streetViewControl={false}
          rotateControl={false}
          zoomControl={false}
          cameraControl={false}
          onClick={() => setSelectedId(null)}
        >
          <RestoreCameraOnShow active={isActive} />
          <DoubleTapDragZoom />
          <DeactivateLocateOnDrag active={locateActive} onInteract={handleLocateInteract} />
          <FitToFilter active={filtersActive} restaurants={geoTagged} />
          <InitialView
            restaurants={geoTagged}
            destination={activeDestination}
            skip={filtersActive || Boolean(focusPlaceId)}
            onNearby={handleInitialNearby}
          />
          {activeDestination && <RecenterOnDestinationChange destination={activeDestination} />}
          <PanToSelectedRestaurant
            restaurant={selectedRestaurant}
            desktopCardRef={desktopCardRef}
            mobileCardRef={mobileCardRef}
          />
          <ClusteredMarkers
            // Forces a clean remount on toggle (see ClusteredMarkers' `enabled` prop
            // comment) instead of trying to un-hide already-clustered markers by hand.
            key={clusteringEnabled ? "clustered" : "unclustered"}
            restaurants={geoTagged}
            selectedId={selectedId}
            onSelect={handleSelectMarker}
            enabled={clusteringEnabled}
          />
          {userLocation && <UserLocationMarker position={userLocation} active={locateActive} />}
        </Map>
        {/* Desktop: destination switcher top-left (moved here from the header on the map
            view), filters top-right at the same size as the bottom-right buttons. Mobile
            keeps both where they were. */}
        <div className="absolute left-4 top-[calc(var(--header-h,0px)+1rem)] z-20 hidden md:flex">
          <DestinationButton className="rounded-full bg-white/90 shadow backdrop-blur dark:bg-black/80" />
        </div>
        {/* Positioned by this outer div, not wrapperClassName: MapExpandButton's wrapper is
            always `relative` (for the active-filter dot), and `relative` beats `absolute`
            in the generated CSS, which would drop the button into normal flow below the map. */}
        <div className="absolute right-4 top-[calc(var(--header-h,0px)+1rem)] z-20 hidden md:flex">
          <MapExpandButton
            open={drawerOpen}
            onToggle={() => setDrawerOpen((o) => !o)}
            hasActiveFilters={filtersActive}
            size={22}
            wrapperClassName="inline-flex"
            buttonClassName="h-12 w-12"
          />
        </div>

        {/* Desktop: independent corner buttons + centered card, unchanged. */}
        <div className="absolute bottom-4 right-4 z-20 hidden flex-col items-end gap-3 md:flex">
          <ResetViewButton restaurants={geoTagged} destination={activeDestination} />
          <div className="flex items-center gap-2">
            {locateMessage && (
              <div className="flex items-center gap-2 rounded-full bg-white/95 px-3 py-2 text-sm text-black/70 shadow dark:bg-black/85 dark:text-white/70">
                <Warning size={16} weight="fill" className="flex-none text-amber-500" />
                {locateMessage}
              </div>
            )}
            <LocateMeButton
              mode={locateMode}
              disabled={locateOutOfArea}
              destination={activeDestination}
              userLocation={userLocation}
              restaurants={geoTagged}
              cardRef={desktopCardRef}
              onLocated={handleLocated}
              onModeChange={setLocateMode}
              onOutOfArea={handleLocateOutOfArea}
              onMessage={setLocateMessage}
            />
          </div>
        </div>
        <div className="hidden md:block">
          <MapBottomCard
            restaurant={selectedRestaurant}
            onClose={() => setSelectedId(null)}
            overlayRef={desktopCardRef}
          />
        </div>

        {/* Mobile: one bottom-anchored flex column so the full-width card sliding in
            pushes the buttons up above it. */}
        <div className="absolute inset-x-0 bottom-0 z-20 flex flex-col gap-3 md:hidden">
          <div
            className={`flex items-end justify-between gap-3 px-4 ${selectedRestaurant ? "" : "pb-4"}`}
          >
            <MapExpandButton
              open={drawerOpen}
              onToggle={() => setDrawerOpen((o) => !o)}
              hasActiveFilters={filtersActive}
              size={22}
              wrapperClassName="inline-flex"
              buttonClassName="h-12 w-12"
            />
            <div className="flex flex-col items-end gap-3">
              <ResetViewButton restaurants={geoTagged} destination={activeDestination} />
              <div className="flex items-center gap-2">
                {locateMessage && (
                  <div className="flex items-center gap-2 rounded-full bg-white/95 px-3 py-2 text-sm text-black/70 shadow dark:bg-black/85 dark:text-white/70">
                    <Warning size={16} weight="fill" className="flex-none text-amber-500" />
                    {locateMessage}
                  </div>
                )}
                <LocateMeButton
                  mode={locateMode}
                  disabled={locateOutOfArea}
                  destination={activeDestination}
                  userLocation={userLocation}
                  restaurants={geoTagged}
                  cardRef={mobileCardRef}
                  onLocated={handleLocated}
                  onModeChange={setLocateMode}
                  onOutOfArea={handleLocateOutOfArea}
                  onMessage={setLocateMessage}
                />
              </div>
            </div>
          </div>
          <MapBottomCard
            restaurant={selectedRestaurant}
            onClose={() => setSelectedId(null)}
            variant="sheet"
            overlayRef={mobileCardRef}
          />
        </div>
        <MapControlsDrawer open={drawerOpen} onClose={() => setDrawerOpen(false)} />
      </div>
    </APIProvider>
  );
}
