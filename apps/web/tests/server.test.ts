import assert from "node:assert/strict";
import test from "node:test";
import { testServer } from "./server";

test("Browser runs allow exactly the selected loopback origin and never reuse a custom port", () => {
  const dev = testServer(false);
  const prod = testServer(true);
  assert.notEqual(dev.port, prod.port);
  assert.ok(dev.reuseExistingServer);
  assert.equal(prod.reuseExistingServer, false);
  for (const production of [true, false]) {
    assert.deepEqual(testServer(production, "3101"), {
      port: 3101,
      baseURL: "http://127.0.0.1:3101",
      reuseExistingServer: false,
    });
    for (const value of ["", "80", "1023", "65536", "03001", "3001 ", "3e3", "3101;id", "localhost:3101"]) {
      assert.throws(() => testServer(production, value), /PROJECT_OS_E2E_PORT/);
    }
  }
});
