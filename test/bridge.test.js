// Exercises the bridge with a fake plugin standing in for Studio.
import { test } from "node:test";
import assert from "node:assert/strict";
import { startServer } from "../src/server.js";

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function withServer(fn, opts = {}) {
  const server = await startServer({ port: 0, log: () => {}, connectGraceMs: 300, ...opts });
  const base = `http://127.0.0.1:${server.address().port}`;
  try {
    await fn(base);
  } finally {
    server.closeAllConnections();
    server.close();
  }
}

// Fake plugin: poll once, answer each request with handler(req).
async function pluginOnce(base, handler, session = "s1") {
  const res = await fetch(`${base}/poll?session=${session}&place=Test&v=0`);
  if (res.status !== 200) return { status: res.status };
  const cmd = await res.json();
  const results = [];
  for (const req of cmd.requests) results.push(await handler(req));
  await fetch(`${base}/result`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ id: cmd.id, ok: true, results }),
  });
  return cmd;
}

const command = (base, requests, timeoutMs) =>
  fetch(`${base}/command`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ requests, timeoutMs }),
  });

test("503 after the grace period when no plugin connects", async () => {
  await withServer(async (base) => {
    const res = await command(base, [{ verb: "get", mode: "class", path: "game" }]);
    assert.equal(res.status, 503);
    assert.equal((await res.json()).code, "not_connected");
  });
});

test("a command sent before the plugin connects waits for it", async () => {
  await withServer(
    async (base) => {
      const pending = command(base, [{ verb: "get", mode: "class", path: "game" }]);
      await sleep(100);
      await pluginOnce(base, () => ({ ok: true, text: "DataModel" }));
      const body = await (await pending).json();
      assert.deepEqual(body.results, [{ ok: true, text: "DataModel" }]);
    },
    { connectGraceMs: 2000 },
  );
});

test("requests from many clients run one at a time and return to their sender", async () => {
  await withServer(async (base) => {
    let running = 0;
    let maxRunning = 0;
    const handler = async (req) => {
      running++;
      maxRunning = Math.max(maxRunning, running);
      await sleep(20);
      running--;
      return { ok: true, text: `answer ${req.path}` };
    };
    // Plugin loop: keeps polling until stopped.
    let stop = false;
    const loop = (async () => {
      while (!stop) {
        const r = await pluginOnce(base, handler).catch(() => null);
        if (!r) break;
      }
    })();
    await sleep(50);
    const paths = ["a", "b", "c", "d", "e"];
    const bodies = await Promise.all(
      paths.map((p) => command(base, [{ verb: "get", mode: "class", path: p }]).then((r) => r.json())),
    );
    bodies.forEach((b, i) => assert.equal(b.results[0].text, `answer ${paths[i]}`));
    assert.equal(maxRunning, 1);
    stop = true; // the server closing ends the loop's last poll
    loop.catch(() => {});
  });
});

test("a second Studio session is refused while the first is connected", async () => {
  await withServer(async (base) => {
    const first = fetch(`${base}/poll?session=s1&place=One&v=0`).catch(() => {});
    await sleep(50);
    const second = await fetch(`${base}/poll?session=s2&place=Two&v=0`);
    assert.equal(second.status, 409);
    const status = await (await fetch(`${base}/status`)).json();
    assert.equal(status.plugin.place, "One");
  });
});

test("times out when the plugin never answers", async () => {
  await withServer(async (base) => {
    const poll = fetch(`${base}/poll?session=s1`).catch(() => {}); // receives the command but never replies
    await sleep(50);
    const res = await command(base, [{ verb: "get", mode: "class", path: "game" }], 200);
    assert.equal(res.status, 504);
    assert.equal((await res.json()).code, "timeout");
    await poll;
  });
});

test("reflect serves property metadata when an API dump is loaded", async () => {
  const fakeDump = {
    propsFor: (c) => (c === "Part" ? [{ n: "Size", t: "Vector3", c: "DataType", ro: false }] : null),
  };
  await withServer(
    async (base) => {
      await sleep(10);
      const ok = await (await fetch(`${base}/reflect?class=Part`)).json();
      assert.equal(ok.props[0].n, "Size");
      assert.equal((await fetch(`${base}/reflect?class=Nope`)).status, 404);
    },
    { reflection: Promise.resolve(fakeDump) },
  );
});
