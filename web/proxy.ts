import { createServerClient } from "@supabase/ssr";
import { NextResponse, type NextRequest } from "next/server";
import { supabaseAnonKey, supabaseUrl } from "@/lib/supabaseEnv";
import { hasValidBearer } from "@/lib/bearerAuth";

const LOGIN_PATH = "/login";

export async function proxy(request: NextRequest) {
  let response = NextResponse.next({ request });

  const supabase = createServerClient(supabaseUrl, supabaseAnonKey, {
    cookies: {
      getAll: () => request.cookies.getAll(),
      setAll(cookiesToSet, headers) {
        cookiesToSet.forEach(({ name, value }) => request.cookies.set(name, value));
        response = NextResponse.next({ request });
        cookiesToSet.forEach(({ name, value, options }) => response.cookies.set(name, value, options));
        // Cache-Control etc. -- stops a CDN from serving one user's refreshed session
        // cookie to someone else.
        Object.entries(headers).forEach(([key, value]) => response.headers.set(key, value));
      },
    },
  });

  // Must run straight after createServerClient: it verifies the JWT and refreshes an
  // expiring session, and skipping it can sign users out at random.
  const { data } = await supabase.auth.getClaims();
  const signedIn = Boolean(data?.claims);
  const { pathname, search } = request.nextUrl;

  if (pathname.startsWith("/api/")) {
    // Signed-out by cookie may still be the iOS app, which sends a bearer token.
    if (!signedIn && !(await hasValidBearer(request))) {
      return Response.json({ error: "Unauthorized" }, { status: 401 });
    }
    return response;
  }

  if (pathname === LOGIN_PATH) {
    if (signedIn) return redirectKeepingCookies(request, response, "/");
    return response;
  }

  if (!signedIn) {
    const url = request.nextUrl.clone();
    url.pathname = LOGIN_PATH;
    url.search = "";
    if (pathname !== "/" || search) url.searchParams.set("next", pathname + search);
    return redirectKeepingCookies(request, response, url);
  }

  return response;
}

function redirectKeepingCookies(request: NextRequest, from: NextResponse, to: string | URL) {
  const redirect = NextResponse.redirect(typeof to === "string" ? new URL(to, request.url) : to);
  from.cookies.getAll().forEach((cookie) => redirect.cookies.set(cookie));
  // Only the cache headers: copying everything would also carry over NextResponse.next()'s
  // internal x-middleware-* headers.
  for (const key of ["cache-control", "expires", "pragma"]) {
    const value = from.headers.get(key);
    if (value) redirect.headers.set(key, value);
  }
  return redirect;
}

export const config = {
  matcher: [
    "/((?!_next/static|_next/image|favicon.ico|fonts/|.*\\.(?:svg|png|jpg|jpeg|gif|webp|woff2?)$).*)",
  ],
};
