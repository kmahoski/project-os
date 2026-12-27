"use client";
import { useEffect, useRef, useState, useSyncExternalStore } from "react";
import { Download, LogOut, RefreshCw, Monitor, Moon, Sun, ShieldCheck } from "lucide-react";
import { api, explain } from "@/lib/client";
import { today } from "@/lib/domain";
import { WorkspaceRecovery } from "./recovery";
import { Modal, Notice, opensDialog } from "./ui";

function subscribe(listener: () => void) {
  const observer = new MutationObserver(listener);
  observer.observe(document.documentElement, { attributes: true, attributeFilter: ["data-theme"] });
  return () => observer.disconnect();
}

export function Settings({
  email,
  owner,
  occupied,
  refresh,
  logout,
  busy,
  hasEnded,
}: {
  email: string;
  owner: string;
  occupied: boolean;
  refresh: () => void;
  logout: () => void;
  busy: boolean;
  hasEnded: () => boolean;
}) {
  const theme = useSyncExternalStore(
    subscribe,
    () => document.documentElement.dataset.theme ?? "system",
    () => "system",
  );
  const [warning, setWarning] = useState(false);
  const [exporting, setExporting] = useState(false);
  const [error, setError] = useState("");
  const transfer = useRef<AbortController | null>(null);
  useEffect(() => () => transfer.current?.abort(), []);
  function cancel() {
    transfer.current?.abort();
    transfer.current = null;
    setError("");
    setExporting(false);
    setWarning(false);
  }
  async function download() {
    if (transfer.current || hasEnded()) return;
    const controller = new AbortController();
    transfer.current = controller;
    setError("");
    setExporting(true);
    try {
      const data = await api.exportAll(controller.signal);
      // A different tab may have signed this account out during the request.
      if (controller.signal.aborted || hasEnded()) return;
      const url = URL.createObjectURL(
        new Blob([JSON.stringify(data, null, 2)], { type: "application/json" }),
      );
      const a = document.createElement("a");
      a.href = url;
      a.download = "project-os-" + today() + ".json";
      a.click();
      setTimeout(() => URL.revokeObjectURL(url), 1000);
      setWarning(false);
    } catch (e) {
      if (!controller.signal.aborted && !hasEnded()) setError(explain(e));
    } finally {
      if (transfer.current === controller) {
        transfer.current = null;
        setExporting(false);
      }
    }
  }
  return (
    <div className="settings">
      <section>
        <h2>Account</h2>
        <div className="line wrap">
          <ShieldCheck />
          <strong>{email}</strong>
          <button {...opensDialog} className="ml-auto" disabled={busy} onClick={logout}>
            <LogOut /> Sign Out
          </button>
        </div>
      </section>
      <section>
        <h2>Appearance</h2>
        <div className="segments">
          {[
            { label: "System", Icon: Monitor },
            { label: "Light", Icon: Sun },
            { label: "Dark", Icon: Moon },
          ].map(({ label, Icon }) => (
            <button
              key={label}
              aria-pressed={theme === label.toLowerCase()}
              onClick={() => {
                const next = label.toLowerCase();
                document.documentElement.dataset.theme = next;
                try {
                  localStorage.setItem("project-os:theme", next);
                } catch {
                  /* Private browsing can disable storage. */
                }
              }}
            >
              <Icon />
              {label}
            </button>
          ))}
        </div>
      </section>
      <section>
        <h2>Workspace Data</h2>
        <p>
          Export your projects, including archives and every prompt version. To recover an empty workspace,
          preview a JSON export before importing it.
        </p>
        <div className="line wrap">
          <button onClick={refresh}>
            <RefreshCw /> Refresh
          </button>
          <button {...opensDialog} onClick={() => setWarning(true)}>
            <Download /> Export JSON
          </button>
          <WorkspaceRecovery
            email={email}
            owner={owner}
            occupied={occupied}
            busy={busy}
            refresh={refresh}
            hasEnded={hasEnded}
          />
        </div>
      </section>
      <section>
        <h2>Local Folders</h2>
        <p>Link and open folders in Project OS for Mac. Each Mac manages its own folder access.</p>
      </section>
      {warning && (
        <Modal compact title="Export Private Data?" close={cancel}>
          <div className="modal-body fields">
            <p>
              The JSON file contains private project text, links, notes and prompt history. Keep it in a
              secure location. Account sessions and Mac bookmarks are excluded.
            </p>
            {error && <Notice>{error}</Notice>}
          </div>
          <footer>
            <button onClick={cancel}>Cancel</button>
            <button className="primary" onClick={() => void download()} disabled={exporting}>
              {exporting ? "Exporting…" : "Download JSON"}
            </button>
          </footer>
        </Modal>
      )}
    </div>
  );
}
