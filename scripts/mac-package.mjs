import { spawnSync } from "node:child_process";
import { existsSync, lstatSync, mkdirSync, readFileSync, readdirSync, rmSync } from "node:fs";
import { basename, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import {
  developerRequirement,
  expectedProduct,
  ReleaseCheckError,
  requireCheck,
  verifyEntitlements,
  verifyInfo,
  verifySignature,
} from "./release.mjs";

process.chdir(fileURLToPath(new URL("../", import.meta.url)));
const mac = "apps/macos";
const productSpec = join(mac, "project.yml");
const entitlements = join(mac, "Config/ProjectOS.entitlements");

// Tool output may include settings and signing details. Do not echo it when
// validation fails. Distribution checks inspect an existing app in place.
function run(command, args, input) {
  const result = spawnSync(command, args, { input, encoding: "utf8", maxBuffer: 8 * 1024 * 1024 });
  requireCheck(result.status === 0, "Check failed in " + basename(command) + ". Review the tool locally.");
  return result;
}

const plist = (file, input) =>
  JSON.parse(run("/usr/bin/plutil", ["-convert", "json", "-o", "-", "--", file], input).stdout);
function sourceProduct() {
  const spec = JSON.parse(run("xcodegen", ["dump", "--type", "json", "--spec", productSpec]).stdout);
  const version = (path) => JSON.parse(readFileSync(path, "utf8")).version;
  verifyEntitlements(plist(entitlements));
  return expectedProduct(spec, version("package.json"), version("apps/web/package.json"));
}

function inspect(app, product, rehearsal) {
  requireCheck(lstatSync(app).isDirectory(), "Choose the exported application directory.");
  const contents = join(app, "Contents");
  const info = plist(join(contents, "Info.plist"));
  verifyInfo(info, product, app, rehearsal, process.env);
  const binaries = join(contents, "MacOS");
  const executable = join(binaries, product.name);
  requireCheck(
    readdirSync(binaries).length === 1 &&
      lstatSync(executable).isFile() &&
      lstatSync(executable).mode & 0o111,
    "Expected one executable without debug libraries.",
  );
  const archs = run("/usr/bin/lipo", ["-archs", executable]).stdout.trim().split(/\s+/);
  requireCheck(
    archs.includes("arm64") && archs.includes("x86_64"),
    "Expected a universal Mac application with arm64 and x86_64 support.",
  );
  const files = join(contents, "Resources");
  const expected = new Set(["AppIcon.icns", "Assets.car", "swift-crypto_Crypto.bundle"]);
  for (const path of product.resources) {
    const name = basename(path);
    expected.add(name);
    requireCheck(
      readFileSync(join(mac, path)).equals(readFileSync(join(files, name))),
      "A bundled resource differs from its source.",
    );
  }
  const found = readdirSync(files);
  requireCheck(
    expected.size === found.length && found.every((name) => expected.has(name)),
    "Unexpected or missing packaged resources.",
  );
  for (const name of [
    "Assets.car",
    "AppIcon.icns",
    "swift-crypto_Crypto.bundle/Contents/Resources/PrivacyInfo.xcprivacy",
  ]) {
    const file = lstatSync(join(files, name));
    requireCheck(
      file.isFile() && file.size > 0,
      "An icon, asset catalog or dependency privacy manifest is missing.",
    );
  }
  requireCheck(!existsSync(join(contents, "PlugIns")), "Unexpected embedded plug-ins or test bundle.");
  run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app]);
  if (!rehearsal) {
    const requirement = developerRequirement(product.id, process.env.PROJECT_OS_RELEASE_TEAM);
    run("/usr/bin/codesign", ["--verify", "--all-architectures", "--strict", "-R=" + requirement, app]);
  }
  for (const arch of archs) {
    const details = run("/usr/bin/codesign", ["--display", "--verbose=4", "--arch", arch, app]).stderr;
    const xml = run("/usr/bin/codesign", [
      "--display",
      "--entitlements",
      "-",
      "--xml",
      "--arch",
      arch,
      app,
    ]).stdout;
    verifySignature(details, plist("-", xml), product.id, rehearsal, process.env.PROJECT_OS_RELEASE_TEAM);
  }
  console.log(
    "Verified " +
      product.name +
      " " +
      product.version +
      " (" +
      product.build +
      ") for " +
      archs.join(", ") +
      ".",
  );
}

function rehearse(product) {
  run("/bin/bash", ["scripts/check-disk.sh"]);
  const dir = "build/package-check";
  // An exclusive reservation prevents deleting another run's work or following
  // a link from a shared checkout. Only this process's directory is removed.
  if (!existsSync("build")) mkdirSync("build");
  requireCheck(
    lstatSync("build").isDirectory() && !existsSync(dir),
    "Expected an unused build/package-check directory.",
  );
  mkdirSync(dir, { mode: 0o700 });
  try {
    const archive = join(dir, "ProjectOS.xcarchive");
    const apps = join(archive, "Products/Applications");
    const name = product.name + ".app";
    const app = join(apps, name);
    const zip = join(dir, "local-only.zip");
    const copy = join(dir, "unpacked");
    console.log("Archiving the shared ProjectOS scheme with blank client settings…");
    const build = spawnSync("/bin/bash", ["scripts/mac.sh", "archive-check"], { stdio: "inherit" });
    requireCheck(build.status === 0, "Release archive failed.");
    requireCheck(
      readdirSync(apps).length === 1 && lstatSync(app).isDirectory(),
      "Check the archived app name and install path.",
    );
    // Sign only the disposable, disconnected archive. No personal identities,
    // provisioning changes, timestamps, installs or submissions are needed.
    run("/usr/bin/codesign", [
      "--force",
      "--sign",
      "-",
      "--timestamp=none",
      "--options",
      "runtime",
      "--entitlements",
      entitlements,
      app,
    ]);
    run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", app, zip]);
    run("/usr/bin/ditto", ["-x", "-k", zip, copy]);
    inspect(join(copy, name), product, true);
    console.log("Local ZIP round trip passed. This disposable build is not for distribution.");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

function main([mode, app, ...rest]) {
  requireCheck(
    (mode === "rehearse" && app === undefined && !rest.length) ||
      (mode === "distribution" && app && !rest.length),
    "Use pnpm mac:rehearse or pnpm mac:distribution:check /path/to/exported.app",
  );
  const product = sourceProduct();
  if (mode === "rehearse") return rehearse(product);
  inspect(resolve(app), product, false);
  console.log(
    "Developer ID signature and client settings passed. Separately verify notarization, Gatekeeper and a clean install.",
  );
}

try {
  main(process.argv.slice(2));
} catch (error) {
  // JSON and filesystem errors can include raw values or private paths.
  const safe = error instanceof ReleaseCheckError;
  console.error(
    safe ? error.message : "Unable to inspect the app or project. Check paths, tools and formats locally.",
  );
  process.exitCode = 1;
}
