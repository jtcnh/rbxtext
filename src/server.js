// Bridge server. Any number of CLI processes POST /command; exactly one Studio
// plugin session long-polls /poll and answers on /result. Commands run in Studio
// one at a time, first come first served, and each answer goes back to the CLI
// request that sent it.

import http from "node:http";
import { randomUUID } from "node:crypto";

const POLL_HOLD_MS = 15_000; // how long an idle plugin poll is held open

// Liveness: the plugin sends GET /heartbeat every ~2s (polls and results count too).
// A session that has sent nothing for heartbeatTimeoutMs is dropped, which frees
// the slot for another Studio window and fails the command it was running.
export function startServer({
  port,
  host = "127.0.0.1",
  log = console.log,
  connectGraceMs = 8_000, // how long a command waits for a plugin that isn't connected yet
  heartbeatTimeoutMs = 8_000,
  reflection = null, // Promise<{ propsFor }> | null
}) {
  const queue = []; // commands not yet sent to Studio
  const waitingPolls = []; // held plugin poll responses
  const pending = new Map(); // id -> { res, timer, graceTimer, cmd }
  let busy = null; // id of the command Studio is working on
  let session = null; // the one plugin session we serve
  let lastSeen = 0; // last time that session was heard from
  let pluginInfo = null;
  let reflect = null;
  if (reflection) reflection.then((r) => (reflect = r)).catch(() => {});

  const pluginConnected = () => session !== null && Date.now() - lastSeen < heartbeatTimeoutMs;

  function graceExpired(id) {
    const entry = pending.get(id);
    if (!entry) return;
    entry.graceTimer = null;
    if (busy !== id && !pluginConnected()) {
      finish(id, 503, {
        ok: false,
        code: "not_connected",
        error: "Studio plugin is not connected. Open a place in Studio with the RbxText plugin enabled.",
      });
    }
  }

  function armGrace(id) {
    const entry = pending.get(id);
    if (entry && !entry.graceTimer) entry.graceTimer = setTimeout(() => graceExpired(id), connectGraceMs);
  }

  function dropSession(reason) {
    if (session === null) return;
    log(`plugin disconnected: ${reason}`);
    session = null;
    pluginInfo = null;
    for (const p of waitingPolls.splice(0)) {
      clearTimeout(p.timer);
      sendJson(p.res, 409, { ok: false, error: "session ended" });
    }
    if (busy !== null) {
      finish(busy, 503, {
        ok: false,
        code: "not_connected",
        error: `Studio disconnected (${reason}) before answering; the command may or may not have run`,
      });
    }
    // Queued commands get the usual grace period for a Studio window to (re)connect.
    for (const c of queue) armGrace(c.id);
  }

  // Claim the single plugin slot for session `s`. Returns false if another live session holds it.
  function claim(s, params) {
    if (session !== null && s !== session) {
      if (pluginConnected()) return false;
      dropSession("heartbeat stopped; replaced by a new Studio session");
    }
    if (session === null) {
      session = s;
      log(`plugin connected: ${params.get("place")}`);
    }
    lastSeen = Date.now();
    if (params.get("place") !== null) {
      pluginInfo = { place: params.get("place"), placeId: Number(params.get("pid")) || 0, version: params.get("v") };
    }
    return true;
  }

  const sweep = setInterval(() => {
    if (session !== null && !pluginConnected()) dropSession(`no heartbeat for ${heartbeatTimeoutMs}ms`);
  }, Math.max(50, Math.min(1000, heartbeatTimeoutMs / 4)));
  sweep.unref();

  function sendJson(res, status, body) {
    if (res.writableEnded) return;
    const data = JSON.stringify(body);
    res.writeHead(status, { "Content-Type": "application/json", "Content-Length": Buffer.byteLength(data) });
    res.end(data);
  }

  function readBody(req) {
    return new Promise((resolve, reject) => {
      const chunks = [];
      req.on("data", (c) => chunks.push(c));
      req.on("end", () => {
        const text = Buffer.concat(chunks).toString("utf8");
        if (!text) return resolve({});
        try {
          resolve(JSON.parse(text));
        } catch {
          reject(new Error("invalid JSON body"));
        }
      });
      req.on("error", reject);
    });
  }

  function dispatch() {
    if (busy !== null) return;
    while (queue.length > 0 && waitingPolls.length > 0) {
      const cmd = queue.shift();
      if (!pending.has(cmd.id)) continue; // cancelled while queued
      const poll = waitingPolls.shift();
      clearTimeout(poll.timer);
      const entry = pending.get(cmd.id);
      clearTimeout(entry.graceTimer);
      entry.graceTimer = null;
      busy = cmd.id;
      sendJson(poll.res, 200, cmd);
      return;
    }
  }

  function finish(id, status, body) {
    const entry = pending.get(id);
    if (!entry) return false;
    pending.delete(id);
    clearTimeout(entry.timer);
    clearTimeout(entry.graceTimer);
    const qi = queue.findIndex((c) => c.id === id);
    if (qi !== -1) queue.splice(qi, 1);
    sendJson(entry.res, status, body);
    if (busy === id) {
      busy = null;
      dispatch();
    }
    return true;
  }

  const server = http.createServer(async (req, res) => {
    const url = new URL(req.url, "http://localhost");
    try {
      // ---------------- CLI side ----------------
      if (req.method === "GET" && url.pathname === "/status") {
        return sendJson(res, 200, {
          ok: true,
          pluginConnected: pluginConnected(),
          plugin: pluginInfo,
          queued: queue.length,
          busy: busy !== null,
          lastHeartbeatMs: session !== null ? Date.now() - lastSeen : null,
          apiDump: reflect !== null,
        });
      }

      if (req.method === "POST" && url.pathname === "/shutdown") {
        sendJson(res, 200, { ok: true });
        setImmediate(() => {
          server.closeAllConnections();
          server.close();
          if (server.onShutdown) server.onShutdown();
        });
        return;
      }

      if (req.method === "POST" && url.pathname === "/command") {
        const body = await readBody(req);
        if (!Array.isArray(body.requests) || body.requests.length === 0) {
          return sendJson(res, 400, { ok: false, code: "usage", error: "missing 'requests'" });
        }
        const id = randomUUID();
        const timeoutMs = Math.min(Number(body.timeoutMs) || 60_000, 600_000);
        const cmd = { id, requests: body.requests };
        const entry = { res, cmd };
        entry.timer = setTimeout(
          () => finish(id, 504, { ok: false, code: "timeout", error: `timed out after ${timeoutMs}ms waiting for Studio` }),
          timeoutMs,
        );
        pending.set(id, entry);
        if (!pluginConnected()) armGrace(id);
        res.on("close", () => {
          if (pending.has(id) && !res.writableEnded) finish(id, 499, { ok: false, error: "client closed" });
        });
        queue.push(cmd);
        log(`-> ${body.requests.map((r) => r.line ?? r.verb).join(" | ")}`);
        dispatch();
        return;
      }

      // ---------------- Plugin side ----------------
      if (req.method === "GET" && url.pathname === "/reflect") {
        const props = reflect?.propsFor(url.searchParams.get("class") ?? "");
        if (!props) return sendJson(res, 404, { ok: false });
        return sendJson(res, 200, { ok: true, props });
      }

      const conflict = () =>
        sendJson(res, 409, {
          ok: false,
          error: `another Studio window ("${pluginInfo?.place}") is already connected to this rbxtext bridge`,
        });

      if (req.method === "GET" && url.pathname === "/heartbeat") {
        if (!claim(url.searchParams.get("session") ?? "default", url.searchParams)) return conflict();
        return sendJson(res, 200, { ok: true });
      }

      if (req.method === "GET" && url.pathname === "/disconnect") {
        if (url.searchParams.get("session") === session) dropSession("plugin disconnected or Studio closed");
        return sendJson(res, 200, { ok: true });
      }

      if (req.method === "GET" && url.pathname === "/poll") {
        if (!claim(url.searchParams.get("session") ?? "default", url.searchParams)) return conflict();
        const poll = { res };
        poll.timer = setTimeout(() => {
          // An expired hold says nothing about liveness; only the heartbeat does.
          const i = waitingPolls.indexOf(poll);
          if (i !== -1) waitingPolls.splice(i, 1);
          res.writeHead(204);
          res.end();
        }, POLL_HOLD_MS);
        res.on("close", () => {
          const i = waitingPolls.indexOf(poll);
          if (i !== -1) {
            waitingPolls.splice(i, 1);
            clearTimeout(poll.timer);
          }
        });
        waitingPolls.push(poll);
        dispatch();
        return;
      }

      if (req.method === "POST" && url.pathname === "/result") {
        const body = await readBody(req);
        if (session !== null && body.id === busy) lastSeen = Date.now();
        const delivered = finish(
          body.id,
          body.ok ? 200 : 422,
          body.ok ? { ok: true, results: body.results } : { ok: false, code: body.code ?? "error", error: body.error },
        );
        if (!delivered && busy === body.id) {
          busy = null;
          dispatch();
        }
        return sendJson(res, 200, { ok: true, delivered });
      }

      sendJson(res, 404, { ok: false, error: `no route ${req.method} ${url.pathname}` });
    } catch (e) {
      sendJson(res, 400, { ok: false, code: "usage", error: String(e.message || e) });
    }
  });

  server.on("close", () => clearInterval(sweep));

  return new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(port, host, () => resolve(server));
  });
}
