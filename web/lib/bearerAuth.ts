import { createClient } from "@supabase/supabase-js";
import { supabaseAnonKey, supabaseUrl } from "./supabaseEnv";

// The iOS app has no web cookies; it sends its Supabase access token as
// `Authorization: Bearer <jwt>` instead. getClaims(jwt) verifies it (signature +
// expiry) the same way the cookie path does. Returns true only for a valid token.
export async function hasValidBearer(request: Request): Promise<boolean> {
  const header = request.headers.get("authorization");
  const token = header?.match(/^Bearer\s+(.+)$/i)?.[1];
  if (!token) return false;
  const supabase = createClient(supabaseUrl, supabaseAnonKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data, error } = await supabase.auth.getClaims(token);
  return !error && Boolean(data?.claims);
}
