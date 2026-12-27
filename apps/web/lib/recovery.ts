import { containsCredential } from "./domain";
import type { Json } from "./database";

// Keep the original bytes (including whitespace and duplicate keys) until
// the database has checked the file. Never put a backup into the query cache.
export const recoveryLimit = 8 * 1024 * 1024;
export const recoveryLabels = {
  projects: "Projects",
  notes: "Notes",
  prompt_versions: "Prompt versions",
  links: "Links",
  repositories: "Repositories",
  releases: "Releases",
  saved_filters: "Saved views",
} as const;

export type RecoveryPreview = Record<keyof typeof recoveryLabels, number> & {
  archived: number;
  confirmation: string;
  exported_at: string;
};

export function recoveryDocument(bytes: ArrayBuffer) {
  if (!bytes.byteLength || bytes.byteLength > recoveryLimit) return;
  try {
    const text = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(bytes);
    const parsed: unknown = JSON.parse(text);
    if (
      !parsed ||
      typeof parsed !== "object" ||
      !("schema_version" in parsed) ||
      parsed.schema_version !== 1
    )
      return;
    const fields = Object.keys(recoveryLabels);
    const data = parsed as Record<string, unknown>;
    if (
      typeof data.exported_at !== "string" ||
      Object.keys(data).length !== fields.length + 2 ||
      !fields.every((key) => Array.isArray(data[key])) ||
      containsCredential(parsed as Json)
    )
      return;
    return text;
  } catch {
    // Parse errors may contain text from the file.
    return;
  }
}

export function isRecoveryPreview(data: unknown): data is RecoveryPreview {
  if (!data || typeof data !== "object") return false;
  const value = data as Record<string, unknown>;
  return (
    typeof value.confirmation === "string" &&
    /^[0-9a-f]{64}$/.test(value.confirmation) &&
    typeof value.exported_at === "string" &&
    Number.isFinite(Date.parse(value.exported_at)) &&
    [...Object.keys(recoveryLabels), "archived"].every(
      (key) => Number.isSafeInteger(value[key]) && Number(value[key]) >= 0,
    ) &&
    Number(value.archived) <= Number(value.projects) &&
    Number(value.projects) + Number(value.saved_filters) > 0
  );
}
