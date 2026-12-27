import { spawnSync } from "node:child_process";
import { basename } from "node:path";
import { isDeepStrictEqual } from "node:util";

export class ReleaseCheckError extends Error {}

export function requireCheck(condition, message) {
  if (!condition) throw new ReleaseCheckError(message);
}

// Check the certificate chain and leaf with macOS. Signature metadata alone
// cannot establish that the expected team signed this specific bundle.
// https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements
export function developerRequirement(id, team) {
  requireCheck(
    /^[A-Za-z0-9.-]+$/.test(id) && /^[A-Z0-9]{10}$/.test(team ?? ""),
    "Set PROJECT_OS_RELEASE_TEAM to the intended Apple team ID.",
  );
  return [
    'identifier "' + id + '"',
    "anchor apple generic",
    "certificate 1[field.1.2.840.113635.100.6.2.6] exists",
    "certificate leaf[field.1.2.840.113635.100.6.1.13] exists",
    'certificate leaf[subject.OU] = "' + team + '"',
  ].join(" and ");
}

// Read values from the source spec, independently of Xcode's built product.
// A differently branded checkout can have a different set of bundled files.
export function expectedProduct(project, version, webVersion) {
  const { targets, settings, schemes } = project;
  const app = targets.ProjectOS;
  const { PRODUCT_BUNDLE_IDENTIFIER: id, PROJECT_OS_DISPLAY_NAME: name } = app.settings.base;
  const ids = [
    id,
    app.settings.configs.Debug.PRODUCT_BUNDLE_IDENTIFIER,
    app.settings.configs.Testing.PRODUCT_BUNDLE_IDENTIFIER,
  ];
  requireCheck(
    typeof name === "string" &&
      name.trim().length > 0 &&
      !name.includes("/") &&
      ids.every((x) => typeof x === "string" && /^[A-Za-z0-9.-]+$/.test(x)) &&
      new Set(ids).size === 3,
    "Check product name and distinct release identity.",
  );
  requireCheck(
    schemes.ProjectOS.archive.config === "Release" &&
      app.settings.base.ENABLE_HARDENED_RUNTIME === true &&
      app.settings.base.ENABLE_APP_SANDBOX === true,
    "Release must use the sandbox and hardened runtime.",
  );
  requireCheck(
    version === webVersion && version === settings.base.MARKETING_VERSION,
    "Align the workspace, web and Mac versions.",
  );
  return {
    id,
    name,
    version,
    build: String(settings.base.CURRENT_PROJECT_VERSION),
    minimum: settings.base.MACOSX_DEPLOYMENT_TARGET,
    resources: app.sources.filter((entry) => entry.buildPhase === "resources").map((entry) => entry.path),
  };
}

export function verifyInfo(info, product, path, rehearsal, env = {}) {
  const { id, name, version, build, minimum } = product;
  requireCheck(
    basename(path) === name + ".app" &&
      info.CFBundlePackageType === "APPL" &&
      info.CFBundleIdentifier === id &&
      info.CFBundleName === name &&
      info.CFBundleDisplayName === name &&
      info.CFBundleExecutable === name,
    "Wrong application name, executable or bundle ID.",
  );
  requireCheck(
    info.CFBundleShortVersionString === version &&
      info.CFBundleVersion === build &&
      info.LSMinimumSystemVersion === minimum,
    "Wrong version, build or deployment target.",
  );
  requireCheck(!info.NSAppTransportSecurity?.NSAllowsArbitraryLoads, "Unexpected network exception.");
  const { SupabaseURL: url, SupabasePublishableKey: key } = info;
  if (rehearsal) {
    requireCheck(url === "" && key === "", "A rehearsal must have no client settings.");
    return;
  }
  const validated = spawnSync("/bin/bash", ["scripts/check-client-settings.sh"], {
    env: {
      CONFIGURATION: "Release",
      ACTION: "install",
      SUPABASE_URL: url ?? "",
      SUPABASE_PUBLISHABLE_KEY: key ?? "",
    },
    stdio: "ignore",
  });
  requireCheck(
    validated.status === 0 && typeof url === "string" && typeof key === "string",
    "Expected a configured Release app.",
  );
  requireCheck(
    url.replace(/\/$/, "") === env.NEXT_PUBLIC_SUPABASE_URL?.replace(/\/$/, "") &&
      key === env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY,
    "Check the app against the approved web origin and publishable key.",
  );
}

// Check the entitlements actually embedded by codesign, including any extra
// capabilities added by local build settings or an export operation.
export function verifyEntitlements(values) {
  const {
    "com.apple.application-identifier": appID,
    "com.apple.developer.team-identifier": teamID,
    "com.apple.security.get-task-allow": debugging,
    ...permissions
  } = values;
  requireCheck(
    !debugging &&
      isDeepStrictEqual(permissions, {
        "com.apple.security.app-sandbox": true,
        "com.apple.security.files.bookmarks.app-scope": true,
        "com.apple.security.files.user-selected.read-only": true,
        "com.apple.security.network.client": true,
      }),
    "Review the app sandbox, selected-folder access, bookmarks and outbound networking.",
  );
  return { appID, teamID };
}

export function verifySignature(details, values, id, rehearsal, team) {
  const { appID, teamID } = verifyEntitlements(values);
  requireCheck(
    /^CodeDirectory .*flags=.*\bruntime\b/m.test(details),
    "Hardened runtime missing from signature.",
  );
  if (rehearsal) {
    requireCheck(/^Signature=adhoc$/m.test(details), "Expected a disposable ad hoc signature.");
    return;
  }
  requireCheck(
    /^[A-Z0-9]{10}$/.test(team ?? "") &&
      details.split("\n").includes("TeamIdentifier=" + team) &&
      /^Authority=Developer ID Application: /m.test(details) &&
      /^Timestamp=.+/m.test(details) &&
      (!teamID || teamID === team) &&
      (!appID || appID === team + "." + id),
    "Expected a timestamped Developer ID Application signature for the specified team.",
  );
}
