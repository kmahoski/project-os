"use client";
import * as Dialog from "@radix-ui/react-dialog";
import {
  useId,
  useRef,
  useState,
  useSyncExternalStore,
  type ReactNode,
  type ButtonHTMLAttributes,
  type MouseEvent,
} from "react";
import {
  Archive,
  ArrowUpRight,
  BookOpen,
  Check,
  Circle,
  CircleCheck,
  CircleDashed,
  CirclePause,
  CircleSlash,
  Clock3,
  Code2,
  FileText,
  Folder,
  Library,
  LoaderCircle,
  NotebookText,
  CircleDot,
  Radio,
  Video,
  X,
  type LucideIcon,
} from "lucide-react";
import { dateLabel, eventLabel, safeURL, today, targetTiming, unique } from "@/lib/domain";
import type { Project } from "@/lib/database";

// One minute clock for every mounted activity label, including a long project list.
const subscribers = new Set<() => void>();
let clock: ReturnType<typeof setInterval> | undefined;
const tick = () => subscribers.forEach((listener) => listener());
function subscribe(listener: () => void) {
  if (!subscribers.size) {
    clock = setInterval(tick, 60_000);
    window.addEventListener("focus", tick);
    document.addEventListener("visibilitychange", tick);
  }
  subscribers.add(listener);
  return () => {
    subscribers.delete(listener);
    if (!subscribers.size) {
      clearInterval(clock);
      window.removeEventListener("focus", tick);
      document.removeEventListener("visibilitychange", tick);
      clock = undefined;
    }
  };
}
const minute = () => Math.floor(Date.now() / 60_000);
export function useLocalDay() {
  return useSyncExternalStore(subscribe, today, () => "");
}
export function TargetDate({
  project,
  format = "row",
}: {
  project: Project;
  format?: "row" | "home" | "detail";
}) {
  const day = useLocalDay();
  const date = project.target_date;
  if (!date) return null;
  const timing = targetTiming(project, day);
  const absolute = dateLabel(date);
  const short = dateLabel(date, date.slice(0, 4) !== day.slice(0, 4));
  const status = timing ?? (format === "home" ? "" : "Target");
  return (
    <time className="target-date" dateTime={date} data-timing={timing} title={"Target · " + absolute}>
      {status && <span>{status}</span>}
      {format === "detail" ? (
        " · " + absolute
      ) : timing === "Today" ? (
        <span className="sr-only"> · {absolute}</span>
      ) : (
        (status ? " · " : "") + short
      )}
    </time>
  );
}

export function Activity({ timestamp }: { timestamp: string }) {
  useSyncExternalStore(subscribe, minute, () => 0);
  return (
    <time className="row-time" dateTime={timestamp} title={new Date(timestamp).toLocaleString()}>
      {eventLabel(timestamp)}
    </time>
  );
}

export function IconButton({
  title,
  icon: Icon,
  ...props
}: ButtonHTMLAttributes<HTMLButtonElement> & { title: string; icon: LucideIcon }) {
  return (
    <button type="button" className="icon ghost" title={title} aria-label={title} {...props}>
      <Icon />
    </button>
  );
}

// With controlled dialogs, there isn't a single Radix Trigger to return to.
// WebKit also doesn't focus buttons on pointer activation. Keep the real
// opener focused until the dialog moves focus inside itself.
export const opensDialog = {
  "aria-haspopup": "dialog",
  onClickCapture(event: MouseEvent<HTMLButtonElement>) {
    event.currentTarget.focus({ preventScroll: true });
  },
} as const;

export function Modal({
  title,
  subtitle,
  children,
  close,
  compact = false,
  locked = false,
  className = "",
}: {
  title: string;
  subtitle?: string;
  children: ReactNode;
  close: () => void;
  compact?: boolean;
  locked?: boolean;
  className?: string;
}) {
  const descriptionId = useId();
  const previous = useRef<HTMLElement | null>(null);
  return (
    <Dialog.Root
      open
      onOpenChange={(open) => {
        if (!open && !locked) close();
      }}
    >
      <Dialog.Portal>
        <Dialog.Overlay className="overlay" />
        <Dialog.Content
          className={"modal " + (compact ? "compact " : "") + className}
          aria-describedby={subtitle ? descriptionId : undefined}
          onOpenAutoFocus={(event) => {
            if (document.activeElement instanceof HTMLElement) previous.current = document.activeElement;
            const el = (event.target as HTMLElement).querySelector<HTMLElement>("[data-first]");
            if (el) {
              event.preventDefault();
              el.focus();
            }
          }}
          onCloseAutoFocus={(event) => {
            // Dialogs are opened by several different buttons, without a Radix trigger.
            // A new sheet or a route transition may already have moved focus.
            if (
              previous.current?.isConnected &&
              document.activeElement === document.body &&
              !previous.current.closest("[inert],[aria-hidden=true]")
            ) {
              event.preventDefault();
              previous.current.focus({ preventScroll: true });
            }
          }}
        >
          <header>
            <div className="min-w-0">
              <Dialog.Title>{title}</Dialog.Title>
              {subtitle && <Dialog.Description id={descriptionId}>{subtitle}</Dialog.Description>}
            </div>
            <Dialog.Close asChild>
              <button type="button" disabled={locked} aria-label="Close" className="icon ghost">
                <X />
              </button>
            </Dialog.Close>
          </header>
          {children}
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  );
}

export type Confirmation = {
  title: string;
  message: string;
  action: string;
  destructive?: boolean;
};

export function ConfirmDialog({
  title,
  message,
  action,
  destructive,
  cancel,
  confirm,
}: Confirmation & {
  cancel: () => void;
  confirm: () => void;
}) {
  return (
    <Modal title={title} subtitle={message} compact close={cancel} className="confirmation">
      <footer>
        <button type="button" data-first onClick={cancel}>
          Cancel
        </button>
        <button type="button" className={destructive ? "destructive" : "primary"} onClick={confirm}>
          {action}
        </button>
      </footer>
    </Modal>
  );
}

export function Empty({
  title,
  body,
  action,
  icon: Icon = Folder,
}: {
  title: string;
  body: string;
  action?: ReactNode;
  icon?: LucideIcon;
}) {
  return (
    <div className="empty">
      <Icon />
      <h3>{title}</h3>
      <p>{body}</p>
      {action}
    </div>
  );
}

export function Pending({ title = "Loading Projects" }: { title?: string }) {
  return (
    <div className="placeholder" role="status">
      <span className="sr-only">{title}</span>
      {[0, 1, 2].map((n) => (
        <div className="line" key={n}>
          <i />
          <div className="grow">
            <i />
            <i />
          </div>
        </div>
      ))}
    </div>
  );
}

export function Notice({ children, retry }: { children: ReactNode; retry?: () => void }) {
  return (
    <div role="alert" className="notice">
      <div>{children}</div>
      {retry && (
        <button type="button" onClick={retry}>
          Retry
        </button>
      )}
    </div>
  );
}

export function External({ url, children }: { url?: string | null; children: ReactNode }) {
  const href = safeURL(url);
  return href ? (
    <a
      target="_blank"
      rel="noopener noreferrer"
      referrerPolicy="no-referrer"
      href={href}
      className="external"
    >
      {children}
      <ArrowUpRight />
    </a>
  ) : (
    <span>{children}</span>
  );
}

const states: Record<string, [LucideIcon, string]> = {
  Draft: [CircleDashed, "neutral"],
  Planned: [Clock3, "slate"],
  "In Progress": [CircleDot, "blue"],
  "On Hold": [CirclePause, "amber"],
  Completed: [CircleCheck, "green"],
  Cancelled: [CircleSlash, "neutral"],
  Archived: [Archive, "neutral"],
  Live: [Radio, "green"],
  Retired: [Archive, "neutral"],
  Ready: [Check, "blue"],
};
export function Status({ value }: { value: string }) {
  const [Icon, tone] = states[value] ?? [Circle, "neutral"];
  return (
    <span className={"status " + tone}>
      <Icon />
      {value}
    </span>
  );
}

const kinds: Record<string, LucideIcon> = {
  Research: NotebookText,
  Software: Code2,
  Book: BookOpen,
  Video,
  "Knowledge Base": Library,
  "Publishing System": FileText,
  "Social Media": Radio,
};
export function KindIcon({ kind }: { kind: string | null }) {
  const known = kind && Object.hasOwn(kinds, kind) ? kind : "";
  const Icon = kinds[known] ?? Folder;
  return (
    <span className="kind-icon" data-kind={known || undefined} aria-hidden>
      <Icon />
    </span>
  );
}

export function Choice({
  label,
  value,
  change,
  choices,
  required = false,
  first = false,
  placeholder,
}: {
  label: string;
  value: string;
  change: (value: string) => void;
  choices: readonly string[];
  required?: boolean;
  first?: boolean;
  placeholder?: string;
}) {
  const id = useId();
  return (
    <label>
      {label}
      <input
        list={id}
        required={required}
        value={value}
        data-first={first || undefined}
        autoComplete="off"
        onChange={(e) => change(e.target.value)}
        placeholder={placeholder ?? "Select or type a value"}
      />
      <datalist id={id}>
        {choices.map((c) => (
          <option key={c} value={c} />
        ))}
      </datalist>
    </label>
  );
}

export function TokenInput({
  label,
  values,
  choices,
  change,
}: {
  label: string;
  values: string[];
  choices: string[];
  change: (values: string[]) => void;
}) {
  // Persist the current token to the editor on every keystroke. Focus changes,
  // Escape and section switches can unmount the input before a blur event.
  const [typing, setTyping] = useState<{ raw: string; base: string[] }>();
  const id = useId();
  const committed = typing?.base ?? values;
  function type(raw: string) {
    setTyping(raw && !raw.includes(",") ? { raw, base: committed } : undefined);
    change(unique([...committed, ...raw.split(",")]));
  }
  return (
    <div className="tokens">
      <label htmlFor={id}>{label}</label>
      <div className="token-input">
        {committed.map((value) => (
          <button
            type="button"
            key={value}
            aria-label={"Remove " + value}
            onClick={() => change(values.filter((v) => v !== value))}
          >
            {value}
            <X />
          </button>
        ))}
        <input
          id={id}
          value={typing?.raw ?? ""}
          autoComplete="off"
          list={id + "-choices"}
          placeholder={committed.length ? "Add another…" : "Type or choose…"}
          onChange={(e) => type(e.target.value)}
          onBlur={() => setTyping(undefined)}
          onKeyDown={(e) => {
            if (e.nativeEvent.isComposing) return;
            if (e.key === "Enter" || e.key === ",") {
              e.preventDefault();
              setTyping(undefined);
            }
            if (e.key === "Backspace" && !typing && values.length) change(values.slice(0, -1));
          }}
        />
        <datalist id={id + "-choices"}>
          {choices
            .filter((v) => !committed.includes(v))
            .map((c) => (
              <option key={c} value={c} />
            ))}
        </datalist>
      </div>
    </div>
  );
}

export function Busy({ busy, children }: { busy: boolean; children: ReactNode }) {
  return busy ? (
    <>
      <LoaderCircle className="spin" />
      Saving…
    </>
  ) : (
    children
  );
}
