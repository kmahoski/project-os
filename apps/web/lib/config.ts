export function configuration() {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
  if (!url || !key?.startsWith("sb_publishable_") || key.includes("replace_me")) return null;
  try {
    const endpoint = new URL(url);
    if (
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
