"use client";
import { useEffect, useRef, useState } from "react";
import { FileUp } from "lucide-react";
import { api, DataError } from "@/lib/client";
import { recoveryDocument, recoveryLabels, recoveryLimit, type RecoveryPreview } from "@/lib/recovery";
import { Modal, Notice, opensDialog } from "./ui";

type Props = {
  email: string;
  owner: string;
  busy: boolean;
  occupied: boolean;
  hasEnded: () => boolean;
  refresh: () => void;
};

type Review = { preview: RecoveryPreview; request: string; text: string };
const invalidFile =
  "Choose a complete version 1 JSON export up to 8 MiB. Check privately for possible credentials.";
const occupiedMessage =
  "Recovery requires an empty workspace. Check for archived projects and saved views.";

export function WorkspaceRecovery(props: Props) {
  const [open, setOpen] = useState(false);
  const [done, setDone] = useState(false);
  return (
    <>
      <button
        {...opensDialog}
        disabled={props.busy}
        onClick={() => {
          setOpen(true);
          setDone(false);
        }}
      >
        <FileUp /> Import JSON
      </button>
      {done && <span role="status">Workspace restored. Open Projects or check your saved views.</span>}
      {open && (
        <RecoveryDialog
          {...props}
          close={() => setOpen(false)}
          restored={() => {
            setOpen(false);
            setDone(true);
            props.refresh();
          }}
        />
      )}
    </>
  );
}

function RecoveryDialog({
  email,
  owner,
  occupied,
  hasEnded,
  close,
  restored,
}: Props & { close: () => void; restored: () => void }) {
  const [file, setFile] = useState<File>();
  const [review, setReview] = useState<Review>();
  const [progress, setProgress] = useState<"checking" | "restoring">();
  const [error, setError] = useState("");
  const [blocked, setBlocked] = useState(occupied);
  const active = useRef<AbortController | null>(null);
  const heading = useRef<HTMLHeadingElement>(null);
  const notice = useRef<HTMLDivElement>(null);
  useEffect(() => () => active.current?.abort(), []);
  useEffect(() => {
    if (review) heading.current?.focus();
  }, [review]);
  useEffect(() => {
    if (error) notice.current?.scrollIntoView({ block: "nearest" });
  }, [error]);

  function cancel() {
    if (progress === "restoring") return;
    active.current?.abort();
    active.current = null;
    close();
  }

  async function run() {
    if (!file || active.current || hasEnded() || blocked) return;
    const controller = new AbortController();
    active.current = controller;
    const current = () => active.current === controller && !controller.signal.aborted && !hasEnded();
    setProgress(review ? "restoring" : "checking");
    setError("");
    try {
      const signal = AbortSignal.any([controller.signal, AbortSignal.timeout(45000)]);
      if (!review) {
        const bytes =
          file.size <= recoveryLimit ? await file.arrayBuffer().catch(() => undefined) : undefined;
        const text = bytes && recoveryDocument(bytes);
        if (!current()) return;
        if (!text) {
          setError(invalidFile);
          return;
        }
        const preview = await api.previewRecovery(text, owner, signal);
        if (current()) setReview({ preview, text, request: crypto.randomUUID() });
      } else {
        await api.recover(review.text, review.preview.confirmation, review.request, signal);
        if (current()) restored();
      }
    } catch (reason) {
      if (!current()) return;
      const code = reason instanceof DataError ? reason.code : "";
      // The picker is mounted afresh if a rejected confirmation sends us
      // back to file selection. Do not keep a hidden file ready to submit.
      if (review && ["PT422", "42501", "PGRST301"].includes(code)) setFile(undefined);
      if (code === "PT409") {
        setReview(undefined);
        setBlocked(true);
      } else if (code === "PT422") {
        setReview(undefined);
        setError(
          "This export contains invalid records, broken links or possible credentials. Review it privately and choose a complete export.",
        );
      } else if (code === "42501" || code === "PGRST301") {
        setReview(undefined);
        setError("Check the signed-in account before reviewing this file.");
      } else if (code === "PGRST202") {
        setError(
          "This workspace needs the recovery database update. Apply migration 009 before trying again.",
        );
      } else {
        setError(
          review
            ? "Couldn’t confirm recovery. Retry here to check the same request safely, or close and refresh your workspace."
            : "Couldn’t check the file. Check your connection and try again.",
        );
      }
    } finally {
      if (current()) setProgress(undefined);
      if (active.current === controller) active.current = null;
    }
  }

  return (
    <Modal
      compact
      locked={progress === "restoring"}
      title="Recover Workspace"
      close={cancel}
      className="recovery"
    >
      <div className="modal-body fields" aria-busy={!!progress}>
        <p>
          Destination
          <br />
          <strong>{email}</strong>
        </p>
        {blocked ? (
          <Notice>{occupiedMessage} Existing work stays unchanged.</Notice>
        ) : review ? (
          <>
            <h3 tabIndex={-1} ref={heading}>
              Review the import
            </h3>
            <p>
              Exported {new Date(review.preview.exported_at).toLocaleString()}. Includes{" "}
              {review.preview.archived} archived {review.preview.archived === 1 ? "project" : "projects"}.
            </p>
            <dl className="recovery-counts">
              {Object.entries(recoveryLabels).map(([key, label]) => (
                <div key={key}>
                  <dt>{label}</dt>
                  <dd>{review.preview[key as keyof typeof recoveryLabels]}</dd>
                </div>
              ))}
            </dl>
            <p>
              Restoring creates new records in this account. Folder links stay on the original Mac. You
              can’t undo this import.
            </p>
          </>
        ) : (
          <>
            <p>
              Choose a JSON export up to 8 MiB. Recovery is available only when the workspace has no
              projects or saved views.
            </p>
            <label className="recovery-file">
              Workspace export
              <input
                data-first
                type="file"
                accept=".json,application/json"
                disabled={!!progress}
                onChange={(e) => {
                  const selected = e.target.files?.[0];
                  setFile(selected);
                  setError(
                    selected && (!selected.size || selected.size > recoveryLimit) ? invalidFile : "",
                  );
                }}
              />
            </label>
            <p>
              Preview sends the file, including private notes, links and prompts, to your connected database
              for validation. No records are saved until you confirm.
            </p>
          </>
        )}
        {error && (
          <div ref={notice}>
            <Notice>{error}</Notice>
          </div>
        )}
      </div>
      <footer>
        <button disabled={progress === "restoring"} onClick={cancel}>
          {blocked ? "Done" : review && error ? "Close Review" : "Cancel"}
        </button>
        {!blocked && (
          <button
            className="primary"
            disabled={!file || !file.size || file.size > recoveryLimit || !!progress}
            onClick={() => void run()}
          >
            {progress === "restoring"
              ? "Restoring…"
              : progress === "checking"
                ? "Checking…"
                : review
                  ? error
                    ? "Retry Recovery"
                    : "Restore Workspace"
                  : "Preview Import"}
          </button>
        )}
      </footer>
    </Modal>
  );
}
