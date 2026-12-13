"use client";

import { useEffect } from "react";
import { useMap } from "@vis.gl/react-google-maps";

// One-finger zoom: double-tap, keep the finger down, slide down to zoom in / up to
// zoom out (same as the Google Maps app). Maps JS doesn't do this on the web -- with
// gestureHandling "greedy" a double-tap-then-slide is just a one-step zoom or a pan.
//
// How: capture-phase listeners on the map's div see every pointer/touch event before
// Google's own handlers on the inner elements. A second tap that lands close to the
// first, soon after it, is swallowed entirely (Google never sees it), so the gesture is
// ours alone -- no half-started pan to fight. Lift without sliding and we do the
// double-tap zoom-in step ourselves; slide and we drive fractional zoom (vector map)
// through moveCamera once per animation frame, keeping the tapped point fixed under
// where the gesture started. First taps, drags, pinches and marker taps pass through.
const DOUBLE_TAP_MS = 300;
const DOUBLE_TAP_SLOP_PX = 30;
const TAP_MAX_MS = 250;
const TAP_MAX_MOVE_PX = 10;
const DRAG_START_PX = 6;
const PX_PER_ZOOM_LEVEL = 150;
const TAP_ZOOM_ANIM_MS = 200;
const MIN_ZOOM = 2;
const MAX_ZOOM = 22;

type Gesture = {
  pointerId: number;
  startY: number;
  startZoom: number;
  // Tapped point's offset from the map's center, in CSS px, and its world coordinate.
  offsetX: number;
  offsetY: number;
  anchor: google.maps.Point;
  dragging: boolean;
};

export function DoubleTapDragZoom() {
  const map = useMap();

  useEffect(() => {
    if (!map) return;
    const el = map.getDiv();

    let lastTap: { t: number; x: number; y: number } | null = null;
    let down: { pointerId: number; t: number; x: number; y: number } | null = null;
    let gesture: Gesture | null = null;
    let swallowTouch = false;
    let frame = 0;
    let pendingZoom: number | null = null;
    let tapAnim = 0;

    const isTouch = (e: PointerEvent) => e.pointerType === "touch";
    const onMarker = (e: Event) =>
      e.target instanceof Element && e.target.closest("gmp-advanced-marker") != null;

    function swallow(e: Event) {
      e.stopPropagation();
      if (e.cancelable) e.preventDefault();
    }

    // Center that keeps the gesture's anchor at the same screen spot at `zoom`.
    function cameraFor(g: Gesture, zoom: number) {
      const proj = map!.getProjection();
      if (!proj) return null;
      const scale = 2 ** zoom;
      const center = proj.fromPointToLatLng(
        new google.maps.Point(g.anchor.x - g.offsetX / scale, g.anchor.y - g.offsetY / scale)
      );
      return center ? { center, zoom } : null;
    }

    function applyZoom(g: Gesture, zoom: number) {
      const cam = cameraFor(g, Math.min(MAX_ZOOM, Math.max(MIN_ZOOM, zoom)));
      if (cam) map!.moveCamera(cam);
    }

    function startGesture(e: PointerEvent): Gesture | null {
      const proj = map!.getProjection();
      const center = map!.getCenter();
      const zoom = map!.getZoom();
      if (!proj || !center || zoom == null) return null;
      const rect = el.getBoundingClientRect();
      const offsetX = e.clientX - (rect.left + rect.width / 2);
      const offsetY = e.clientY - (rect.top + rect.height / 2);
      const c = proj.fromLatLngToPoint(center);
      if (!c) return null;
      const scale = 2 ** zoom;
      return {
        pointerId: e.pointerId,
        startY: e.clientY,
        startZoom: zoom,
        offsetX,
        offsetY,
        anchor: new google.maps.Point(c.x + offsetX / scale, c.y + offsetY / scale),
        dragging: false,
      };
    }

    function animateTapZoom(g: Gesture) {
      cancelAnimationFrame(tapAnim);
      const t0 = performance.now();
      const step = (now: number) => {
        const p = Math.min(1, (now - t0) / TAP_ZOOM_ANIM_MS);
        const eased = 1 - (1 - p) ** 3;
        applyZoom(g, g.startZoom + eased);
        if (p < 1) tapAnim = requestAnimationFrame(step);
      };
      tapAnim = requestAnimationFrame(step);
    }

    function onPointerDown(e: PointerEvent) {
      if (!isTouch(e)) return;
      if (gesture) {
        // A second finger mid-gesture: just end ours.
        gesture = null;
        return;
      }
      if (!e.isPrimary || onMarker(e)) {
        lastTap = null;
        return;
      }
      const now = performance.now();
      const isSecondTap =
        lastTap != null &&
        now - lastTap.t < DOUBLE_TAP_MS &&
        Math.hypot(e.clientX - lastTap.x, e.clientY - lastTap.y) < DOUBLE_TAP_SLOP_PX;
      lastTap = null;
      if (isSecondTap) {
        const g = startGesture(e);
        if (g) {
          cancelAnimationFrame(tapAnim);
          gesture = g;
          swallowTouch = true;
          swallow(e);
          return;
        }
      }
      down = { pointerId: e.pointerId, t: now, x: e.clientX, y: e.clientY };
    }

    function onPointerMove(e: PointerEvent) {
      if (!gesture || e.pointerId !== gesture.pointerId) return;
      swallow(e);
      const dy = e.clientY - gesture.startY;
      if (!gesture.dragging && Math.abs(dy) < DRAG_START_PX) return;
      gesture.dragging = true;
      pendingZoom = gesture.startZoom + dy / PX_PER_ZOOM_LEVEL;
      if (!frame) {
        const g = gesture;
        frame = requestAnimationFrame(() => {
          frame = 0;
          if (pendingZoom != null) applyZoom(g, pendingZoom);
          pendingZoom = null;
        });
      }
    }

    function onPointerUp(e: PointerEvent) {
      if (!isTouch(e)) return;
      if (gesture && e.pointerId === gesture.pointerId) {
        swallow(e);
        if (!gesture.dragging && e.type === "pointerup") animateTapZoom(gesture);
        gesture = null;
        return;
      }
      if (down && e.pointerId === down.pointerId && e.type === "pointerup") {
        const quick = performance.now() - down.t < TAP_MAX_MS;
        const still = Math.hypot(e.clientX - down.x, e.clientY - down.y) < TAP_MAX_MOVE_PX;
        if (quick && still) lastTap = { t: performance.now(), x: e.clientX, y: e.clientY };
      }
      down = null;
    }

    // Touch events of a swallowed gesture are hidden from Google too (and preventDefault
    // on them stops the browser synthesizing mouse events/clicks afterwards).
    function onTouch(e: TouchEvent) {
      if (!swallowTouch) return;
      swallow(e);
      if ((e.type === "touchend" || e.type === "touchcancel") && e.touches.length === 0) {
        swallowTouch = false;
      }
    }

    const opts: AddEventListenerOptions = { capture: true, passive: false };
    el.addEventListener("pointerdown", onPointerDown, opts);
    el.addEventListener("pointermove", onPointerMove, opts);
    el.addEventListener("pointerup", onPointerUp, opts);
    el.addEventListener("pointercancel", onPointerUp, opts);
    for (const t of ["touchstart", "touchmove", "touchend", "touchcancel"] as const) {
      el.addEventListener(t, onTouch, opts);
    }
    return () => {
      cancelAnimationFrame(frame);
      cancelAnimationFrame(tapAnim);
      el.removeEventListener("pointerdown", onPointerDown, opts);
      el.removeEventListener("pointermove", onPointerMove, opts);
      el.removeEventListener("pointerup", onPointerUp, opts);
      el.removeEventListener("pointercancel", onPointerUp, opts);
      for (const t of ["touchstart", "touchmove", "touchend", "touchcancel"] as const) {
        el.removeEventListener(t, onTouch, opts);
      }
    };
  }, [map]);

  return null;
}
