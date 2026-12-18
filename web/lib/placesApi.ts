// The /api/places routes require a signed-in caller (they proxy a paid Google API);
// the session cookie rides along with the same-origin request automatically.
export async function placesFetch(
  path: "search" | "details",
  body: { query: string; bias?: { lat: number; lng: number } } | { placeId: string }
): Promise<Response> {
  return fetch(`/api/places/${path}`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
}
