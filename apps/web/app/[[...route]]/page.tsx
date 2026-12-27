import { cookies } from "next/headers";
import { notFound } from "next/navigation";
import { createServerClient } from "@supabase/ssr";
import { configuration } from "@/lib/config";
import type { Database } from "@/lib/database";
import { PageTitle } from "@/components/page-title";
import { ClientStart } from "@/components/client-start";
import { Login } from "@/components/login";
import { Workspace } from "@/components/workspace";
import { parseRoute } from "@/lib/domain";

export const dynamic = "force-dynamic";

export default async function Page({ params }: { params: Promise<{ route?: string[] }> }) {
  const route = parseRoute("/" + ((await params).route ?? []).join("/"));
  if (!route) notFound();
  const env = configuration();
  if (!env)
    return (
      <main className="center">
        <PageTitle />
        <section className="auth">
          <h1>Connect Project OS</h1>
          <p>
            Set the Supabase URL and publishable key together. Restart the development server or rebuild the
            production app to apply changes.
          </p>
        </section>
      </main>
    );
  const jar = await cookies();
  const client = createServerClient<Database>(env.url, env.key, {
    cookieOptions: env.cookieOptions,
    cookies: { getAll: () => jar.getAll() },
    global: { fetch: (url, init) => fetch(url, { ...init, cache: "no-store" }) },
  });
  // The request proxy persists any refreshed tokens. Validate again at render.
  const { data, error } = await client.auth.getClaims();
  if (error || !data?.claims.sub || data.claims.is_anonymous)
    return (
      <ClientStart>
        <Login />
      </ClientStart>
    );
  return (
    <ClientStart>
      <Workspace
        key={data.claims.sub}
        owner={data.claims.sub}
        email={data.claims.email ?? ""}
        initial={route}
      />
    </ClientStart>
  );
}
