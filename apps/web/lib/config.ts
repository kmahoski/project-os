export function configuration() {
  // Keep these references static. Next.js substitutes both values in the browser bundle.
  return publicConfiguration(
    process.env.NEXT_PUBLIC_SUPABASE_URL,
    process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY,
  );
}

export function publicConfiguration(url?: string, key?: string) {
  if (!url || !key || !/^sb_publishable_[a-zA-Z0-9_-]+$/.test(key) || key.includes("replace_me"))
    return null;
  if (!/^https?:\/\/[^@/?#\s\\]+\/?$/.test(url)) return null;
  try {
    const endpoint = new URL(url);
    if (
      endpoint.hostname === "your-project.supabase.co" ||
      endpoint.port === "0" ||
      endpoint.username ||
      endpoint.password ||
      endpoint.pathname !== "/" ||
      endpoint.search ||
      endpoint.hash
    )
      return null;
    if (
      endpoint.protocol !== "https:" &&
      !(endpoint.protocol === "http:" && ["localhost", "127.0.0.1", "[::1]"].includes(endpoint.hostname))
    )
      return null;
    // Cookies on a loopback host are shared across ports. Keep this app's
    // session separate from other local Supabase projects and deployments.
    const scope = endpoint.origin.replace(/[^a-z0-9.-]/gi, "_");
    return {
      url: endpoint.origin,
      key,
      cookieOptions: {
        name: "project-os-" + scope + "-auth-token",
        secure: endpoint.protocol === "https:",
        sameSite: "lax" as const,
        path: "/",
      },
    };
  } catch {
    return null;
  }
}
