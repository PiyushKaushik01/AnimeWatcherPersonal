import "dotenv/config";
import http from "node:http";
import https from "node:https";
import { readFileSync, writeFileSync, existsSync } from "node:fs";
import { fileURLToPath, URL as NodeURL } from "node:url";
import { dirname, join } from "node:path";
import worker from "./index.js";
import { compress, applyCompression } from "./core/compress.js";
import { installGlobalProxy } from "./core/proxy.js";
import { applyCors, handlePreflight } from "./core/cors.js";

const PORT  = Number(process.env.PORT) || 4000;
const BASE  = process.env.BASE_PATH ?? "";
const API_VERSION = "2.3";
const __dir = dirname(fileURLToPath(import.meta.url));

const STATIC = {
  "/":            { file: "docs/landing.html", mime: "text/html" },
  "/docs":        { file: "docs/index.html",   mime: "text/html" },
  "/style.css":   { file: "docs/style.css",    mime: "text/css"  },
  "/logo.svg":    { file: "docs/logo.svg",     mime: "image/svg+xml" },
  "/player.html": { file: "player.html",       mime: "text/html" },
};

const SCORES_FILE = join(__dir, "scores.json");

async function serveStatic(req, res, entry) {
  try {
    const text = readFileSync(join(__dir, entry.file), "utf8").replaceAll("{{API_VERSION}}", API_VERSION);
    const contentType = entry.mime + "; charset=utf-8";
    const out = await compress({
      acceptEncoding: req.headers["accept-encoding"],
      method: req.method,
      status: 200,
      contentType,
      body: Buffer.from(text, "utf8"),
    });
    res.setHeader("Content-Type", contentType);
    res.setHeader("Cache-Control", "no-cache");
    applyCompression(res, out);
    res.writeHead(200);
    res.end(out.body);
  } catch {
    if (res.headersSent) return res.end();
    res.writeHead(404);
    res.end("Not found");
  }
}

async function nodeToRequest(req) {
  const host     = req.headers["host"] ?? `localhost:${PORT}`;
  const stripped = BASE && req.url.startsWith(BASE) ? req.url.slice(BASE.length) || "/" : req.url;
  const url      = `http://${host}${stripped}`;
  const chunks = [];
  for await (const chunk of req) chunks.push(chunk);
  const body = chunks.length ? Buffer.concat(chunks) : null;
  return new Request(url, {
    method:  req.method,
    headers: req.headers,
    body:    body?.length ? body : undefined,
    duplex:  "half",
  });
}

const server = http.createServer(async (req, res) => {
  console.log(`→ ${req.method} ${req.url}`);

  applyCors(req, res);
  if (handlePreflight(req, res)) return;

  // --- SCORING SYSTEM ROUTES ---
  if (req.url === "/api/scores") {
    if (req.method === "GET") {
      let data = {};
      if (existsSync(SCORES_FILE)) data = JSON.parse(readFileSync(SCORES_FILE, "utf8"));
      res.writeHead(200, { "Content-Type": "application/json" });
      return res.end(JSON.stringify(data));
    }
    if (req.method === "POST") {
      let body = "";
      req.on("data", chunk => body += chunk);
      req.on("end", () => {
        try {
          writeFileSync(SCORES_FILE, body, "utf8");
          res.writeHead(200, { "Content-Type": "application/json" });
          res.end('{"status":"saved"}');
        } catch (e) {
          res.writeHead(500);
          res.end('{"error":"' + e.message + '"}');
        }
      });
      return;
    }
  }

  // --- HLS / MP4 PROXY ---
  if (req.method === "GET" && req.url.startsWith("/proxy")) {
    const qs = new NodeURL(req.url, `http://${req.headers.host}`);
    const target  = qs.searchParams.get("url");
    const referer = qs.searchParams.get("ref") || "";
    
    if (!target) { res.writeHead(400); return res.end("missing url"); }

    const opts = {
      headers: {
        "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36",
        "Referer": referer,
        "Origin": (() => { try { return new NodeURL(referer).origin; } catch { return ""; } })(),
        "Accept": "*/*",
      },
    };

    const fetchWithRedirects = (url, options, hops = 0) => {
      if (hops > 5) throw new Error("Too many redirects");
      const u = new NodeURL(url);
      const l = u.protocol === "https:" ? https : http;
      return l.get(u, options, (up) => {
        if ([301, 302, 303, 307, 308].includes(up.statusCode) && up.headers.location) {
          const next = new NodeURL(up.headers.location, u).toString();
          up.resume();
          return fetchWithRedirects(next, options, hops + 1);
        }
        return up;
      });
    };

    try {
      const upstream = fetchWithRedirects(target, opts);

      upstream.on("response", (up) => {
        const ct = (up.headers["content-type"] || "").toLowerCase();
        const isMp4 = target.includes(".mp4") || ct.includes("video/mp4");
        const isPlaylist = target.includes(".m3u8") || ct.includes("mpegurl");

        if (isMp4) {
          res.writeHead(200, { "Content-Type": "video/mp4", "Access-Control-Allow-Origin": "*" });
          return up.pipe(res);
        }

        if (isPlaylist) {
          let body = "";
          up.setEncoding("utf8");
          up.on("data", (c) => (body += c));
          up.on("end", () => {
            if (!body.trim().startsWith("#EXTM3U")) {
              res.writeHead(502, { "Content-Type": "text/plain" });
              return res.end("upstream did not return an m3u8:\n" + body.slice(0, 500));
            }
            const base = new NodeURL(target);
            const rewritten = body.split("\n").map((line) => {
              const l = line.trim();
              if (!l) return line;
              if (l.startsWith("#")) {
                return line.replace(/URI="([^"]+)"/g, (_, u) => {
                  const abs = new NodeURL(u, base).toString();
                  return `URI="/proxy?url=${encodeURIComponent(abs)}&ref=${encodeURIComponent(referer)}"`;
                });
              }
              const abs = new NodeURL(l, base).toString();
              return `/proxy?url=${encodeURIComponent(abs)}&ref=${encodeURIComponent(referer)}`;
            }).join("\n");
            res.writeHead(200, { "Content-Type": "application/vnd.apple.mpegurl", "Access-Control-Allow-Origin": "*" });
            res.end(rewritten);
          });
        } else {
          // Fallback for segments (.ts, .m4s)
          res.writeHead(200, { "Content-Type": up.headers["content-type"] || "video/mp2t", "Access-Control-Allow-Origin": "*" });
          up.pipe(res);
        }
      });

      upstream.on("error", (e) => {
        if (!res.headersSent) res.writeHead(502, { "Content-Type": "text/plain" });
        res.end("proxy error: " + e.message);
      });
    } catch (err) {
      if (!res.headersSent) res.writeHead(502, { "Content-Type": "text/plain" });
      res.end("proxy error: " + err.message);
    }
    return;
  }

  // --- STATIC & WORKER ---
  const pathname = req.url.split("?")[0];
  const staticEntry = STATIC[pathname];

  if (req.method === "GET" && staticEntry) {
    return serveStatic(req, res, staticEntry);
  }

  try {
    const request  = await nodeToRequest(req);
    const response = await worker.fetch(request, { API_VERSION });
    const buf = Buffer.from(await response.arrayBuffer());
    const out = await compress({
      acceptEncoding: req.headers["accept-encoding"],
      method: req.method,
      status: response.status,
      contentType: response.headers.get("content-type"),
      contentEncoding: response.headers.get("content-encoding"),
      body: buf,
    });
    res.statusCode = response.status;
    for (const [k, v] of response.headers) {
      if (out.encoding && k === "content-length") continue;
      res.setHeader(k, v);
    }
    applyCors(req, res);
    applyCompression(res, out);
    res.end(out.body);
  } catch (err) {
    console.error("Unhandled error:", err);
    res.statusCode = 500;
    applyCors(req, res);
    res.setHeader("Content-Type", "application/json");
    res.end(JSON.stringify({ error: err.message }));
  }
});

try {
  await installGlobalProxy();
} catch (err) {
  console.error(`Proxy setup failed: ${err.message}`);
  process.exit(1);
}

server.listen(PORT, () => {
  console.log(`Anivexa dev server → http://localhost:${PORT}`);
});