#!/usr/bin/env node
/**
 * Playback reliability test for every streaming source.
 *
 * For each anime it asks the local Anivexa API to resolve a real stream, then
 * walks the same path the Flutter player uses: the `/watch` route, the `/proxy`
 * relay for the HLS manifest, and one real media segment. A provider only
 * scores +1 when a manifest AND a segment arrive through the proxy. Anything
 * else scores -1 with the exact stage, HTTP status, provider error and the
 * server console lines produced during the attempt.
 *
 * Usage:
 *   npm run test:playback
 *   npm run test:playback -- --provider kaa,reanime
 *   npm run test:playback -- --anime 16498,9253 --episode 5
 *   npm run test:playback -- --all --seed 42 --timeout 150
 *
 * Reports are written to reports/player-reliability-<timestamp>.md and .json.
 */

import { spawn } from "node:child_process";
import { randomInt } from "node:crypto";
import { mkdirSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const REPORT_DIR = join(ROOT, "reports");

/** Sources exposed by the Flutter player, ordered best to worst. */
const APP_PROVIDERS = {
  reanime: { label: "ReAnime", referer: "https://reanime.net/" },
  anihq: { label: "AniHQ", referer: "https://anihq.to/" },
  anizone: { label: "AniZone", referer: "https://anizone.to/" },
  animegg: { label: "AnimeGG", referer: "https://www.animegg.org/" },
  kaa: { label: "KickAssAnime", referer: "https://krussdomi.com/" },
};

/** Removed from the app; kept for explicit --provider diagnostics only. */
const LEGACY_PROVIDERS = {
  anikoto: { label: "AniKoto", referer: "https://anikoto.cz/" },
  aniwaves: { label: "AniWaves", referer: "https://aniwaves.ru/" },
  animenosub: { label: "AnimeNoSub", referer: "https://animenosub.to/" },
};

/** Remaining API providers, tested only with --all. */
const EXTRA_PROVIDERS = {
  pahenime: { label: "PahEnime", referer: "https://pahenime.com/" },
  animedunya: { label: "AnimeDunya", referer: "https://anime-dunya.com/" },
  animeonsen: { label: "AnimeOnsen", referer: "https://www.animeonsen.xyz/" },
  anipm: { label: "AniPM", referer: "https://anipm.pk/" },
  animeheaven: { label: "AnimeHeaven", referer: "https://animeheaven.me/" },
  mmani: { label: "MMani", referer: "https://mmani.com/" },
};

const ALL_PROVIDERS = { ...APP_PROVIDERS, ...EXTRA_PROVIDERS };

/**
 * Ten popular shows across distinct genres. `episodes` is a fallback used when
 * AniList metadata cannot be fetched; the live value is used when available.
 */
const SAMPLE_ANIME = [
  { id: 16498, title: "Attack on Titan", genre: "Action", episodes: 25 },
  { id: 1535, title: "Death Note", genre: "Mystery / Thriller", episodes: 37 },
  { id: 21087, title: "One Punch Man", genre: "Comedy", episodes: 12 },
  { id: 5114, title: "Fullmetal Alchemist: Brotherhood", genre: "Adventure", episodes: 64 },
  { id: 20665, title: "Your Lie in April", genre: "Music / Romance", episodes: 22 },
  { id: 9253, title: "Steins;Gate", genre: "Sci-Fi", episodes: 24 },
  { id: 20464, title: "Haikyuu!!", genre: "Sports", episodes: 25 },
  { id: 2167, title: "Clannad", genre: "Romance / Slice of Life", episodes: 23 },
  { id: 457, title: "Mushishi", genre: "Slice of Life / Supernatural", episodes: 26 },
  { id: 101348, title: "Vinland Saga", genre: "Historical / Adventure", episodes: 24 },
];

const DEFAULT_ORIGIN = process.env.ANIVEXA_API_ORIGIN ?? "http://localhost:4000";
const MANIFEST_LIMIT_BYTES = 1024 * 1024;

// ---------------------------------------------------------------------------
// CLI
// ---------------------------------------------------------------------------

function usage() {
  return [
    "Playback reliability test — real streams through the local Anivexa API.",
    "",
    "Usage:",
    "  npm run test:playback",
    "  npm run test:playback -- --provider kaa,reanime",
    "  npm run test:playback -- --anime 16498,9253 --episode 5",
    "  npm run test:playback -- --all --seed 42 --timeout 150",
    "",
    "Options:",
    "  --provider <names>  Comma-separated source ids (default: the 5 app sources)",
    "  --anime <ids>       Comma-separated AniList ids (default: all 10 samples)",
    "  --episode <n>       Force one episode number for every show",
    "  --all               Include the extra API-only providers",
    "  --seed <n>          Seed the random episode picker for a repeatable run",
    "  --timeout <seconds> Per-request timeout for /watch (default: 120)",
    "  --origin <url>      API origin (default: http://localhost:4000)",
    "  --help              Show this help",
    "",
    "The test starts `node server.js` itself when the API is not already",
    "running, captures its console output, and stops only the server it started.",
  ].join("\n");
}

function parseArguments(args) {
  const options = {
    origin: DEFAULT_ORIGIN,
    providers: null,
    animeIds: null,
    episode: null,
    all: false,
    seed: null,
    timeoutSeconds: 120,
    help: false,
  };

  for (let index = 0; index < args.length; index++) {
    const arg = args[index];
    const option = arg.startsWith("--") ? arg.split("=", 1)[0] : null;
    const inline = arg.includes("=") ? arg.slice(arg.indexOf("=") + 1) : null;
    const value = () => inline ?? args[++index] ?? "";

    if (arg === "--help" || arg === "-h") options.help = true;
    else if (option === "--provider") {
      options.providers = value().split(",").map((name) => name.trim().toLowerCase()).filter(Boolean);
      if (!options.providers.length) throw new Error("--provider needs at least one name.");
    } else if (option === "--anime") {
      const ids = value().split(",").map((id) => id.trim()).filter(Boolean);
      if (!ids.every((id) => /^\d+$/.test(id))) throw new Error("--anime needs comma-separated AniList ids.");
      options.animeIds = ids.map(Number);
    } else if (option === "--episode") {
      const episode = Number(value());
      if (!Number.isInteger(episode) || episode < 1) throw new Error("--episode must be a positive integer.");
      options.episode = episode;
    } else if (option === "--all") options.all = true;
    else if (option === "--seed") {
      const seed = Number(value());
      if (!Number.isFinite(seed)) throw new Error("--seed must be a number.");
      options.seed = seed;
    } else if (option === "--timeout") {
      const seconds = Number(value());
      if (!Number.isFinite(seconds) || seconds < 10) throw new Error("--timeout must be at least 10 seconds.");
      options.timeoutSeconds = seconds;
    } else if (option === "--origin") {
      options.origin = value();
    } else {
      throw new Error(`Unknown argument: ${arg}`);
    }
  }

  let parsed;
  try {
    parsed = new URL(options.origin);
    if (!["http:", "https:"].includes(parsed.protocol)) throw new Error("bad protocol");
  } catch {
    throw new Error("--origin must be an HTTP(S) URL such as http://localhost:4000.");
  }
  options.origin = `${parsed.protocol}//${parsed.host}`;
  return options;
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

const delay = (ms) => new Promise((done) => setTimeout(done, ms));

function mulberry32(seed) {
  let value = seed >>> 0;
  return () => {
    value = (value + 0x6d2b79f5) >>> 0;
    let t = value;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

function oneLine(value, limit = 600) {
  const text = String(value ?? "").replace(/\s+/g, " ").trim();
  return text.length > limit ? `${text.slice(0, limit)}…` : text;
}

function formatMs(ms) {
  if (!Number.isFinite(ms)) return "—";
  return ms < 1000 ? `${Math.round(ms)} ms` : `${(ms / 1000).toFixed(1)} s`;
}

function formatBytes(bytes) {
  if (!Number.isFinite(bytes) || bytes <= 0) return "0 B";
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
}

function hostOf(url) {
  try {
    return new URL(url).host;
  } catch {
    return "—";
  }
}

function isPlayableStream(stream) {
  if (!stream || typeof stream !== "object") return false;
  const type = String(stream.type ?? "").toLowerCase();
  const url = String(stream.url ?? stream.src ?? "");
  if (!url) return false;
  return (
    type === "hls" ||
    type === "mp4" ||
    type === "file" ||
    url.includes(".m3u8") ||
    /\.(mp4|m4v|webm|mkv)(\?|$)/i.test(url)
  );
}

async function readCapped(response, limit = MANIFEST_LIMIT_BYTES) {
  if (!response.body) return Buffer.alloc(0);
  const reader = response.body.getReader();
  const chunks = [];
  let size = 0;
  try {
    while (size < limit) {
      const { done, value } = await reader.read();
      if (done) break;
      chunks.push(Buffer.from(value));
      size += value.length;
    }
  } finally {
    await reader.cancel().catch(() => {});
  }
  return Buffer.concat(chunks, size);
}

async function readFirstBytes(response, limit = 64 * 1024) {
  if (!response.body) return { bytes: 0, head: Buffer.alloc(0), type: "" };
  const reader = response.body.getReader();
  let total = 0;
  const chunks = [];
  try {
    while (total < limit) {
      const { done, value } = await reader.read();
      if (done) break;
      chunks.push(Buffer.from(value));
      total += value.length;
    }
  } finally {
    await reader.cancel().catch(() => {});
  }
  return {
    bytes: total,
    head: Buffer.concat(chunks, total),
    type: response.headers.get("content-type") ?? "",
  };
}

/**
 * True when a body is clearly an error page or API payload rather than video.
 * Providers answer broken media URLs with `text/plain` redirect notices,
 * `application/json` errors or full HTML pages, and all of those must fail.
 */
function isNonMediaType(type) {
  const value = String(type).toLowerCase();
  if (!value) return false;
  return (
    value.includes("text/") ||
    value.includes("application/json") ||
    value.includes("application/xml") ||
    value.includes("application/xhtml")
  );
}

/** Smallest byte count accepted as a real media sample (not a redirect note). */
const MIN_MEDIA_BYTES = 1024;

/** First non-comment line of an HLS playlist (a segment or a variant). */
function firstPlaylistUri(text) {
  for (const raw of text.split(/\r?\n/)) {
    const line = raw.trim();
    if (!line || line.startsWith("#")) continue;
    return line;
  }
  return null;
}

// ---------------------------------------------------------------------------
// Server lifecycle + console capture
// ---------------------------------------------------------------------------

const serverLogs = [];

function recordServerLine(streamName, text) {
  for (const line of String(text).split(/\r?\n/)) {
    if (!line.trim()) continue;
    serverLogs.push({ at: Date.now(), stream: streamName, line: line.trimEnd() });
  }
  if (serverLogs.length > 4000) serverLogs.splice(0, serverLogs.length - 4000);
}

async function apiAnswers(origin) {
  try {
    const response = await fetch(`${origin}/`, {
      headers: { Accept: "application/json" },
      signal: AbortSignal.timeout(3000),
    });
    return response.ok;
  } catch {
    return false;
  }
}

function startServer(origin) {
  const port = new URL(origin).port || "4000";
  const child = spawn(process.execPath, ["server.js"], {
    cwd: ROOT,
    windowsHide: true,
    env: { ...process.env, PORT: port },
    stdio: ["ignore", "pipe", "pipe"],
  });
  child.stdout?.setEncoding("utf8");
  child.stderr?.setEncoding("utf8");
  child.stdout?.on("data", (text) => recordServerLine("stdout", text));
  child.stderr?.on("data", (text) => recordServerLine("stderr", text));
  child.on("error", (error) => recordServerLine("spawn", `failed: ${error.message}`));
  return child;
}

async function ensureServer(origin) {
  if (await apiAnswers(origin)) {
    return { owned: null, alreadyRunning: true };
  }
  const child = startServer(origin);
  const deadline = Date.now() + 20_000;
  while (Date.now() < deadline) {
    if (child.exitCode !== null) {
      throw new Error(`server.js exited with code ${child.exitCode} before answering.`);
    }
    if (await apiAnswers(origin)) return { owned: child, alreadyRunning: false };
    await delay(500);
  }
  try {
    child.kill();
  } catch {}
  throw new Error(`server.js did not answer on ${origin} within 20 seconds.`);
}

function stopServer(child) {
  if (!child || child.exitCode !== null) return;
  try {
    child.kill();
  } catch {}
}

// ---------------------------------------------------------------------------
// AniList metadata
// ---------------------------------------------------------------------------

async function loadAnimeMetadata(samples) {
  const query = `query($ids:[Int]){Page(perPage:50){media(id_in:$ids,type:ANIME){id title{romaji english} genres episodes status format}}}`;
  try {
    const response = await fetch("https://graphql.anilist.co", {
      method: "POST",
      headers: { "Content-Type": "application/json", Accept: "application/json" },
      body: JSON.stringify({ query, variables: { ids: samples.map((item) => item.id) } }),
      signal: AbortSignal.timeout(25_000),
    });
    if (!response.ok) throw new Error(`AniList HTTP ${response.status}`);
    const payload = await response.json();
    const media = payload?.data?.Page?.media;
    if (!Array.isArray(media)) throw new Error("AniList returned no media");
    return samples.map((sample) => {
      const match = media.find((item) => Number(item.id) === sample.id);
      if (!match) return { ...sample, metadata: false };
      const total = Number(match.episodes);
      return {
        ...sample,
        title: sample.title,
        displayTitle: match.title?.english || match.title?.romaji || sample.title,
        genre: Array.isArray(match.genres) && match.genres.length
          ? match.genres.slice(0, 3).join(" / ")
          : sample.genre,
        episodes: Number.isInteger(total) && total > 0 ? total : sample.episodes,
        airingStatus: match.status ?? "",
        metadata: true,
      };
    });
  } catch (error) {
    console.log(`AniList metadata unavailable (${oneLine(error.message)}); using built-in episode counts.`);
    return samples.map((sample) => ({ ...sample, displayTitle: sample.title, metadata: false }));
  }
}

// ---------------------------------------------------------------------------
// One attempt
// ---------------------------------------------------------------------------

function watchUrlFor(origin, providerId, animeId, episode) {
  return `${origin}/watch/${providerId}/${animeId}/sub/${providerId}-${episode}`;
}

function proxyUrlFor(origin, target, referer, key = "") {
  return `${origin}/proxy?url=${encodeURIComponent(target)}&ref=${encodeURIComponent(referer)}` +
    (key ? `&key=${encodeURIComponent(key)}` : "");
}

async function describeCatalog(origin, providerId, animeId, timeoutMs) {
  try {
    const response = await fetch(`${origin}/episodes/${providerId}/${animeId}`, {
      headers: { Accept: "application/json" },
      signal: AbortSignal.timeout(timeoutMs),
    });
    if (!response.ok) {
      const text = await response.text().catch(() => "");
      let message = text;
      try {
        message = JSON.parse(text)?.error ?? text;
      } catch {}
      return `catalog HTTP ${response.status}${message ? `: ${oneLine(message, 160)}` : ""}`;
    }
    const data = await response.json();
    const node = data?.[providerId];
    const groups = node?.episodes;
    if (!groups || typeof groups !== "object") {
      return node?.error ? `catalog error: ${oneLine(node.error, 160)}` : "catalog returned no episodes";
    }
    const parts = [];
    for (const audio of ["sub", "dub"]) {
      const list = groups[audio];
      if (!Array.isArray(list) || !list.length) continue;
      const numbers = list.map((item) => Number(item?.number)).filter(Number.isFinite);
      if (!numbers.length) continue;
      parts.push(
        `${audio} ${Math.min(...numbers)}–${Math.max(...numbers)} (${numbers.length})`,
      );
    }
    return parts.length ? `catalog lists ${parts.join(", ")}` : "catalog lists no numbered episodes";
  } catch (error) {
    return `catalog check failed: ${oneLine(error.message, 160)}`;
  }
}

/** Only spend a catalog request when the failure looks like a match or gap. */
function shouldCheckCatalog(message) {
  return /match|episode|not found|no .*stream|no .*source|HTTP 404|HTTP 410/i.test(message);
}

async function attempt({ origin, anime, providerId, provider, timeoutMs }) {
  const startedAt = Date.now();
  const logStart = serverLogs.length;
  const attempt = {
    provider: providerId,
    providerLabel: provider.label,
    animeId: anime.id,
    animeTitle: anime.displayTitle || anime.title,
    genre: anime.genre,
    episode: anime.episode,
    totalEpisodes: anime.episodes,
    ok: false,
    score: -1,
    stage: "watch",
    ms: 0,
    watchHttp: null,
    streamCount: 0,
    playableCount: 0,
    sourceType: "",
    sourceHost: "",
    proxyStatus: null,
    manifestBytes: 0,
    segmentStatus: null,
    segmentBytes: 0,
    segmentType: "",
    reason: "",
    serverLog: [],
    watchUrl: watchUrlFor(origin, providerId, anime.id, anime.episode),
  };

  const fail = async (stage, reason) => {
    attempt.stage = stage;
    attempt.reason = oneLine(reason, 1200);
    await delay(120); // let the server flush the log lines for this request
    attempt.serverLog = serverLogs
      .slice(logStart)
      .map((item) => `[${item.stream}] ${item.line}`)
      .slice(-20);
    attempt.ms = Date.now() - startedAt;
    return attempt;
  };

  try {
    const watchResponse = await fetch(attempt.watchUrl, {
      headers: { Accept: "application/json" },
      signal: AbortSignal.timeout(timeoutMs),
    });
    attempt.watchHttp = watchResponse.status;
    const raw = await watchResponse.text();
    let payload = null;
    try {
      payload = JSON.parse(raw);
    } catch {}

    if (!watchResponse.ok) {
      const message = oneLine(payload?.error ?? payload?.message ?? raw, 700);
      const catalog = shouldCheckCatalog(message)
        ? ` — ${await describeCatalog(origin, providerId, anime.id, 20_000)}`
        : "";
      return await fail("watch", `/watch HTTP ${watchResponse.status}: ${message}${catalog}`);
    }

    const streams = Array.isArray(payload?.streams) ? payload.streams : [];
    attempt.streamCount = streams.length;
    const playable = streams.filter(isPlayableStream);
    attempt.playableCount = playable.length;

    if (!streams.length) {
      return await fail("streams", "watch returned HTTP 200 but no streams at all");
    }
    if (!playable.length) {
      const embeds = streams
        .map((item) => `type=${item?.type || "?"} host=${hostOf(item?.url ?? item?.src ?? "")}`)
        .slice(0, 4)
        .join(", ");
      return await fail("streams", `only embed players returned (${embeds})`);
    }

    const source =
      playable.find((item) => {
        const type = String(item.type ?? "").toLowerCase();
        return type === "hls" || String(item.url ?? item.src ?? "").includes(".m3u8");
      }) ?? playable[0];
    const sourceUrl = String(source.url ?? source.src);
    const playlistKey = String(
      source.playlist_key ?? source.playlistKey ?? source.key ?? "",
    ).trim();
    const isHls =
      String(source.type ?? "").toLowerCase() === "hls" || sourceUrl.includes(".m3u8");
    attempt.sourceType = String(source.type ?? "") || (isHls ? "hls" : "file");
    attempt.sourceHost = hostOf(sourceUrl);
    attempt.encryptedPlaylist = Boolean(playlistKey);

    // --- Direct MP4 sources: verify media bytes through /proxy directly.
    if (!isHls) {
      const mediaResponse = await fetch(proxyUrlFor(origin, sourceUrl, provider.referer, playlistKey), {
        headers: { Accept: "*/*", Range: "bytes=0-131071" },
        signal: AbortSignal.timeout(60_000),
      });
      attempt.proxyStatus = mediaResponse.status;
      const sample = await readFirstBytes(mediaResponse, 128 * 1024);
      attempt.segmentStatus = mediaResponse.status;
      attempt.segmentBytes = sample.bytes;
      attempt.segmentType = sample.type;
      if (!mediaResponse.ok && mediaResponse.status !== 206) {
        return await fail(
          "media",
          `proxy HTTP ${mediaResponse.status} for ${attempt.sourceHost}`,
        );
      }
      if (isNonMediaType(sample.type)) {
        return await fail(
          "media",
          `proxy returned ${sample.type} instead of video from ${attempt.sourceHost}: ${oneLine(
            sample.head.toString("utf8"),
            160,
          )}`,
        );
      }
      if (sample.bytes < MIN_MEDIA_BYTES) {
        return await fail(
          "media",
          `proxy returned only ${formatBytes(sample.bytes)} of video from ${attempt.sourceHost}`,
        );
      }
      attempt.ok = true;
      attempt.score = 1;
      attempt.stage = "playback";
      attempt.reason = `${formatBytes(sample.bytes)} of video through /proxy (${sample.type || "unknown type"})`;
      attempt.ms = Date.now() - startedAt;
      return attempt;
    }

    // --- Manifest through the local /proxy route (the exact URL libmpv gets).
    const manifestResponse = await fetch(proxyUrlFor(origin, sourceUrl, provider.referer, playlistKey), {
      headers: { Accept: "*/*" },
      signal: AbortSignal.timeout(60_000),
    });
    attempt.proxyStatus = manifestResponse.status;
    const manifestBuffer = await readCapped(manifestResponse);
    attempt.manifestBytes = manifestBuffer.length;
    const manifestText = manifestBuffer.toString("utf8").replace(/^\uFEFF/, "").trim();

    if (!manifestResponse.ok) {
      return await fail(
        "manifest",
        `proxy HTTP ${manifestResponse.status}: ${oneLine(manifestText, 500)}`,
      );
    }
    if (!manifestText.startsWith("#EXTM3U")) {
      return await fail(
        "manifest",
        `proxy returned ${formatBytes(manifestBuffer.length)} that is not an HLS playlist: ${oneLine(manifestText, 300)}`,
      );
    }

    let uri = firstPlaylistUri(manifestText);
    if (!uri) {
      return await fail("manifest", "HLS playlist has no media or variant lines");
    }

    // --- One real segment (or variant playlist, then its first segment).
    let target = new URL(uri, `${origin}/`).href;
    for (let depth = 0; depth < 2; depth++) {
      const segmentResponse = await fetch(target, {
        headers: { Accept: "*/*", Range: "bytes=0-65535" },
        signal: AbortSignal.timeout(60_000),
      });
      attempt.segmentStatus = segmentResponse.status;
      const sample = await readFirstBytes(segmentResponse, 64 * 1024);
      attempt.segmentBytes = sample.bytes;
      attempt.segmentType = sample.type;

      if (!segmentResponse.ok && segmentResponse.status !== 206) {
        return await fail(
          "segment",
          `segment HTTP ${segmentResponse.status} from ${hostOf(new URL(target).searchParams.get("url") ?? target)}`,
        );
      }
      if (isNonMediaType(sample.type)) {
        return await fail(
          "segment",
          `segment returned ${sample.type} instead of media (${formatBytes(sample.bytes)}): ${oneLine(
            sample.head.toString("utf8"),
            160,
          )}`,
        );
      }

      const looksLikePlaylist =
        sample.head.toString("utf8", 0, 16).trimStart().startsWith("#EXTM3U");
      if (looksLikePlaylist && depth === 0) {
        const childText = sample.head.toString("utf8");
        const nextUri = firstPlaylistUri(childText);
        if (!nextUri) return await fail("segment", "variant playlist has no segment lines");
        target = new URL(nextUri, `${origin}/`).href;
        continue;
      }

      if (sample.bytes < MIN_MEDIA_BYTES) {
        return await fail(
          "segment",
          `segment returned only ${formatBytes(sample.bytes)} of media: ${oneLine(
            sample.head.toString("utf8"),
            160,
          )}`,
        );
      }
      break;
    }

    attempt.ok = true;
    attempt.score = 1;
    attempt.stage = "playback";
    attempt.reason = `${formatBytes(attempt.segmentBytes)} of media through /proxy (${attempt.segmentType || "unknown type"})`;
    attempt.ms = Date.now() - startedAt;
    return attempt;
  } catch (error) {
    return await fail("exception", error?.name === "TimeoutError" ? `request timed out after ${timeoutMs / 1000}s` : error.message);
  }
}

// ---------------------------------------------------------------------------
// Report
// ---------------------------------------------------------------------------

function reasonKey(item) {
  if (item.ok) return "";
  if (item.stage === "watch") {
    const status = String(item.reason).match(/HTTP (\d{3})/)?.[1];
    return status ? `watch HTTP ${status}` : "watch route error";
  }
  if (item.stage === "streams") {
    return /embed/i.test(item.reason) ? "embed-only streams" : "no streams returned";
  }
  if (item.stage === "manifest") return "manifest/proxy failed";
  if (item.stage === "segment" || item.stage === "media") return "segment download failed";
  if (item.stage === "exception") return /timed out/i.test(item.reason) ? "request timeout" : "exception";
  return item.stage;
}

function summarise(results, providers) {
  return providers.map((providerId) => {
    const attempts = results.filter((item) => item.provider === providerId);
    const passed = attempts.filter((item) => item.ok);
    const failed = attempts.length - passed.length;
    const score = passed.length - failed;
    const average = (values) =>
      values.length ? Math.round(values.reduce((sum, value) => sum + value, 0) / values.length) : NaN;
    const reasons = new Map();
    for (const item of attempts.filter((entry) => !entry.ok)) {
      const key = reasonKey(item);
      reasons.set(key, (reasons.get(key) ?? 0) + 1);
    }
    return {
      provider: providerId,
      attempts: attempts.length,
      passed: passed.length,
      failed,
      score,
      passRate: attempts.length ? Math.round((passed.length / attempts.length) * 100) : 0,
      avgPassMs: average(passed.map((item) => item.ms)),
      avgFailMs: average(attempts.filter((item) => !item.ok).map((item) => item.ms)),
      topReasons: [...reasons.entries()].sort((a, b) => b[1] - a[1]).slice(0, 3),
    };
  });
}

function reportMarkdown({ results, providers, anime, options, startedAt, finishedAt }) {
  const summaries = summarise(results, providers);
  const totalAttempts = results.length;
  const totalPassed = results.filter((item) => item.ok).length;
  const overallScore = totalPassed - (totalAttempts - totalPassed);
  const lines = [];

  lines.push("# Playback reliability report");
  lines.push("");
  lines.push(`- Generated: ${finishedAt.toISOString()} (${finishedAt.toLocaleString()})`);
  lines.push(`- API origin: \`${options.origin}\``);
  lines.push(`- Episode picker seed: \`${options.seedLabel}\``);
  lines.push(`- Shows: ${anime.length} · Sources: ${providers.length} · Attempts: ${totalAttempts}`);
  lines.push(`- Result: ${totalPassed} passed, ${totalAttempts - totalPassed} failed · score **${overallScore >= 0 ? "+" : ""}${overallScore}**`);
  lines.push(`- Duration: ${formatMs(finishedAt - startedAt)}`);
  lines.push("");
  lines.push("> **+1** = the API resolved a stream, the manifest arrived through `/proxy`, and a real media segment downloaded. **-1** = any of those steps failed; the reason is recorded below.");
  lines.push("");
  lines.push("## Scoreboard");
  lines.push("");
  lines.push("| Source | Score | Passed | Failed | Pass rate | Avg pass | Avg fail | Main failure |");
  lines.push("| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |");
  for (const row of summaries) {
    const main = row.topReasons.length ? `${row.topReasons[0][0]} (${row.topReasons[0][1]})` : "—";
    lines.push(
      `| ${providerLabel(row.provider)} | ${row.score >= 0 ? "+" : ""}${row.score} | ${row.passed} | ${row.failed} | ${row.passRate}% | ${formatMs(row.avgPassMs)} | ${formatMs(row.avgFailMs)} | ${oneLine(main, 90)} |`,
    );
  }
  lines.push("");

  lines.push("## Per-show results");
  for (const show of anime) {
    const rows = results.filter((item) => item.animeId === show.id);
    const sourceLabel = show.metadata ? `AniList ${show.id} · ${show.genre}` : `AniList ${show.id} · ${show.genre} (metadata fallback)`;
    lines.push("");
    lines.push(`### ${show.title} — ${sourceLabel} — episode ${show.episode}/${show.episodes}`);
    lines.push("");
    lines.push("| Source | Result | Time | Streams | Stage / reason |");
    lines.push("| --- | --- | ---: | ---: | --- |");
    for (const item of rows) {
      const result = item.ok ? "PASS (+1)" : "FAIL (-1)";
      const reason = item.ok ? item.reason : `${item.stage}: ${oneLine(item.reason, 260)}`;
      lines.push(
        `| ${item.providerLabel} | ${result} | ${formatMs(item.ms)} | ${item.streamCount} | ${reason.replace(/\|/g, "\\|")} |`,
      );
    }
  }
  lines.push("");

  lines.push("## Failures in detail");
  lines.push("");
  const failures = results.filter((item) => !item.ok);
  if (!failures.length) {
    lines.push("Every source played every show.");
  } else {
    for (const providerId of providers) {
      const providerFailures = failures.filter((item) => item.provider === providerId);
      if (!providerFailures.length) continue;
      lines.push(`### ${providerLabel(providerId)} — ${providerFailures.length} failure(s)`);
      lines.push("");
      for (const item of providerFailures) {
        lines.push(
          `- **${item.animeTitle} — episode ${item.episode}** · ${item.stage} · ${formatMs(item.ms)}`,
        );
        lines.push(`  - Reason: ${oneLine(item.reason, 900)}`);
        if (item.watchHttp) lines.push(`  - \`/watch\` HTTP ${item.watchHttp}`);
        if (item.streamCount) {
          lines.push(
            `  - streams: ${item.streamCount} total, ${item.playableCount} playable` +
              (item.sourceHost ? `, first host \`${item.sourceHost}\`` : ""),
          );
        }
        if (item.proxyStatus) lines.push(`  - proxy HTTP ${item.proxyStatus}`);
        if (item.serverLog.length) {
          lines.push("  - server console:");
          for (const entry of item.serverLog.slice(-12)) {
            lines.push(`    - \`${oneLine(entry.replace(/`/g, "'"), 500)}\``);
          }
        } else {
          lines.push("  - server console: no output was produced for this attempt");
        }
        lines.push(`  - reproduce: \`curl "${item.watchUrl}"\``);
        lines.push("");
      }
    }
  }
  lines.push("");

  lines.push("## Playback evidence");
  lines.push("");
  lines.push("| Source | Show | Episode | Stream | Proxy | Manifest | Segment sample | Time |");
  lines.push("| --- | --- | ---: | --- | ---: | ---: | --- | ---: |");
  for (const item of results.filter((entry) => entry.ok)) {
    lines.push(
      `| ${item.providerLabel} | ${item.animeTitle} | ${item.episode} | ${item.sourceType} | ${item.proxyStatus} | ${formatBytes(item.manifestBytes)} | HTTP ${item.segmentStatus}, ${formatBytes(item.segmentBytes)}, ${oneLine(item.segmentType || "?", 40)} | ${formatMs(item.ms)} |`,
    );
  }
  lines.push("");

  lines.push("## What the test did");
  lines.push("");
  lines.push("1. Asked AniList for the ten shows (title, genres, episode count).");
  lines.push(`2. Picked the episode shown above (seed \`${options.seedLabel}\`).`);
  lines.push("3. Called `/watch/<provider>/<id>/sub/<provider>-<episode>` for each source.");
  lines.push("4. Took the first playable stream and fetched it through `/proxy?url=…&ref=…` — the same URL the Flutter player hands to libmpv.");
  lines.push("5. Required an `#EXTM3U` playlist, followed one variant playlist when present, and downloaded real segment bytes with the provider's referer.");
  lines.push("6. Recorded the exact error, HTTP status, catalog availability and the server console lines for every failure.");
  lines.push("");
  lines.push("Notes:");
  lines.push("");
  lines.push("- Episodes are random per show and identical across sources, so scores are comparable. A source that simply does not list that episode fails with a catalog note.");
  lines.push("- Only sub is tested; the player falls back from dub to sub on its own.");
  lines.push("- A pass proves the data path the player uses end to end, not that a decoder renders every codec.");
  lines.push("");

  return lines.join("\n");
}

function providerLabel(id) {
  return ALL_PROVIDERS[id]?.label ?? LEGACY_PROVIDERS[id]?.label ?? id;
}

function reportJson({ results, providers, anime, options, startedAt, finishedAt, server }) {
  return {
    generatedAt: finishedAt.toISOString(),
    apiOrigin: options.origin,
    seed: options.seedLabel,
    server: {
      startedByTest: Boolean(server.owned),
      reusedExisting: server.alreadyRunning,
      consoleCaptured: Boolean(server.owned),
    },
    durationMs: finishedAt - startedAt,
    shows: anime.map((show) => ({
      anilistId: show.id,
      title: show.title,
      displayTitle: show.displayTitle,
      genre: show.genre,
      episode: show.episode,
      episodes: show.episodes,
      metadataFromAniList: Boolean(show.metadata),
    })),
    providers,
    attempts: results,
  };
}

// ---------------------------------------------------------------------------
// Main
// ---------------------------------------------------------------------------

async function main() {
  const options = parseArguments(process.argv.slice(2));
  if (options.help) {
    console.log(usage());
    return;
  }

  const providerMap = { ...ALL_PROVIDERS, ...LEGACY_PROVIDERS };
  const providerIds =
    options.providers ?? Object.keys(options.all ? ALL_PROVIDERS : APP_PROVIDERS);
  const unknown = providerIds.filter((id) => !Object.hasOwn(providerMap, id));
  if (unknown.length) throw new Error(`Unknown source id(s): ${unknown.join(", ")}`);

  const samples = options.animeIds
    ? SAMPLE_ANIME.filter((item) => options.animeIds.includes(item.id))
    : SAMPLE_ANIME;
  if (!samples.length) throw new Error("No matching AniList ids in the built-in sample list.");

  let rng;
  if (options.seed !== null) {
    options.seedLabel = String(options.seed);
    rng = mulberry32(options.seed);
  } else {
    const seed = randomInt(1, 2 ** 31 - 1);
    options.seedLabel = `${seed} (random)`;
    rng = mulberry32(seed);
  }

  console.log("Playback reliability test");
  console.log(`API: ${options.origin}`);
  console.log("Loading AniList metadata…");
  const anime = await loadAnimeMetadata(samples);
  for (const show of anime) {
    const span = Math.max(1, show.episodes);
    show.episode = options.episode ?? 1 + Math.floor(rng() * span);
    console.log(
      `  ${show.title} — ${show.genre} — episode ${show.episode}/${span}${show.metadata ? "" : " (fallback metadata)"}`,
    );
  }

  console.log("");
  const server = await ensureServer(options.origin);
  activeServer.child = server.owned;
  console.log(
    server.alreadyRunning
      ? "Using the API server that is already running (its console cannot be captured)."
      : "Started node server.js for this test; console output will be captured.",
  );

  const startedAt = new Date();
  const results = [];
  const total = anime.length * providerIds.length;
  let index = 0;
  let passed = 0;

  for (const show of anime) {
    for (const providerId of providerIds) {
      index++;
      const provider = providerMap[providerId];
      process.stdout.write(
        `[${String(index).padStart(String(total).length)}/${total}] ${provider.label} · ${show.title} ep ${show.episode} … `,
      );
      const result = await attempt({
        origin: options.origin,
        anime: show,
        providerId,
        provider,
        timeoutMs: options.timeoutSeconds * 1000,
      });
      results.push(result);
      if (result.ok) {
        passed++;
        console.log(
          `PASS (+1) ${formatMs(result.ms)} · ${result.streamCount} stream(s) · ${formatBytes(result.segmentBytes)} media`,
        );
      } else {
        console.log(`FAIL (-1) ${result.stage} · ${formatMs(result.ms)} · ${oneLine(result.reason, 240)}`);
      }
    }
  }

  const finishedAt = new Date();
  const markdown = reportMarkdown({
    results,
    providers: providerIds,
    anime,
    options,
    startedAt,
    finishedAt,
  });
  const json = reportJson({
    results,
    providers: providerIds,
    anime,
    options,
    startedAt,
    finishedAt,
    server,
  });

  mkdirSync(REPORT_DIR, { recursive: true });
  const stamp = finishedAt.toISOString().replace(/[:.]/g, "-").replace("T", "_").slice(0, 19);
  const base = join(REPORT_DIR, `player-reliability-${stamp}`);
  writeFileSync(`${base}.md`, markdown, "utf8");
  writeFileSync(`${base}.json`, JSON.stringify(json, null, 2), "utf8");

  console.log("");
  console.log("Scoreboard");
  console.log("Source           Score  Pass  Fail  Rate   Avg pass");
  for (const row of summarise(results, providerIds)) {
    console.log(
      `${row.provider.padEnd(16)} ${String(row.score >= 0 ? `+${row.score}` : row.score).padStart(5)}  ${String(row.passed).padStart(4)}  ${String(row.failed).padStart(4)}  ${String(`${row.passRate}%`).padStart(4)}   ${formatMs(row.avgPassMs)}`,
    );
  }
  console.log("");
  console.log(`Attempts: ${results.length} · Passed: ${passed} · Failed: ${results.length - passed}`);
  console.log(`Report: ${base}.md`);
  console.log(`Data:   ${base}.json`);

  stopServer(server.owned);
  process.exitCode = passed === 0 ? 1 : 0;
}

const activeServer = { child: null };
process.on("SIGINT", () => {
  stopServer(activeServer.child);
  process.exit(130);
});
process.on("SIGTERM", () => {
  stopServer(activeServer.child);
  process.exit(143);
});

main().catch((error) => {
  console.error(`Playback test could not complete: ${oneLine(error.message)}`);
  process.exitCode = 1;
});
