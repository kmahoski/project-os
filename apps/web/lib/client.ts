"use client";
import { createBrowserClient } from "@supabase/ssr";
import { useQuery } from "@tanstack/react-query";
import { configuration } from "./config";
import { isRecoveryPreview } from "./recovery";
import type { Database, Json, PromptVersion } from "./database";
import { samePrompt, searchParameters } from "./domain";
import type { Detail, Filters, Page, QueueItem, WorkspaceOptions, Write } from "./domain";

export function browser() {
  const env = configuration();
  if (!env) throw new Error("Missing Supabase configuration");
  return createBrowserClient<Database>(env.url, env.key, {
    cookieOptions: env.cookieOptions,
    auth: { detectSessionInUrl: false },
    global: { fetch: (url, init) => fetch(url, { ...init, cache: "no-store" }) },
  });
}

export class DataError extends Error {
  constructor(public code: string) {
    super(
      (
        {
          PT409: "This record changed elsewhere. Review the current version before saving.",
          PT404: "This project is no longer available.",
          PT422: "This looks like an API key or credential. Remove it before saving.",
          "23503": "Check linked records. Unlink a repository from its releases before removing it.",
          "23505": "That record already exists. Check the name or refresh.",
          "23514": "Check the required fields, dates and web addresses.",
          "23502": "Please complete the required fields.",
          "42501": "Access denied. Check your session and refresh.",
          "22023": "This change contains an unsupported value.",
          PGRST301: "Your session expired. Sign in again.",
        } as Record<string, string>
      )[code] ?? "Couldn’t reach your workspace. Check the connection and retry.",
    );
  }
}
export const explain = (error: unknown) =>
  error instanceof DataError ? error.message : "The request failed. Check your connection and try again.";

function result<T>({ data, error }: { data: unknown; error: { code: string } | null }) {
  if (error) throw new DataError(error.code);
  return data as T;
}

export const api = {
  async projects(
    filters: Filters,
    sort = "activity",
    desc = true,
    offset = 0,
    limit = 40,
    signal?: AbortSignal,
    day?: string,
  ) {
    const request = browser().rpc("search_projects", {
      p_filters: searchParameters(filters, day),
      p_sort: sort,
      p_desc: desc,
      p_offset: offset,
      p_limit: limit,
    });
    return result<Page>(await (signal ? request.abortSignal(signal) : request));
  },
  async detail(id: string) {
    return result<Detail | null>(await browser().rpc("project_detail", { p_id: id }));
  },
  async prompt(info: Detail["prompts"][number], signal: AbortSignal) {
    const value = result<PromptVersion>(
      await browser().from("prompt_versions").select("*").eq("id", info.id).abortSignal(signal).single(),
    );
    if (!samePrompt(info, value)) throw new Error("The requested prompt version is unavailable.");
    return value;
  },
  async options() {
    return result<WorkspaceOptions>(await browser().rpc("workspace_options", {}));
  },
  async queue() {
    return result<QueueItem[]>(await browser().rpc("release_queue", {}));
  },
  async write(change: Write) {
    return result<string>(await browser().rpc("write_record", change));
  },
  async writeConfirmed(request: string, id: string) {
    return result<boolean>(await browser().rpc("write_confirmed", { p_request_id: request, p_id: id }));
  },
  async previewRecovery(document: string, owner: string, signal: AbortSignal) {
    const value = result<unknown>(
      await browser()
        .rpc("preview_workspace_import", { p_document: document, p_owner: owner })
        .abortSignal(signal),
    );
    if (!isRecoveryPreview(value)) throw new DataError("invalid_preview");
    return value;
  },
  async recover(document: string, confirmation: string, request: string, signal: AbortSignal) {
    const saved = result<boolean>(
      await browser()
        .rpc("import_workspace", {
          p_document: document,
          p_confirmation: confirmation,
          p_request_id: request,
        })
        .abortSignal(signal),
    );
    if (saved !== true) throw new DataError("unconfirmed");
  },
  async exportAll(signal: AbortSignal) {
    return result<Json>(await browser().rpc("export_workspace", {}).abortSignal(signal));
  },
};

// Prompt versions are immutable. A workspace refresh must never fetch a
// new body or replace a reviewed preview. Drop the query when it is hidden.
export function usePrompt(info?: Detail["prompts"][number]) {
  return useQuery({
    queryKey: ["prompt", info?.id, info?.version, info?.project_id, info?.owner_id],
    queryFn: ({ signal }) => api.prompt(info!, signal),
    enabled: !!info,
    gcTime: 0,
    staleTime: "static",
  });
}
