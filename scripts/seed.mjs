import { stack, identity, request, rpc, authFile } from "./stack.mjs";
import { seed } from "./examples.mjs";
const config = stack();
const sessions = [];
try {
  for (const peer of [false, true]) {
    const user = await identity(config, peer, true);
    sessions.push(user.access_token);
  }
  await seed(rpc(config, sessions[0]));
} finally {
  await Promise.all(sessions.map((token) => request(config, "/auth/v1/logout?scope=local", {}, token)));
}
console.log("Open " + authFile + " locally for the sign-in details. Keep it private.");
