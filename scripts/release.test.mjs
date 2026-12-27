import test from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { developerRequirement, expectedProduct, verifyInfo, verifySignature } from "./release.mjs";

const key = "sb_publishable_" + "fictional-key".repeat(3);
const origin = "https://workspace.example.test";
const local = "http://127.0.0.1:55521";

function check(configuration, endpoint = "", value = "", extra = {}) {
  const result = spawnSync("/bin/bash", ["scripts/check-client-settings.sh"], {
    env: {
      CONFIGURATION: configuration,
      SUPABASE_URL: endpoint,
      SUPABASE_PUBLISHABLE_KEY: value,
      ...extra,
    },
    encoding: "utf8",
  });
  assert.equal(result.stdout, "");
  assert.ok(!result.stderr.includes("fictional") && !result.stderr.includes("example.test"));
  return result.status;
}
test("Mac settings allow disconnected builds, local clients and a configured Release", () => {
  for (const mode of ["Debug", "Testing", "Release"]) assert.equal(check(mode), 0);
  for (const endpoint of [local, "http://localhost:54321", "http://[::1]:54321/"]) {
    assert.equal(check("Testing", endpoint, key), 0);
    assert.equal(check("Debug", endpoint, key), 0);
    assert.equal(check("Release", endpoint, key), 1);
  }
  assert.equal(check("Release", origin, key), 0);
  assert.equal(check("Release", origin + ":8443/", key), 0);
  assert.equal(check("Release", "", "", { ACTION: "install", CODE_SIGNING_ALLOWED: "NO" }), 0);
  assert.equal(check("Release", "", "", { ACTION: "install", CODE_SIGNING_ALLOWED: "YES" }), 1);
});
test("Mac settings reject partial pairs, privileged credentials and inconsistent origins", () => {
  assert.equal(check("Testing", origin, key), 1);
  for (const endpoint of [
    "",
    "https://your-project.supabase.co",
    "https://127.0.0.1",
    "http://remote.example.test",
    "https://fictional@workspace.example.test",
    origin + ":0",
    origin + ":65536",
    origin + "/path",
    origin + "?query",
    origin + "#hash",
  ]) {
    assert.equal(check("Release", endpoint, key), 1);
  }
  for (const value of [
    "",
    "sb_publishable_replace_me",
    "sb_secret_" + "fictional",
    key + "\n",
    key + " ",
  ]) {
    assert.equal(check("Release", origin, value), 1);
    assert.equal(check("Testing", local, value), 1);
  }
});
const product = {
  id: "test.example.App",
  name: "Sample App",
  version: "1.0.0",
  build: "1",
  minimum: "15.0",
};
const path = product.name + ".app";
const info = {
  CFBundleName: product.name,
  CFBundleDisplayName: product.name,
  CFBundleExecutable: product.name,
  CFBundleIdentifier: product.id,
  CFBundleVersion: "1",
  CFBundleShortVersionString: product.version,
  CFBundlePackageType: "APPL",
  LSMinimumSystemVersion: "15.0",
  SupabaseURL: "",
  SupabasePublishableKey: "",
};
test("The release spec requires isolated identities, aligned versions and protected builds", () => {
  const base = {
    PRODUCT_BUNDLE_IDENTIFIER: product.id,
    PROJECT_OS_DISPLAY_NAME: product.name,
    ENABLE_APP_SANDBOX: true,
    ENABLE_HARDENED_RUNTIME: true,
  };
  const settings = {
    base,
    configs: {
      Debug: { PRODUCT_BUNDLE_IDENTIFIER: product.id + ".local" },
      Testing: { PRODUCT_BUNDLE_IDENTIFIER: product.id + ".testhost" },
    },
  };
  const spec = {
    settings: {
      base: {
        MARKETING_VERSION: product.version,
        CURRENT_PROJECT_VERSION: 1,
        MACOSX_DEPLOYMENT_TARGET: product.minimum,
      },
    },
    targets: {
      ProjectOS: {
        settings,
        sources: [{ path: "App" }, { path: "fixture.json", buildPhase: "resources" }],
      },
    },
    schemes: { ProjectOS: { archive: { config: "Release" } } },
  };
  const read = () => expectedProduct(spec, product.version, product.version);
  assert.deepEqual(read(), { ...product, resources: ["fixture.json"] });
  assert.throws(() => expectedProduct(spec, product.version, "0.1.0"));
  for (const name of ["ENABLE_APP_SANDBOX", "ENABLE_HARDENED_RUNTIME"]) {
    base[name] = "NO";
    assert.throws(read);
    base[name] = true;
  }
  spec.schemes.ProjectOS.archive.config = "Testing";
  assert.throws(read);
  spec.schemes.ProjectOS.archive.config = "Release";
  settings.configs.Testing.PRODUCT_BUNDLE_IDENTIFIER = settings.configs.Debug.PRODUCT_BUNDLE_IDENTIFIER;
  assert.throws(read);
  settings.configs.Testing.PRODUCT_BUNDLE_IDENTIFIER = product.id;
  assert.throws(read);
});
test("An archived app must match the intended product and environment", () => {
  const settings = { NEXT_PUBLIC_SUPABASE_URL: origin, NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY: key };
  verifyInfo(info, product, path, true);
  for (const [k, v] of Object.entries(info)) {
    assert.throws(() => verifyInfo({ ...info, [k]: v + "other" }, product, path, true));
  }
  assert.throws(() => verifyInfo(info, product, "Other.app", true));
  assert.throws(() => verifyInfo(info, product, path, false, settings));
  const configured = { ...info, SupabaseURL: origin, SupabasePublishableKey: key };
  verifyInfo(configured, product, path, false, settings);
  assert.throws(() => verifyInfo(configured, product, path, true));
  assert.throws(() =>
    verifyInfo({ ...configured, SupabaseURL: origin + "/path" }, product, path, false, settings),
  );
  assert.throws(() =>
    verifyInfo({ ...configured, SupabasePublishableKey: key + "two" }, product, path, false, settings),
  );
});
test("Release checks distinguish local code signing and enforce the intended entitlements", () => {
  const permissions = {
    "com.apple.security.app-sandbox": true,
    "com.apple.security.files.bookmarks.app-scope": true,
    "com.apple.security.files.user-selected.read-only": true,
    "com.apple.security.network.client": true,
  };
  const runtime = "CodeDirectory v=20500 flags=0x10000(runtime)\n";
  const adhoc = runtime + "Signature=adhoc\n";
  const team = "ZZZTEST123";
  assert.throws(() => developerRequirement(product.id, ""));
  assert.throws(() => developerRequirement(product.id, 'wrong " team'));
  assert.ok(
    developerRequirement(product.id, team).includes('certificate leaf[subject.OU] = "' + team + '"'),
  );
  const developer =
    runtime +
    "Authority=Developer ID Application: Example\nTimestamp=Example\nTeamIdentifier=" +
    team +
    "\n";
  verifySignature(adhoc, permissions, product.id, true);
  verifySignature(developer, permissions, product.id, false, team);
  assert.throws(() => verifySignature(developer, permissions, product.id, false, "OTHERS9876"));
  for (const summary of [
    adhoc,
    developer.replace(runtime, ""),
    developer.replace("Timestamp=Example", ""),
    developer.replace("Developer ID Application", "Apple Development"),
  ]) {
    assert.throws(() => verifySignature(summary, permissions, product.id, false, team));
  }
  for (const extra of [
    { "com.apple.security.get-task-allow": true },
    { "com.apple.security.files.user-selected.read-write": true },
    { "com.apple.security.app-sandbox": false },
  ]) {
    assert.throws(() => verifySignature(developer, { ...permissions, ...extra }, product.id, false, team));
  }
});
