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
    const refParam = qs.searchParams.get("ref") || "";
    const playlistKey = qs.searchParams.get("key") || "";

    if (!target) { res.writeHead(400); return res.end("missing url"); }

    // FlixCloud-backed providers (ReAnime and others) serve their video chunks
    // from fernbucket.cc, which only answers when the referer is the FlixCloud
    // player origin. Provider site referers are rejected with HTTP 404.
    const referer = (() => {
      try {
        const host = new NodeURL(target).hostname;
        if (/(^|\.)fernbucket\.cc$/i.test(host)) return "https://flixcloud.cc/";
      } catch {}
      return refParam;
    })();

    const opts = {
      headers: {
        "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36",
        "Referer": referer,
        "Origin": (() => { try { return new NodeURL(referer).origin; } catch { return ""; } })(),
        "Accept": "*/*",
        ...(req.headers.range ? { "Range": req.headers.range } : {}),
      },
    };

    // libmpv/ffmpeg rejects HLS media segments whose URL does not end in a
    // known extension (query strings confuse its suffix check), so the final
    // characters of a proxied URL spell the extension.
    const proxyUrl = (target, referer, key = playlistKey) => {
      let ext = "ts";
      try {
        const path = new NodeURL(target).pathname;
        const match = path.match(/\.([a-z0-9]{1,5})$/i);
        const found = match ? match[1].toLowerCase() : "";
        // ffmpeg's HLS demuxer only accepts a fixed list of segment suffixes,
        // so extensions like .jpg (used by some CDNs for video chunks) are
        // normalised to .ts.
        const allowed = new Set([
          "m3u8", "m3u", "ts", "m4s", "mp4", "m4v", "m4a", "aac", "ac3",
          "eac3", "mp3", "opus", "flac", "vtt", "webvtt", "key",
        ]);
        if (allowed.has(found)) ext = found === "m3u" ? "m3u8" : found;
      } catch {
        // Keep the default extension.
      }
      return `/proxy?url=${encodeURIComponent(target)}&ref=${encodeURIComponent(referer)}&.${ext}` +
        (key ? `&key=${encodeURIComponent(key)}` : "");
    };

    // Some CDNs XOR the playlist with a per-stream key returned by /watch.
    // The decoded text is a normal m3u8; child playlists use the same key.
    const decodePlaylist = (body, key) => {
      if (!key) return null;
      try {
        const raw = Buffer.from(String(body).trim(), "base64");
        const keyBytes = Buffer.from(String(key), "base64");
        if (!raw.length || !keyBytes.length) return null;
        const out = Buffer.alloc(raw.length);
        for (let i = 0; i < raw.length; i++) {
          out[i] = raw[i] ^ keyBytes[i % keyBytes.length];
        }
        const text = out.toString("utf8").trim();
        return text.startsWith("#EXTM3U") ? text : null;
      } catch {
        return null;
      }
    };

    // Follow upstream redirects. Providers such as AnimeGG answer a media URL
    // with 302 + `Location`; the old code returned the redirect *body* (which
    // libmpv cannot play). Resolve only the final response, and keep the
    // in-flight request so a player seeking away can abort it.
    let activeRequest = null;
    const fetchFinal = (url, options, hops = 0) => new Promise((resolve, reject) => {
      if (hops > 5) return reject(new Error("Too many redirects"));
      let u;
      try {
        u = new NodeURL(url);
      } catch (error) {
        return reject(error);
      }
      const l = u.protocol === "https:" ? https : http;
      const request = l.get(u, options, (up) => {
        if ([301, 302, 303, 307, 308].includes(up.statusCode) && up.headers.location) {
          let next;
          try {
            next = new NodeURL(up.headers.location, u).toString();
          } catch (error) {
            up.resume();
            return reject(error);
          }
          up.resume();
          fetchFinal(next, options, hops + 1).then(resolve, reject);
          return;
        }
        resolve({ response: up, url: u.toString() });
      });
      activeRequest = request;
      request.on("error", reject);
    });

    // A player can abort a segment at any time (seek, source switch, window
    // close). Never let that take the API server down.
    req.on("error", () => {});
    res.on("error", () => {});

    try {
      res.on("close", () => {
        if (!res.writableEnded) activeRequest?.destroy();
      });

      fetchFinal(target, opts)
        .then(({ response: up, url: finalUrl }) => {
          const ct = (up.headers["content-type"] || "").toLowerCase();
          const isPlaylist = finalUrl.includes(".m3u8") || ct.includes("mpegurl");
          up.on("error", () => {
            if (!res.writableEnded) res.destroy();
          });

          if (isPlaylist) {
            let body = "";
            up.setEncoding("utf8");
            up.on("data", (c) => (body += c));
            up.on("end", () => {
              if (res.destroyed || res.writableEnded) return;
              let text = body.trim();
              if (!text.startsWith("#EXTM3U")) {
                // Encrypted (XOR + Base64) playlists, e.g. FlixCloud.
                const decoded = decodePlaylist(body, playlistKey);
                if (decoded) text = decoded;
              }
              if (!text.startsWith("#EXTM3U")) {
                res.writeHead(502, { "Content-Type": "text/plain" });
                return res.end("upstream did not return an m3u8:\n" + body.slice(0, 500));
              }
              const base = new NodeURL(target);
              const rewritten = text.split("\n").map((line) => {
                const l = line.trim();
                if (!l) return line;
                if (l.startsWith("#")) {
                  return line.replace(/URI="([^"]+)"/g, (_, u) => {
                    const abs = new NodeURL(u, base).toString();
                    return `URI="${proxyUrl(abs, referer)}"`;
                  });
                }
                const abs = new NodeURL(l, base).toString();
                return proxyUrl(abs, referer);
              }).join("\n");
              res.writeHead(200, { "Content-Type": "application/vnd.apple.mpegurl", "Access-Control-Allow-Origin": "*" });
              res.end(rewritten);
            });
          } else {
            if (res.destroyed) return;
            // Segments, subtitles and keys: mirror the upstream status (206 for
            // range requests) and headers so libmpv can seek and buffer.
            const headers = {
              "Content-Type": up.headers["content-type"] || "video/mp2t",
              "Access-Control-Allow-Origin": "*",
              "Accept-Ranges": up.headers["accept-ranges"] || "bytes",
            };
            for (const key of ["content-length", "content-range", "cache-control"]) {
              if (up.headers[key]) headers[key.replace(/(^|-)([a-z])/g, (_, d, c) => d + c.toUpperCase())] = up.headers[key];
            }
            res.writeHead(up.statusCode || 200, headers);
            up.pipe(res);
          }
        })
        .catch((e) => {
          if (res.destroyed || res.writableEnded) return;
          if (!res.headersSent) res.writeHead(502, { "Content-Type": "text/plain" });
          res.end("proxy error: " + e.message);
        });
    } catch (err) {
      if (!res.destroyed && !res.writableEnded) {
        if (!res.headersSent) res.writeHead(502, { "Content-Type": "text/plain" });
        res.end("proxy error: " + err.message);
      }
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

// When the desktop app launches this server it passes its own PID. If that
// process disappears (window close, crash, Task Manager), shut down so the
// port and memory are released even when Dart never gets to run cleanup.
const parentPid = Number(process.env.ANIVEXA_PARENT_PID) || 0;
if (parentPid > 0) {
  const watchdog = setInterval(() => {
    try {
      process.kill(parentPid, 0);
    } catch (err) {
      if (err.code !== "ESRCH") return;
      console.log("Desktop app exited; stopping the server.");
      clearInterval(watchdog);
      server.close(() => process.exit(0));
      setTimeout(() => process.exit(0), 1000).unref();
    }
  }, 1000);
  watchdog.unref();
}

server.listen(PORT, () => {
  console.log(`Anivexa dev server → http://localhost:${PORT}`);
});