import http from "node:http";

/**
 * Mock of the two Google endpoints the backend talks to:
 *   POST /token     OAuth2 JWT bearer exchange  (service account -> access token)
 *   POST /identity  signInWithCustomToken       (custom token -> Firebase ID token)
 */
export function startMockGoogle(options) {
  const opts = options || {};
  const state = { tokens: [], identities: [], refreshes: [] };

  const server = http.createServer((req, res) => {
    let body = "";
    req.on("data", (chunk) => { body += chunk; });
    req.on("end", () => {
      const url = new URL(req.url, "http://127.0.0.1");
      const send = (code, value) => {
        res.writeHead(code, { "content-type": "application/json; charset=utf-8" });
        res.end(JSON.stringify(value));
      };

      if (url.pathname === "/token") {
        const params = new URLSearchParams(body);
        const assertion = params.get("assertion") || "";
        const parts = assertion.split(".");
        const payload = JSON.parse(Buffer.from(parts[1], "base64url").toString("utf8"));
        const token = "ya29.mock-" + payload.scope + "-" + state.tokens.length;
        state.tokens.push({ assertion, payload, token, grant: params.get("grant_type") });
        return send(200, { access_token: token, expires_in: 3600, token_type: "Bearer" });
      }

      if (url.pathname === "/refresh") {
        const raw = JSON.parse(body || "{}");
        state.refreshes.push({ refreshToken: raw.refresh_token, grant: raw.grant_type });
        const anonId = "mock-anon-id-" + state.refreshes.length;
        if (typeof opts.onToken === "function") opts.onToken(anonId);
        return send(200, { id_token: anonId, refresh_token: raw.refresh_token, expires_in: 3600 });
      }

      if (url.pathname === "/identity") {
        const raw = JSON.parse(body || "{}");
        const parts = String(raw.token || "").split(".");
        const payload = JSON.parse(Buffer.from(parts[1], "base64url").toString("utf8"));
        const idToken = "mock-id-" + payload.uid + "-" + state.identities.length;
        state.identities.push({ payload, idToken, key: url.searchParams.get("key") });
        if (typeof opts.onToken === "function") opts.onToken(idToken);
        return send(200, { idToken, refreshToken: "mock-refresh", expiresIn: 3600 });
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
