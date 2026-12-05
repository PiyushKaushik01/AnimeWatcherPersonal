/* =========================================================
   ANIME — MY LIST
   Vanilla JavaScript + AniList GraphQL
========================================================= */

const ANILIST_ENDPOINT = "https://graphql.anilist.co";
const ANILIST_USERNAME = "VladSaora";

const LIST_CACHE_DURATION = 3 * 60 * 1000;

const LIST_EDITS_KEY = "anime-list-edits-v1";   // shared with Home + Discover
const LIST_MEDIA_KEY = "anime-list-media-v1";   // artwork/info for locally added entries
const LIST_CACHE_KEY = `anime-mylist-v1-${ANILIST_USERNAME}`;

const PAGE_SIZE = 48;
const SEARCH_DELAY = 120;
const ADD_SEARCH_DELAY = 380;

const ACTIVE_STATUSES = ["CURRENT", "REPEATING"];

const TABS = [
  {
    key: "watching", status: "CURRENT", label: "Watching",
    emptyTitle: "Nothing in progress",
    emptyText: "Start an anime and it will appear here."
  },
  {
    key: "planning", status: "PLANNING", label: "Planning",
    emptyTitle: "Your planning list is empty",
    emptyText: "Save anime you want to watch later."
  },
  {
    key: "completed", status: "COMPLETED", label: "Completed",
    emptyTitle: "No completed anime yet",
    emptyText: "Finished series will collect here."
  },
  {
    key: "paused", status: "PAUSED", label: "Paused",
    emptyTitle: "Nothing on hold",
    emptyText: "Anime you pause will show up here."
  },
  {
    key: "dropped", status: "DROPPED", label: "Dropped",
    emptyTitle: "Nothing dropped",
    emptyText: "Anime you stop watching will land here."
  },
  {
    key: "rewatching", status: "REPEATING", label: "Rewatching",
    emptyTitle: "Nothing being rewatched",
    emptyText: "Anime you rewatch will appear here."
  }
];

const TAB_BY_KEY = Object.fromEntries(TABS.map(tab => [tab.key, tab]));
const TAB_BY_STATUS = Object.fromEntries(TABS.map(tab => [tab.status, tab]));

const SORTS = [
  ["updated", "Recently updated"],
  ["title", "Title A–Z"],
  ["score", "My score"],
  ["average", "Average score"],
  ["release", "Newest release"]
];

const titleCollator = new Intl.Collator(undefined, {
  sensitivity: "base",
  numeric: true
});

const SORTERS = {
  updated: (a, b) => (b.entry.updatedAt || 0) - (a.entry.updatedAt || 0),
  title: (a, b) => titleCollator.compare(getTitle(a.media), getTitle(b.media)),
  score: (a, b) => (b.entry.score || 0) - (a.entry.score || 0),
  average: (a, b) => (b.media.averageScore || 0) - (a.media.averageScore || 0),
  release: (a, b) => (b.media.seasonYear || 0) - (a.media.seasonYear || 0)
};


/* =========================================================
   GRAPHQL
========================================================= */

const MEDIA_FIELDS = `
  fragment ListMediaFields on Media {
    id
    title {
      romaji
      english
      native
    }
    bannerImage
    coverImage {
      large
      extraLarge
    }
    genres
    episodes
    format
    seasonYear
    averageScore
  }
`;

/* Every entry on the list, all statuses (fetched in chunks of 500) */

const LIST_QUERY = `
  query MyAnimeList($userName: String!, $chunk: Int) {

    MediaListCollection(
      userName: $userName
      type: ANIME
      chunk: $chunk
      perChunk: 500
    ) {

      hasNextChunk

      lists {
        entries {
          mediaId
          status
          progress
          score(format: POINT_10)
          updatedAt

          media {
            ...ListMediaFields
          }
        }
      }
    }
  }

  ${MEDIA_FIELDS}
`;

const SEARCH_QUERY = `
  query AddSearch($search: String!) {

    Page(page: 1, perPage: 10) {
      media(
        type: ANIME
        search: $search
        sort: SEARCH_MATCH
        isAdult: false
      ) {
        ...ListMediaFields
      }
    }
  }

  ${MEDIA_FIELDS}
`;

const MEDIA_BY_ID_QUERY = `
  query MediaByIds($ids: [Int]) {

    Page(page: 1, perPage: 50) {
      media(id_in: $ids, type: ANIME) {
        ...ListMediaFields
      }
    }
  }

  ${MEDIA_FIELDS}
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

function formatLabel(media) {
  return media?.format ? media.format.replaceAll("_", " ") : "";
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

function readCache(key, duration) {
  try {
    const raw = localStorage.getItem(key);

    if (!raw) return null;

    const cached = JSON.parse(raw);

    if (Date.now() - cached.timestamp > duration) {
      localStorage.removeItem(key);
      return null;
    }

    return cached.data;

  } catch {
    return null;
  }
}

function writeCache(key, data) {
  try {
    localStorage.setItem(key, JSON.stringify({
      timestamp: Date.now(),
      data
    }));
  } catch (error) {
    console.warn("Could not cache your list:", error);
  }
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

    if (!response.ok) {
      throw new Error(
        payload?.errors?.[0]?.message ||
        `AniList returned HTTP ${response.status}`
      );
    }

    if (payload.errors?.length) {
      throw new Error(payload.errors[0].message);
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


/* =========================================================
   LIST STATE
   AniList list + local frontend-only edits.
   Same storage key and shape as Home and Discover, so a "+"
   pressed there shows up here and vice versa.
========================================================= */

const mediaIndex = new Map();                    // id -> media
let remoteList = new Map();                      // id -> { status, progress, score, updatedAt }
let localEdits = readJSON(LIST_EDITS_KEY, {});   // id -> entry | { removed: true }
let localMedia = readJSON(LIST_MEDIA_KEY, {});   // id -> media snapshot (local additions)

let allEntries = [];                             // [{ id, media, entry }]

function getMedia(id) {
  return mediaIndex.get(id) || localMedia[id] || null;
}

function getEntry(id) {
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

/*
  The one place list changes are saved. Later, this is where an
  AniList SaveMediaListEntry mutation can be added.
*/

function writeEntry(media, data) {

  const id = media.id;

  mediaIndex.set(id, media);

  localEdits[id] = {
    status: data.status,
    progress: data.progress,
    score: data.score,
    updatedAt: Math.floor(Date.now() / 1000)
  };

  if (!remoteList.has(id)) {
    localMedia[id] = slimMedia(media);
    writeJSON(LIST_MEDIA_KEY, localMedia);
  }

  writeJSON(LIST_EDITS_KEY, localEdits);
}

function removeEntry(id) {

  if (remoteList.has(id)) {
    localEdits[id] = { removed: true };
  } else {
    delete localEdits[id];
    delete localMedia[id];
    writeJSON(LIST_MEDIA_KEY, localMedia);
  }

  writeJSON(LIST_EDITS_KEY, localEdits);
}

function snapshotEdit(id) {
  return {
    edit: localEdits[id] ? { ...localEdits[id] } : undefined,
    media: localMedia[id]
  };
}

function restoreEdit(id, snapshot) {

  if (snapshot.edit) {
    localEdits[id] = snapshot.edit;
  } else {
    delete localEdits[id];
  }

  if (snapshot.media) {
    localMedia[id] = snapshot.media;
  } else {
    delete localMedia[id];
  }

  writeJSON(LIST_EDITS_KEY, localEdits);
  writeJSON(LIST_MEDIA_KEY, localMedia);
}

function applyRemote(entries) {

  remoteList = new Map();

  entries.forEach(item => {

    if (!item?.media || remoteList.has(item.mediaId)) return;

    mediaIndex.set(item.media.id, item.media);

    remoteList.set(item.mediaId, {
      status: item.status,
      progress: item.progress || 0,
      score: item.score || 0,
      updatedAt: item.updatedAt || 0
    });
  });
}

function refreshEntries() {

  const ids = new Set([
    ...remoteList.keys(),
    ...Object.keys(localEdits).map(Number)
  ]);

  allEntries = [];

  ids.forEach(id => {

    const entry = getEntry(id);
    const media = getMedia(id);

    if (!entry || !media) return;

    allEntries.push({
      id,
      media,
      entry: {
        ...entry,
        updatedAt: entry.updatedAt ?? remoteList.get(id)?.updatedAt ?? 0
      }
    });
  });
}

/* Entries added on other pages only store ids — fetch their artwork */

async function hydrateMissingMedia() {

  const missing = Object.keys(localEdits)
    .map(Number)
    .filter(id => !localEdits[id]?.removed && !getMedia(id));

  if (!missing.length) return;

  try {

    const data = await requestAniList(MEDIA_BY_ID_QUERY, {
      ids: missing.slice(0, 50)
    });

    (data.Page?.media || []).forEach(media => {
      mediaIndex.set(media.id, media);
      localMedia[media.id] = slimMedia(media);
    });

    writeJSON(LIST_MEDIA_KEY, localMedia);

  } catch (error) {
    console.warn("Could not load artwork for local entries:", error);
  }
}

async function fetchAllEntries() {

  const cached = readCache(LIST_CACHE_KEY, LIST_CACHE_DURATION);

  if (cached) return cached;

  const entries = [];

  let chunk = 1;
  let hasMore = true;

  while (hasMore && chunk <= 10) {

    const data = await requestAniList(LIST_QUERY, {
      userName: ANILIST_USERNAME,
      chunk
    });

    const collection = data.MediaListCollection;

    (collection?.lists || []).forEach(list => {
      (list.entries || []).forEach(entry => entries.push(entry));
    });

    hasMore = Boolean(collection?.hasNextChunk);
    chunk++;
  }

  writeCache(LIST_CACHE_KEY, entries);

  return entries;
}


/* =========================================================
   VIEW STATE (kept in the URL, like Discover)
========================================================= */

const state = {
  tab: "watching",
  query: "",
  genre: "",
  sort: "updated",
  visible: PAGE_SIZE,
  loaded: false,
  loadError: null
};

let currentList = [];

function readURLState() {

  const params = new URLSearchParams(location.search);

  if (TAB_BY_KEY[params.get("tab")]) state.tab = params.get("tab");
  if (SORTERS[params.get("sort")]) state.sort = params.get("sort");

  state.query = params.get("q") || "";
  state.genre = params.get("genre") || "";
}

function syncURL() {

  const params = new URLSearchParams();

  if (state.tab !== "watching") params.set("tab", state.tab);
  if (state.sort !== "updated") params.set("sort", state.sort);
  if (state.query) params.set("q", state.query);
  if (state.genre) params.set("genre", state.genre);

  const query = params.toString();

  try {
    history.replaceState(null, "", query ? `?${query}` : location.pathname);
  } catch {}
}


/* =========================================================
   FILTER + SORT
========================================================= */

function normalize(text) {
  return String(text || "").toLowerCase().trim();
}

function matchesFilters({ media, entry }) {

  if (entry.status !== TAB_BY_KEY[state.tab].status) return false;

  if (state.genre && !(media.genres || []).includes(state.genre)) {
    return false;
  }

  const query = normalize(state.query);

  if (query) {

    const haystack = normalize([
      media.title?.english,
      media.title?.romaji,
      media.title?.native
    ].join(" "));

    if (!haystack.includes(query)) return false;
  }

  return true;
}

function getVisibleEntries() {

  const sorter = SORTERS[state.sort];

  return allEntries
    .filter(matchesFilters)
    .sort((a, b) => sorter(a, b) || SORTERS.title(a, b));
}

function countInTab() {

  const status = TAB_BY_KEY[state.tab].status;

  return allEntries.filter(item => item.entry.status === status).length;
}


/* =========================================================
   CARDS
========================================================= */

const STAR_ICON = `
  <svg viewBox="0 0 24 24" aria-hidden="true">
    <path d="m12 2 3 7h7l-5.5 4.5 2 7.5L12 16.5 5.5 21l2-7.5L2 9h7z"/>
  </svg>
`;

function getSubtitle(media, entry) {

  const format = formatLabel(media);
  const total = media.episodes || 0;
  const progress = entry.progress || 0;

  let parts;

  if (entry.status === "PLANNING") {
    parts = [media.seasonYear, format];

  } else if (entry.status === "COMPLETED") {
    parts = [total ? `${total} eps` : "", format];

  } else {
    parts = [`EP ${progress}${total ? ` / ${total}` : ""}`, format];
  }

  return parts.filter(Boolean).join(" · ") || "Anime";
}

function createCard({ id, media, entry }, options = {}) {

  const {
    index = 0,
    animate = true,
    updated = false,
    fromPercent = 0
  } = options;

  const title = getTitle(media);
  const image = getImage(media);

  const total = media.episodes || 0;
  const progress = entry.progress || 0;

  const percent = total
    ? Math.min(100, (progress / total) * 100)
    : 0;

  const showBar =
    total > 0 &&
    progress > 0 &&
    entry.status !== "COMPLETED" &&
    entry.status !== "PLANNING";

  const canStep =
    ACTIVE_STATUSES.includes(entry.status) &&
    (!total || progress < total);

  return `
    <article
      class="anime-card list-card${animate ? "" : " no-anim"}${updated ? " is-updated" : ""}"
      data-card-id="${id}"
      data-percent="${percent.toFixed(1)}"
      style="animation-delay:${Math.min(index, 8) * 55}ms"
    >

      <div class="card-art${showBar ? " has-progress" : ""}">

        <a
          class="card-link"
          href="view.html?id=${encodeURIComponent(id)}"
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
            entry.score > 0
              ? `<span class="card-score" title="Your score">
                  ${STAR_ICON}
                  ${entry.score}
                </span>`
              : ""
          }

          <div class="card-overlay">
            <h3 class="card-title">${escapeHTML(title)}</h3>
            <p class="card-subtitle">${escapeHTML(getSubtitle(media, entry))}</p>
          </div>

          ${
            showBar
              ? `<div class="card-progress">
                   <span style="width:${percent}%;--from:${fromPercent}%"></span>
                 </div>`
              : ""
          }

        </a>

        <button
          class="card-list-btn"
          type="button"
          data-edit-id="${id}"
          data-state="edit"
          aria-label="Edit list entry"
          title="Edit list entry"
        >
          <svg class="icon-edit" viewBox="0 0 24 24" aria-hidden="true">
            <path d="M4 20h4L19 9l-4-4L4 16z"/>
            <path d="m13.5 6.5 4 4"/>
          </svg>
        </button>

        ${
          canStep
            ? `<button
                class="card-step-btn"
                type="button"
                data-step-id="${id}"
                aria-label="Mark one more episode watched"
                title="+1 episode"
              >+1</button>`
            : ""
        }

      </div>

    </article>
  `;
}


/* =========================================================
   GRID RENDERING
========================================================= */

const grid = () => $("#listGrid");

function renderSkeletons() {

  grid().innerHTML = Array.from({ length: 12 }, (_, i) => `
    <div class="skeleton-card" style="animation-delay:${i * 40}ms">
      <div class="skeleton-art"></div>
    </div>
  `).join("");
}

function renderEmpty(tabTotal) {

  const tab = TAB_BY_KEY[state.tab];

  if (state.loadError && !allEntries.length) {

    grid().innerHTML = `
      <div class="empty-state load-error">
        <div class="empty-state-icon">✦</div>
        <div>
          <h3>Couldn't load your AniList list</h3>
          <p>${escapeHTML(state.loadError)} Check that your list is public and try again.</p>
        </div>
        <button type="button" class="primary-button" data-action="retry">
          <span>Retry</span>
        </button>
      </div>
    `;

    return;
  }

  if (tabTotal === 0) {

    grid().innerHTML = `
      <div class="empty-state">
        <div class="empty-state-icon">✦</div>
        <div>
          <h3>${escapeHTML(tab.emptyTitle)}</h3>
          <p>${escapeHTML(tab.emptyText)}</p>
        </div>
        <button type="button" class="primary-button" data-action="add">
          <span>Add anime</span>
        </button>
      </div>
    `;

    return;
  }

  grid().innerHTML = `
    <div class="empty-state">
      <div class="empty-state-icon">✦</div>
      <div>
        <h3>No matches</h3>
        <p>Nothing in ${escapeHTML(tab.label)} fits your search or genre.</p>
      </div>
      <button type="button" class="primary-button" data-action="clear">
        <span>Clear filters</span>
      </button>
    </div>
  `;
}

function renderGrid({ animate = true } = {}) {

  if (!state.loaded) return;

  currentList = getVisibleEntries();

  const tabTotal = countInTab();

  if (!currentList.length) {
    renderEmpty(tabTotal);
  } else {
    grid().innerHTML = currentList
      .slice(0, state.visible)
      .map((item, index) => createCard(item, { index, animate }))
      .join("");
  }

  updateMeta(currentList.length, tabTotal);
  armSentinel();
}

/* Fade the grid out, swap content, fade back in */

let swapTimer = null;

function swapGrid() {

  if (!state.loaded) return;

  const element = grid();

  clearTimeout(swapTimer);

  element.classList.add("is-leaving");

  swapTimer = setTimeout(() => {
    renderGrid({ animate: true });
    element.classList.remove("is-leaving");
  }, 170);
}

function updateMeta(total, tabTotal) {

  const filtered = Boolean(state.query || state.genre);

  $("#clearFilters").hidden = !filtered;

  $("#resultCount").textContent = !state.loaded
    ? ""
    : filtered
      ? `${total} of ${tabTotal}`
      : `${total} anime`;
}


/* ---------- Incremental loading for big lists ---------- */

let sentinelObserver = null;

function setupSentinel() {

  const sentinel = $("#loadSentinel");

  if (!("IntersectionObserver" in window)) {
    state.visible = Infinity;
    return;
  }

  sentinelObserver = new IntersectionObserver(entries => {

    if (entries.some(entry => entry.isIntersecting)) {
      loadMore();
    }

  }, { rootMargin: "700px 0px" });

  sentinelObserver.observe(sentinel);
}

function armSentinel() {

  if (!sentinelObserver) return;

  const sentinel = $("#loadSentinel");

  sentinelObserver.unobserve(sentinel);
  sentinelObserver.observe(sentinel);
}

function loadMore() {

  if (!state.loaded || state.visible >= currentList.length) return;

  const start = state.visible;

  state.visible += PAGE_SIZE;

  grid().insertAdjacentHTML(
    "beforeend",
    currentList
      .slice(start, state.visible)
      .map((item, index) => createCard(item, { index }))
      .join("")
  );

  armSentinel();
}


/* =========================================================
   TABS
========================================================= */

function buildTabs() {

  const tabs = $("#statusTabs");
  const indicator = $("#tabIndicator");

  TABS.forEach(tab => {

    const button = document.createElement("button");

    button.type = "button";
    button.className = "status-tab";
    button.id = `tab-${tab.key}`;
    button.dataset.tab = tab.key;
    button.setAttribute("role", "tab");
    button.setAttribute("aria-controls", "listGrid");

    button.innerHTML = `
      <span class="tab-label">${tab.label}</span>
      <span class="tab-count"></span>
    `;

    tabs.insertBefore(button, indicator);
  });

  tabs.addEventListener("click", event => {

    const button = event.target.closest("[data-tab]");

    if (button) setTab(button.dataset.tab);
  });

  /* Arrow keys move between tabs */

  tabs.addEventListener("keydown", event => {

    if (event.key !== "ArrowLeft" && event.key !== "ArrowRight") return;

    const keys = TABS.map(tab => tab.key);
    const step = event.key === "ArrowRight" ? 1 : -1;
    const next = keys[(keys.indexOf(state.tab) + step + keys.length) % keys.length];

    event.preventDefault();

    setTab(next);

    $(`[data-tab="${next}"]`, tabs).focus();
  });

  updateTabsUI();

  window.addEventListener("resize", placeIndicator);

  if (document.fonts?.ready) {
    document.fonts.ready.then(placeIndicator);
  }
}

function updateTabsUI() {

  $$("#statusTabs [data-tab]").forEach(button => {

    const active = button.dataset.tab === state.tab;

    button.setAttribute("aria-selected", String(active));
    button.tabIndex = active ? 0 : -1;
  });

  $("#listGrid").setAttribute("aria-labelledby", `tab-${state.tab}`);

  placeIndicator();
}

function placeIndicator() {

  const tabs = $("#statusTabs");
  const indicator = $("#tabIndicator");
  const active = $('[aria-selected="true"]', tabs);

  if (!active) return;

  tabs.style.setProperty("--ind-x", `${active.offsetLeft}px`);
  tabs.style.setProperty("--ind-w", `${active.offsetWidth}px`);

  requestAnimationFrame(() => indicator.classList.add("is-ready"));

  /* Keep the active tab in view on narrow screens */

  if (tabs.scrollWidth > tabs.clientWidth) {
    tabs.scrollTo({
      left: active.offsetLeft - 24,
      behavior: "smooth"
    });
  }
}

function updateCounts(bump = false) {

  const counts = Object.fromEntries(TABS.map(tab => [tab.status, 0]));

  allEntries.forEach(({ entry }) => {
    if (counts[entry.status] != null) counts[entry.status]++;
  });

  TABS.forEach(tab => {

    const element = $(`[data-tab="${tab.key}"] .tab-count`);
    const next = String(counts[tab.status]);

    if (element.dataset.count === next) return;

    const hadValue = element.dataset.count !== undefined;

    element.dataset.count = next;
    element.textContent = next;

    if (bump && hadValue) {
      element.classList.remove("is-bump");
      void element.offsetWidth;
      element.classList.add("is-bump");
    }
  });

  placeIndicator();
}

function setTab(key) {

  if (!TAB_BY_KEY[key] || key === state.tab) return;

  state.tab = key;
  state.visible = PAGE_SIZE;

  updateTabsUI();
  syncURL();
  swapGrid();

  if (window.scrollY > 240) {
    window.scrollTo({ top: 0, behavior: "smooth" });
  }
}


/* =========================================================
   TOOLBAR — search, genre, sort
========================================================= */

function buildSortSelect() {

  const select = $("#sortSelect");

  select.innerHTML = SORTS
    .map(([value, label]) =>
      `<option value="${value}">${label}</option>`
    )
    .join("");

  select.value = state.sort;
}

function rebuildGenreSelect() {

  const select = $("#genreSelect");

  const genres = new Set();

  allEntries.forEach(({ media }) => {
    (media.genres || []).forEach(genre => genres.add(genre));
  });

  const sorted = [...genres].sort((a, b) => a.localeCompare(b));

  select.innerHTML =
    `<option value="">All genres</option>` +
    sorted
      .map(genre =>
        `<option value="${escapeHTML(genre)}">${escapeHTML(genre)}</option>`
      )
      .join("");

  if (state.genre && !genres.has(state.genre) && state.loaded) {
    state.genre = "";
  }

  select.value = state.genre;

  $("#genreField").classList.toggle("is-set", Boolean(select.value));
}

/* Shared by the page search and the add-anime search */

function bindSearchField({ field, input, clear, delay, onChange }) {

  let timer = null;

  const sync = () => {
    field.classList.toggle("has-value", input.value.length > 0);
  };

  input.addEventListener("input", () => {

    sync();

    clearTimeout(timer);
    timer = setTimeout(() => onChange(input.value.trim()), delay);
  });

  input.addEventListener("keydown", event => {

    if (event.key === "Escape" && input.value) {
      event.stopPropagation();
      input.value = "";
      sync();
      onChange("");
    }
  });

  clear.addEventListener("click", () => {

    input.value = "";
    sync();
    onChange("");
    input.focus();
  });

  sync();

  return { sync };
}

function setupToolbar() {

  const searchInput = $("#searchInput");

  const search = bindSearchField({
    field: $("#searchField"),
    input: searchInput,
    clear: $("#searchClear"),
    delay: SEARCH_DELAY,

    onChange(value) {
      state.query = value;
      state.visible = PAGE_SIZE;
      syncURL();
      renderGrid({ animate: false });
    }
  });

  searchInput.value = state.query;
  search.sync();

  $("#genreSelect").addEventListener("change", event => {
    state.genre = event.target.value;
    state.visible = PAGE_SIZE;
    $("#genreField").classList.toggle("is-set", Boolean(state.genre));
    syncURL();
    swapGrid();
  });

  $("#sortSelect").addEventListener("change", event => {
    state.sort = event.target.value;
    state.visible = PAGE_SIZE;
    syncURL();
    swapGrid();
  });

  $("#clearFilters").addEventListener("click", clearFilters);

  /* Ctrl/Cmd + K focuses search */

  document.addEventListener("keydown", event => {

    if (!(event.ctrlKey || event.metaKey)) return;
    if (event.key.toLowerCase() !== "k") return;

    event.preventDefault();

    searchInput.focus();
    searchInput.select();
  });
}

function clearFilters() {

  state.query = "";
  state.genre = "";
  state.visible = PAGE_SIZE;

  $("#searchInput").value = "";
  $("#searchField").classList.remove("has-value");

  $("#genreSelect").value = "";
  $("#genreField").classList.remove("is-set");

  syncURL();
  swapGrid();
}


/* =========================================================
   TOAST
========================================================= */

let toastTimer = null;
let toastAction = null;

function showToast(message, action = null) {

  const toast = $("#toast");

  toastAction = action?.run || null;

  toast.innerHTML = `
    <span>${escapeHTML(message)}</span>
    ${
      action
        ? `<button type="button" class="toast-action">${escapeHTML(action.label)}</button>`
        : ""
    }
  `;

  toast.classList.add("is-visible");

  clearTimeout(toastTimer);
  toastTimer = setTimeout(hideToast, 5200);
}

function hideToast() {
  $("#toast").classList.remove("is-visible");
  toastAction = null;
}

function setupToast() {

  $("#toast").addEventListener("click", event => {

    if (!event.target.closest(".toast-action")) return;

    const run = toastAction;

    hideToast();

    if (run) run();
  });
}


/* =========================================================
   CHANGING THE LIST
========================================================= */

/*
  Called after any change to an entry.
  - Still in this view  -> only that card is refreshed in place
                           (it never jumps away under the cursor)
  - Moved/removed       -> it animates out, then the grid refreshes
  - Newly arrived       -> grid refreshes and the card glows briefly
*/

function commitChange(id, { added = false } = {}) {

  refreshEntries();
  rebuildGenreSelect();
  updateCounts(true);

  const card = $(`[data-card-id="${id}"]`, grid());
  const item = allEntries.find(entry => entry.id === id);
  const stillHere = Boolean(item && matchesFilters(item));

  if (card && stillHere) {
    refreshCard(card, item);
    return;
  }

  if (card && !stillHere) {

    card.classList.add("is-leaving");

    setTimeout(() => {
      renderGrid({ animate: false });
    }, 260);

    return;
  }

  renderGrid({ animate: false });

  if (stillHere) {
    $(`[data-card-id="${id}"]`, grid())?.classList.add("is-new");
  }

}

function refreshCard(card, item) {

  const fromPercent = Number(card.dataset.percent) || 0;
  const hadFocus = card.contains(document.activeElement);
  const focusedStep = document.activeElement?.matches?.("[data-step-id]");

  card.outerHTML = createCard(item, {
    animate: false,
    updated: true,
    fromPercent
  });

  const next = $(`[data-card-id="${item.id}"]`, grid());

  if (hadFocus && next) {
    const target = focusedStep
      ? $("[data-step-id]", next)
      : $("[data-edit-id]", next);

    (target || $("[data-edit-id]", next))?.focus({ preventScroll: true });
  }

  updateMeta(currentList.length, countInTab());
}

function stepProgress(id) {

  const item = allEntries.find(entry => entry.id === id);

  if (!item) return;

  const { media, entry } = item;

  const total = media.episodes || 0;
  const next = (entry.progress || 0) + 1;

  if (total && next > total) return;

  const snapshot = snapshotEdit(id);
  const finishes = total > 0 && next >= total;

  writeEntry(media, {
    status: finishes ? "COMPLETED" : entry.status,
    progress: next,
    score: entry.score || 0
  });

  commitChange(id);

  if (finishes) {

    showToast(`Finished ${getTitle(media)} — moved to Completed`, {
      label: "Undo",
      run() {
        restoreEdit(id, snapshot);
        commitChange(id);
      }
    });
  }
}


/* =========================================================
   ADD / EDIT ENTRY MODAL (frontend only)
========================================================= */

let modalMedia = null;
let modalWasInList = false;
let modalReturnFocus = null;

function setupListModal() {

  const overlay = $("#listModalOverlay");
  const form = $("#listModalForm");

  const statusInput = $("#listStatusInput");
  const progressInput = $("#listProgressInput");
  const scoreInput = $("#listScoreInput");

  const removeButton = $("#listModalRemove");

  function openModal(media, defaultStatus = "PLANNING") {

    modalMedia = media;
    modalReturnFocus = document.activeElement;

    const entry = getEntry(media.id);

    modalWasInList = Boolean(entry);

    $("#listModalTitle").textContent = getTitle(media);
    $("#listModalEyebrow").textContent = entry ? "EDIT ENTRY" : "ADD TO LIST";

    const cover = $("#listModalCover");
    cover.src = media.bannerImage || getImage(media);
    cover.alt = "";

    statusInput.value = entry?.status || defaultStatus;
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

  /* Exposed so cards and the add-anime search can open it */

  openEditModal = openModal;
  closeEditModal = closeModal;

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

    const media = modalMedia;

    let progress = parseInt(progressInput.value, 10);

    if (Number.isNaN(progress) || progress < 0) progress = 0;

    if (media.episodes) {
      progress = Math.min(progress, media.episodes);
    }

    let score = parseInt(scoreInput.value, 10);

    if (Number.isNaN(score) || score < 0) score = 0;

    score = Math.min(score, 10);

    const status = statusInput.value;
    const added = !modalWasInList;

    writeEntry(media, { status, progress, score });

    closeModal();

    commitChange(media.id, { added });

    if (added && TAB_BY_STATUS[status].key !== state.tab) {

      const tab = TAB_BY_STATUS[status];

      showToast(`Added to ${tab.label}`, {
        label: "View",
        run: () => setTab(tab.key)
      });
    }
  });

  /* Remove (with undo) */

  removeButton.addEventListener("click", () => {

    if (!modalMedia) return;

    const media = modalMedia;
    const snapshot = snapshotEdit(media.id);

    removeEntry(media.id);

    closeModal();

    commitChange(media.id);

    showToast(`Removed ${getTitle(media)}`, {
      label: "Undo",
      run() {
        restoreEdit(media.id, snapshot);
        commitChange(media.id, { added: true });
      }
    });
  });
}

let openEditModal = () => {};
let closeEditModal = () => {};


/* =========================================================
   ADD ANIME — search AniList, then pick one
========================================================= */

let addResultMap = new Map();
let addSearchToken = 0;

function setupAddModal() {

  const overlay = $("#addModalOverlay");
  const input = $("#addSearchInput");
  const results = $("#addResults");

  let returnFocus = null;

  const hint = (text, pulse = false) => {
    results.innerHTML =
      `<p class="add-hint${pulse ? " is-pulse" : ""}">${escapeHTML(text)}</p>`;
  };

  function open() {

    returnFocus = document.activeElement;

    input.value = "";
    $("#addSearchField").classList.remove("has-value");

    addSearchToken++;
    hint("Search AniList to add something to your list.");

    overlay.classList.add("is-open");

    setTimeout(() => input.focus(), 60);
  }

  function close() {

    overlay.classList.remove("is-open");

    if (returnFocus && document.contains(returnFocus)) {
      returnFocus.focus({ preventScroll: true });
    }
  }

  async function search(query) {

    const token = ++addSearchToken;

    if (query.length < 2) {
      hint("Search AniList to add something to your list.");
      return;
    }

    hint("Searching…", true);

    try {

      const data = await requestAniList(SEARCH_QUERY, { search: query });

      if (token !== addSearchToken) return;

      const list = data.Page?.media || [];

      if (!list.length) {
        hint(`No results for “${query}”.`);
        return;
      }

      addResultMap = new Map(list.map(media => [media.id, media]));

      results.innerHTML = list.map((media, index) => {

        const entry = getEntry(media.id);
        const tab = entry ? TAB_BY_STATUS[entry.status] : null;

        const meta = [
          formatLabel(media),
          media.seasonYear,
          media.episodes ? `${media.episodes} eps` : ""
        ].filter(Boolean).join(" · ");

        return `
          <button
            type="button"
            class="result-row"
            data-result-id="${media.id}"
            style="animation-delay:${index * 35}ms"
          >
            <img
              class="result-thumb"
              src="${escapeHTML(media.coverImage?.large || "")}"
              alt=""
              loading="lazy"
            >

            <span class="result-copy">
              <span class="result-title">${escapeHTML(getTitle(media))}</span>
              <span class="result-meta">${escapeHTML(meta || "Anime")}</span>
            </span>

            ${
              tab
                ? `<span class="result-tag">${tab.label}</span>`
                : `<span class="result-add">
                    <svg viewBox="0 0 24 24" aria-hidden="true">
                      <path d="M12 5v14M5 12h14"/>
                    </svg>
                  </span>`
            }
          </button>
        `;
      }).join("");

    } catch (error) {

      if (token !== addSearchToken) return;

      hint(`Search failed: ${error.message}`);
    }
  }

  bindSearchField({
    field: $("#addSearchField"),
    input,
    clear: $("#addSearchClear"),
    delay: ADD_SEARCH_DELAY,
    onChange: search
  });

  results.addEventListener("click", event => {

    const row = event.target.closest("[data-result-id]");

    if (!row) return;

    const media = addResultMap.get(Number(row.dataset.resultId));

    if (!media) return;

    mediaIndex.set(media.id, mediaIndex.get(media.id) || media);

    /* Don't hand focus back to the add button — the edit modal takes over */
    returnFocus = null;

    close();

    openEditModal(media, TAB_BY_KEY[state.tab].status);
  });

  $("#addModalClose").addEventListener("click", close);

  overlay.addEventListener("click", event => {
    if (event.target === overlay) close();
  });

  $("#addButton").addEventListener("click", open);

  openAddModal = open;
  closeAddModal = close;
}

let openAddModal = () => {};
let closeAddModal = () => {};


/* =========================================================
   GRID INTERACTION
========================================================= */

function setupGridEvents() {

  grid().addEventListener("click", event => {

    const edit = event.target.closest("[data-edit-id]");

    if (edit) {

      const media = getMedia(Number(edit.dataset.editId));

      if (media) openEditModal(media);

      return;
    }

    const step = event.target.closest("[data-step-id]");

    if (step) {
      stepProgress(Number(step.dataset.stepId));
      return;
    }

    const action = event.target.closest("[data-action]")?.dataset.action;

    if (action === "add") openAddModal();
    if (action === "clear") clearFilters();
    if (action === "retry") loadList(true);
  });

  /* Escape closes whichever modal is open */

  document.addEventListener("keydown", event => {

    if (event.key !== "Escape") return;

    if ($("#listModalOverlay").classList.contains("is-open")) {
      closeEditModal();
    } else if ($("#addModalOverlay").classList.contains("is-open")) {
      closeAddModal();
    }
  });
}


/* =========================================================
   LOAD THE LIST
========================================================= */

async function loadList(force = false) {

  state.loaded = false;
  state.loadError = null;

  if (force) {
    try {
      localStorage.removeItem(LIST_CACHE_KEY);
    } catch {}
  }

  $("#resultCount").textContent = "";
  renderSkeletons();

  try {

    applyRemote(await fetchAllEntries());

  } catch (error) {

    console.error("Could not load the AniList list:", error);

    state.loadError = error.message;
  }

  await hydrateMissingMedia();

  state.loaded = true;

  refreshEntries();
  rebuildGenreSelect();
  updateCounts(false);
  renderGrid({ animate: true });

  /* AniList failed but local entries exist — still usable */

  if (state.loadError && allEntries.length) {

    showToast("Couldn't reach AniList — showing local changes only", {
      label: "Retry",
      run: () => loadList(true)
    });
  }
}


/* =========================================================
   THEME + SIDEBAR (same behaviour as every page)
========================================================= */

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

async function initializeMyList() {

  setupTheme();
  setupSidebar();

  readURLState();

  buildTabs();
  buildSortSelect();
  setupToolbar();
  setupToast();
  setupListModal();
  setupAddModal();
  setupGridEvents();
  setupSentinel();

  await loadList();

  console.info("My List initialized.");
}

document.addEventListener("DOMContentLoaded", initializeMyList);
