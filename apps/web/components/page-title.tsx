import { pages, type Route } from "@/lib/domain";

export const productName = "Project OS";

// React puts this single title in the head. Titles may sync across devices,
// so describe the screen without project names, search text or identifiers.
export function PageTitle({ route, missing }: { route?: Route; missing?: boolean }) {
  const title = missing
    ? "Page Not Found"
    : route?.project
      ? "Project Details"
      : route && pages[route.section];
  return <title>{title ? title + " · " + productName : productName}</title>;
}
