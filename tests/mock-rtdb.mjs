import http from "node:http";

/**
 * Minimal Realtime Database mock.
 * GET   /players.json
 * GET   /players/<key>.json
 * PUT   /players/<key>.json
 * PATCH /players/<key>.json
 * DELETE /players/<key>.json
 *
 * Auth: ?auth=<secret> or any "Authorization: Bearer ..." header.
 */
export function startMockRtdb(options) {
  const opts = options || {};
  const secret = opts.secret || "test-secret";
  const allowBearer = opts.allowBearer !== false;
  const state = { data: new Map(), calls: [], failWith: 0, validTokens: new Set([secret]) };

  const server = http.createServer((req, res) => {
    let body = "";
    req.on("data", (chunk) => { body += chunk; });
    req.on("end", () => {
      const url = new URL(req.url, "http://127.0.0.1");
      const queryAuth = url.searchParams.get("auth");
      const header = req.headers.authorization || "";
      const bearer = header.replace(/^Bearer\s+/i, "");
      const authorized = state.validTokens.has(queryAuth) || (allowBearer && bearer.length > 0);
      state.calls.push({
        method: req.method,
        path: url.pathname,
        query: url.search,
        authorized,
        header,
      });

      const send = (code, value) => {
        res.writeHead(code, { "content-type": "application/json; charset=utf-8" });
        res.end(typeof value === "string" ? value : JSON.stringify(value));
      };

      if (state.failWith) return send(state.failWith, { error: "simulated outage" });
      if (!authorized) return send(401, { error: "Permission denied" });

      const key = decodeURIComponent(url.pathname.replace(/^\//, ""));

      if (key === "players.json") {
        if (req.method === "GET") {
          const out = {};
          for (const entry of state.data) out[entry[0]] = entry[1];
          return send(200, out);
        }
        return send(405, { error: "method not allowed" });
      }

      if (key.indexOf("players/") === 0) {
        const name = key.slice("players/".length).replace(/\.json$/, "");
        if (req.method === "GET") {
          const value = state.data.get(name);
          return send(200, value === undefined ? null : value);
        }
        if (req.method === "PUT") {
          const value = JSON.parse(body || "{}");
          state.data.set(name, value);
          return send(200, value);
        }
        if (req.method === "PATCH") {
          const prev = state.data.get(name) || {};
          const patch = JSON.parse(body || "{}");
          const merged = Object.assign({}, prev, patch);
          state.data.set(name, merged);
          return send(200, merged);
        }
        if (req.method === "DELETE") {
          state.data.delete(name);
          return send(200, null);
        }
      }

      return send(404, { error: "not found" });
    });
  });

  return new Promise((resolve) => {
    server.listen(0, "127.0.0.1", () => {
      const port = server.address().port;
      resolve({
        url: "http://127.0.0.1:" + port,
        state,
        seed(name, value) { state.data.set(name, value); },
        setFail(code) { state.failWith = code || 0; },
        stop() {
          return new Promise((done) => {
            server.closeAllConnections();
            server.close(() => done());
          });
        },
      });
    });
  });
}
