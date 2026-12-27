"use client";

import { Suspense, use, type ReactNode } from "react";
import { browser } from "react-dom";
import { PageTitle, productName } from "./page-title";

// These controls rely on browser handlers. Before hydration, the form would
// submit natively and workspace buttons could silently discard the first click.
function Interactive({ children }: { children: ReactNode }) {
  use(browser());
  return children;
}

export function ClientStart({ children }: { children: ReactNode }) {
  return (
    <Suspense
      fallback={
        <main className="center">
          <PageTitle />
          <section className="auth startup">
            <h1 className="brand">
              <span className="mark" aria-hidden />
              {productName}
            </h1>
            <p role="status">Loading…</p>
            <noscript>Enable JavaScript and reload this page to continue.</noscript>
          </section>
        </main>
      }
    >
      <Interactive>{children}</Interactive>
    </Suspense>
  );
}
