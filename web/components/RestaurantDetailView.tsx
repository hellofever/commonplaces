"use client";

import { useEffect, useState } from "react";
import {
  CaretDown,
  Globe,
  MapPin,
  PencilSimple,
  Phone,
  Star,
  Tag,
  X,
} from "@phosphor-icons/react";
import { PHOSPHOR_ICON_MAP, tagColor, tagIcon } from "@/lib/tags";
import { googleMapsPlaceUrl } from "@/lib/googleMaps";
import { checkListing, needsListingCheck, setFavourite } from "@/lib/restaurants";
import { businessStatusLabel } from "@/lib/listing";
import { fetchRestaurantPhotos } from "@/lib/photos";
import { useRestaurantUI } from "./AppShell";
import { FadeImage } from "./FadeImage";
import type { OpeningPeriod, Restaurant } from "@/lib/types";

// Indexed by Google's day-of-week convention (0 = Sunday), but displayed Monday-first.
const DAY_NAMES = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
const DISPLAY_ORDER = [1, 2, 3, 4, 5, 6, 0];

function pad(n: number) {
  return String(n).padStart(2, "0");
}

function formatClock(hour: number, minute: number): { display: string; meridiem: "am" | "pm" } {
  const meridiem = hour >= 12 ? "pm" : "am";
  const h12 = hour % 12 || 12;
  return { display: minute === 0 ? `${h12}` : `${h12}:${pad(minute)}`, meridiem };
}

// Drops a redundant meridiem when both ends of the range fall on the same side of
// noon/midnight (e.g. "5–10 pm"), and only shows it twice when they differ (e.g.
// "11 am–2 pm").
function formatRange(period: OpeningPeriod): string {
  const open = formatClock(period.open.hour, period.open.minute);
  if (!period.close) return `${open.display} ${open.meridiem}`;
  const close = formatClock(period.close.hour, period.close.minute);
  return open.meridiem === close.meridiem
    ? `${open.display}–${close.display} ${close.meridiem}`
    : `${open.display} ${open.meridiem}–${close.display} ${close.meridiem}`;
}

// One block per day, Monday first -- a day with no period at all (Places omits closed
// days entirely rather than marking them) has an empty ranges array, rendered as
// "Closed"; a day with multiple periods (e.g. split lunch/dinner) gets one line each.
function hoursByDay(periods: OpeningPeriod[]): { day: string; ranges: string[] }[] {
  return DISPLAY_ORDER.map((dayIndex) => ({
    day: DAY_NAMES[dayIndex],
    ranges: periods.filter((p) => p.open.day === dayIndex).map(formatRange),
  }));
}

export function RestaurantDetailView({
  restaurant,
  onEdit,
  onClose,
}: {
  restaurant: Restaurant;
  onEdit: () => void;
  onClose: () => void;
}) {
  const mapsUrl = googleMapsPlaceUrl(restaurant);
  // Only link out to http(s) URLs -- website is freeform user text (form or Sheet
  // paste), so anything else (e.g. a javascript: URL) renders as plain text instead.
  const websiteHref =
    restaurant.website && /^https?:\/\//i.test(restaurant.website.trim())
      ? restaurant.website.trim()
      : null;
  const { patchRestaurantCache } = useRestaurantUI();
  const [favourite, setFavouriteState] = useState(restaurant.is_favourite);
  const [toggling, setToggling] = useState(false);
  const [hoursOpen, setHoursOpen] = useState(true);
  const [photos, setPhotos] = useState<{ id: string; url: string }[]>([]);
  const [photosLoading, setPhotosLoading] = useState(true);

  useEffect(() => {
    let cancelled = false;
    fetchRestaurantPhotos(restaurant.id)
      .then((data) => {
        if (!cancelled) {
          setPhotos(data);
          setPhotosLoading(false);
        }
      })
      .catch(() => {
        if (!cancelled) setPhotosLoading(false);
      });
    return () => {
      cancelled = true;
    };
  }, [restaurant.id]);

  // Re-check the Google listing when it hasn't been checked in 30 days. Listings live
  // in their own table (no realtime), so the result is patched into the cache here,
  // which shows the "Listing changed" pill.
  useEffect(() => {
    if (!needsListingCheck(restaurant)) return;
    checkListing(restaurant)
      .then(({ pending, checkedAt }) =>
        patchRestaurantCache({ ...restaurant, listing_pending: pending, listing_checked_at: checkedAt })
      )
      .catch(console.error);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [restaurant.id]);

  async function handleToggleFavourite() {
    const next = !favourite;
    setFavouriteState(next);
    setToggling(true);
    try {
      await setFavourite(restaurant.id, next);
      patchRestaurantCache({ ...restaurant, is_favourite: next });
    } catch (err) {
      setFavouriteState(!next);
      console.error(err);
    } finally {
      setToggling(false);
    }
  }

  const listingClosed = businessStatusLabel(restaurant.listing_pending?.business_status);

  return (
    <div className="flex flex-col gap-3">
      <div className="flex items-center gap-2">
        <h2 className="min-w-0 flex-1 text-xl font-bold md:pr-16">{restaurant.name}</h2>
        {/* Same sizing as the map card's header buttons (RestaurantCardContent): inline
            48px / 24px icons with no gap on mobile; on desktop 32px / 20px icons pinned
            16px from the sheet's top-right corner. */}
        <div className="flex shrink-0 items-center self-start md:absolute md:right-4 md:top-4">
          <button
            type="button"
            onClick={handleToggleFavourite}
            disabled={toggling}
            aria-label={favourite ? "Remove from favourites" : "Add to favourites"}
            className={`flex h-12 w-12 shrink-0 items-center justify-center disabled:opacity-50 md:h-8 md:w-8 ${
              favourite ? "text-red-500" : "text-black/50 dark:text-white/50"
            }`}
          >
            <Star weight={favourite ? "fill" : "bold"} className="size-6 md:size-5" />
          </button>
          <button
            type="button"
            onClick={onClose}
            aria-label="Close"
            className="flex h-12 w-12 shrink-0 items-center justify-center text-black/50 md:h-8 md:w-8 dark:text-white/50"
          >
            <X weight="bold" className="size-6 md:size-5" />
          </button>
        </div>
      </div>

      {restaurant.listing_pending && (
        <button
          type="button"
          onClick={onEdit}
          className="self-start rounded-full bg-amber-500/15 px-3 py-1 text-xs font-medium text-amber-700 dark:text-amber-300"
        >
          {listingClosed ? `Google: ${listingClosed.toLowerCase()} · Review` : "Listing changed · Review"}
        </button>
      )}

      <div className="flex flex-wrap items-center gap-1.5">
        {restaurant.types.map((t) => {
          const Icon = PHOSPHOR_ICON_MAP[tagIcon(t)];
          return (
            <span
              key={t.id}
              className="inline-flex items-center gap-1 rounded-full border px-2.5 py-1 text-xs font-medium text-white dark:text-black"
              style={{ background: tagColor(t), borderColor: tagColor(t) }}
            >
              {Icon && <Icon size={12} weight="fill" />}
              {t.name}
            </span>
          );
        })}
        {restaurant.areas.map((a) => (
          <span
            key={a.id}
            className="inline-flex items-center gap-1 rounded-full border border-black/15 px-2.5 py-1 text-xs font-medium text-black/60 dark:border-white/15 dark:text-white/60"
          >
            <MapPin size={12} weight="fill" />
            {a.name}
          </span>
        ))}
        {restaurant.price_level && (
          <span className="text-xs font-medium text-black/60 dark:text-white/60">
            {"$".repeat(restaurant.price_level)}
          </span>
        )}
      </div>

      {restaurant.tags.length > 0 && (
        <div className="flex items-center gap-2 text-xs text-black/60 dark:text-white/60">
          <Tag size={14} className="shrink-0 text-black/40 dark:text-white/40" />
          <span className="min-w-0 flex-1">{restaurant.tags.map((t) => t.name).join(", ")}</span>
        </div>
      )}

      {/* The row only exists when the place has photos: photo_count arrives with the
          place itself, so the sheet knows before it fetches and shows exactly that many
          placeholders (no "3 grey boxes, then nothing" flash). The fetch still runs when
          the count is 0, in case it's stale (e.g. photos added on another device), and
          the row appears if any turn up. */}
      {(photos.length > 0 || (photosLoading && restaurant.photo_count > 0)) && (
        <div className="-mx-1 flex gap-2 overflow-x-auto px-1">
          {photosLoading ? (
            Array.from({ length: restaurant.photo_count }).map((_, i) => (
              <div
                key={i}
                className="h-28 w-28 shrink-0 animate-pulse rounded-lg bg-black/5 dark:bg-white/10"
              />
            ))
          ) : (
            photos.map((photo) => (
              <FadeImage
                key={photo.id}
                src={photo.url}
                className="h-28 w-28 shrink-0 rounded-lg"
                showSkeleton={false}
                onError={() => {
                  fetchRestaurantPhotos(restaurant.id, { force: true })
                    .then(setPhotos)
                    .catch(() => {});
                }}
              />
            ))
          )}
        </div>
      )}

      {(restaurant.address || restaurant.phone || websiteHref || restaurant.website) && (
        <>
          <div className="border-t border-black/10 dark:border-white/10" />
          <div className="flex flex-col gap-1.5">
            <h3 className="text-sm font-medium text-black/70 dark:text-white/70">Details</h3>
            <div className="flex flex-col gap-0.5 text-sm">
              {restaurant.address && (
                <div className="flex items-center gap-2">
                  <MapPin size={14} className="shrink-0 text-black/40 dark:text-white/40" />
                  <span className="min-w-0 flex-1 font-medium text-black/70 dark:text-white/70">
                    {restaurant.address}
                  </span>
                </div>
              )}
              {restaurant.phone && (
                <div className="flex items-center gap-2">
                  <Phone size={14} className="shrink-0 text-black/40 dark:text-white/40" />
                  <span className="min-w-0 flex-1 font-medium text-black/70 dark:text-white/70">
                    {restaurant.phone}
                  </span>
                </div>
              )}
              {(websiteHref || restaurant.website) && (
                <div className="flex items-center gap-2">
                  <Globe size={14} className="shrink-0 text-black/40 dark:text-white/40" />
                  {websiteHref ? (
                    <a
                      href={websiteHref}
                      target="_blank"
                      rel="noreferrer"
                      className="min-w-0 flex-1 truncate font-medium text-red-500 underline"
                    >
                      {websiteHref}
                    </a>
                  ) : (
                    <span className="min-w-0 flex-1 truncate font-medium text-black/70 dark:text-white/70">
                      {restaurant.website}
                    </span>
                  )}
                </div>
              )}
            </div>
          </div>
        </>
      )}

      <div className="border-t border-black/10 dark:border-white/10" />

      <div className="flex flex-col gap-1.5">
        <button
          type="button"
          onClick={() => setHoursOpen((o) => !o)}
          className="flex items-center justify-between gap-2"
        >
          <h3 className="text-sm font-medium text-black/70 dark:text-white/70">Opening hours</h3>
          <CaretDown
            size={12}
            weight="bold"
            className={`text-black/40 transition-transform dark:text-white/40 ${hoursOpen ? "rotate-180" : ""}`}
          />
        </button>
        {hoursOpen &&
          (restaurant.opening_hours && restaurant.opening_hours.length > 0 ? (
            <div className="flex flex-col gap-0.5 text-sm">
              {hoursByDay(restaurant.opening_hours).map(({ day, ranges }) => (
                <div key={day} className="flex justify-between gap-4">
                  <span>{day}</span>
                  <span
                    className={
                      ranges.length > 0
                        ? "text-black/70 dark:text-white/70"
                        : "text-black/40 dark:text-white/40"
                    }
                  >
                    {ranges.length > 0 ? ranges.join(", ") : "Closed"}
                  </span>
                </div>
              ))}
            </div>
          ) : (
            <p className="text-sm text-black/70 dark:text-white/70">Hours not set</p>
          ))}
      </div>

      {restaurant.notes && (
        <>
          <div className="border-t border-black/10 dark:border-white/10" />
          <div className="flex flex-col gap-1.5">
            <h3 className="text-sm font-medium text-black/70 dark:text-white/70">Notes</h3>
            <p className="text-sm italic text-black/60 dark:text-white/60">{restaurant.notes}</p>
          </div>
        </>
      )}
      <div className="mt-2 flex items-center gap-2">
        {mapsUrl && (
          <a
            href={mapsUrl}
            target="_blank"
            rel="noreferrer"
            className="flex flex-1 items-center justify-center gap-2 rounded-full bg-red-500 h-12 text-center font-heading font-bold text-sm text-white"
          >
            <MapPin size={16} weight="bold" />
            Open in Google Maps
          </a>
        )}
        <button
          type="button"
          onClick={onEdit}
          aria-label="Edit"
          className="flex h-12 w-12 shrink-0 items-center justify-center rounded-full border border-black/10 dark:border-white/10"
        >
          <PencilSimple size={16} weight="bold" />
        </button>
      </div>
    </div>
  );
}
