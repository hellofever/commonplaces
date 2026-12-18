"use client";

import { useState } from "react";
import {
  DotsThree,
  GpsFix,
  MapPin,
  Star,
  Storefront,
  Tag,
  X,
} from "@phosphor-icons/react";
import { PHOSPHOR_ICON_MAP, tagColor, tagIcon } from "@/lib/tags";
import { googleMapsPlaceUrl } from "@/lib/googleMaps";
import { getOpenStatus } from "@/lib/hours";
import { setFavourite } from "@/lib/restaurants";
import { useRestaurantUI } from "./AppShell";
import type { Restaurant } from "@/lib/types";

export function RestaurantCardContent({
  restaurant,
  onClose,
  onLocate,
  locateActive = false,
  showActions = true,
  closeButtonPosition = "inline",
}: {
  restaurant: Restaurant;
  onClose?: () => void;
  onLocate?: () => void;
  locateActive?: boolean;
  showActions?: boolean;
  closeButtonPosition?: "inline" | "corner";
}) {
  const { openDetail, patchRestaurantCache } = useRestaurantUI();
  const openStatus = getOpenStatus(restaurant.opening_hours);
  const [favourite, setFavouriteState] = useState(restaurant.is_favourite);
  const [toggling, setToggling] = useState(false);

  const mapsUrl = googleMapsPlaceUrl(restaurant);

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

  const isCorner = closeButtonPosition === "corner";
  const headerButtonClass = `flex shrink-0 items-center justify-center text-black/50 dark:text-white/50 ${
    isCorner ? "h-8 w-8" : "h-12 w-12"
  }`;
  const headerIconSize = isCorner ? 20 : 24;

  return (
    <div className="flex flex-col gap-3">
      <div className="flex items-center gap-2">
        <h3
          className={`min-w-0 flex-1 text-xl font-bold ${
            isCorner ? (onLocate ? "pr-24" : "pr-16") : ""
          }`}
        >
          {restaurant.name}
        </h3>
        <div
          className={`flex shrink-0 items-center ${
            isCorner ? "absolute right-4 top-4" : "self-start"
          }`}
        >
          {onLocate && (
            <button
              type="button"
              onClick={onLocate}
              disabled={locateActive}
              aria-label="Locate on map"
              aria-pressed={locateActive}
              // Centred on this place: shown in the active red (like the favourite star
              // and the map's own locate button), still non-interactive until the map moves.
              className={`${headerButtonClass} ${locateActive ? "!text-red-500" : ""}`}
            >
              <GpsFix size={headerIconSize} weight={locateActive ? "fill" : "bold"} />
            </button>
          )}
          {showActions && (
            <button
              type="button"
              onClick={() => handleToggleFavourite()}
              disabled={toggling}
              aria-label={favourite ? "Remove from favourites" : "Add to favourites"}
              aria-pressed={favourite}
              className={`${headerButtonClass} ${favourite ? "!text-red-500" : ""}`}
            >
              <Star size={headerIconSize} weight={favourite ? "fill" : "bold"} />
            </button>
          )}
          {onClose && (
            <button
              type="button"
              onClick={onClose}
              aria-label="Close"
              className={headerButtonClass}
            >
              <X size={headerIconSize} weight="bold" />
            </button>
          )}
        </div>
      </div>

      <div className="flex flex-wrap items-center gap-1">
        {restaurant.types.map((t) => {
          const Icon = PHOSPHOR_ICON_MAP[tagIcon(t)];
          return (
            <span
              key={t.id}
              className="inline-flex items-center gap-1 rounded-full border px-2.5 py-1 text-[11px] font-medium text-white dark:text-black"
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
            className="inline-flex items-center gap-1 rounded-full border border-black/15 px-2.5 py-1 text-[11px] font-medium text-black/60 dark:border-white/15 dark:text-white/60"
          >
            <MapPin size={12} weight="fill" />
            {a.name}
          </span>
        ))}
      </div>

      {restaurant.tags.length > 0 && (
        <div className="flex items-center gap-2 text-xs text-black/60 dark:text-white/60">
          <Tag size={14} className="shrink-0 text-black/40 dark:text-white/40" />
          <span className="min-w-0 flex-1">{restaurant.tags.map((t) => t.name).join(", ")}</span>
        </div>
      )}

      {restaurant.address && (
        <div className="flex items-center gap-1.5 text-sm font-medium">
          <MapPin size={14} weight="fill" className="shrink-0 text-black/40 dark:text-white/40" />
          <span className="min-w-0 flex-1 truncate">{restaurant.address}</span>
        </div>
      )}

      <div className={`flex items-center gap-1.5 text-sm font-medium ${openStatus.textClass}`}>
        <Storefront size={14} weight="fill" className={`shrink-0 ${openStatus.iconClass}`} />
        {openStatus.label}
      </div>

      {showActions && (
        <div className="flex items-center gap-2">
          {/* Same as the detail sheet's actions: red pill primary (same classes as its
              "Open in Google Maps") and a 48px bordered circle like its edit button. */}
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
            onClick={() => openDetail(restaurant)}
            aria-label="More details"
            className="flex h-12 w-12 shrink-0 items-center justify-center rounded-full border border-black/10 dark:border-white/10"
          >
            <DotsThree size={16} weight="bold" />
          </button>
        </div>
      )}
    </div>
  );
}
