/* =========================================================
   ANIME — PLAYER  (player.html?id=ANILIST_ID&ep=N)
   Vanilla JavaScript. Catalogue data from AniList; the video
   itself comes from resolveSource() below — for now every
   episode points at example.mp4 so the features can be tested.
========================================================= */

const ANILIST_ENDPOINT = "https://graphql.anilist.co";

const SETTINGS_KEY = "anime-player-settings-v1";
const PROGRESS_KEY = "anime-player-progress-v1";   // { "id:ep": { t, d, at } }
const CLIPS_KEY    = "anime-player-clips-v1";      // { "id": [ clip ] }
const HISTORY_KEY  = "anime-history-v1";           // { id: { id, ep, t, d, at, title, cover } } — for the History page

const LIST_EDITS_KEY = "anime-list-edits-v1";      // shared with every page
const LIST_MEDIA_KEY = "anime-list-media-v1";
const ANILIST_USERNAME = "VladSaora";
const LIST_STATE_KEY = `anime-list-state-${ANILIST_USERNAME}`;
const WATCHED_AT = 0.85;                           // fraction at which an episode counts as watched

const SPEEDS = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2];
const MAX_CLIP_FRAMES = 240;

const STATUS_LABELS = {
  CURRENT: "Watching", PLANNING: "Planning", COMPLETED: "Completed",
  PAUSED: "Paused", DROPPED: "Dropped", REPEATING: "Rewatching"
};
const ACTIVE_STATUSES = ["CURRENT", "REPEATING"];


/* =========================================================
   PLAYBACK PROVIDER
   Replace this one function when a real source exists.
   It may return intro/outro timestamps, subtitle files and
   several language versions. AniList supplies none of that,
   so markers only appear when the provider gives them.
========================================================= */

function resolveSource(media, ep, version) {
  return {
    src: "example.mp4",                                  // TEST FILE — same for every episode
    versions: [{ id: "sub", label: "Sub" }, { id: "dub", label: "Dub" }],
    subtitles: [],                                        // [{ label, url }] (.vtt or .srt)
    markers: duration => ({                               // TEST markers so the skip UI can be tried
      intro: duration > 20 ? { start: 5, end: Math.min(15, duration - 5) } : null,
      outro: duration > 30 ? { start: duration - 10, end: duration } : null
    })
  };
}


/* =========================================================
   SETTINGS (remembered) — a Settings page can edit this later
========================================================= */

const DEFAULT_KEYS = {
  play: [" ", "k"], back: ["arrowleft"], fwd: ["arrowright"],
  backBig: ["j"], fwdBig: ["l"], volUp: ["arrowup"], volDown: ["arrowdown"],
  mute: ["m"], fullscreen: ["f"], theatre: ["t"], subs: ["c"], shot: ["s"],
  clipper: ["x"], episodes: ["e"], next: ["n"], prev: ["p"], skip: ["i"],
  faster: [">"], slower: ["<"]
};

const DEFAULTS = {
  volume: 1, muted: false, speed: 1, mode: "embedded", version: "sub",
  autoNext: true, skipIntro: "button", skipOutro: "button",
  seekStep: 5, bigStep: 10,
  subOn: true, subSize: 1, subColor: "#ffffff", subBg: 0.55, clipFps: 12,
  keys: DEFAULT_KEYS
};

const $ = (s, r = document) => r.querySelector(s);
const $$ = (s, r = document) => [...r.querySelectorAll(s)];

function readJSON(key, fallback) {
  try { return JSON.parse(localStorage.getItem(key)) ?? fallback; } catch { return fallback; }
}
function writeJSON(key, value) {
  try { localStorage.setItem(key, JSON.stringify(value)); } catch {}
}

const settings = { ...DEFAULTS, ...readJSON(SETTINGS_KEY, {}) };
settings.keys = { ...DEFAULT_KEYS, ...(settings.keys || {}) };
const saveSettings = () => writeJSON(SETTINGS_KEY, settings);


/* =========================================================
   HELPERS
========================================================= */

const params = new URLSearchParams(location.search);
const mediaId = Number(params.get("id"));
let episode = Math.max(1, parseInt(params.get("ep"), 10) || 1);

const stage = $("#stage");
const video = $("#video");

/* Paints the filled part of a range slider */
function setFill(el) {
  el.style.setProperty("--fill", `${((el.value - el.min) / (el.max - el.min)) * 100}%`);
}

const pad = n => String(n).padStart(2, "0");
const esc = s => String(s ?? "").replace(/[&<>"]/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));

function fmt(sec) {
  if (!isFinite(sec) || sec < 0) sec = 0;
  const h = Math.floor(sec / 3600), m = Math.floor((sec % 3600) / 60), s = Math.floor(sec % 60);
  return h ? `${h}:${pad(m)}:${pad(s)}` : `${m}:${pad(s)}`;
}

let toastTimer;
function toast(text) {
  const el = $("#toast");
  el.textContent = text;
  el.classList.add("is-visible");
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => el.classList.remove("is-visible"), 2400);
}

const titleOf = m => m?.title?.english || m?.title?.romaji || m?.title?.native || `Anime #${mediaId}`;

/* Same layers as the Home hero: blurred ambient copy + sharp artwork */
function applyBackdrop(m) {
  const slide = $("#playerSlide");
  const color = /^#[0-9a-f]{6}$/i.test(m?.coverImage?.color || "") ? m.coverImage.color : "#5B7FD6";
  slide.style.setProperty("--tint", color);

  const url = m?.bannerImage || m?.coverImage?.extraLarge || m?.coverImage?.large;
  if (!url) return;

  const probe = new Image();
  probe.onload = () => {
    $("#bgAmbient").src = url;
    $("#bgArt").src = url;
    requestAnimationFrame(() => slide.classList.add("is-active"));
  };
  probe.src = url;
}

function download(blob, name) {
  const a = document.createElement("a");
  a.href = URL.createObjectURL(blob);
  a.download = name;
  document.body.appendChild(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(a.href), 4000);
}

const safeName = s => String(s).replace(/[\\/:*?"<>|]+/g, "").trim();


/* =========================================================
   ANILIST
========================================================= */

const PLAYER_QUERY = `
  query PlayerAnime($id: Int!) {
    Media(id: $id, type: ANIME) {
      id
      title { romaji english native }
      coverImage { large extraLarge color }
      bannerImage genres episodes duration format status seasonYear averageScore
      nextAiringEpisode { episode }
      streamingEpisodes { title }
    }
  }`;

async function fetchMedia() {
  const key = `anime-player-media-${mediaId}`;
  try {
    const c = JSON.parse(sessionStorage.getItem(key));
    if (c && Date.now() - c.at < 10 * 60 * 1000) return c.media;
  } catch {}

  const res = await fetch(ANILIST_ENDPOINT, {
    method: "POST",
    headers: { "Content-Type": "application/json", Accept: "application/json" },
    body: JSON.stringify({ query: PLAYER_QUERY, variables: { id: mediaId } })
  });
  const json = await res.json();
  const media = json?.data?.Media;
  if (!media) throw new Error("not found");
  try { sessionStorage.setItem(key, JSON.stringify({ at: Date.now(), media })); } catch {}
  return media;
}

let media = null;
let totalEpisodes = 0;

function episodeName(n) {
  const list = media?.streamingEpisodes || [];
  const hit = list.find(e => new RegExp(`^Episode\\s+${n}\\b`, "i").test(e.title || ""));
  if (hit) return hit.title.replace(/^Episode\s+\d+\s*[-:–]?\s*/i, "").trim();
  return "";
}


/* =========================================================
   REMEMBERED STATE: resume position, history, AniList list
========================================================= */

const progressStore = readJSON(PROGRESS_KEY, {});
const progressKey = (n = episode) => `${mediaId}:${n}`;

let lastSave = 0;
function saveProgress(force = false) {
  if (!mediaId || !isFinite(video.duration) || !video.duration) return;
  const now = Date.now();
  if (!force && now - lastSave < 3000) return;
  lastSave = now;

  progressStore[progressKey()] = { t: video.currentTime, d: video.duration, at: now };
  writeJSON(PROGRESS_KEY, progressStore);

  const history = readJSON(HISTORY_KEY, {});
  history[mediaId] = {
    id: mediaId, ep: episode, t: video.currentTime, d: video.duration, at: now,
    title: media?.title || null, cover: media?.coverImage || null
  };
  writeJSON(HISTORY_KEY, history);
}

/* Reads AniList's cached list (Home / My List) without any request */
function remoteEntry(id) {
  try {
    const raw = JSON.parse(localStorage.getItem(LIST_STATE_KEY));
    const data = raw?.data ?? raw?.value ?? raw;
    const lists = data?.MediaListCollection?.lists || [];
    const hit = lists.flatMap(l => l.entries || []).find(e => e.mediaId === id);
    return hit ? { status: hit.status, progress: hit.progress || 0, score: hit.score || 0 } : null;
  } catch { return null; }
}

/* Same storage the other pages use, so every page agrees */
function getEntry() {
  const local = readJSON(LIST_EDITS_KEY, {})[mediaId];
  if (local) return local.removed ? null : local;
  return remoteEntry(mediaId);
}

function saveEntry(entry) {
  const edits = readJSON(LIST_EDITS_KEY, {});
  edits[mediaId] = { status: entry.status, progress: entry.progress, score: entry.score, updatedAt: Math.floor(Date.now() / 1000) };
  writeJSON(LIST_EDITS_KEY, edits);

  if (!remoteEntry(mediaId) && media) {
    const store = readJSON(LIST_MEDIA_KEY, {});
    store[mediaId] = {
      id: media.id, title: media.title, bannerImage: media.bannerImage || null, coverImage: media.coverImage,
      genres: media.genres || [], episodes: media.episodes ?? null, format: media.format ?? null,
      seasonYear: media.seasonYear ?? null, averageScore: media.averageScore ?? null
    };
    writeJSON(LIST_MEDIA_KEY, store);
  }
}

function removeEntry() {
  const edits = readJSON(LIST_EDITS_KEY, {});
  if (remoteEntry(mediaId)) edits[mediaId] = { removed: true };
  else {
    delete edits[mediaId];
    const store = readJSON(LIST_MEDIA_KEY, {});
    delete store[mediaId];
    writeJSON(LIST_MEDIA_KEY, store);
  }
  writeJSON(LIST_EDITS_KEY, edits);
}

let markedThisEpisode = false;
function markWatched() {
  if (markedThisEpisode || !media) return;
  markedThisEpisode = true;

  const current = getEntry();
  if ((current?.progress || 0) >= episode) return;

  let status = current?.status || "CURRENT";
  if (["PLANNING", "PAUSED", "DROPPED"].includes(status)) status = "CURRENT";
  if (totalEpisodes && episode >= totalEpisodes && status === "CURRENT") status = "COMPLETED";

  saveEntry({ status, progress: episode, score: current?.score || 0 });
  toast(`EP ${episode} marked watched`);
  syncListUI();
}

/* ---------- List button + strip (mirrors the view page) ---------- */

let lastStripPercent = 0;

function syncListUI() {
  const entry = getEntry();
  const btn = $("#playerListButton");
  btn.dataset.state = entry ? "edit" : "add";
  $("span", btn).textContent = entry ? "Edit list entry" : "Add to list";

  const strip = $("#listStrip");
  if (!entry) { strip.hidden = true; strip.innerHTML = ""; lastStripPercent = 0; }
  else {
    const total = media?.episodes || 0, progress = entry.progress || 0;
    const percent = total ? Math.min(100, (progress / total) * 100) : 0;
    const canStep = ACTIVE_STATUSES.includes(entry.status) && (!total || progress < total);

    strip.innerHTML = `
      <span class="strip-status" data-status="${entry.status}">${STATUS_LABELS[entry.status] || "On your list"}</span>
      <span class="strip-progress">
        <span>EP ${progress}${total ? ` / ${total}` : ""}</span>
        ${total ? `<span class="strip-bar"><span style="width:${lastStripPercent}%"></span></span>` : ""}
      </span>
      ${entry.score > 0 ? `<span class="strip-score"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="m12 2 3 7h7l-5.5 4.5 2 7.5L12 16.5 5.5 21l2-7.5L2 9h7z"/></svg>${entry.score}</span>` : ""}
      ${canStep ? `<button type="button" class="strip-step" data-step aria-label="Mark one more episode watched">+1 EP</button>` : ""}`;
    strip.hidden = false;

    const bar = $(".strip-bar span", strip);
    if (bar) requestAnimationFrame(() => { bar.style.width = `${percent}%`; });
    lastStripPercent = percent;
  }

  renderEpisodes();
}

$("#listStrip").addEventListener("click", e => {
  if (!e.target.closest("[data-step]")) return;
  const entry = getEntry();
  if (!entry) return;
  const total = media?.episodes || 0;
  const progress = Math.min(total || Infinity, (entry.progress || 0) + 1);
  const status = total && progress >= total && entry.status === "CURRENT" ? "COMPLETED" : entry.status;
  saveEntry({ status, progress, score: entry.score || 0 });
  syncListUI();
});

/* ---------- Add / edit list entry modal (same as the other pages) ---------- */

let closeListModal = () => {};

function setupListModal() {
  const overlay = $("#listModalOverlay");
  const statusInput = $("#listStatusInput"), progressInput = $("#listProgressInput"), scoreInput = $("#listScoreInput");
  const removeButton = $("#listModalRemove");
  let returnFocus = null;

  function open() {
    if (!media) return toast("Still loading this anime");
    returnFocus = document.activeElement;
    const entry = getEntry();

    $("#listModalTitle").textContent = titleOf(media);
    $("#listModalEyebrow").textContent = entry ? "EDIT ENTRY" : "ADD TO LIST";
    $("#listModalCover").src = media.bannerImage || media.coverImage?.extraLarge || media.coverImage?.large || "";

    statusInput.value = entry?.status || "PLANNING";
    progressInput.value = entry?.progress ?? 0;
    scoreInput.value = entry?.score || "";
    if (media.episodes) progressInput.max = media.episodes; else progressInput.removeAttribute("max");

    removeButton.hidden = !entry;
    overlay.classList.add("is-open");
    setTimeout(() => statusInput.focus(), 60);
  }

  function close() {
    overlay.classList.remove("is-open");
    if (returnFocus && document.contains(returnFocus)) returnFocus.focus({ preventScroll: true });
  }
  closeListModal = close;

  $("#playerListButton").addEventListener("click", open);
  $("#listModalClose").addEventListener("click", close);
  $("#listModalCancel").addEventListener("click", close);
  overlay.addEventListener("click", e => { if (e.target === overlay) close(); });

  statusInput.addEventListener("change", () => {
    if (statusInput.value === "COMPLETED" && media?.episodes) progressInput.value = media.episodes;
  });

  $("#listModalForm").addEventListener("submit", e => {
    e.preventDefault();
    let progress = parseInt(progressInput.value, 10);
    if (Number.isNaN(progress) || progress < 0) progress = 0;
    if (media?.episodes) progress = Math.min(progress, media.episodes);
    let score = parseInt(scoreInput.value, 10);
    if (Number.isNaN(score) || score < 0) score = 0;

    saveEntry({ status: statusInput.value, progress, score: Math.min(score, 10) });
    close();
    syncListUI();
    toast("List updated");
  });

  removeButton.addEventListener("click", () => {
    removeEntry();
    close();
    syncListUI();
    toast("Removed from your list");
  });
}


/* =========================================================
   MODES — embedded / theatre / fullscreen
========================================================= */

let mode = "embedded";
let prevMode = "embedded";

function syncMode() {
  const theatreLook = mode === "theatre" || (mode === "fullscreen" && prevMode === "theatre");
  document.body.classList.toggle("is-theatre", theatreLook);
  stage.dataset.mode = mode;

  const order = ["embedded", "theatre", "fullscreen"];
  $("#modePill").style.transform = `translateX(${order.indexOf(mode) * 34}px)`;
  $$("#modeSwitch button").forEach(b => b.classList.toggle("is-active", b.dataset.mode === mode));

  $("#episodeDrawer").classList.remove("is-open");
  $("#btnEpisodes").classList.remove("is-active");
  wake();
}

async function setMode(next) {
  if (next === mode) return;

  if (next === "fullscreen") {
    prevMode = mode;
    mode = "fullscreen";
    syncMode();
    try { await stage.requestFullscreen(); }
    catch { mode = prevMode; syncMode(); toast("Fullscreen was blocked by the browser"); }
    return;
  }

  mode = next;
  if (document.fullscreenElement) { try { await document.exitFullscreen(); } catch {} }
  syncMode();
  settings.mode = next;
  saveSettings();
}

document.addEventListener("fullscreenchange", () => {
  if (!document.fullscreenElement && mode === "fullscreen") {
    mode = prevMode;                  // Escape returns to the previous mode
    syncMode();
  }
});


/* =========================================================
   CONTROLS: idle hiding, play, seek, volume, speed
========================================================= */

const PLAY_ICON  = `<svg viewBox="0 0 24 24"><path class="i-play" d="m8 5 12 7-12 7z"/></svg>`;
const PAUSE_ICON = `<svg viewBox="0 0 24 24"><rect x="6" y="5" width="4.2" height="14" rx="1.3" fill="currentColor" stroke="none"/><rect x="13.8" y="5" width="4.2" height="14" rx="1.3" fill="currentColor" stroke="none"/></svg>`;
const VOL_ICON   = `<svg viewBox="0 0 24 24"><path d="M4 9v6h4l5 4V5L8 9z"/><path d="M16.5 8.5a5 5 0 0 1 0 7"/></svg>`;
const MUTE_ICON  = `<svg viewBox="0 0 24 24"><path d="M4 9v6h4l5 4V5L8 9z"/><path d="m17 9 5 6m0-6-5 6"/></svg>`;

/* Controls fade after ~2.5s without pointer movement over the player.
   Pointer activity elsewhere on the page never wakes them. */
const IDLE_MS = 2500;
let idleTimer;

function scheduleIdle(ms = IDLE_MS) {
  clearTimeout(idleTimer);
  idleTimer = setTimeout(() => {
    if (video.paused) return;
    const busy = !$("#settingsMenu").hidden || !$("#clipper").hidden ||
      $("#episodeDrawer").classList.contains("is-open") || $("#controls").matches(":hover");
    if (busy) return scheduleIdle();
    stage.classList.add("stage-idle");
  }, ms);
}

function wake() {
  stage.classList.remove("stage-idle");
  scheduleIdle();
}

stage.addEventListener("pointermove", wake);
stage.addEventListener("pointerdown", wake);
stage.addEventListener("pointerleave", () => { if (!video.paused) scheduleIdle(500); });

function pulse(icon) {
  const p = $("#stagePulse");
  p.innerHTML = icon;
  p.classList.remove("go");
  void p.offsetWidth;
  p.classList.add("go");
}

function togglePlay() {
  if (video.paused) { video.play().catch(() => {}); pulse(PLAY_ICON); }
  else { video.pause(); pulse(PAUSE_ICON); }
}

function seekBy(sec) {
  if (!video.duration) return;
  video.currentTime = Math.min(video.duration, Math.max(0, video.currentTime + sec));
  toast(`${sec > 0 ? "+" : "−"}${Math.abs(sec)}s`);
  paint();
}

/* Speed (0.5×–2×) + quick 2× (toggle button, or hold click on the video) */
let quick2x = false;
let holding = false;

function applyRate() {
  const rate = holding || quick2x ? 2 : settings.speed;
  video.playbackRate = rate;
  $("#btnSpeed").textContent = `${rate}×`;
  $("#btnQuick").classList.toggle("is-active", quick2x);
  $("#speedBadge").hidden = !(holding || quick2x);
}

function setSpeed(v) {
  settings.speed = Math.min(2, Math.max(0.5, v));
  saveSettings();
  applyRate();
}

/* Volume */
function applyVolume() {
  video.volume = settings.volume;
  video.muted = settings.muted;
  $("#volume").value = settings.muted ? 0 : settings.volume;
  setFill($("#volume"));
  $("#btnMute").innerHTML = settings.muted || settings.volume === 0 ? MUTE_ICON : VOL_ICON;
}

/* Painting (rAF while playing) */
let lastLabel = "";
function paint() {
  const d = video.duration || 0, t = video.currentTime || 0;
  const p = d ? t / d : 0;
  $("#seekFill").style.width = `${p * 100}%`;
  $("#seekThumb").style.left = `${p * 100}%`;

  const label = `${fmt(t)} / ${fmt(d)}`;
  if (label !== lastLabel) { $("#timeLabel").textContent = label; lastLabel = label; }

  checkSkip(t);

  if (clipPlayEnd != null && t >= clipPlayEnd) { video.pause(); clipPlayEnd = null; }
}

let raf = 0;
function loop() { paint(); raf = video.paused ? 0 : requestAnimationFrame(loop); }

function paintBuffer() {
  const d = video.duration;
  if (!d || !video.buffered.length) return;
  let end = 0;
  for (let i = 0; i < video.buffered.length; i++) {
    if (video.buffered.start(i) <= video.currentTime) end = video.buffered.end(i);
  }
  $("#seekBuffer").style.width = `${(end / d) * 100}%`;
}

/* Seek bar interaction */
const seek = $("#seek");
const frac = e => {
  const r = seek.getBoundingClientRect();
  return Math.min(1, Math.max(0, (e.clientX - r.left) / r.width));
};

seek.addEventListener("pointerdown", e => {
  if (!video.duration) return;
  seek.setPointerCapture(e.pointerId);
  seek.classList.add("is-drag");
  video.currentTime = frac(e) * video.duration;
  paint();
});
seek.addEventListener("pointermove", e => {
  const f = frac(e);
  const tip = $("#seekTip");
  tip.style.left = `${f * 100}%`;
  tip.textContent = fmt(f * (video.duration || 0));
  if (seek.classList.contains("is-drag")) { video.currentTime = f * video.duration; paint(); }
});
seek.addEventListener("pointerup", () => seek.classList.remove("is-drag"));


/* =========================================================
   SKIP INTRO / OUTRO  (chapter markers)
========================================================= */

let markers = { intro: null, outro: null };
let autoDone = { intro: false, outro: false };

function setMarkers(m) {
  markers = { intro: m?.intro || null, outro: m?.outro || null };
  autoDone = { intro: false, outro: false };
  const d = video.duration || 1;
  [["intro", "#markIntro"], ["outro", "#markOutro"]].forEach(([k, sel]) => {
    const el = $(sel), r = markers[k];
    el.style.left = r ? `${(r.start / d) * 100}%` : "0";
    el.style.width = r ? `${((r.end - r.start) / d) * 100}%` : "0";
  });
}

function activeMarker(t) {
  for (const k of ["intro", "outro"]) {
    const r = markers[k];
    if (r && t >= r.start && t < r.end - 0.4) return k;
  }
  return null;
}

function skipTo(kind) {
  const r = markers[kind];
  if (!r) return;
  video.currentTime = Math.min(r.end, video.duration - 0.05);
  toast(kind === "intro" ? "Skipped intro" : "Skipped outro");
}

function checkSkip(t) {
  const kind = activeMarker(t);
  const btn = $("#skipButton");

  if (!kind || settings[kind === "intro" ? "skipIntro" : "skipOutro"] === "off" || !$("#nextCard").hidden) {
    btn.hidden = true;
    return;
  }

  const mode = settings[kind === "intro" ? "skipIntro" : "skipOutro"];

  if (mode === "auto") {
    btn.hidden = true;
    if (!autoDone[kind]) { autoDone[kind] = true; skipTo(kind); }
    return;
  }

  $("#skipLabel").textContent = kind === "intro" ? "Skip intro" : "Skip outro";
  btn.dataset.kind = kind;
  btn.hidden = false;
}

$("#skipButton").addEventListener("click", () => skipTo($("#skipButton").dataset.kind));


/* =========================================================
   SOURCE LOADING + EPISODES
========================================================= */

let source = null;
let resumeAt = 0;
let wasPlaying = true;

function loadSource({ keepTime = false } = {}) {
  source = resolveSource(media, episode, settings.version);
  if (keepTime) { resumeAt = video.currentTime; wasPlaying = !video.paused; }
  else {
    const saved = progressStore[progressKey()];
    resumeAt = saved && saved.t > 5 && saved.t < saved.d - 10 ? saved.t : 0;
    wasPlaying = true;
  }
  markedThisEpisode = false;
  video.src = source.src;
  video.load();
}

video.addEventListener("loadedmetadata", () => {
  setMarkers(source.markers?.(video.duration));
  if (resumeAt) {
    video.currentTime = resumeAt;
    toast(`Resumed at ${fmt(resumeAt)}`);
    resumeAt = 0;
  }
  collectNativeSubs();
  paint();
  applyRate();
  if (wasPlaying) video.play().catch(() => {});
  renderClips();
});

video.addEventListener("play", () => {
  $("#btnPlay").innerHTML = PAUSE_ICON;
  $("#btnPlay").classList.add("is-playing");
  cancelNext();
  if (!raf) raf = requestAnimationFrame(loop);
  wake();
});
video.addEventListener("pause", () => {
  $("#btnPlay").innerHTML = PLAY_ICON;
  $("#btnPlay").classList.remove("is-playing");
  saveProgress(true);
  wake();
});
video.addEventListener("timeupdate", () => {
  if (video.paused) paint();
  saveProgress();
  if (video.duration && video.currentTime / video.duration >= WATCHED_AT) markWatched();
});
video.addEventListener("progress", paintBuffer);
video.addEventListener("seeking", paint);
video.addEventListener("waiting", () => $("#stageBuffering").hidden = false);
["playing", "canplay", "seeked"].forEach(e => video.addEventListener(e, () => $("#stageBuffering").hidden = true));
video.addEventListener("error", () => {
  $("#stageBuffering").hidden = true;
  toast(`Couldn't load ${source?.src || "the video"} — keep it in the same folder as player.html`);
});
video.addEventListener("ended", () => {
  markWatched();
  saveProgress(true);
  if (settings.autoNext && episode < totalEpisodes) startNext();
});

function gotoEpisode(n, { auto = false } = {}) {
  if (n < 1 || (totalEpisodes && n > totalEpisodes) || n === episode && !auto) return;
  saveProgress(true);
  episode = n;
  cancelNext();
  history.replaceState(null, "", `player.html?id=${mediaId}&ep=${episode}`);
  updateTitles();
  renderEpisodes();
  renderClips();
  loadSource();
}

function updateTitles() {
  const name = episodeName(episode);
  $("#stageTitleText").textContent = titleOf(media);
  $("#stageTitleEp").textContent = `EP ${episode}${name ? " · " + name : ""}`;
  $("#infoNative").textContent = media?.title?.native || "";
  $("#infoTitle").textContent = titleOf(media);
  document.title = `${titleOf(media)} · EP ${episode} — Anime`;

  const bits = [`EP ${episode}${totalEpisodes ? ` / ${totalEpisodes}` : ""}`];
  if (name) bits.push(name);
  if (media?.format) bits.push(media.format.replaceAll("_", " "));
  if (media?.seasonYear) bits.push(media.seasonYear);
  $("#infoMeta").innerHTML = bits.map(b => `<span>${esc(b)}</span>`).join(`<span class="metadata-separator"></span>`);

  $("#btnPrev").disabled = episode <= 1;
  $("#btnNext").disabled = !!totalEpisodes && episode >= totalEpisodes;
}

function renderEpisodes() {
  const listProgress = (() => {
    const e = readJSON(LIST_EDITS_KEY, {})[mediaId];
    return (e && !e.removed ? e : remoteEntry(mediaId))?.progress || 0;
  })();

  const html = Array.from({ length: totalEpisodes }, (_, i) => {
    const n = i + 1, saved = progressStore[progressKey(n)];
    const p = saved?.d ? Math.min(1, saved.t / saved.d) : 0;
    const watched = n <= listProgress || p >= WATCHED_AT;
    const name = episodeName(n);
    const sub = saved && !watched && p > 0.02 ? `${fmt(saved.t)} watched` : (media?.duration ? `${media.duration} min` : "");
    return `<button type="button" class="episode-item${n === episode ? " is-current" : ""}" data-ep="${n}">
      <span class="ep-num">${n}</span>
      <span class="ep-text">${esc(name || `Episode ${n}`)}<small>${esc(sub)}</small></span>
      ${watched ? `<span class="ep-check">✓</span>` : ""}
      ${p > 0.02 && !watched ? `<i class="ep-bar" style="--p:${p}"></i>` : ""}
    </button>`;
  }).join("");

  ["#episodeList", "#episodeDrawerList"].forEach(sel => $(sel).innerHTML = html);
  $("#episodeCount").textContent = totalEpisodes ? `${totalEpisodes} total` : "";

  requestAnimationFrame(() => $$(".episode-item.is-current").forEach(el => el.scrollIntoView({ block: "center" })));
}

["#episodeList", "#episodeDrawerList"].forEach(sel =>
  $(sel).addEventListener("click", e => {
    const item = e.target.closest("[data-ep]");
    if (item) gotoEpisode(Number(item.dataset.ep));
  })
);

/* Next episode: manual + countdown */
let nextTimer = null;

function startNext() {
  const n = episode + 1;
  const bar = $("#nextBar");
  $("#nextCardTitle").textContent = `Episode ${n}${episodeName(n) ? " · " + episodeName(n) : ""}`;
  $("#nextCard").hidden = false;
  $("#skipButton").hidden = true;

  bar.style.transition = "none";
  bar.style.width = "0";
  void bar.offsetWidth;
  bar.style.transition = "width 6s linear";
  bar.style.width = "100%";

  clearTimeout(nextTimer);
  nextTimer = setTimeout(() => gotoEpisode(n), 6000);
}

function cancelNext() {
  clearTimeout(nextTimer);
  $("#nextCard").hidden = true;
}

$("#nextCancel").addEventListener("click", cancelNext);
$("#nextNow").addEventListener("click", () => { cancelNext(); gotoEpisode(episode + 1); });


/* =========================================================
   SUBTITLES (parsed into text tracks, drawn in our own layer)
========================================================= */

let subTracks = [];
let activeSub = -1;

function toSeconds(str) {
  const p = str.trim().replace(",", ".").split(":").map(Number);
  return p.length === 3 ? p[0] * 3600 + p[1] * 60 + p[2] : p[0] * 60 + p[1];
}

function parseSubs(text) {
  return text.replace(/\r/g, "").split(/\n\n+/).map(block => {
    const lines = block.split("\n");
    const i = lines.findIndex(l => l.includes("-->"));
    if (i < 0) return null;
    const [a, b] = lines[i].split("-->");
    return { s: toSeconds(a), e: toSeconds(b.trim().split(/\s/)[0]), text: lines.slice(i + 1).join("\n") };
  }).filter(c => c && isFinite(c.s) && isFinite(c.e));
}

function addSubTrack(label, cues) {
  const track = video.addTextTrack("subtitles", label, "");
  track.mode = "disabled";
  cues.forEach(c => track.addCue(new VTTCue(c.s, c.e, c.text)));
  subTracks.push(track);
  if (activeSub < 0 && settings.subOn) selectSub(subTracks.length - 1);
}

function collectNativeSubs() {
  [...video.textTracks].forEach(t => {
    if (subTracks.includes(t) || !["subtitles", "captions"].includes(t.kind)) return;
    t.mode = "disabled";
    subTracks.push(t);
  });
  if (activeSub < 0 && settings.subOn && subTracks.length) selectSub(0);
}

function drawCues() {
  const layer = $("#subtitleLayer");
  const track = subTracks[activeSub];
  const cues = track && track.activeCues ? [...track.activeCues] : [];
  layer.innerHTML = cues.map(c => `<span>${esc(c.text.replace(/<[^>]+>/g, ""))}</span>`).join("");
}

function selectSub(i) {
  subTracks.forEach(t => { t.mode = "disabled"; t.oncuechange = null; });
  activeSub = i;
  settings.subOn = i >= 0;
  saveSettings();

  if (i >= 0) {
    subTracks[i].mode = "hidden";
    subTracks[i].oncuechange = drawCues;
  }
  $("#btnSubs").classList.toggle("is-active", i >= 0);
  drawCues();
}

function applySubStyle() {
  const l = $("#subtitleLayer");
  l.style.setProperty("--sub-size", settings.subSize);
  l.style.setProperty("--sub-color", settings.subColor);
  l.style.setProperty("--sub-bg", settings.subBg);
}

async function loadProviderSubs() {
  for (const s of source?.subtitles || []) {
    try { addSubTrack(s.label, parseSubs(await (await fetch(s.url)).text())); } catch {}
  }
}

$("#subFile").addEventListener("change", async e => {
  const file = e.target.files[0];
  if (!file) return;
  const cues = parseSubs(await file.text());
  if (!cues.length) return toast("Couldn't read any subtitles from that file");
  addSubTrack(file.name.replace(/\.[^.]+$/, ""), cues);
  selectSub(subTracks.length - 1);
  toast(`Loaded ${file.name}`);
  e.target.value = "";
  renderMenu();
});


/* =========================================================
   MENUS: speed / subtitles / settings (one glass popover)
========================================================= */

let menuKind = null;
const menu = $("#settingsMenu");

const SWATCHES = ["#ffffff", "#ffe27a", "#7fe3ff", "#ff9ec7", "#9dffb0"];

function seg(key, label, options, type = "str") {
  return `<div class="menu-row"><span>${label}</span>
    <div class="seg" data-set="${key}" data-type="${type}">
      ${options.map(([v, l]) => `<button type="button" data-v="${v}"${String(settings[key]) === String(v) ? ' class="is-on"' : ""}>${l}</button>`).join("")}
    </div></div>`;
}

function range(key, label, min, max, step) {
  return `<div class="menu-row"><span>${label}</span>
    <input class="rng" type="range" data-set="${key}" min="${min}" max="${max}" step="${step}" value="${settings[key]}"></div>`;
}

function menuHTML() {
  if (menuKind === "speed") {
    return `<div class="menu-title">PLAYBACK SPEED</div>` + SPEEDS.map(s =>
      `<button type="button" class="menu-item${settings.speed === s ? " is-selected" : ""}" data-act="speed" data-v="${s}">${s === 1 ? "Normal" : s + "×"}</button>`
    ).join("");
  }

  if (menuKind === "subs") {
    return `<div class="menu-title">SUBTITLES</div>
      <button type="button" class="menu-item${activeSub < 0 ? " is-selected" : ""}" data-act="sub" data-v="-1">Off</button>
      ${subTracks.map((t, i) => `<button type="button" class="menu-item${activeSub === i ? " is-selected" : ""}" data-act="sub" data-v="${i}">${esc(t.label || "Track " + (i + 1))}</button>`).join("")}
      <button type="button" class="menu-item" data-act="loadsub">Load file… <em>.srt / .vtt</em></button>
      <div class="menu-sep"></div>
      <div class="menu-title">APPEARANCE</div>
      ${range("subSize", "Size", 0.6, 1.8, 0.05)}
      ${range("subBg", "Background", 0, 1, 0.05)}
      <div class="menu-row"><span>Colour</span>
        <div class="swatches">${SWATCHES.map(c => `<button type="button" class="swatch${settings.subColor === c ? " is-on" : ""}" data-color="${c}" style="--c:${c}" aria-label="Colour ${c}"></button>`).join("")}</div>
      </div>`;
  }

  const audio = video.audioTracks && video.audioTracks.length > 1 ? [...video.audioTracks] : [];
  return `<div class="menu-title">LANGUAGE</div>
    ${seg("version", "Dub / sub", (source?.versions || []).map(v => [v.id, v.label]))}
    ${audio.length
      ? audio.map((a, i) => `<button type="button" class="menu-item${a.enabled ? " is-selected" : ""}" data-act="audio" data-v="${i}">${esc(a.label || a.language || "Audio " + (i + 1))}</button>`).join("")
      : `<div class="menu-item">Audio track <em>Default</em></div>`}
    <div class="menu-sep"></div>
    <div class="menu-title">SKIPPING</div>
    ${seg("skipIntro", "Intro", [["button", "Button"], ["auto", "Auto"], ["off", "Off"]])}
    ${seg("skipOutro", "Outro", [["button", "Button"], ["auto", "Auto"], ["off", "Off"]])}
    ${seg("seekStep", "Arrow keys", [5, 10, 15, 30].map(v => [v, v + "s"]), "num")}
    ${seg("bigStep", "J / L keys", [10, 20, 30, 85].map(v => [v, v + "s"]), "num")}
    <div class="menu-sep"></div>
    <div class="menu-title">PLAYBACK</div>
    ${seg("autoNext", "Auto next episode", [["true", "On"], ["false", "Off"]], "bool")}`;
}

function renderMenu() {
  if (!menuKind) return;
  menu.innerHTML = menuHTML();
  $$("input.rng", menu).forEach(setFill);
}

function openMenu(kind) {
  if (menuKind === kind) return closeMenu();
  menuKind = kind;
  renderMenu();
  menu.hidden = false;
  $("#episodeDrawer").classList.remove("is-open");
  $("#btnEpisodes").classList.remove("is-active");
}

function closeMenu() { menuKind = null; menu.hidden = true; }

/* Segmented option (used by the settings menu and the clipper) */
function pickSeg(btn) {
  const wrap = btn.parentElement, key = wrap.dataset.set;
  let v = btn.dataset.v;
  if (wrap.dataset.type === "num") v = Number(v);
  if (wrap.dataset.type === "bool") v = v === "true";

  settings[key] = v;
  saveSettings();
  $$("button", wrap).forEach(b => b.classList.toggle("is-on", b === btn));

  if (key === "version") loadSource({ keepTime: true });
}

$("#clipFps").addEventListener("click", e => { const b = e.target.closest("button"); if (b) pickSeg(b); });

menu.addEventListener("click", e => {
  const segBtn = e.target.closest(".seg button");
  if (segBtn) return pickSeg(segBtn);

  const sw = e.target.closest(".swatch");
  if (sw) {
    settings.subColor = sw.dataset.color;
    saveSettings();
    applySubStyle();
    $$(".swatch", menu).forEach(b => b.classList.toggle("is-on", b === sw));
    return;
  }

  const b = e.target.closest("[data-act]");
  if (!b) return;
  const act = b.dataset.act, v = Number(b.dataset.v);

  if (act === "speed") { setSpeed(v); closeMenu(); }
  if (act === "sub") { selectSub(v); renderMenu(); }
  if (act === "loadsub") $("#subFile").click();
  if (act === "audio") { [...video.audioTracks].forEach((a, i) => a.enabled = i === v); renderMenu(); }
});

menu.addEventListener("input", e => {
  const el = e.target;
  if (el.type !== "range") return;
  settings[el.dataset.set] = Number(el.value);
  saveSettings();
  setFill(el);
  applySubStyle();
});

document.addEventListener("pointerdown", e => {
  if (menuKind && !e.target.closest("#settingsMenu, #btnSpeed, #btnSubs, #btnSettings")) closeMenu();
});


/* =========================================================
   SCREENSHOT  (PNG, native video resolution)
========================================================= */

const canvas = document.createElement("canvas");

function frameToBlob() {
  canvas.width = video.videoWidth;
  canvas.height = video.videoHeight;
  canvas.getContext("2d").drawImage(video, 0, 0);
  return new Promise((res, rej) => {
    try { canvas.toBlob(b => b ? res(b) : rej(new Error("empty")), "image/png"); }
    catch (err) { rej(err); }
  });
}

async function screenshot() {
  if (!video.videoWidth) return toast("Nothing to capture yet");

  try {
    const blob = await frameToBlob();
    const f = $("#stageFlash");
    f.classList.remove("go"); void f.offsetWidth; f.classList.add("go");
    download(blob, `${safeName(titleOf(media))} - EP${pad(episode)} - ${fmt(video.currentTime).replaceAll(":", "-")}.png`);
    toast("Screenshot saved · PNG");
  } catch {
    toast("Browser blocked the capture — open the site through a local server instead of file://");
  }
}


/* =========================================================
   CLIPPER  (lossless: a .zip of PNG frames)
========================================================= */

let clipIn = null, clipOut = null, clipPlayEnd = null, exporting = false;

const clipStore = readJSON(CLIPS_KEY, {});
const clipsHere = () => (clipStore[mediaId] || []).filter(c => c.ep === episode);

function paintClipRange() {
  const d = video.duration || 1;
  const el = $("#seekClip");
  const ok = clipIn != null && clipOut != null && clipOut > clipIn;
  el.style.left = clipIn != null ? `${(clipIn / d) * 100}%` : "0";
  el.style.width = ok ? `${((clipOut - clipIn) / d) * 100}%` : "0";
  $("#clipTimes").textContent = `${clipIn != null ? fmt(clipIn) : "—"} → ${clipOut != null ? fmt(clipOut) : "—"}`;
}

function toggleClipper(force) {
  const open = force ?? $("#clipper").hidden;
  $("#clipper").hidden = !open;
  $("#btnClip").classList.toggle("is-active", open);
  if (open) { closeMenu(); renderClips(); }
}

$("#btnClip").addEventListener("click", () => toggleClipper());
$("#clipperClose").addEventListener("click", () => toggleClipper(false));

$("#clipIn").addEventListener("click", () => {
  clipIn = video.currentTime;
  if (clipOut != null && clipOut <= clipIn) clipOut = null;
  paintClipRange();
});
$("#clipOut").addEventListener("click", () => {
  if (clipIn != null && video.currentTime <= clipIn) return toast("Out point must come after the in point");
  clipOut = video.currentTime;
  paintClipRange();
});

$("#clipSave").addEventListener("click", () => {
  if (clipIn == null || clipOut == null || clipOut <= clipIn) return toast("Set an in and out point first");
  const list = clipStore[mediaId] || (clipStore[mediaId] = []);
  list.push({ id: Date.now().toString(36), ep: episode, start: clipIn, end: clipOut });
  writeJSON(CLIPS_KEY, clipStore);
  clipIn = clipOut = null;
  paintClipRange();
  renderClips();
  toast("Clip saved");
});

function renderClips() {
  $("#clipList").innerHTML = clipsHere().map(c => `
    <div class="clip-item" data-id="${c.id}">
      <span>${fmt(c.start)} → ${fmt(c.end)}<small>${(c.end - c.start).toFixed(1)}s · EP ${c.ep}</small></span>
      <button type="button" data-clip="play">Play</button>
      <button type="button" data-clip="export">Export</button>
      <button type="button" class="del" data-clip="del">✕</button>
    </div>`).join("");
}

$("#clipList").addEventListener("click", e => {
  const b = e.target.closest("[data-clip]");
  const clip = clipsHere().find(c => c.id === b?.closest("[data-id]")?.dataset.id);
  if (!clip) return;

  if (b.dataset.clip === "play") { video.currentTime = clip.start; clipPlayEnd = clip.end; video.play(); }
  if (b.dataset.clip === "del") {
    clipStore[mediaId] = clipStore[mediaId].filter(c => c.id !== clip.id);
    writeJSON(CLIPS_KEY, clipStore);
    renderClips();
  }
  if (b.dataset.clip === "export") exportClip(clip, b);
});

function waitSeek() {
  return new Promise(res => {
    const done = () => { video.removeEventListener("seeked", done); res(); };
    video.addEventListener("seeked", done);
    setTimeout(done, 4000);
  });
}

async function exportClip(clip, button) {
  if (exporting) return;
  if (!video.videoWidth) return toast("Nothing to export yet");

  const fps = settings.clipFps;
  const frames = Math.min(MAX_CLIP_FRAMES, Math.floor((clip.end - clip.start) * fps));
  if (frames < 1) return toast("That clip is too short");

  exporting = true;
  clipPlayEnd = null;
  const resume = video.currentTime, wasPaused = video.paused;
  video.pause();

  const base = `${safeName(titleOf(media))} - EP${pad(clip.ep)} - ${fmt(clip.start).replaceAll(":", "-")}`;
  const files = [];
  const label = button.textContent;

  try {
    for (let i = 0; i < frames; i++) {
      video.currentTime = clip.start + i / fps;
      await waitSeek();
      const blob = await frameToBlob();
      files.push({ name: `${base}/frame_${String(i + 1).padStart(4, "0")}.png`, data: new Uint8Array(await blob.arrayBuffer()) });
      button.textContent = `${Math.round(((i + 1) / frames) * 100)}%`;
    }
    download(makeZip(files), `${base}.zip`);
    toast(`Exported ${frames} PNG frames${(clip.end - clip.start) * fps > frames ? " (capped)" : ""}`);
  } catch {
    toast("Browser blocked the capture — open the site through a local server instead of file://");
  }

  button.textContent = label;
  video.currentTime = resume;
  if (!wasPaused) video.play().catch(() => {});
  exporting = false;
}

/* Minimal zip writer (stored, no compression — PNGs are already compressed) */
const CRC_TABLE = (() => {
  const t = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1;
    t[n] = c >>> 0;
  }
  return t;
})();

function crc32(bytes) {
  let c = 0xFFFFFFFF;
  for (let i = 0; i < bytes.length; i++) c = CRC_TABLE[(c ^ bytes[i]) & 255] ^ (c >>> 8);
  return (c ^ 0xFFFFFFFF) >>> 0;
}

function makeZip(files) {
  const enc = new TextEncoder();
  const parts = [], central = [];
  let offset = 0;

  files.forEach(f => {
    const name = enc.encode(f.name), crc = crc32(f.data), size = f.data.length;

    const lh = new DataView(new ArrayBuffer(30));
    lh.setUint32(0, 0x04034b50, true); lh.setUint16(4, 20, true); lh.setUint16(6, 0x0800, true);
    lh.setUint16(10, 0, true); lh.setUint16(12, 0x5821, true);
    lh.setUint32(14, crc, true); lh.setUint32(18, size, true); lh.setUint32(22, size, true);
    lh.setUint16(26, name.length, true);
    parts.push(new Uint8Array(lh.buffer), name, f.data);

    const ch = new DataView(new ArrayBuffer(46));
    ch.setUint32(0, 0x02014b50, true); ch.setUint16(4, 20, true); ch.setUint16(6, 20, true); ch.setUint16(8, 0x0800, true);
    ch.setUint16(14, 0x5821, true);
    ch.setUint32(16, crc, true); ch.setUint32(20, size, true); ch.setUint32(24, size, true);
    ch.setUint16(28, name.length, true); ch.setUint32(42, offset, true);
    central.push(new Uint8Array(ch.buffer), name);

    offset += 30 + name.length + size;
  });

  const cdSize = central.reduce((n, p) => n + p.length, 0);
  const end = new DataView(new ArrayBuffer(22));
  end.setUint32(0, 0x06054b50, true);
  end.setUint16(8, files.length, true); end.setUint16(10, files.length, true);
  end.setUint32(12, cdSize, true); end.setUint32(16, offset, true);

  return new Blob([...parts, ...central, new Uint8Array(end.buffer)], { type: "application/zip" });
}


/* =========================================================
   WIRING: buttons, video gestures, keyboard
========================================================= */

$("#btnPlay").addEventListener("click", togglePlay);
$("#btnPrev").addEventListener("click", () => gotoEpisode(episode - 1));
$("#btnNext").addEventListener("click", () => gotoEpisode(episode + 1));
$("#btnBack").addEventListener("click", () => seekBy(-settings.seekStep));
$("#btnFwd").addEventListener("click", () => seekBy(settings.seekStep));
$("#btnMute").addEventListener("click", () => { settings.muted = !settings.muted; saveSettings(); applyVolume(); });
$("#btnQuick").addEventListener("click", () => { quick2x = !quick2x; applyRate(); });
$("#btnSpeed").addEventListener("click", () => openMenu("speed"));
$("#btnSubs").addEventListener("click", () => openMenu("subs"));
$("#btnSettings").addEventListener("click", () => openMenu("settings"));
$("#btnShot").addEventListener("click", screenshot);

$("#volume").addEventListener("input", e => {
  settings.volume = Number(e.target.value);
  settings.muted = settings.volume === 0;
  saveSettings();
  applyVolume();
});

function toggleDrawer(force) {
  const d = $("#episodeDrawer");
  const open = force ?? !d.classList.contains("is-open");
  d.classList.toggle("is-open", open);
  $("#btnEpisodes").classList.toggle("is-active", open);
  if (open) { closeMenu(); requestAnimationFrame(() => $$(".episode-item.is-current", d).forEach(el => el.scrollIntoView({ block: "center" }))); }
}
$("#btnEpisodes").addEventListener("click", () => toggleDrawer());
$("#drawerClose").addEventListener("click", () => toggleDrawer(false));

$$("#modeSwitch button").forEach(b => b.addEventListener("click", () => setMode(b.dataset.mode)));

/* Click = play/pause, double-click = fullscreen, hold = 2× */
let clickTimer = null, holdTimer = null, suppressClick = false;

video.addEventListener("pointerdown", e => {
  if (e.button !== 0) return;
  holdTimer = setTimeout(() => { holding = true; suppressClick = true; applyRate(); }, 380);
});
["pointerup", "pointerleave", "pointercancel"].forEach(ev => video.addEventListener(ev, () => {
  clearTimeout(holdTimer);
  if (holding) { holding = false; applyRate(); }
}));

video.addEventListener("click", () => {
  if (suppressClick) { suppressClick = false; return; }
  closeMenu();
  if (clickTimer) {
    clearTimeout(clickTimer); clickTimer = null;
    setMode(mode === "fullscreen" ? prevMode : "fullscreen");
    return;
  }
  clickTimer = setTimeout(() => { clickTimer = null; togglePlay(); }, 230);
});

/* Keyboard (bindings live in settings.keys) */
const actions = {
  play: togglePlay,
  back: () => seekBy(-settings.seekStep),
  fwd: () => seekBy(settings.seekStep),
  backBig: () => seekBy(-settings.bigStep),
  fwdBig: () => seekBy(settings.bigStep),
  volUp: () => { settings.volume = Math.min(1, settings.volume + 0.05); settings.muted = false; saveSettings(); applyVolume(); toast(`Volume ${Math.round(settings.volume * 100)}%`); },
  volDown: () => { settings.volume = Math.max(0, settings.volume - 0.05); saveSettings(); applyVolume(); toast(`Volume ${Math.round(settings.volume * 100)}%`); },
  mute: () => $("#btnMute").click(),
  fullscreen: () => setMode(mode === "fullscreen" ? prevMode : "fullscreen"),
  theatre: () => setMode(mode === "theatre" ? "embedded" : "theatre"),
  subs: () => {
    if (!subTracks.length) return toast("No subtitles loaded — open the CC menu to load a file");
    selectSub(activeSub >= 0 ? -1 : 0);
  },
  shot: screenshot,
  clipper: () => toggleClipper(),
  episodes: () => (mode === "embedded" ? $("#episodeList").scrollIntoView({ behavior: "smooth", block: "center" }) : toggleDrawer()),
  next: () => gotoEpisode(episode + 1),
  prev: () => gotoEpisode(episode - 1),
  skip: () => { const k = activeMarker(video.currentTime); if (k) skipTo(k); },
  faster: () => setSpeed(SPEEDS[Math.min(SPEEDS.length - 1, SPEEDS.indexOf(settings.speed) + 1)] ?? 1),
  slower: () => setSpeed(SPEEDS[Math.max(0, SPEEDS.indexOf(settings.speed) - 1)] ?? 1)
};

function matchAction(key) {
  return Object.keys(actions).find(a => (settings.keys[a] || []).includes(key));
}

document.addEventListener("keydown", e => {
  if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "k") {
    e.preventDefault();
    location.href = "search.html";
    return;
  }
  if (e.ctrlKey || e.metaKey || e.altKey) return;
  if ($("#listModalOverlay").classList.contains("is-open")) {
    if (e.key === "Escape") closeListModal();
    return;
  }
  if (e.target.closest("input, select, textarea")) return;

  const key = e.key.toLowerCase();

  if (key === "escape") {
    if (!menu.hidden) closeMenu();
    else if (!$("#clipper").hidden) toggleClipper(false);
    else if ($("#episodeDrawer").classList.contains("is-open")) toggleDrawer(false);
    else if (mode === "theatre") setMode("embedded");
    return;
  }

  const action = matchAction(key);
  if (!action) return;
  e.preventDefault();
  wake();
  if (!e.repeat || ["back", "fwd", "volUp", "volDown"].includes(action)) actions[action]();
});

document.addEventListener("keyup", e => {
  if (e.key === " " && !e.target.closest("input, select, textarea")) e.preventDefault();
});

window.addEventListener("beforeunload", () => saveProgress(true));
document.addEventListener("visibilitychange", () => { if (document.hidden) saveProgress(true); });


/* =========================================================
   SIDEBAR + THEME (same behaviour as every other page)
========================================================= */

function setupShell() {
  const root = document.documentElement;
  const shell = $("#appShell");
  const sidebar = $("#sidebar");

  $("#themeToggle").addEventListener("click", () => {
    const next = root.dataset.theme === "dark" ? "light" : "dark";
    root.dataset.theme = next;
    try { localStorage.setItem("anime-theme", next); } catch {}
  });

  let compact = false;
  try { compact = localStorage.getItem("anime-sidebar-compact") === "true"; } catch {}
  shell.classList.toggle("is-compact", compact);

  let leaveTimer;
  $("#compactToggle").addEventListener("click", () => {
    clearTimeout(leaveTimer);
    shell.classList.remove("is-hover-expanded");
    shell.classList.toggle("is-compact");
    try { localStorage.setItem("anime-sidebar-compact", String(shell.classList.contains("is-compact"))); } catch {}
  });

  sidebar.addEventListener("pointerenter", () => {
    if (!shell.classList.contains("is-compact")) return;
    clearTimeout(leaveTimer);
    shell.classList.add("is-hover-expanded");
  });
  sidebar.addEventListener("pointerleave", () => {
    clearTimeout(leaveTimer);
    leaveTimer = setTimeout(() => shell.classList.remove("is-hover-expanded"), 160);
  });
}


/* =========================================================
   INIT
========================================================= */

async function init() {
  setupShell();

  mode = settings.mode === "theatre" ? "theatre" : "embedded";
  prevMode = mode;
  syncMode();

  applyVolume();
  applySubStyle();
  applyRate();
  setupListModal();
  $$("#clipFps button").forEach(b => b.classList.toggle("is-on", Number(b.dataset.v) === settings.clipFps));
  $("#btnPlay").innerHTML = PLAY_ICON;

  if (!mediaId) {
    $("#stageTitleText").textContent = "No anime selected";
    $("#infoTitle").textContent = "Pick something to watch";
    $("#infoMeta").innerHTML = `<a href="browse.html" class="secondary-button"><span>Browse anime</span></a>`;
    return;
  }

  $("#backButton").href = `view.html?id=${mediaId}`;

  try {
    media = await fetchMedia();
  } catch {
    toast("Couldn't reach AniList — playing without details");
  }

  if (media) {
    applyBackdrop(media);

    const poster = media.coverImage?.extraLarge || media.coverImage?.large || "";
    $("#infoPoster").src = poster;
    $("#infoPoster").alt = `${titleOf(media)} poster`;
    $("#infoPosterLink").href = `view.html?id=${mediaId}`;
    $("#infoPosterLink").hidden = !poster;
    if (poster) { $("#stagePoster").src = poster; $("#stagePoster").hidden = false; }
    totalEpisodes = media.episodes || (media.nextAiringEpisode ? media.nextAiringEpisode.episode - 1 : 0) || Math.max(episode, 12);
    episode = Math.min(episode, totalEpisodes);
  } else {
    applyBackdrop(null);
    totalEpisodes = Math.max(episode, 12);
  }

  updateTitles();
  syncListUI();
  loadSource();
  loadProviderSubs();
}

init();
