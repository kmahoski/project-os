"use client";
import { useState, type FormEvent } from "react";
import { ArrowRight, Eye, EyeOff, LockKeyhole } from "lucide-react";
import { PageTitle } from "./page-title";
import { IconButton } from "./ui";
import { browser } from "@/lib/client";

export function Login() {
  const [busy, setBusy] = useState(false);
  const [reveal, setReveal] = useState(false);
  const [error, setError] = useState("");
  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy) return;
    setReveal(false);
    setBusy(true);
    setError("");
    const fields = new FormData(event.currentTarget);
    try {
      const { error } = await browser().auth.signInWithPassword({
        email: String(fields.get("email")).trim(),
        password: String(fields.get("password")),
      });
      if (!error) {
        window.location.reload();
        return;
      }
      setError(
        error.status === 400
          ? "Check your email and password."
          : "Sign-in is unavailable. Try again shortly.",
      );
    } catch {
      setError("Check your connection and try again.");
    }
    setBusy(false);
  }
  return (
    <main className="center">
      <PageTitle />
      <form className="auth" method="post" onSubmit={submit}>
        <div className="brand">
          <span className="mark" aria-hidden />
          Project OS
        </div>
        <h1>Sign In</h1>
        <p>Open your private workspace.</p>
        <label>
          Email
          <input type="email" name="email" autoComplete="username" required />
        </label>
        <div>
          <label htmlFor="password">Password</label>
          <div className="password-field">
            <input
              id="password"
              type={reveal ? "text" : "password"}
              name="password"
              autoComplete="current-password"
              required
              spellCheck={false}
              autoCapitalize="none"
            />
            <IconButton
              icon={reveal ? EyeOff : Eye}
              title={reveal ? "Hide Password" : "Show Password"}
              onClick={() => setReveal(!reveal)}
            />
          </div>
        </div>
        {error && <p role="alert">{error}</p>}
        <button className="primary" disabled={busy}>
          {busy ? "Signing In…" : "Sign In"} <ArrowRight />
        </button>
        <small className="line">
          <LockKeyhole /> Use your existing Project OS account.
        </small>
      </form>
    </main>
  );
}
