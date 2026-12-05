/* =========================================================
   ANIME — DETAIL PAGE  (view.html?id=ANILIST_ID)
   Vanilla JavaScript + AniList GraphQL
========================================================= */

const ANILIST_ENDPOINT = "https://graphql.anilist.co";
const ANILIST_USERNAME = "VladSaora";

const LIST_CACHE_DURATION = 3 * 60 * 1000;
const VIEW_CACHE_DURATION = 10 * 60 * 1000;

const LIST_EDITS_KEY = "anime-list-edits-v1";   // shared with every page
const LIST_MEDIA_KEY = "anime-list-media-v1";   // artwork for locally added entries
const LIST_STATE_KEY = `anime-list-state-${ANILIST_USERNAME}`;   // same cache as Home

const ACTIVE_STATUSES = ["CURRENT", "REPEATING"];

const STATUS_LABELS = {
  CURRENT: "Watching",
  PLANNING: "Planning",
  COMPLETED: "Completed",
  PAUSED: "Paused",
  DROPPED: "Dropped",
  REPEATING: "Rewatching"
};

const MEDIA_STATUS_LABELS = {
  FINISHED: "Finished",
  RELEASING: "Airing",
  NOT_YET_RELEASED: "Not yet released",
  CANCELLED: "Cancelled",
  HIATUS: "On hiatus"
};

/* Order + wording for the "Related anime" row */

const RELATION_ORDER = [
  "PARENT", "PREQUEL", "SEQUEL", "SIDE_STORY", "SPIN_OFF",
  "ALTERNATIVE", "SUMMARY", "COMPILATION", "CONTAINS", "CHARACTER", "OTHER"
];

const RELATION_LABELS = {
  PARENT: "Parent story",
  PREQUEL: "Prequel",
  SEQUEL: "Sequel",
  SIDE_STORY: "Side story",
  SPIN_OFF: "Spin-off",
  ALTERNATIVE: "Alternative",
  SUMMARY: "Summary",
  COMPILATION: "Compilation",
  CONTAINS: "Contains",
  CHARACTER: "Shared characters",
  OTHER: "Related"
};

const MONTHS = [
  "Jan", "Feb", "Mar", "Apr", "May", "Jun",
  "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"
];


/* =========================================================
   GRAPHQL
========================================================= */

const CARD_FIELDS = `
  fragment ViewCardFields on Media {
    id
    type
    isAdult
    title {
      romaji
      english
      native
    }
    bannerImage
    coverImage {
      large
      extraLarge
      color
    }
    genres
    episodes
    format
    seasonYear
    averageScore
  }
`;

const VIEW_QUERY = `
  query ViewAnime($id: Int!) {

    Media(id: $id, type: ANIME) {

      id
      isAdult

      title {
        romaji
        english
        native
      }

      synonyms
      description(asHtml: false)

      bannerImage

      coverImage {
        large
        extraLarge
        color
      }

      format
      status
      episodes
      duration
      season
      seasonYear
      source(version: 3)
      averageScore
      genres

      studios(isMain: true) {
        nodes {
          id
          name
        }
      }

      nextAiringEpisode {
        episode
        airingAt
      }

      relations {
        edges {
          relationType(version: 2)
          node {
            ...ViewCardFields
          }
        }
      }

      recommendations(sort: RATING_DESC, perPage: 14) {
        nodes {
          mediaRecommendation {
            ...ViewCardFields
          }
        }
      }

      characters(sort: [ROLE, RELEVANCE], perPage: 16) {
        edges {
          role

          node {
            id
            name {
              full
              native
            }
            image {
              large
            }
            age
            gender
          }

          voiceActors(language: JAPANESE) {
            id
            name {
              full
            }
            image {
              medium
            }
          }
        }
      }
    }
  }

  ${CARD_FIELDS}
`;

const CHARACTER_QUERY = `
  query CharacterDetail($id: Int!) {

    Character(id: $id) {
      id
      description(asHtml: false)
      age
      gender
      bloodType

      dateOfBirth {
        month
        day
      }
    }
  }
`;

/* Same lightweight query Home uses: every entry on the list */

const LIST_STATE_QUERY = `
  query UserListState($userName: String!) {

    MediaListCollection(
      userName: $userName
      type: ANIME
    ) {

      lists {
        entries {
          mediaId
          status
          progress
          score(format: POINT_10)
        }
      }
    }
  }
`;


/* =========================================================
   HELPERS
========================================================= */

const $ = (selector, root = document) =>
  root.querySelector(selector);

const $$ = (selector, root = document) =>
  [...root.querySelectorAll(selector)];

function escapeHTML(value = "") {
  return String(value).replace(/[&<>"']/g, char => ({
    "&": "&amp;",
    "<": "&lt;",
    ">": "&gt;",
    '"': "&quot;",
    "'": "&#039;"
  })[char]);
}

function getTitle(media) {
  return (
    media?.title?.english ||
    media?.title?.romaji ||
    media?.title?.native ||
    "Untitled anime"
  );
}

function getImage(media) {
  return (
    media?.coverImage?.extraLarge ||
    media?.coverImage?.large ||
    ""
  );
}

function prettyEnum(value = "") {
  const text = String(value).replaceAll("_", " ").toLowerCase();
  return text.charAt(0).toUpperCase() + text.slice(1);
}

function readJSON(key, fallback) {
  try {
    return JSON.parse(localStorage.getItem(key)) ?? fallback;
  } catch {
    return fallback;
  }
}

function writeJSON(key, value) {
  try {
    localStorage.setItem(key, JSON.stringify(value));
  } catch {}
}

function readCache(storage, key, duration) {
  try {
    const raw = storage.getItem(key);

    if (!raw) return null;

    const cached = JSON.parse(raw);

    if (Date.now() - cached.timestamp > duration) {
      storage.removeItem(key);
      return null;
    }

    return cached.data;

  } catch {
    return null;
  }
}

function writeCache(storage, key, data) {
  try {
    storage.setItem(key, JSON.stringify({
      timestamp: Date.now(),
      data
    }));
  } catch {}
}

/*
  AniList text arrives as light markup (<br>, __bold__, ~!spoilers!~).
  This returns clean plain-text paragraphs, spoilers removed.
*/

function toParagraphs(raw = "") {

  let text = String(raw)
    .replace(/~!([\s\S]*?)!~/g, "")
    .replace(/<br\s*\/?>/gi, "\n")
    .replace(/<\/p>/gi, "\n")
    .replace(/img\d*\([^)]*\)/gi, "")
    .replace(/\[([^\]]+)\]\([^)]*\)/g, "$1");

  /* Inert parse: strips remaining tags and decodes entities */

  try {
    text = new DOMParser()
      .parseFromString(text, "text/html")
      .body.textContent || "";
  } catch {
    text = text.replace(/<[^>]+>/g, "");
  }

  text = text
    .replace(/\(Source:[^)]*\)/gi, "")
    .replace(/\[Written by[^\]]*\]/gi, "")
    .replace(/__([^_]+)__/g, "$1")
    .replace(/\*\*([^*]+)\*\*/g, "$1")
    .replace(/~~([^~]+)~~/g, "$1");

  return text
    .split(/\n+/)
    .map(line => line.trim())
    .filter(Boolean);
}

function hexToHsl(hex) {

  const r = parseInt(hex.slice(1, 3), 16) / 255;
  const g = parseInt(hex.slice(3, 5), 16) / 255;
  const b = parseInt(hex.slice(5, 7), 16) / 255;

  const max = Math.max(r, g, b);
  const min = Math.min(r, g, b);
  const l = (max + min) / 2;
  const d = max - min;

  let h = 0;
  let s = 0;

  if (d !== 0) {

    s = d / (1 - Math.abs(2 * l - 1));

    if (max === r) h = ((g - b) / d) % 6;
    else if (max === g) h = (b - r) / d + 2;
    else h = (r - g) / d + 4;

    h = (h * 60 + 360) % 360;
  }

  return { h, s };
}

function whenImageReady(img, timeout = 1400) {

  return new Promise(resolve => {

    if (!img || img.complete) {
      resolve();
      return;
    }

    img.addEventListener("load", resolve, { once: true });
    img.addEventListener("error", resolve, { once: true });

    setTimeout(resolve, timeout);
  });
}


/* =========================================================
   ANILIST REQUEST
========================================================= */

async function requestAniList(query, variables = {}) {

  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 18000);

  try {

    const response = await fetch(ANILIST_ENDPOINT, {
      method: "POST",

      headers: {
        "Content-Type": "application/json",
        "Accept": "application/json"
      },

      body: JSON.stringify({ query, variables }),

      signal: controller.signal
    });

    const payload = await response.json();

    if (!response.ok || payload.errors?.length) {

      const error = new Error(
        payload?.errors?.[0]?.message ||
        `AniList returned HTTP ${response.status}`
      );

      error.status = response.status;

      throw error;
    }

    if (!payload.data) {
      throw new Error("AniList returned an empty response.");
    }

    return payload.data;

  } catch (error) {

    if (error.name === "AbortError") {
      throw new Error("AniList request timed out.");
    }

    throw error;

  } finally {
    clearTimeout(timeout);
  }
}

async function fetchMedia(id) {

  const key = `anime-view-v1-${id}`;

  const cached = readCache(sessionStorage, key, VIEW_CACHE_DURATION);

  if (cached) return cached;

  const data = await requestAniList(VIEW_QUERY, { id });

  if (!data.Media) {
    const error = new Error("Not Found.");
    error.status = 404;
    throw error;
  }

  writeCache(sessionStorage, key, data.Media);

  return data.Media;
}


/* =========================================================
   LIST STATE (AniList list + local frontend-only edits)
   Same storage + shape as Home / Discover / My List.
========================================================= */

const mediaIndex = new Map();   // id -> media (every anime on this page)
let remoteList = new Map();     // id -> { status, progress, score }
let localEdits = readJSON(LIST_EDITS_KEY, {});
let localMedia = readJSON(LIST_MEDIA_KEY, {});

function registerMedia(media) {
  if (media?.id != null) mediaIndex.set(media.id, media);
}

function getListEntry(id) {

  const local = localEdits[id];

  if (local) {
    return local.removed ? null : local;
  }

  return remoteList.get(id) || null;
}

function slimMedia(media) {
  return {
    id: media.id,
    title: media.title,
    bannerImage: media.bannerImage || null,
    coverImage: media.coverImage,
    genres: media.genres || [],
    episodes: media.episodes ?? null,
    format: media.format ?? null,
    seasonYear: media.seasonYear ?? null,
    averageScore: media.averageScore ?? null
  };
}

function saveListEntry(media, entry) {

  const id = media.id;

  localEdits[id] = {
    status: entry.status,
    progress: entry.progress,
    score: entry.score,
    updatedAt: Math.floor(Date.now() / 1000)
  };

  if (!remoteList.has(id)) {
    localMedia[id] = slimMedia(media);
    writeJSON(LIST_MEDIA_KEY, localMedia);
  }

  writeJSON(LIST_EDITS_KEY, localEdits);
}

function removeListEntry(id) {

  if (remoteList.has(id)) {
    localEdits[id] = { removed: true };
  } else {
    delete localEdits[id];
    delete localMedia[id];
    writeJSON(LIST_MEDIA_KEY, localMedia);
  }

  writeJSON(LIST_EDITS_KEY, localEdits);
}

async function loadListState() {

  let data = readCache(localStorage, LIST_STATE_KEY, LIST_CACHE_DURATION);

  if (!data) {

    data = await requestAniList(LIST_STATE_QUERY, {
      userName: ANILIST_USERNAME
    });

    writeCache(localStorage, LIST_STATE_KEY, data);
  }

  const lists = data?.MediaListCollection?.lists || [];

  lists
    .flatMap(list => list.entries || [])
    .forEach(entry => {
      remoteList.set(entry.mediaId, {
        status: entry.status,
        progress: entry.progress || 0,
        score: entry.score || 0
      });
    });
}


/* =========================================================
   PAGE STATE
========================================================= */

let currentId = null;
let currentMedia = null;
let characterEdges = [];


/* =========================================================
   MESSAGE STATES
========================================================= */

function showMessage(title, text, { retry = false } = {}) {

  $("#viewHero").hidden = true;
  $("#viewSections").hidden = true;

  $("#viewMessageTitle").textContent = title;
  $("#viewMessageText").textContent = text;
  $("#viewRetry").hidden = !retry;

  $("#viewMessage").hidden = false;

  document.title = `${title} — Anime`;
}

function showLoading() {

  $("#viewMessage").hidden = true;
  $("#viewSections").hidden = true;

  const hero = $("#viewHero");

  hero.hidden = false;
  hero.classList.add("is-loading");
  hero.classList.remove("is-ready");

  $("#viewSkeleton").hidden = false;
  $("#viewHeroInner").hidden = true;
}


/* =========================================================
   AMBIENT TINT — colour from the artwork bleeds into the page
========================================================= */

function applyTint(color) {

  const hex = /^#[0-9a-f]{6}$/i.test(color || "") ? color : "#5B7FD6";

  const { h, s } = hexToHsl(hex);

  const saturation = Math.round(Math.min(85, Math.max(40, s * 100)));

  const tint = $("#ambientTint");

  tint.style.setProperty("--th", Math.round(h));
  tint.style.setProperty("--th2", Math.round((h + 42) % 360));
  tint.style.setProperty("--th3", Math.round((h + 318) % 360));
  tint.style.setProperty("--ts", `${saturation}%`);

  requestAnimationFrame(() => tint.classList.add("is-ready"));

  return hex;
}


/* =========================================================
   HERO
========================================================= */

function buildAltTitles(media) {

  const main = getTitle(media);
  const native = media.title?.native;

  const seen = new Set([main, native].filter(Boolean));
  const result = [];

  [
    media.title?.romaji,
    media.title?.english,
    ...(media.synonyms || [])
  ].forEach(name => {

    if (!name || seen.has(name)) return;

    seen.add(name);
    result.push(name);
  });

  return result;
}

function buildMetadata(media) {

  const items = [];

  if (media.averageScore) {
    items.push(`★ ${(media.averageScore / 10).toFixed(1)}`);
  }

  if (media.format) {
    items.push(media.format.replaceAll("_", " "));
  }

  if (media.episodes) {
    items.push(`${media.episodes} EPISODES`);
  }

  if (media.season && media.seasonYear) {
    items.push(`${media.season} ${media.seasonYear}`);
  } else if (media.seasonYear) {
    items.push(String(media.seasonYear));
  }

  const html = items
    .map(item => `<span>${escapeHTML(item)}</span>`);

  if (media.status === "RELEASING") {
    html.push('<span class="metadata-live">AIRING NOW</span>');
  } else if (media.status === "NOT_YET_RELEASED") {
    html.push('<span class="metadata-live">UPCOMING</span>');
  }

  return html.join('<span class="metadata-separator"></span>');
}

async function renderHero(media) {

  const hero = $("#viewHero");
  const title = getTitle(media);
  const native = media.title?.native;

  document.title = `${title} — Anime`;

  const color = applyTint(media.coverImage?.color);

  /* Backdrop: blurred ambient layer + sharp banner */

  const banner = media.bannerImage || "";
  const cover = getImage(media);
  const heroImage = banner || cover;

  hero.classList.toggle("no-banner", !banner);

  $("#viewBackdrop").innerHTML = `
    <div class="hero-slide" style="--tint:${color}">

      <div class="hero-ambient">
        <img
          src="${escapeHTML(heroImage)}"
          alt=""
          decoding="async"
          fetchpriority="high"
        >
      </div>

      ${
        banner
          ? `<div class="hero-art">
               <img
                 src="${escapeHTML(banner)}"
                 alt=""
                 decoding="async"
                 fetchpriority="high"
               >
             </div>`
          : ""
      }

    </div>
  `;

  /* Poster */

  const poster = $("#viewPosterImage");

  poster.src = cover;
  poster.alt = `${title} poster`;

  /* Text */

  $("#viewNative").textContent = native && native !== title ? native : "";
  $("#viewTitle").textContent = title;

  const alts = buildAltTitles(media);

  $("#viewAlt").textContent = alts.slice(0, 4).join("  ·  ");
  $("#viewAlt").title = alts.join("\n");

  $("#viewMetadata").innerHTML = buildMetadata(media);

  $("#viewGenres").innerHTML = (media.genres || [])
    .map(genre => `
      <a class="genre-chip" href="browse.html?genre=${encodeURIComponent(genre)}">
        ${escapeHTML(genre)}
      </a>
    `)
    .join("");

  $("#viewListButton").dataset.listId = media.id;

  /* Reveal once the artwork is ready (or after a short timeout) */

  await Promise.all([
    whenImageReady($(".hero-ambient img", hero)),
    whenImageReady(poster, 1000)
  ]);

  $("#viewSkeleton").hidden = true;
  $("#viewHeroInner").hidden = false;

  hero.classList.remove("is-loading");
  hero.classList.add("is-ready");

  /* Double rAF so the slide fades in from opacity 0 */

  requestAnimationFrame(() => {
    requestAnimationFrame(() => {
      $(".hero-slide", hero)?.classList.add("is-active");
    });
  });
}


/* ---------- Watch button + your list entry ---------- */

function updateWatchButton(media, entry) {

  const button = $("#watchButton");
  const label = $("#watchLabel");

  const total = media.episodes || 0;
  const progress = entry?.progress || 0;

  if (media.status === "NOT_YET_RELEASED") {

    button.classList.add("is-disabled");
    button.setAttribute("aria-disabled", "true");
    button.removeAttribute("href");

    label.textContent = "Not released yet";

    return;
  }

  button.classList.remove("is-disabled");
  button.removeAttribute("aria-disabled");

  let episode = 1;
  let text = "Watch now";

  const finished =
    entry?.status === "COMPLETED" ||
    (total > 0 && progress >= total);

  if (finished) {
    text = "Watch again";
  } else if (progress > 0) {
    episode = total ? Math.min(progress + 1, total) : progress + 1;
    text = `Continue · EP ${episode}`;
  }

  button.href = `player.html?id=${media.id}&ep=${episode}`;
  label.textContent = text;
}

let lastStripPercent = 0;

function renderListStrip(media, entry) {

  const strip = $("#listStrip");

  if (!entry) {
    strip.hidden = true;
    strip.innerHTML = "";
    lastStripPercent = 0;
    return;
  }

  const total = media.episodes || 0;
  const progress = entry.progress || 0;

  const percent = total ? Math.min(100, (progress / total) * 100) : 0;

  const canStep =
    ACTIVE_STATUSES.includes(entry.status) &&
    (!total || progress < total);

  strip.innerHTML = `

    <span class="strip-status" data-status="${entry.status}">
      ${STATUS_LABELS[entry.status] || "On your list"}
    </span>

    <span class="strip-progress">
      <span>EP ${progress}${total ? ` / ${total}` : ""}</span>
      ${
        total
          ? `<span class="strip-bar">
               <span style="width:${lastStripPercent}%"></span>
             </span>`
          : ""
      }
    </span>

    ${
      entry.score > 0
        ? `<span class="strip-score">
             <svg viewBox="0 0 24 24" aria-hidden="true">
               <path d="m12 2 3 7h7l-5.5 4.5 2 7.5L12 16.5 5.5 21l2-7.5L2 9h7z"/>
             </svg>
             ${entry.score}
           </span>`
        : ""
    }

    ${
      canStep
        ? `<button type="button" class="strip-step" data-step aria-label="Mark one more episode watched">+1 EP</button>`
        : ""
    }
  `;

  strip.hidden = false;

  /* Animate the bar from its previous width */

  const bar = $(".strip-bar span", strip);

  if (bar) {
    requestAnimationFrame(() => {
      bar.style.width = `${percent}%`;
    });
  }

  lastStripPercent = percent;
}

/* Updates every "+" / edit button, the watch button and the strip */

function syncListUI() {

  $$("[data-list-id]").forEach(button => {

    const id = Number(button.dataset.listId);
    const entry = getListEntry(id);

    button.dataset.state = entry ? "edit" : "add";

    if (button.classList.contains("card-list-btn")) {

      const label = entry ? "Edit list entry" : "Add to list";

      button.setAttribute("aria-label", label);
      button.title = label;

    } else {

      const text = $("span", button);

      if (text) {
        text.textContent = entry ? "Edit list entry" : "Add to list";
      }
    }
  });

  if (!currentMedia) return;

  const entry = getListEntry(currentMedia.id);

  updateWatchButton(currentMedia, entry);
  renderListStrip(currentMedia, entry);
}

function stepMainProgress() {

  const media = currentMedia;
  const entry = media && getListEntry(media.id);

  if (!entry) return;

  const total = media.episodes || 0;
  const next = (entry.progress || 0) + 1;

  if (total && next > total) return;

  const finishes = total > 0 && next >= total;

  saveListEntry(media, {
    status: finishes ? "COMPLETED" : entry.status,
    progress: next,
    score: entry.score || 0
  });

  syncListUI();
}


/* =========================================================
   SYNOPSIS + FACTS
========================================================= */

let synopsisExpanded = false;

function renderSynopsis(media) {

  const paragraphs = toParagraphs(media.description);

  $("#synopsisText").innerHTML = paragraphs.length
    ? paragraphs.map(text => `<p>${escapeHTML(text)}</p>`).join("")
    : "<p>No synopsis is available for this anime yet.</p>";

  synopsisExpanded = false;
}

function layoutSynopsis() {

  const wrap = $("#synopsisWrap");
  const text = $("#synopsisText");
  const toggle = $("#synopsisToggle");

  const paragraph = $("p", text);

  const lineHeight =
    parseFloat(getComputedStyle(paragraph || text).lineHeight) || 28;

  const collapsed = Math.round(lineHeight * 5 + 2);
  const full = text.offsetHeight;

  if (full <= collapsed + lineHeight) {

    wrap.style.maxHeight = "none";
    wrap.classList.remove("is-collapsed");

    toggle.hidden = true;

    return;
  }

  toggle.hidden = false;

  wrap.classList.toggle("is-collapsed", !synopsisExpanded);
  wrap.style.maxHeight = `${synopsisExpanded ? full : collapsed}px`;

  toggle.setAttribute("aria-expanded", String(synopsisExpanded));
  $("span", toggle).textContent = synopsisExpanded ? "Show less" : "Read more";
}

function setupSynopsis() {

  $("#synopsisToggle").addEventListener("click", () => {
    synopsisExpanded = !synopsisExpanded;
    layoutSynopsis();
  });

  let resizeTimer = null;

  window.addEventListener("resize", () => {
    clearTimeout(resizeTimer);
    resizeTimer = setTimeout(layoutSynopsis, 150);
  });
}

function formatAiring(airingAt) {

  const date = new Date(airingAt * 1000);

  const day = date.toLocaleDateString(undefined, {
    weekday: "short",
    day: "numeric",
    month: "short"
  });

  const time = date.toLocaleTimeString(undefined, {
    hour: "2-digit",
    minute: "2-digit"
  });

  const diff = airingAt * 1000 - Date.now();
  const hours = Math.floor(diff / 36e5);
  const days = Math.floor(diff / 864e5);

  let relative = "";

  if (diff <= 0) relative = "airing now";
  else if (hours < 1) relative = "in under an hour";
  else if (hours < 24) relative = `in ${hours} hour${hours === 1 ? "" : "s"}`;
  else relative = `in ${days} day${days === 1 ? "" : "s"}`;

  return `${day}, ${time} · ${relative}`;
}

function renderFacts(media) {

  const facts = [];

  const studios = media.studios?.nodes || [];

  if (studios.length) {
    facts.push([
      studios.length > 1 ? "Studios" : "Studio",
      studios
        .map(studio => `
          <a href="browse.html?studio=${encodeURIComponent(studio.name)}">
            ${escapeHTML(studio.name)}
          </a>
        `)
        .join(", ")
    ]);
  }

  if (media.status === "RELEASING" && media.nextAiringEpisode) {
    facts.push([
      "Next episode",
      escapeHTML(
        `EP ${media.nextAiringEpisode.episode} · ${formatAiring(media.nextAiringEpisode.airingAt)}`
      )
    ]);
  } else if (media.status) {
    facts.push([
      "Status",
      escapeHTML(MEDIA_STATUS_LABELS[media.status] || prettyEnum(media.status))
    ]);
  }

  if (media.duration) {
    facts.push(["Duration", `${media.duration} min per episode`]);
  }

  if (media.source) {
    facts.push(["Source", escapeHTML(prettyEnum(media.source))]);
  }

  $("#viewFacts").innerHTML = facts
    .map(([label, value]) => `
      <div class="fact">
        <dt>${label}</dt>
        <dd>${value}</dd>
      </div>
    `)
    .join("");

  $("#viewFacts").hidden = !facts.length;
}


/* =========================================================
   CARDS (related + recommendations)
========================================================= */

function createAnimeCard(media, { index = 0, subtitle = "" } = {}) {

  registerMedia(media);

  const title = getTitle(media);
  const image = getImage(media);

  const score = media.averageScore
    ? (media.averageScore / 10).toFixed(1)
    : "";

  const entry = getListEntry(media.id);

  const fallbackSubtitle = [
    media.seasonYear,
    media.format?.replaceAll("_", " ")
  ].filter(Boolean).join(" · ");

  const listLabel = entry ? "Edit list entry" : "Add to list";

  return `
    <article
      class="anime-card"
      style="animation-delay:${Math.min(index, 8) * 55}ms"
    >

      <div class="card-art">

        <a
          class="card-link"
          href="view.html?id=${encodeURIComponent(media.id)}"
          aria-label="${escapeHTML(title)}"
        >

          ${
            image
              ? `<img
                  src="${escapeHTML(image)}"
                  alt=""
                  loading="lazy"
                  decoding="async"
                >`
              : ""
          }

          ${
            score
              ? `<span class="card-score">
                  <svg viewBox="0 0 24 24" aria-hidden="true">
                    <path d="m12 2 3 7h7l-5.5 4.5 2 7.5L12 16.5 5.5 21l2-7.5L2 9h7z"/>
                  </svg>
                  ${score}
                </span>`
              : ""
          }

          <div class="card-overlay">
            <h3 class="card-title">${escapeHTML(title)}</h3>
            <p class="card-subtitle">${escapeHTML(subtitle || fallbackSubtitle || "Anime")}</p>
          </div>

        </a>

        <button
          class="card-list-btn"
          type="button"
          data-list-id="${media.id}"
          data-state="${entry ? "edit" : "add"}"
          aria-label="${listLabel}"
          title="${listLabel}"
        >
          <svg class="icon-add" viewBox="0 0 24 24" aria-hidden="true">
            <path d="M12 5v14M5 12h14"/>
          </svg>
          <svg class="icon-edit" viewBox="0 0 24 24" aria-hidden="true">
            <path d="M4 20h4L19 9l-4-4L4 16z"/>
            <path d="m13.5 6.5 4 4"/>
          </svg>
        </button>

      </div>

    </article>
  `;
}

function renderRelated(media) {

  const seen = new Set([media.id]);

  const related = (media.relations?.edges || [])
    .filter(edge =>
      edge.node &&
      edge.node.type === "ANIME" &&
      !edge.node.isAdult
    )
    .filter(edge => {

      if (seen.has(edge.node.id)) return false;

      seen.add(edge.node.id);

      return true;
    })
    .sort((a, b) => {

      const orderA = RELATION_ORDER.indexOf(a.relationType);
      const orderB = RELATION_ORDER.indexOf(b.relationType);

      return (
        (orderA === -1 ? 99 : orderA) - (orderB === -1 ? 99 : orderB) ||
        (a.node.seasonYear || 0) - (b.node.seasonYear || 0)
      );
    });

  const section = $("#relatedSection");

  section.hidden = related.length === 0;

  $("#relatedRow").innerHTML = related
    .map((edge, index) => createAnimeCard(edge.node, {
      index,
      subtitle: [
        RELATION_LABELS[edge.relationType] || prettyEnum(edge.relationType),
        edge.node.seasonYear
      ].filter(Boolean).join(" · ")
    }))
    .join("");

  return seen;
}

function renderRecommendations(media, excluded) {

  const seen = new Set(excluded);

  const recommended = (media.recommendations?.nodes || [])
    .map(node => node.mediaRecommendation)
    .filter(item =>
      item &&
      item.type === "ANIME" &&
      !item.isAdult
    )
    .filter(item => {

      if (seen.has(item.id)) return false;

      seen.add(item.id);

      return true;
    })
    .slice(0, 12);

  $("#recommendedSection").hidden = recommended.length === 0;

  $("#recommendedRow").innerHTML = recommended
    .map((item, index) => createAnimeCard(item, { index }))
    .join("");
}


/* =========================================================
   CHARACTERS
========================================================= */

function renderCharacters(media) {

  characterEdges = (media.characters?.edges || [])
    .filter(edge => edge.node);

  $("#charactersSection").hidden = characterEdges.length === 0;

  $("#charactersRow").innerHTML = characterEdges
    .map((edge, index) => {

      const node = edge.node;
      const voice = edge.voiceActors?.[0];

      const sub = voice
        ? `CV · ${voice.name.full}`
        : prettyEnum(edge.role || "");

      return `
        <button
          type="button"
          class="character-card"
          data-character-index="${index}"
          style="animation-delay:${Math.min(index, 8) * 55}ms"
          aria-label="${escapeHTML(node.name.full)} — character details"
        >

          <div class="character-art-wrap">

            ${
              node.image?.large
                ? `<img
                    src="${escapeHTML(node.image.large)}"
                    alt=""
                    loading="lazy"
                    decoding="async"
                  >`
                : ""
            }

            ${
              edge.role === "MAIN"
                ? '<span class="character-role-tag">MAIN</span>'
                : ""
            }

            <div class="character-overlay">
              <div class="character-name">${escapeHTML(node.name.full)}</div>
              <p class="character-sub">${escapeHTML(sub)}</p>
            </div>

          </div>

        </button>
      `;
    })
    .join("");
}

const characterDetails = new Map();   // id -> detail (in memory)
let characterToken = 0;
let characterReturnFocus = null;

function formatBirthday(date) {

  if (!date?.month || !date?.day) return "";

  return `${MONTHS[date.month - 1]} ${date.day}`;
}

function renderCharacterFacts(node, detail) {

  const facts = [];

  const age = detail?.age ?? node.age;
  const gender = detail?.gender ?? node.gender;
  const birthday = formatBirthday(detail?.dateOfBirth);

  if (age) facts.push(`Age ${age}`);
  if (gender) facts.push(gender);
  if (birthday) facts.push(`Born ${birthday}`);
  if (detail?.bloodType) facts.push(`Blood ${detail.bloodType}`);

  $("#characterFacts").innerHTML = facts
    .map(fact => `<span class="character-fact">${escapeHTML(fact)}</span>`)
    .join("");
}

function renderCharacterBio(detail) {

  const paragraphs = toParagraphs(detail?.description);

  $("#characterBio").innerHTML = paragraphs.length
    ? paragraphs.map(text => `<p>${escapeHTML(text)}</p>`).join("")
    : '<p class="is-muted">No biography is available for this character.</p>';
}

function setupCharacterModal() {

  const overlay = $("#characterModalOverlay");

  async function open(index) {

    const edge = characterEdges[index];

    if (!edge) return;

    const node = edge.node;
    const token = ++characterToken;

    characterReturnFocus = document.activeElement;

    $("#characterImage").src = node.image?.large || "";
    $("#characterImage").alt = node.name.full;

    $("#characterRole").textContent = (edge.role || "CHARACTER").replaceAll("_", " ");
    $("#characterName").textContent = node.name.full;

    $("#characterNative").textContent =
      node.name.native && node.name.native !== node.name.full
        ? node.name.native
        : "";

    /* Voice actor */

    const voice = edge.voiceActors?.[0];
    const voiceBox = $("#characterVA");

    if (voice) {

      voiceBox.innerHTML = `
        ${
          voice.image?.medium
            ? `<img src="${escapeHTML(voice.image.medium)}" alt="" loading="lazy">`
            : ""
        }
        <div>
          <span class="va-label">VOICE · JAPANESE</span>
          <span class="va-name">${escapeHTML(voice.name.full)}</span>
        </div>
      `;

      voiceBox.hidden = false;

    } else {
      voiceBox.hidden = true;
    }

    /* Show what we already have, then load the biography */

    const cached = characterDetails.get(node.id);

    renderCharacterFacts(node, cached);

    if (cached) {
      renderCharacterBio(cached);
    } else {
      $("#characterBio").innerHTML =
        '<p class="is-muted is-pulse">Loading biography…</p>';
    }

    overlay.classList.add("is-open");

    if (cached) return;

    try {

      const data = await requestAniList(CHARACTER_QUERY, { id: node.id });

      characterDetails.set(node.id, data.Character || {});

      if (token !== characterToken) return;

      renderCharacterFacts(node, data.Character);
      renderCharacterBio(data.Character);

    } catch (error) {

      if (token !== characterToken) return;

      $("#characterBio").innerHTML =
        `<p class="is-muted">Couldn't load the biography. ${escapeHTML(error.message)}</p>`;
    }
  }

  function close() {

    overlay.classList.remove("is-open");

    characterToken++;

    if (characterReturnFocus && document.contains(characterReturnFocus)) {
      characterReturnFocus.focus({ preventScroll: true });
    }
  }

  closeCharacterModal = close;

  $("#charactersRow").addEventListener("click", event => {

    const card = event.target.closest("[data-character-index]");

    if (card) open(Number(card.dataset.characterIndex));
  });

  $("#characterModalClose").addEventListener("click", close);

  overlay.addEventListener("click", event => {
    if (event.target === overlay) close();
  });
}

let closeCharacterModal = () => {};


/* =========================================================
   ADD / EDIT LIST MODAL (frontend only)
========================================================= */

let modalMedia = null;
let modalReturnFocus = null;

let closeListModal = () => {};

function setupListModal() {

  const overlay = $("#listModalOverlay");
  const form = $("#listModalForm");

  const statusInput = $("#listStatusInput");
  const progressInput = $("#listProgressInput");
  const scoreInput = $("#listScoreInput");

  const removeButton = $("#listModalRemove");

  function openModal(id) {

    const media = mediaIndex.get(id);

    if (!media) return;

    modalMedia = media;
    modalReturnFocus = document.activeElement;

    const entry = getListEntry(id);

    $("#listModalTitle").textContent = getTitle(media);
    $("#listModalEyebrow").textContent = entry ? "EDIT ENTRY" : "ADD TO LIST";

    const cover = $("#listModalCover");
    cover.src = media.bannerImage || getImage(media);
    cover.alt = "";

    statusInput.value = entry?.status || "PLANNING";
    progressInput.value = entry?.progress ?? 0;
    scoreInput.value = entry?.score || "";

    if (media.episodes) {
      progressInput.max = media.episodes;
    } else {
      progressInput.removeAttribute("max");
    }

    removeButton.hidden = !entry;

    overlay.classList.add("is-open");

    setTimeout(() => statusInput.focus(), 60);
  }

  function closeModal() {

    overlay.classList.remove("is-open");

    modalMedia = null;

    if (modalReturnFocus && document.contains(modalReturnFocus)) {
      modalReturnFocus.focus({ preventScroll: true });
    }
  }

  closeListModal = closeModal;

  /* Open from any "+" / edit button (cards and hero) */

  document.addEventListener("click", event => {

    const button = event.target.closest("[data-list-id]");

    if (!button) return;

    event.preventDefault();

    openModal(Number(button.dataset.listId));
  });

  $("#listModalClose").addEventListener("click", closeModal);
  $("#listModalCancel").addEventListener("click", closeModal);

  overlay.addEventListener("click", event => {
    if (event.target === overlay) closeModal();
  });

  /* Marking something completed fills in the episode count */

  statusInput.addEventListener("change", () => {

    if (statusInput.value === "COMPLETED" && modalMedia?.episodes) {
      progressInput.value = modalMedia.episodes;
    }
  });

  /* Save */

  form.addEventListener("submit", event => {

    event.preventDefault();

    if (!modalMedia) return;

    let progress = parseInt(progressInput.value, 10);

    if (Number.isNaN(progress) || progress < 0) progress = 0;

    if (modalMedia.episodes) {
      progress = Math.min(progress, modalMedia.episodes);
    }

    let score = parseInt(scoreInput.value, 10);

    if (Number.isNaN(score) || score < 0) score = 0;

    score = Math.min(score, 10);

    saveListEntry(modalMedia, {
      status: statusInput.value,
      progress,
      score
    });

    closeModal();
    syncListUI();
  });

  /* Remove */

  removeButton.addEventListener("click", () => {

    if (!modalMedia) return;

    removeListEntry(modalMedia.id);

    closeModal();
    syncListUI();
  });

  /* Escape closes whichever modal is open */

  document.addEventListener("keydown", event => {

    if (event.key !== "Escape") return;

    if (overlay.classList.contains("is-open")) {
      closeModal();
    } else if ($("#characterModalOverlay").classList.contains("is-open")) {
      closeCharacterModal();
    }
  });

  /* "+1 EP" on the list strip */

  $("#listStrip").addEventListener("click", event => {
    if (event.target.closest("[data-step]")) stepMainProgress();
  });
}


/* =========================================================
   RENDER THE WHOLE PAGE
========================================================= */

function setupSectionAnimations() {

  const sections = $$(".content-section:not([hidden])");

  const revealAll = () => {
    sections.forEach(section => section.classList.add("is-visible"));
  };

  if (!("IntersectionObserver" in window)) {
    revealAll();
    return;
  }

  const observer = new IntersectionObserver(
    entries => {

      entries.forEach(entry => {

        if (entry.isIntersecting) {
          entry.target.classList.add("is-visible");
          observer.unobserve(entry.target);
        }
      });
    },
    {
      threshold: 0.06,
      rootMargin: "0px 0px -55px 0px"
    }
  );

  sections.forEach(section => observer.observe(section));

  /* Safety net: never leave a section invisible */

  setTimeout(() => {
    sections.forEach(section => {
      if (section.getBoundingClientRect().top < window.innerHeight) {
        section.classList.add("is-visible");
      }
    });
  }, 2500);
}

async function renderPage(media) {

  currentMedia = media;

  registerMedia(media);

  await renderHero(media);

  renderSynopsis(media);
  renderFacts(media);
  renderCharacters(media);

  const excluded = renderRelated(media);
  renderRecommendations(media, excluded);

  $("#viewSections").hidden = false;

  /* Needs a laid-out (visible) section to measure the text */

  layoutSynopsis();

  if (document.fonts?.ready) {
    document.fonts.ready.then(layoutSynopsis);
  }

  setupSectionAnimations();

  syncListUI();
}

async function loadPage() {

  showLoading();

  /* Artwork/details and your list load independently */

  const listPromise = loadListState().catch(error => {
    console.warn("AniList list state failed:", error);
  });

  let media;

  try {

    media = await fetchMedia(currentId);

  } catch (error) {

    console.error("Could not load this anime:", error);

    if (error.status === 404 || /not found/i.test(error.message)) {
      showMessage(
        "Anime not found",
        "AniList doesn't have an anime with this ID. Try finding it from Discover."
      );
    } else {
      showMessage(
        "Couldn't load this anime",
        `${error.message} Check your connection and try again.`,
        { retry: true }
      );
    }

    return;
  }

  await renderPage(media);

  await listPromise;

  syncListUI();
}


/* =========================================================
   INTERACTION
========================================================= */

function setupCarousels() {

  $$("[data-scroll]").forEach(button => {

    button.addEventListener("click", () => {

      const target = document.getElementById(button.dataset.scroll);

      if (!target) return;

      target.scrollBy({
        left: target.clientWidth * 0.72 * Number(button.dataset.direction),
        behavior: "smooth"
      });
    });
  });
}

/* Soft 3D tilt on the poster (fine pointers only) */

function setupPosterTilt() {

  const poster = $("#viewPoster");

  const allowed =
    window.matchMedia("(pointer: fine)").matches &&
    !window.matchMedia("(prefers-reduced-motion: reduce)").matches;

  if (!allowed) return;

  poster.addEventListener("pointermove", event => {

    const rect = poster.getBoundingClientRect();

    const x = (event.clientX - rect.left) / rect.width;
    const y = (event.clientY - rect.top) / rect.height;

    poster.classList.add("is-tilting");

    poster.style.setProperty("--ry", `${((x - .5) * 14).toFixed(2)}deg`);
    poster.style.setProperty("--rx", `${((.5 - y) * 12).toFixed(2)}deg`);
    poster.style.setProperty("--gx", `${(x * 100).toFixed(1)}%`);
    poster.style.setProperty("--gy", `${(y * 100).toFixed(1)}%`);
  });

  poster.addEventListener("pointerleave", () => {

    poster.classList.remove("is-tilting");

    poster.style.setProperty("--rx", "0deg");
    poster.style.setProperty("--ry", "0deg");
  });
}

function setupBackButton() {

  $("#backButton").addEventListener("click", event => {

    /* Go back to wherever the user came from; fall back to Discover */

    if (document.referrer && history.length > 1) {
      event.preventDefault();
      history.back();
    }
  });
}

function setupKeyboardShortcuts() {

  document.addEventListener("keydown", event => {

    if (!(event.ctrlKey || event.metaKey)) return;
    if (event.key.toLowerCase() !== "k") return;

    event.preventDefault();

    window.location.href = "search.html";
  });
}

function setupTheme() {

  const root = document.documentElement;
  const button = $("#themeToggle");

  let savedTheme = "dark";

  try {
    savedTheme = localStorage.getItem("anime-theme") || "dark";
  } catch {}

  root.dataset.theme = savedTheme;

  button.addEventListener("click", () => {

    const nextTheme = root.dataset.theme === "dark" ? "light" : "dark";

    root.dataset.theme = nextTheme;

    try {
      localStorage.setItem("anime-theme", nextTheme);
    } catch {}
  });
}

function setupSidebar() {

  const shell = $("#appShell");
  const sidebar = $("#sidebar");
  const button = $("#compactToggle");

  let compact = false;
  let leaveTimer = null;

  try {
    compact = localStorage.getItem("anime-sidebar-compact") === "true";
  } catch {}

  shell.classList.toggle("is-compact", compact);

  button.addEventListener("click", () => {

    clearTimeout(leaveTimer);

    shell.classList.remove("is-hover-expanded");
    shell.classList.toggle("is-compact");

    try {
      localStorage.setItem(
        "anime-sidebar-compact",
        String(shell.classList.contains("is-compact"))
      );
    } catch {}
  });

  sidebar.addEventListener("pointerenter", () => {

    if (!shell.classList.contains("is-compact")) return;

    clearTimeout(leaveTimer);

    shell.classList.add("is-hover-expanded");
  });

  sidebar.addEventListener("pointerleave", () => {

    clearTimeout(leaveTimer);

    leaveTimer = setTimeout(() => {
      shell.classList.remove("is-hover-expanded");
    }, 160);
  });
}


/* =========================================================
   INITIALIZE
========================================================= */

async function initializeView() {

  setupTheme();
  setupSidebar();
  setupCarousels();
  setupSynopsis();
  setupListModal();
  setupCharacterModal();
  setupPosterTilt();
  setupBackButton();
  setupKeyboardShortcuts();

  $("#viewRetry").addEventListener("click", loadPage);

  const raw = new URLSearchParams(location.search).get("id");
  const id = /^\d+$/.test(raw || "") ? parseInt(raw, 10) : NaN;

  if (!Number.isInteger(id) || id <= 0) {

    showMessage(
      "No anime selected",
      "Open an anime from Discover, your list or the home page and it will show up here."
    );

    return;
  }

  currentId = id;

  await loadPage();

  console.info("Anime detail page initialized.");
}

document.addEventListener("DOMContentLoaded", initializeView);
