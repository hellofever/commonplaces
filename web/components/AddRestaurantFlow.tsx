"use client";

import { useState } from "react";
import { X } from "@phosphor-icons/react";
import { RestaurantForm } from "./RestaurantForm";
import { useRestaurantUI } from "./AppShell";
import { ModalHeader } from "./BottomSheet";
import { suggestTagName } from "@/lib/tags";
import {
  acknowledgeListing,
  deleteRestaurants,
  findByPlaceId,
  insertRestaurant,
  updateRestaurant,
} from "@/lib/restaurants";
import { snapshotFromDetails, type ListingSnapshot, type PlaceDetailsResponse } from "@/lib/listing";
import { linkPendingPhotos } from "@/lib/photos";
import { placesFetch } from "@/lib/placesApi";
import type { Restaurant, RestaurantFormValues } from "@/lib/types";

interface SearchResult {
  placeId: string;
  name: string;
  address: string;
}

function toFormInitial(restaurant: Restaurant): Partial<RestaurantFormValues> {
  return {
    name: restaurant.name,
    address: restaurant.address,
    lat: restaurant.lat,
    lng: restaurant.lng,
    phone: restaurant.phone,
    website: restaurant.website,
    price_level: restaurant.price_level,
    opening_hours: restaurant.opening_hours,
    google_place_id: restaurant.google_place_id,
    notes: restaurant.notes,
    photo_url: restaurant.photo_url,
    primary_tag_id: restaurant.primary_tag_id,
    typeIds: restaurant.types.map((t) => t.id),
    tagIds: restaurant.tags.map((t) => t.id),
    areaIds: restaurant.areas.map((t) => t.id),
  };
}

export function AddRestaurantFlow({
  editing,
  onSaved,
  initialQuery,
  onClose,
}: {
  editing?: Restaurant;
  onSaved: (restaurant: Restaurant) => void;
  initialQuery?: string;
  onClose: () => void;
}) {
  const { activeDestinationId, activeDestination, removeRestaurantsCache } = useRestaurantUI();
  // The restaurant's own destination on edit (editing never moves a restaurant between
  // destinations), or whichever one is currently active on add.
  const destinationId = editing ? editing.destination_id : activeDestinationId;
  const [step, setStep] = useState<"search" | "results" | "form">(editing ? "form" : "search");
  const [query, setQuery] = useState(initialQuery ?? "");
  const [results, setResults] = useState<SearchResult[]>([]);
  const [searched, setSearched] = useState(false);
  const [loading, setLoading] = useState(false);
  const [formInitial, setFormInitial] = useState<Partial<RestaurantFormValues>>(
    editing ? toFormInitial(editing) : {}
  );
  const [suggestedTagName, setSuggestedTagName] = useState<string | null>(null);
  const [duplicate, setDuplicate] = useState<Restaurant | null>(null);
  // Google listing the new place was filled from (add only).
  const [addedListing, setAddedListing] = useState<ListingSnapshot | null>(null);

  async function runSearch(e: React.FormEvent) {
    e.preventDefault();
    if (!query.trim()) return;
    setLoading(true);
    setDuplicate(null);
    try {
      const bias =
        activeDestination?.lat != null && activeDestination?.lng != null
          ? { lat: activeDestination.lat, lng: activeDestination.lng }
          : undefined;
      const res = await placesFetch("search", { query, bias });
      const data = await res.json();
      setResults(data.results ?? []);
      setSearched(true);
      setStep("results");
    } finally {
      setLoading(false);
    }
  }

  async function pickResult(result: SearchResult) {
    setLoading(true);
    try {
      const existing = await findByPlaceId(result.placeId);
      if (existing) {
        setDuplicate(existing);
        return;
      }

      const res = await placesFetch("details", { placeId: result.placeId });
      const details = (await res.json()) as PlaceDetailsResponse;
      setAddedListing(snapshotFromDetails(details));

      setFormInitial({
        name: details.name,
        address: details.address,
        lat: details.lat,
        lng: details.lng,
        phone: details.phone,
        website: details.website,
        price_level: details.priceLevel,
        opening_hours: details.openingHours,
        google_place_id: details.placeId,
        typeIds: [],
        tagIds: [],
        areaIds: [],
      });
      setSuggestedTagName(suggestTagName(details.primaryType));
      setStep("form");
    } finally {
      setLoading(false);
    }
  }

  function addManually() {
    setAddedListing(null);
    setFormInitial({});
    setSuggestedTagName(null);
    setStep("form");
  }

  async function handleSave(
    values: RestaurantFormValues,
    pendingPhotoPaths: string[],
    reviewedListing: ListingSnapshot | null
  ): Promise<Restaurant> {
    if (!destinationId) throw new Error("No active destination to save this restaurant under.");
    const input = { ...values, destination_id: destinationId };
    let saved = editing ? await updateRestaurant(editing.id, input) : await insertRestaurant(input);
    // The Google listing as reviewed (edit) or added from (add) becomes the baseline
    // future listing checks compare against.
    const baseline = editing ? reviewedListing : values.google_place_id ? addedListing : null;
    if (baseline) {
      try {
        await acknowledgeListing(saved.id, baseline);
        saved = { ...saved, listing_pending: null, listing_checked_at: new Date().toISOString() };
      } catch (err) {
        // Not fatal: the place itself is saved (e.g. 0014 not applied yet).
        console.error(err);
      }
    }
    if (pendingPhotoPaths.length) {
      await linkPendingPhotos(saved.id, pendingPhotoPaths);
    }
    // `saved` was fetched before the pending photos were linked, so its count is short.
    const result = pendingPhotoPaths.length
      ? { ...saved, photo_count: saved.photo_count + pendingPhotoPaths.length }
      : saved;
    onSaved(result);
    return result;
  }

  async function handleDelete() {
    if (!editing) return;
    await deleteRestaurants([editing.id]);
    removeRestaurantsCache([editing.id]);
    onClose();
  }

  if (duplicate) {
    return (
      <div className="flex flex-col gap-3 py-5">
        <ModalHeader
          title={<h2 className="text-lg">Already on your list</h2>}
          onClose={onClose}
        />
        <p className="text-sm text-black/70 dark:text-white/70">
          <b>{duplicate.name}</b> is already saved.
        </p>
        <button
          onClick={() => {
            setFormInitial(toFormInitial(duplicate));
            setDuplicate(null);
            setStep("form");
          }}
          className="rounded-lg bg-black py-2 text-sm font-medium text-white dark:bg-white dark:text-black"
        >
          View / edit it instead
        </button>
      </div>
    );
  }

  if (step === "form") {
    return (
      <>
        <ModalHeader
          title={
            <h2 className="text-lg">{editing ? "Edit place" : "Add place"}</h2>
          }
          onClose={onClose}
          className="sticky top-0 z-10 bg-popover pt-5 pb-3"
        />
        <RestaurantForm
          initial={formInitial}
          restaurantId={editing?.id}
          destinationId={destinationId}
          onSubmit={handleSave}
          suggestedTagName={suggestedTagName}
          onDelete={editing ? handleDelete : undefined}
          listing={
            editing?.google_place_id
              ? { placeId: editing.google_place_id, pending: editing.listing_pending }
              : undefined
          }
        />
      </>
    );
  }

  // Search step. Mobile (below sm): tall sheet (24px short of the top, see AppShell) with
  // an "Add place" heading and close button at its top, the field below, no Search button -- the
  // keyboard's Search/Return key submits -- then "add manually", then results, with a
  // "Loading…" line in their place while a search runs. Desktop (sm+) keeps the dialog
  // layout: title row, field + Search button, "add manually", then results.
  return (
    <div className="flex flex-col gap-3 py-5">
      <ModalHeader
        title={<h2 className="text-lg">Add place</h2>}
        onClose={onClose}
        className="hidden sm:flex"
      />
      {/* Mobile heading: same style as the place name on the map card (text-xl bold),
          with the close button moved up beside it, so the field below gets the full width. */}
      <div className="-mr-3 flex items-center justify-between sm:hidden">
        <h2 className="text-xl font-bold">Add place</h2>
        <button
          type="button"
          onClick={onClose}
          aria-label="Close"
          className="flex h-12 w-12 shrink-0 items-center justify-center text-black/50 dark:text-white/50"
        >
          <X size={24} weight="bold" />
        </button>
      </div>
      <div className="flex items-center gap-2">
        <form onSubmit={runSearch} className="flex min-w-0 flex-1 gap-2">
          <input
            autoFocus
            value={query}
            onChange={(e) => setQuery(e.target.value)}
            placeholder="Search for a restaurant…"
            enterKeyHint="search"
            className="min-w-0 flex-1 rounded-lg border border-black/10 px-3 py-2 text-sm dark:border-white/10 dark:bg-white/5"
          />
          <button
            type="submit"
            className="hidden rounded-lg bg-black px-4 py-2 text-sm text-white sm:block dark:bg-white dark:text-black"
          >
            {loading ? "…" : "Search"}
          </button>
        </form>
      </div>
      <button
        onClick={addManually}
        className="w-fit text-sm text-black/60 underline dark:text-white/60"
      >
        or add manually
      </button>

      {/* Placeholder for a loading animation -- target .add-place-loading to style it.
          mt-7 on top of the column's 12px gap = 40px above loading/results on mobile. */}
      {loading && (
        <p className="add-place-loading max-sm:mt-7 text-sm text-black/60 sm:hidden dark:text-white/60">Loading…</p>
      )}

      {step === "results" && !(loading && results.length === 0) && (
        <div className={`flex flex-col gap-2 max-sm:mt-7 ${loading ? "max-sm:hidden" : ""}`}>
          {searched && results.length === 0 && (
            <p className="text-sm text-black/60 dark:text-white/60">
              No matches — try a different search or add manually.
            </p>
          )}
          {results.map((r) => (
            <button
              key={r.placeId}
              onClick={() => pickResult(r)}
              className="flex flex-col rounded-lg border border-black/10 px-3 py-2 text-left text-sm hover:bg-black/[.03] dark:border-white/10 dark:hover:bg-white/5"
            >
              <span className="font-bold">{r.name}</span>
              <span className="text-black/60 dark:text-white/60">{r.address}</span>
            </button>
          ))}
        </div>
      )}
    </div>
  );
}
