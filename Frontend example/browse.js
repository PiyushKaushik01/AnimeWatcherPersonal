/* =========================================================
   ANIME — DISCOVER PAGE
   Vanilla JavaScript + AniList GraphQL
========================================================= */

const ANILIST_ENDPOINT = "https://graphql.anilist.co";
const ANILIST_USERNAME = "VladSaora";

const LIST_CACHE_DURATION = 3 * 60 * 1000;
const RESULT_CACHE_DURATION = 5 * 60 * 1000;

const LIST_EDITS_KEY = "anime-list-edits-v1";   // shared with Home
const LIST_MEDIA_KEY = "anime-list-media-v1";   // artwork for locally added entries

const PER_PAGE = 24;
const SEARCH_DELAY = 420;

const DEFAULT_SORT = "TRENDING_DESC";


/* =========================================================
   OPTION LISTS
========================================================= */

const GENRES = [
  "Action", "Adventure", "Comedy", "Drama", "Ecchi", "Fantasy",
  "Horror", "Mahou Shoujo", "Mecha", "Music", "Mystery",
  "Psychological", "Romance", "Sci-Fi", "Slice of Life", "Sports",
  "Supernatural", "Thriller"
];

const STATUSES = [
  ["RELEASING", "Airing"], ["FINISHED", "Finished"],
  ["NOT_YET_RELEASED", "Upcoming"], ["HIATUS", "Hiatus"],
  ["CANCELLED", "Cancelled"]
];

const SEASONS = [
  ["WINTER", "Winter"], ["SPRING", "Spring"],
  ["SUMMER", "Summer"], ["FALL", "Fall"]
];

const COUNTRIES = [
  ["JP", "Japan"], ["KR", "South Korea"], ["CN", "China"], ["TW", "Taiwan"]
];

const SOURCES = [
  ["ORIGINAL", "Original"], ["MANGA", "Manga"],
  ["LIGHT_NOVEL", "Light novel"], ["WEB_NOVEL", "Web novel"],
  ["NOVEL", "Novel"], ["VISUAL_NOVEL", "Visual novel"],
  ["VIDEO_GAME", "Video game"], ["OTHER", "Other"]
];

const SCORES = ["5", "6", "7", "7.5", "8", "8.5"];

/* Trending is the default, so it isn't listed here */

const SORTS = [
  ["POPULARITY_DESC", "Popularity"],
  ["SCORE_DESC", "Highest rated"],
  ["FAVOURITES_DESC", "Most favourited"],
  ["START_DATE_DESC", "Newest"],
  ["START_DATE", "Oldest"],
  ["TITLE_ROMAJI", "Title A–Z"]
];

const SELECT_BINDINGS = {
  genreSelect: "genre",
  yearSelect: "year",
  seasonSelect: "season",
  sortSelect: "sort"
};

const URL_KEYS = {
  search: "q",
  genre: "genre",
  year: "year",
  season: "season",
  sort: "sort",
  studio: "studio",
  status: "status",
  country: "country",
  source: "source",
  minScore: "score"
};

const FALLBACK_COLORS = ["#5B7FD6", "#9B6BD6", "#D66B9B", "#4FB5C9"];


/* =========================================================
   GRAPHQL QUERIES
========================================================= */

const BROWSE_FIELDS = `
  fragment BrowseMediaFields on Media {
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
      color
    }

    season
    seasonYear
    format
    status
    episodes
    averageScore
    genres
    countryOfOrigin
    source
    isAdult
  }
`;

const BROWSE_QUERY = `
  query Browse(
    $page: Int!
    $perPage: Int!
    $search: String
    $genre: String
    $seasonYear: Int
    $season: MediaSeason
    $status: MediaStatus
    $country: CountryCode
    $source: MediaSource
    $minScore: Int
    $sort: [MediaSort]
  ) {
    Page(page: $page, perPage: $perPage) {
      pageInfo {
        total
        hasNextPage
      }

      media(
        type: ANIME
        isAdult: false
        search: $search
        genre: $genre
        seasonYear: $seasonYear
        season: $season
        status: $status
        countryOfOrigin: $country
        source: $source
        averageScore_greater: $minScore
        sort: $sort
      ) {
        ...BrowseMediaFields
      }
    }
  }

  ${BROWSE_FIELDS}
`;

/* AniList cannot filter the main listing by studio,
   so a studio search fetches that studio's own catalogue. */

const STUDIO_QUERY = `
  query StudioCatalogue(
    $search: String!
    $page: Int!
    $perPage: Int!
    $sort: [MediaSort]
  ) {
    Studio(search: $search) {
      id
      name

      media(page: $page, perPage: $perPage, sort: $sort, isMain: true) {
        pageInfo {
          hasNextPage
        }

        nodes {
          ...BrowseMediaFields
        }
      }
    }
  }

  ${BROWSE_FIELDS}
`;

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

const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));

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

function labelFor(list, value) {
  return list.find(([v]) => v === value)?.[1] || value;
}

const CURRENT_YEAR = new Date().getFullYear();


/* =========================================================
   LOCAL CACHE + ANILIST REQUEST
========================================================= */

const memoryCache = new Map();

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
    console.warn("Could not save AniList cache:", error);
  }
}

/*
  persist = true  -> localStorage (used for the AniList list state)
  persist = false -> in-memory only (browse results; switching
                     filters back and forth becomes instant)
*/

async function requestAniList(query, variables = {}, cacheKey = null, cacheDuration = 0, persist = false) {

  if (cacheKey && cacheDuration) {

    if (persist) {
      const cached = readCache(cacheKey, cacheDuration);
      if (cached) return cached;
    } else {
      const hit = memoryCache.get(cacheKey);

      if (hit && Date.now() - hit.time < cacheDuration) {
        return hit.data;
      }
    }
  }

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

    if (response.status === 429) {
      throw new Error("AniList is limiting requests right now. Wait a few seconds and try again.");
    }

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

    if (cacheKey && cacheDuration) {
      if (persist) {
        writeCache(cacheKey, payload.data);
      } else {
        memoryCache.set(cacheKey, { time: Date.now(), data: payload.data });
      }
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
   LIST STATE (AniList list + local frontend-only edits)
   Same storage key as the home page.
========================================================= */

const mediaIndex = new Map();
let remoteList = new Map();
let localEdits = readLocalEdits();
let localMedia = readLocalMedia();

function registerMedia(media) {
  if (media?.id != null) mediaIndex.set(media.id, media);
}

function readLocalEdits() {
  try {
    return JSON.parse(localStorage.getItem(LIST_EDITS_KEY)) || {};
  } catch {
    return {};
  }
}

function writeLocalEdits() {
  try {
    localStorage.setItem(LIST_EDITS_KEY, JSON.stringify(localEdits));
  } catch {}
}

function getListEntry(id) {
  const local = localEdits[id];

  if (local) return local.removed ? null : local;

  return remoteList.get(id) || null;
}

function readLocalMedia() {
  try {
    return JSON.parse(localStorage.getItem(LIST_MEDIA_KEY)) || {};
  } catch {
    return {};
  }
}

function writeLocalMedia() {
  try {
    localStorage.setItem(LIST_MEDIA_KEY, JSON.stringify(localMedia));
  } catch {}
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
    writeLocalMedia();
  }

  writeLocalEdits();
}

function removeListEntry(id) {
  if (remoteList.has(id)) {
    localEdits[id] = { removed: true };
  } else {
    delete localEdits[id];
    delete localMedia[id];
    writeLocalMedia();
  }

  writeLocalEdits();
}

function applyListState(data) {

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

function syncListButtons() {

  $$("[data-list-id]").forEach(button => {

    const entry = getListEntry(Number(button.dataset.listId));
    const label = entry ? "Edit list entry" : "Add to list";

    button.dataset.state = entry ? "edit" : "add";
    button.setAttribute("aria-label", label);
    button.title = label;

  });
}

async function loadListState() {

  try {

    const data = await requestAniList(
      LIST_STATE_QUERY,
      { userName: ANILIST_USERNAME },
      `anime-list-state-${ANILIST_USERNAME}`,
      LIST_CACHE_DURATION,
      true
    );

    applyListState(data);
    syncListButtons();

  } catch (error) {
    console.warn("AniList list state failed:", error);
  }
}


/* =========================================================
   STATE
========================================================= */

const state = {
  search: "",
  genre: "",
  year: "",
  season: "",
  sort: "",

  studio: "",
  status: "",
  country: "",
  source: "",
  minScore: "",

  page: 1,
  items: [],
  seen: new Set(),
  hasNext: false,
  total: null,
  studioName: "",
  loading: false,
  token: 0
};

function advancedChips() {

  const chips = [];

  if (state.studio) {
    chips.push({ key: "studio", label: `Studio: ${state.studio}` });
  }

  if (state.status) {
    chips.push({ key: "status", label: labelFor(STATUSES, state.status) });
  }

  if (state.country) {
    chips.push({ key: "country", label: labelFor(COUNTRIES, state.country) });
  }

  if (state.source) {
    chips.push({ key: "source", label: `Source: ${labelFor(SOURCES, state.source)}` });
  }

  if (state.minScore) {
    chips.push({ key: "minScore", label: `Score ${state.minScore}+` });
  }

  return chips;
}

function hasAnyFilter() {
  return Boolean(
    state.search ||
    state.genre ||
    state.year ||
    state.season ||
    state.sort ||
    advancedChips().length
  );
}


/* =========================================================
   QUERY BUILDING + FETCHING
========================================================= */

function effectiveSort() {
  return (
    state.sort ||
    (state.search ? "SEARCH_MATCH" : DEFAULT_SORT)
  );
}

function buildVariables(page) {

  const variables = {
    page,
    perPage: PER_PAGE,
    search: state.search || null,
    genre: state.genre || null,
    seasonYear: state.year ? Number(state.year) : null,
    season: state.season || null,
    status: state.status || null,
    country: state.country || null,
    source: state.source || null,
    minScore: state.minScore ? Math.round(Number(state.minScore) * 10) - 1 : null,
    sort: [effectiveSort()]
  };

  /* AniList treats an explicit null as an active filter,
     so unset filters must be left out entirely. */

  Object.keys(variables).forEach(key => {
    if (variables[key] === null) delete variables[key];
  });

  return variables;
}

/* Client-side version of the filters (used for studio mode) */

function matchesFilters(media) {

  if (media.isAdult) return false;

  if (state.genre && !media.genres?.includes(state.genre)) return false;
  if (state.year && media.seasonYear !== Number(state.year)) return false;
  if (state.season && media.season !== state.season) return false;
  if (state.status && media.status !== state.status) return false;
  if (state.country && media.countryOfOrigin !== state.country) return false;
  if (state.source && media.source !== state.source) return false;

  if (state.minScore && (media.averageScore || 0) < Number(state.minScore) * 10) {
    return false;
  }

  if (state.search) {
    const needle = state.search.toLowerCase();

    const haystack = [
      media.title?.english,
      media.title?.romaji,
      media.title?.native
    ].filter(Boolean).join(" ").toLowerCase();

    if (!haystack.includes(needle)) return false;
  }

  return true;
}

async function fetchCatalogueResults(page) {

  const variables = buildVariables(page);

  const data = await requestAniList(
    BROWSE_QUERY,
    variables,
    `browse:${JSON.stringify(variables)}`,
    RESULT_CACHE_DURATION
  );

  const result = data.Page;

  return {
    items: result.media || [],
    hasNext: result.pageInfo.hasNextPage,
    total: result.pageInfo.total,
    nextPage: page + 1
  };
}

async function fetchStudioResults(page) {

  let sort = effectiveSort();

  if (sort === "SEARCH_MATCH") sort = "POPULARITY_DESC";

  const items = [];
  const missing = {
    items: [],
    hasNext: false,
    total: 0,
    nextPage: page,
    studioMissing: true
  };

  let current = page;
  let hasNext = true;
  let name = "";
  let tries = 0;

  try {

    /* Keep reading studio pages until enough items survive the filters */

    while (items.length < 12 && hasNext && tries < 4) {

      const variables = {
        search: state.studio,
        page: current,
        perPage: 50,
        sort: [sort]
      };

      const data = await requestAniList(
        STUDIO_QUERY,
        variables,
        `studio:${JSON.stringify(variables)}`,
        RESULT_CACHE_DURATION
      );

      const studio = data.Studio;

      if (!studio) return missing;

      name = studio.name;

      items.push(...(studio.media?.nodes || []).filter(matchesFilters));

      hasNext = Boolean(studio.media?.pageInfo?.hasNextPage);

      current++;
      tries++;
    }

  } catch (error) {

    if (/not found/i.test(error.message)) return missing;

    throw error;
  }

  return {
    items,
    hasNext,
    total: null,
    nextPage: current,
    studioName: name
  };
}

function fetchResults(page) {
  return state.studio ? fetchStudioResults(page) : fetchCatalogueResults(page);
}


/* =========================================================
   CARDS
========================================================= */

function createAnimeCard(media, index = 0) {

  const title = getTitle(media);
  const image = getImage(media);

  const score = media.averageScore
    ? (media.averageScore / 10).toFixed(1)
    : "";

  const entry = getListEntry(media.id);
  const listLabel = entry ? "Edit list entry" : "Add to list";

  const subtitle = [
    media.seasonYear,
    media.format?.replaceAll("_", " ")
  ].filter(Boolean).join(" · ");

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
            <p class="card-subtitle">${escapeHTML(subtitle || "Anime")}</p>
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

function cardsHTML(items) {
  return items.map((media, index) => createAnimeCard(media, index)).join("");
}

function skeletonHTML(count = 12) {
  return Array.from({ length: count }, (_, index) => `
    <div class="skeleton-card" style="animation-delay:${Math.min(index, 8) * 45}ms">
      <div class="skeleton-art"></div>
    </div>
  `).join("");
}

function renderGridMessage(title, description, action = null) {

  const grid = $("#animeGrid");

  grid.innerHTML = `
    <div class="empty-state">

      <div class="empty-state-icon">✦</div>

      <div>
        <h3>${escapeHTML(title)}</h3>
        <p>${escapeHTML(description)}</p>
      </div>

      ${
        action
          ? `<button type="button" class="primary-button" data-action="${action.key}">
               <span>${escapeHTML(action.label)}</span>
             </button>`
          : ""
      }

    </div>
  `;

  grid.classList.remove("is-leaving");
}


/* =========================================================
   AURORA BACKDROP
   Orb colours come from the cover colours of the results.
========================================================= */

function setBackdrop() {

  const host = $("#discoverBackdrop");

  if (!host) return;

  const picked = [];

  for (const media of state.items) {

    const color = (media.coverImage?.color || "").toLowerCase();

    if (/^#[0-9a-f]{6}$/.test(color) && !picked.includes(color)) {
      picked.push(color);
    }

    if (picked.length === 4) break;
  }

  FALLBACK_COLORS.forEach(color => {
    if (picked.length < 4 && !picked.includes(color.toLowerCase())) {
      picked.push(color);
    }
  });

  picked.forEach((color, index) => {
    host.style.setProperty(`--o${index + 1}`, color);
  });
}

/* Soft light that eases toward the pointer */

function setupBackdropLight() {

  const host = $("#discoverBackdrop");

  if (!host || !window.matchMedia("(pointer: fine)").matches) return;

  let targetX = window.innerWidth * .5;
  let targetY = window.innerHeight * .3;
  let x = targetX;
  let y = targetY;
  let frame = 0;

  const step = () => {

    x += (targetX - x) * .08;
    y += (targetY - y) * .08;

    host.style.setProperty("--mx", `${x.toFixed(1)}px`);
    host.style.setProperty("--my", `${y.toFixed(1)}px`);

    if (Math.abs(targetX - x) + Math.abs(targetY - y) > .5) {
      frame = requestAnimationFrame(step);
    } else {
      frame = 0;
    }
  };

  window.addEventListener("pointermove", event => {

    targetX = event.clientX;
    targetY = event.clientY;

    if (!frame) frame = requestAnimationFrame(step);

  }, { passive: true });
}


/* =========================================================
   UI SYNC (controls, chips, count, URL)
========================================================= */

function setSelectValue(select, value) {

  select.value = value;

  /* value not in the list (e.g. odd URL param) -> fall back to placeholder */
  if (select.value !== value) select.value = "";

  select.closest(".select-field")?.classList.toggle("is-set", Boolean(select.value));
}

function syncControls() {

  Object.entries(SELECT_BINDINGS).forEach(([id, key]) => {
    setSelectValue($(`#${id}`), state[key]);
  });
}

function renderMeta() {

  const count = $("#resultCount");

  if (!state.items.length) {
    count.textContent = "";
  } else if (state.total != null) {
    count.textContent = `${state.total.toLocaleString()} anime`;
  } else {
    count.textContent =
      `${state.items.length}${state.hasNext ? "+" : ""} anime` +
      (state.studioName ? ` · ${state.studioName}` : "");
  }

  const chips = advancedChips();

  $("#chipRow").innerHTML = chips
    .map(chip => `
      <button type="button" class="chip" data-chip="${chip.key}" title="Remove filter">
        ${escapeHTML(chip.label)}
        <svg viewBox="0 0 24 24" aria-hidden="true">
          <path d="M6 6l12 12M18 6 6 18"/>
        </svg>
      </button>
    `)
    .join("");

  const badge = $("#filterBadge");

  badge.hidden = chips.length === 0;
  badge.textContent = chips.length;

  $("#clearFilters").hidden = !hasAnyFilter();
}

function writeURL() {

  const params = new URLSearchParams();

  Object.entries(URL_KEYS).forEach(([key, param]) => {
    if (state[key]) params.set(param, state[key]);
  });

  const query = params.toString();

  try {
    history.replaceState(null, "", query ? `?${query}` : location.pathname);
  } catch {
    /* file:// pages can refuse history updates — harmless */
  }
}

function readURL() {

  const params = new URLSearchParams(location.search);

  const pick = (list, value) =>
    list.some(([v]) => v === value) ? value : "";

  state.search = (params.get(URL_KEYS.search) || "").trim();
  state.studio = (params.get(URL_KEYS.studio) || "").trim();

  const genre = params.get(URL_KEYS.genre);
  state.genre = GENRES.includes(genre) ? genre : "";

  const year = params.get(URL_KEYS.year);
  state.year = /^\d{4}$/.test(year || "") ? year : "";

  state.season = pick(SEASONS, params.get(URL_KEYS.season));
  state.sort = pick(SORTS, params.get(URL_KEYS.sort));
  state.status = pick(STATUSES, params.get(URL_KEYS.status));
  state.country = pick(COUNTRIES, params.get(URL_KEYS.country));
  state.source = pick(SOURCES, params.get(URL_KEYS.source));

  const score = params.get(URL_KEYS.minScore);
  state.minScore = SCORES.includes(score) ? score : "";
}

function updateUI() {
  syncControls();
  renderMeta();
  writeURL();
}


/* =========================================================
   RESULTS — loading, rendering, infinite scroll
========================================================= */

function setSentinel(mode) {

  const element = $("#loadSentinel");

  element.dataset.mode = mode;

  if (mode === "loading") {
    element.innerHTML = '<span class="spinner" role="status" aria-label="Loading more"></span>';
  } else if (mode === "end") {
    element.innerHTML = '<span class="end-note">That\'s everything.</span>';
  } else if (mode === "error") {
    element.innerHTML = '<button type="button" class="load-retry">Couldn\'t load more — try again</button>';
  } else {
    element.innerHTML = "";
  }
}

function refreshSentinel() {

  if (state.hasNext) {
    setSentinel("idle");
  } else {
    setSentinel(state.items.length > PER_PAGE ? "end" : "hidden");
  }

  recheckSentinel();
}

let sentinelObserver = null;

function setupInfiniteScroll() {

  const sentinel = $("#loadSentinel");

  if (!("IntersectionObserver" in window)) return;

  sentinelObserver = new IntersectionObserver(
    entries => {
      if (entries.some(entry => entry.isIntersecting)) loadMore();
    },
    { rootMargin: "0px 0px 700px 0px" }
  );

  sentinelObserver.observe(sentinel);

  sentinel.addEventListener("click", event => {

    if (event.target.closest(".load-retry")) loadMore();

  });
}

/* Re-observing makes the observer report the current state again,
   so a short page keeps filling until the sentinel is off-screen. */

function recheckSentinel() {

  if (!sentinelObserver) return;

  const sentinel = $("#loadSentinel");

  sentinelObserver.unobserve(sentinel);
  sentinelObserver.observe(sentinel);
}

function applyResult(result, replace) {

  const fresh = result.items.filter(media => !state.seen.has(media.id));

  fresh.forEach(media => {
    state.seen.add(media.id);
    state.items.push(media);
    registerMedia(media);
  });

  state.hasNext = result.hasNext;
  state.page = result.nextPage;
  state.total = result.total;

  if (result.studioName) state.studioName = result.studioName;

  const grid = $("#animeGrid");

  if (replace) {

    if (result.studioMissing) {

      renderGridMessage(
        "No studio found",
        `Nothing on AniList matches “${state.studio}”.`,
        { key: "clear", label: "Clear filters" }
      );

    } else if (!fresh.length) {

      renderGridMessage(
        "Nothing matches these filters",
        "Try a different search, or loosen a filter or two.",
        hasAnyFilter() ? { key: "clear", label: "Clear filters" } : null
      );

    } else {

      grid.innerHTML = cardsHTML(fresh);
      grid.classList.remove("is-leaving");
    }

    setBackdrop();

  } else if (fresh.length) {

    grid.insertAdjacentHTML("beforeend", cardsHTML(fresh));
  }

  renderMeta();
  refreshSentinel();
}

let firstLoad = true;

async function reload() {

  const token = ++state.token;

  state.page = 1;
  state.items = [];
  state.seen = new Set();
  state.hasNext = false;
  state.total = null;
  state.studioName = "";
  state.loading = true;

  updateUI();
  setSentinel("hidden");

  const grid = $("#animeGrid");

  let wait = Promise.resolve();

  if (firstLoad) {

    grid.innerHTML = skeletonHTML();

  } else {

    grid.classList.add("is-leaving");
    wait = sleep(220);
  }

  firstLoad = false;

  let result = null;
  let failure = null;
  let settled = false;

  const request = fetchResults(1)
    .then(value => { result = value; })
    .catch(error => { failure = error; })
    .finally(() => { settled = true; });

  await wait;

  if (token !== state.token) return;

  /* Old results have faded out — show skeletons while the data is on its way */

  if (!settled) {
    grid.innerHTML = skeletonHTML();
    grid.classList.remove("is-leaving");
  }

  await request;

  if (token !== state.token) return;

  state.loading = false;

  if (failure) {

    console.error("Discover loading failed:", failure);

    renderGridMessage(
      "Couldn't load anime",
      failure.message,
      { key: "retry", label: "Try again" }
    );

    renderMeta();
    return;
  }

  applyResult(result, true);
}

async function loadMore() {

  if (state.loading || !state.hasNext) return;

  const token = state.token;

  state.loading = true;

  setSentinel("loading");

  try {

    const result = await fetchResults(state.page);

    if (token !== state.token) return;

    state.loading = false;

    applyResult(result, false);

  } catch (error) {

    if (token !== state.token) return;

    console.error("Loading more failed:", error);

    state.loading = false;

    setSentinel("error");
  }
}


/* =========================================================
   SEARCH + BASIC FILTERS
========================================================= */

function fillSelect(select, placeholder, options) {

  select.innerHTML =
    `<option value="">${escapeHTML(placeholder)}</option>` +
    options
      .map(([value, label]) =>
        `<option value="${escapeHTML(value)}">${escapeHTML(label)}</option>`
      )
      .join("");
}

function setupSelects() {

  const years = [];

  for (let year = CURRENT_YEAR + 1; year >= 1970; year--) {
    years.push([String(year), String(year)]);
  }

  fillSelect($("#genreSelect"), "Genre", GENRES.map(genre => [genre, genre]));
  fillSelect($("#yearSelect"), "Year", years);
  fillSelect($("#seasonSelect"), "Season", SEASONS);
  fillSelect(
    $("#sortSelect"),
    "Sort: Trending",
    SORTS.map(([value, label]) => [value, `Sort: ${label}`])
  );

  fillSelect($("#filterStatus"), "Any status", STATUSES);
  fillSelect($("#filterCountry"), "Any country", COUNTRIES);
  fillSelect($("#filterSource"), "Any source", SOURCES);
  fillSelect(
    $("#filterScore"),
    "Any score",
    SCORES.map(score => [score, `${score}+`])
  );

  Object.entries(SELECT_BINDINGS).forEach(([id, key]) => {

    $(`#${id}`).addEventListener("change", event => {

      state[key] = event.target.value;

      reload();
    });
  });
}

function setupSearch() {

  const input = $("#searchInput");
  const field = $("#searchField");

  let timer = null;

  input.value = state.search;
  field.classList.toggle("has-value", Boolean(state.search));

  const apply = () => {

    clearTimeout(timer);

    const value = input.value.trim();

    if (value === state.search) return;

    state.search = value;

    reload();
  };

  input.addEventListener("input", () => {

    field.classList.toggle("has-value", Boolean(input.value));

    clearTimeout(timer);

    timer = setTimeout(apply, SEARCH_DELAY);
  });

  input.addEventListener("keydown", event => {

    if (event.key === "Enter") {
      apply();
    }

    if (event.key === "Escape" && input.value) {
      event.stopPropagation();

      input.value = "";
      field.classList.remove("has-value");

      apply();
    }
  });

  $("#searchClear").addEventListener("click", () => {

    input.value = "";
    field.classList.remove("has-value");

    apply();

    input.focus();
  });

  /* Ctrl+K focuses the search box on this page */

  document.addEventListener("keydown", event => {

    if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === "k") {

      event.preventDefault();

      input.focus();
      input.select();
    }
  });
}

function clearAllFilters() {

  state.search = "";
  state.genre = "";
  state.year = "";
  state.season = "";
  state.sort = "";

  state.studio = "";
  state.status = "";
  state.country = "";
  state.source = "";
  state.minScore = "";

  const input = $("#searchInput");

  input.value = "";
  $("#searchField").classList.remove("has-value");

  reload();
}

function setupResultActions() {

  $("#clearFilters").addEventListener("click", clearAllFilters);

  /* Remove one advanced filter via its chip */

  $("#chipRow").addEventListener("click", event => {

    const chip = event.target.closest("[data-chip]");

    if (!chip) return;

    state[chip.dataset.chip] = "";

    reload();
  });

  /* Buttons inside empty / error messages */

  $("#animeGrid").addEventListener("click", event => {

    const action = event.target.closest("[data-action]")?.dataset.action;

    if (action === "clear") clearAllFilters();
    if (action === "retry") reload();
  });
}


/* =========================================================
   MORE FILTERS POPUP
========================================================= */

let filterReturnFocus = null;

function setupFilterModal() {

  const overlay = $("#filterModalOverlay");

  const fields = {
    studio: $("#filterStudio"),
    status: $("#filterStatus"),
    country: $("#filterCountry"),
    source: $("#filterSource"),
    minScore: $("#filterScore")
  };

  function open() {

    filterReturnFocus = document.activeElement;

    Object.entries(fields).forEach(([key, element]) => {
      element.value = state[key];
      if (element.tagName === "SELECT" && element.value !== state[key]) {
        element.value = "";
      }
    });

    overlay.classList.add("is-open");

    setTimeout(() => fields.studio.focus(), 60);
  }

  function close() {

    overlay.classList.remove("is-open");

    if (filterReturnFocus && document.contains(filterReturnFocus)) {
      filterReturnFocus.focus({ preventScroll: true });
    }
  }

  $("#filterButton").addEventListener("click", open);
  $("#filterModalClose").addEventListener("click", close);
  $("#filterCancel").addEventListener("click", close);

  overlay.addEventListener("click", event => {
    if (event.target === overlay) close();
  });

  $("#filterForm").addEventListener("submit", event => {

    event.preventDefault();

    Object.entries(fields).forEach(([key, element]) => {
      state[key] = element.value.trim();
    });

    close();
    reload();
  });

  $("#filterReset").addEventListener("click", () => {

    state.studio = "";
    state.status = "";
    state.country = "";
    state.source = "";
    state.minScore = "";

    close();
    reload();
  });
}


/* =========================================================
   ADD / EDIT LIST MODAL (frontend only — same as Home)
========================================================= */

let modalMedia = null;
let modalReturnFocus = null;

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

  /* Escape closes whichever popup is open */

  document.addEventListener("keydown", event => {

    if (event.key !== "Escape") return;

    if (overlay.classList.contains("is-open")) {
      closeModal();
      return;
    }

    const filterOverlay = $("#filterModalOverlay");

    if (filterOverlay.classList.contains("is-open")) {
      $("#filterModalClose").click();
    }
  });

  statusInput.addEventListener("change", () => {

    if (statusInput.value === "COMPLETED" && modalMedia?.episodes) {
      progressInput.value = modalMedia.episodes;
    }
  });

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
    syncListButtons();
  });

  removeButton.addEventListener("click", () => {

    if (!modalMedia) return;

    removeListEntry(modalMedia.id);

    closeModal();
    syncListButtons();
  });
}


/* =========================================================
   THEME + COMPACT SIDEBAR (same behaviour as Home)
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

    const nextTheme =
      root.dataset.theme === "dark" ? "light" : "dark";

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

function initializeDiscover() {

  readURL();

  setupTheme();
  setupSidebar();

  setupSelects();
  setupSearch();
  setupResultActions();
  setupFilterModal();
  setupListModal();
  setupInfiniteScroll();
  setupBackdropLight();

  /* The list state loads in parallel; buttons update when it arrives */

  loadListState();

  reload();

  console.info("Discover page initialized.");
}

document.addEventListener("DOMContentLoaded", initializeDiscover);