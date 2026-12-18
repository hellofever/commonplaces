import { createSupabaseServerClient } from "@/lib/supabaseServer";

// The Places routes proxy a paid Google API, so they must not be callable
// anonymously. proxy.ts already rejects signed-out /api calls; this re-checks here so
// the routes stay safe even if the proxy matcher changes.
// Returns an error Response to short-circuit with, or null when the caller is valid.
export async function requireUser(): Promise<Response | null> {
  const supabase = await createSupabaseServerClient();
  const { data, error } = await supabase.auth.getClaims();
  if (error || !data?.claims) {
    return Response.json({ error: "Unauthorized" }, { status: 401 });
  }
  return null;
}
