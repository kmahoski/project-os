import { publicConfiguration } from "./lib/config";

export function validateWebBuild(env: Record<string, string | undefined>) {
  const url = env.NEXT_PUBLIC_SUPABASE_URL;
  const key = env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
  if (
    Object.entries(env).some(
      ([name, value]) =>
        name.startsWith("NEXT_PUBLIC_") &&
        value &&
        (value.trimStart().startsWith("sb_secret_") ||
          /^NEXT_PUBLIC_SUPABASE_.*(SECRET|SERVICE_ROLE|PASSWORD|ADMIN)/i.test(name)),
    )
  ) {
    throw new Error("Remove privileged Supabase credentials from public web variables before building.");
  }

  // Unconfigured source builds and previews intentionally show the connection screen.
  if (!url && !key) return;
  if (!publicConfiguration(url, key)) {
    throw new Error(
      "Set NEXT_PUBLIC_SUPABASE_URL to the Supabase origin and NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY to a publishable key. Omit both for a disconnected preview.",
    );
  }
}
