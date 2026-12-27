import assert from "node:assert/strict";
import test from "node:test";
import { validateWebBuild } from "../build-config";
import { publicConfiguration } from "../lib/config";

const key = "sb_publishable_" + "sample-value".repeat(3);
const url = "https://workspace.example.test";
const pair = { NEXT_PUBLIC_SUPABASE_URL: url, NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY: key };
test("Builds support an unconfigured preview, HTTPS origins and separate local cookie scopes", () => {
  validateWebBuild({});
  assert.equal(publicConfiguration(), null);
  validateWebBuild(pair);
  assert.equal(publicConfiguration(url + "/", key)?.url, url);
  assert.equal(publicConfiguration(url, key)?.cookieOptions.secure, true);
  const a = publicConfiguration("http://127.0.0.1:55521", key);
  const b = publicConfiguration("http://127.0.0.1:55522", key);
  assert.equal(a?.cookieOptions.secure, false);
  assert.notEqual(a?.cookieOptions.name, b?.cookieOptions.name);
  validateWebBuild({ ...pair, NEXT_PUBLIC_SUPABASE_URL: "http://[::1]:55521" });
});

test("Reject invalid public build inputs without echoing a value", () => {
  const marker = "private-sample";
  for (const invalid of [
    { NEXT_PUBLIC_SUPABASE_URL: url },
    { NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY: key },
    { ...pair, NEXT_PUBLIC_SUPABASE_SERVICE_ROLE_KEY: marker },
    { ...pair, NEXT_PUBLIC_OTHER: "sb_secret_" + marker },
    ...[
      "http://external.example.test",
      "https://your-project.supabase.co",
      url + "/" + marker,
      url + "?" + marker,
      url + "#fragment",
      "https://user:" + marker + "@workspace.example.test",
      "https://user@workspace.example.test",
      "http://127.0.0.1:0",
      "https://workspace.example.test:00000",
      "https://workspace.example.test:99999",
      url + "/..",
      " " + url,
    ].map((value) => ({ ...pair, NEXT_PUBLIC_SUPABASE_URL: value })),
    ...[
      marker,
      "sb_secret_" + marker,
      "sb_publishable_",
      "sb_publishable_replace_me",
      key + " " + marker,
      key + "\n",
    ].map((value) => ({ ...pair, NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY: value })),
  ]) {
    assert.throws(
      () => validateWebBuild(invalid),
      (e: unknown) => e instanceof Error && !e.message.includes(marker),
    );
  }
});
