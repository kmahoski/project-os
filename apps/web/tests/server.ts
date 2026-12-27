// The runner and its request filter must agree on exactly one web origin.
export function testServer(production: boolean, override?: string) {
  const port = override === undefined ? (production ? 3001 : 3000) : Number(override);
  if ((override !== undefined && !/^[1-9]\d{3,4}$/.test(override)) || port < 1024 || port > 65535)
    throw new Error("Set PROJECT_OS_E2E_PORT to an unused port from 1024 to 65535.");
  return {
    port,
    baseURL: "http://127.0.0.1:" + port,
    reuseExistingServer: !production && override === undefined,
  };
}

export const server = testServer(
  process.env.PROJECT_OS_E2E_PRODUCTION === "1",
  process.env.PROJECT_OS_E2E_PORT,
);
