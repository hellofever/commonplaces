import { createSupabaseServerClient } from "@/lib/supabaseServer";
import { hasValidBearer } from "@/lib/bearerAuth";

// The Places routes proxy a paid Google API, so they must not be callable
// anonymously. proxy.ts already rejects signed-out /api calls; this re-checks here so
// the routes stay safe even if the proxy matcher changes.
// Accepts either the web's session cookie or the iOS app's bearer token.
// Returns an error Response to short-circuit with, or null when the caller is valid.
export async function requireUser(request: Request): Promise<Response | null> {
  if (await hasValidBearer(request)) return null;
  const supabase = await createSupabaseServerClient();
  const { data, error } = await supabase.auth.getClaims();
  if (error || !data?.claims) {
    return Response.json({ error: "Unauthorized" }, { status: 401 });
  }
  return null;
}
