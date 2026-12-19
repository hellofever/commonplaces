"use client";

import { useEffect, useState } from "react";
import { TagPicker } from "./TagPicker";
import { PhotoUploader, type PhotoUploadState } from "./PhotoUploader";
import { DeleteConfirmDialog } from "./DeleteConfirmDialog";
import { ListingUpdatePanel } from "./ListingUpdatePanel";
import { useRestaurantUI } from "./AppShell";
import { tagColor } from "@/lib/tags";
import type { ListingField, ListingSnapshot } from "@/lib/listing";
import type { Restaurant, RestaurantFormValues } from "@/lib/types";

const EMPTY_PHOTO_UPLOAD_STATE: PhotoUploadState = { pendingStoragePaths: [], uploading: false };

export function RestaurantForm({
  initial,
  restaurantId,
  destinationId,
  onSubmit,
  submitLabel = "Save place",
  suggestedTagName,
  onDelete,
  listing,
}: {
  initial: Partial<RestaurantFormValues>;
  restaurantId?: string;
  // The restaurant's own destination on edit, or the currently active one on add --
  // Tags/Area are scoped per destination, so creating one needs this (see TagPicker).
  destinationId: string | null;
  // Third argument: the Google listing the person reviewed in this form, if any, so the
  // caller can record it as the new baseline (see lib/listing.ts).
  onSubmit: (
    values: RestaurantFormValues,
    pendingPhotoPaths: string[],
    reviewedListing: ListingSnapshot | null
  ) => Promise<Restaurant>;
  submitLabel?: string;
  suggestedTagName?: string | null;
  onDelete?: () => Promise<void> | void;
  // Edit only, for places added from Google: enables "Update from listing".
  listing?: { placeId: string; pending: ListingSnapshot | null };
}) {
  const [name, setName] = useState(initial.name ?? "");
  const [typeIds, setTypeIds] = useState<string[]>(initial.typeIds ?? []);
  const [tagIds, setTagIds] = useState<string[]>(initial.tagIds ?? []);
  const [areaIds, setAreaIds] = useState<string[]>(initial.areaIds ?? []);
  const [primaryTagId, setPrimaryTagId] = useState<string | null>(initial.primary_tag_id ?? null);
  const [address, setAddress] = useState(initial.address ?? "");
  const [lat, setLat] = useState<number | "">(initial.lat ?? "");
  const [lng, setLng] = useState<number | "">(initial.lng ?? "");
  const [phone, setPhone] = useState(initial.phone ?? "");
  const [website, setWebsite] = useState(initial.website ?? "");
  const [priceLevel, setPriceLevel] = useState<number | null>(initial.price_level ?? null);
  const [notes, setNotes] = useState(initial.notes ?? "");
  const [openingHours, setOpeningHours] = useState(initial.opening_hours ?? null);
  const [reviewedListing, setReviewedListing] = useState<ListingSnapshot | null>(listing?.pending ?? null);
  const [photoUpload, setPhotoUpload] = useState<PhotoUploadState>(EMPTY_PHOTO_UPLOAD_STATE);
  const { types: typeOptions } = useRestaurantUI();
  const [editingLocation, setEditingLocation] = useState(initial.lat === undefined);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [confirmingDelete, setConfirmingDelete] = useState(false);
  const [deleting, setDeleting] = useState(false);

  // Keep primaryTagId valid as the type selection changes: auto-pick when there's
  // exactly one, clear/reassign if the current primary was removed.
  useEffect(() => {
    if (typeIds.length === 0) {
      setPrimaryTagId(null);
    } else if (typeIds.length === 1) {
      setPrimaryTagId(typeIds[0]);
    } else if (primaryTagId && !typeIds.includes(primaryTagId)) {
      setPrimaryTagId(typeIds[0]);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [typeIds]);

  const inputClass =
    "rounded-lg border border-black/10 px-3 py-2 text-sm dark:border-white/10 dark:bg-white/5";
  const selectedTypeOptions = typeOptions.filter((t) => typeIds.includes(t.id));
  const isReadyToSave =
    name.trim() !== "" &&
    typeIds.length > 0 &&
    typeIds.length <= 3 &&
    areaIds.length > 0 &&
    !photoUpload.uploading;

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    if (!name) {
      setError("Name is required.");
      return;
    }
    if (typeIds.length === 0 || typeIds.length > 3) {
      setError("Pick 1 to 3 types.");
      return;
    }
    if (areaIds.length === 0) {
      setError("Pick at least one area.");
      return;
    }
    if (photoUpload.uploading) {
      setError("Photos are still uploading — wait for them to finish.");
      return;
    }
    setSaving(true);
    setError(null);
    try {
      await onSubmit(
        {
          name,
          primary_tag_id: primaryTagId,
          lat: lat === "" ? null : Number(lat),
          lng: lng === "" ? null : Number(lng),
          address: address || null,
          phone: phone || null,
          website: website || null,
          price_level: priceLevel,
          opening_hours: openingHours,
          google_place_id: initial.google_place_id ?? null,
          notes: notes || null,
          photo_url: initial.photo_url ?? null,
          typeIds,
          tagIds,
          areaIds,
        },
        photoUpload.pendingStoragePaths,
        reviewedListing
      );
    } catch (err) {
      setError(err instanceof Error ? err.message : "Something went wrong.");
    } finally {
      setSaving(false);
    }
  }

  function applyListing(fields: ListingField[], l: ListingSnapshot) {
    for (const field of fields) {
      if (field === "name") setName(l.name);
      if (field === "address") setAddress(l.address ?? "");
      if (field === "location") {
        setLat(l.lat ?? "");
        setLng(l.lng ?? "");
      }
      if (field === "phone") setPhone(l.phone ?? "");
      if (field === "website") setWebsite(l.website ?? "");
      if (field === "price_level") setPriceLevel(l.price_level);
      if (field === "opening_hours") setOpeningHours(l.opening_hours);
    }
  }

  async function handleDeleteConfirmed() {
    if (!onDelete) return;
    setDeleting(true);
    try {
      await onDelete();
    } finally {
      setDeleting(false);
      setConfirmingDelete(false);
    }
  }

  return (
    <form onSubmit={handleSubmit} className="flex flex-col gap-4">
      {listing && (
        <ListingUpdatePanel
          placeId={listing.placeId}
          pending={listing.pending}
          current={{
            name,
            address: address || null,
            lat: lat === "" ? null : Number(lat),
            lng: lng === "" ? null : Number(lng),
            phone: phone || null,
            website: website || null,
            price_level: priceLevel,
            opening_hours: openingHours,
            business_status: null,
          }}
          onApply={applyListing}
          onReviewed={setReviewedListing}
        />
      )}

      <label className="flex flex-col gap-1 text-sm">
        Name
        <input required value={name} onChange={(e) => setName(e.target.value)} className={inputClass} />
      </label>

      <TagPicker
        kind="type"
        label="Type"
        multiple
        maxSelections={3}
        selectedIds={typeIds}
        onChange={setTypeIds}
        initialQuery={suggestedTagName ?? undefined}
      />

      {selectedTypeOptions.length > 1 && (
        <div className="flex flex-col gap-1.5 text-sm">
          <span>Primary type (colors the map pin)</span>
          <div className="flex flex-wrap gap-1.5">
            {selectedTypeOptions.map((t) => (
              <button
                key={t.id}
                type="button"
                onClick={() => setPrimaryTagId(t.id)}
                className={`rounded-full border px-2.5 py-1 text-xs ${
                  primaryTagId === t.id ? "text-white dark:text-black" : ""
                }`}
                style={
                  primaryTagId === t.id
                    ? { background: tagColor(t), borderColor: tagColor(t) }
                    : { borderColor: tagColor(t), color: tagColor(t) }
                }
              >
                {t.name}
              </button>
            ))}
          </div>
        </div>
      )}

      <TagPicker
        kind="tags"
        label="Tags"
        multiple
        selectedIds={tagIds}
        onChange={setTagIds}
        destinationId={destinationId}
      />

      <TagPicker
        kind="area"
        label="Area"
        multiple
        selectedIds={areaIds}
        onChange={setAreaIds}
        destinationId={destinationId}
      />

      <label className="flex flex-col gap-1 text-sm">
        Address
        <input value={address} onChange={(e) => setAddress(e.target.value)} className={inputClass} />
      </label>

      <div className="flex flex-col gap-1 text-sm">
        <div className="flex items-center justify-between">
          <span>Location (optional)</span>
          {!editingLocation && (
            <button
              type="button"
              onClick={() => setEditingLocation(true)}
              className="text-xs text-black/60 underline dark:text-white/60"
            >
              Edit
            </button>
          )}
        </div>
        {editingLocation ? (
          <div className="grid grid-cols-2 gap-3">
            <input
              type="number"
              step="any"
              placeholder="Latitude"
              value={lat}
              onChange={(e) => setLat(e.target.value === "" ? "" : parseFloat(e.target.value))}
              className={inputClass}
            />
            <input
              type="number"
              step="any"
              placeholder="Longitude"
              value={lng}
              onChange={(e) => setLng(e.target.value === "" ? "" : parseFloat(e.target.value))}
              className={inputClass}
            />
          </div>
        ) : (
          <p className="text-black/70 dark:text-white/70">
            {lat != null && lng != null ? `${lat}, ${lng}` : "Not set — won't appear on the map"}
          </p>
        )}
      </div>

      <label className="flex flex-col gap-1 text-sm">
        Phone
        <input value={phone} onChange={(e) => setPhone(e.target.value)} className={inputClass} />
      </label>

      <label className="flex flex-col gap-1 text-sm">
        Website
        <input value={website} onChange={(e) => setWebsite(e.target.value)} className={inputClass} />
      </label>

      <div className="flex flex-col gap-1.5 text-sm">
        <span>Price level</span>
        <div className="flex gap-1.5">
          {[1, 2, 3, 4].map((level) => (
            <button
              key={level}
              type="button"
              onClick={() => setPriceLevel(priceLevel === level ? null : level)}
              className={`rounded-full border px-3 py-1.5 text-xs font-medium ${
                priceLevel === level
                  ? "border-black bg-black text-white dark:border-white dark:bg-white dark:text-black"
                  : "border-black/15 text-black/70 dark:border-white/15 dark:text-white/70"
              }`}
            >
              {"$".repeat(level)}
            </button>
          ))}
        </div>
      </div>

      <PhotoUploader restaurantId={restaurantId} onChange={setPhotoUpload} />

      <label className="flex flex-col gap-1 text-sm">
        Notes
        <textarea
          value={notes}
          onChange={(e) => setNotes(e.target.value)}
          rows={3}
          className={inputClass}
        />
      </label>

      {error && <p className="text-sm text-red-600">{error}</p>}

      {onDelete && (
        <button
          type="button"
          onClick={() => setConfirmingDelete(true)}
          className="text-sm font-medium text-red-500 underline underline-offset-2"
        >
          Delete place
        </button>
      )}

      <div className="sticky bottom-0 z-10 bg-popover pt-3 pb-[calc(1.25rem+env(safe-area-inset-bottom))]">
        <button
          type="submit"
          disabled={saving || photoUpload.uploading || !isReadyToSave}
          className="w-full rounded-full bg-red-500 py-2.5 font-heading font-bold text-sm text-white disabled:opacity-50"
        >
          {photoUpload.uploading ? "Uploading photos…" : saving ? "Saving…" : submitLabel}
        </button>
      </div>

      {onDelete && (
        <DeleteConfirmDialog
          open={confirmingDelete}
          onOpenChange={(open) => !deleting && setConfirmingDelete(open)}
          title={`Delete ${name || "this place"}?`}
          onConfirm={handleDeleteConfirmed}
        />
      )}
    </form>
  );
}
