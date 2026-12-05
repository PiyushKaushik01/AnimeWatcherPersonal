/* =========================================================
   ANIME — HOME PAGE
   Vanilla JavaScript + AniList GraphQL
========================================================= */

const ANILIST_ENDPOINT = "https://graphql.anilist.co";
const ANILIST_USERNAME = "VladSaora";

const CACHE_DURATION = 15 * 60 * 1000;
const LIST_CACHE_DURATION = 3 * 60 * 1000;

const HERO_INTERVAL = 6000;   // ms between hero slides
const HERO_COUNT = 6;         // max slides
const LIST_EDITS_KEY = "anime-list-edits-v1";
const LIST_MEDIA_KEY = "anime-list-media-v1";   // artwork for locally added entries
const ACTIVE_STATUSES = ["CURRENT", "REPEATING"];


/* =========================================================
   GRAPHQL QUERIES
========================================================= */

const MEDIA_FIELDS = `
  fragment HomeMediaFields on Media {
    id
    idMal

    title {
      romaji
      english
      native
    }

    description(asHtml: false)

    bannerImage

    coverImage {
      large
      extraLarge
      color
    }

    season
    seasonYear
    format
    episodes
    averageScore
  }
`;

const CATALOGUE_QUERY = `
  query HomeCatalogue(
    $season: MediaSeason!
    $seasonYear: Int!
  ) {

    trending: Page(page: 1, perPage: 16) {
      media(
        type: ANIME
        sort: TRENDING_DESC
        isAdult: false
      ) {
        ...HomeMediaFields
      }
    }

    popular: Page(page: 1, perPage: 16) {
      media(
        type: ANIME
        sort: POPULARITY_DESC
        isAdult: false
      ) {
        ...HomeMediaFields
      }
    }

    seasonal: Page(page: 1, perPage: 16) {
      media(
        type: ANIME
        season: $season
        seasonYear: $seasonYear
        sort: POPULARITY_DESC
        isAdult: false
      ) {
        ...HomeMediaFields
      }
    }
  }

  ${MEDIA_FIELDS}
`;

const WATCHING_QUERY = `
  query UserWatching($userName: String!) {

    MediaListCollection(
      userName: $userName
      type: ANIME
      status_in: [CURRENT, REPEATING]
    ) {

      lists {
        name

        entries {
          progress
          status

          media {
            ...HomeMediaFields
          }
        }
      }
    }
  }

  ${MEDIA_FIELDS}
`;

/* Lightweight: every entry on the list (all statuses),
   used so cards know whether to show "+" or "edit". */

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
   DOM HELPERS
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

function getHeroImage(media) {
  return (
    media?.bannerImage ||
    media?.coverImage?.extraLarge ||
    media?.coverImage?.large ||
    ""
  );
}

function formatSeason(season) {
  if (!season) return "";

  return season.charAt(0) + season.slice(1).toLowerCase();
}

function cleanDescription(text = "") {
  return String(text)
    .replace(/<br\s*\/?>/gi, " ")
    .replace(/<[^>]+>/g, "")
    .replace(/\s+/g, " ")
    .trim();
}


/* =========================================================
   CURRENT ANIME SEASON
========================================================= */

function getCurrentSeason() {
  const month = new Date().getMonth();

  let season;

  if (month >= 0 && month <= 2) {
    season = "WINTER";
  } else if (month >= 3 && month <= 5) {
    season = "SPRING";
  } else if (month >= 6 && month <= 8) {
    season = "SUMMER";
  } else {
    season = "FALL";
  }

  return {
    season,
    year: new Date().getFullYear()
  };
}


/* =========================================================
   LOCAL CACHE
========================================================= */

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


/* =========================================================
   ANILIST REQUEST
========================================================= */

async function requestAniList(query, variables = {}, cacheKey = null, cacheDuration = 0) {

  if (cacheKey && cacheDuration) {
    const cached = readCache(cacheKey, cacheDuration);

    if (cached) {
      console.info("AniList cache used:", cacheKey);
      return cached;
    }
  }

  const controller = new AbortController();

  const timeout = setTimeout(() => {
    controller.abort();
  }, 18000);

  try {

    const response = await fetch(ANILIST_ENDPOINT, {
      method: "POST",

      headers: {
        "Content-Type": "application/json",
        "Accept": "application/json"
      },

      body: JSON.stringify({
        query,
        variables
      }),

      signal: controller.signal
    });

    const payload = await response.json();

    if (!response.ok) {
      const message =
        payload?.errors?.[0]?.message ||
        `AniList returned HTTP ${response.status}`;

      throw new Error(message);
    }

    if (payload.errors?.length) {
      throw new Error(payload.errors[0].message);
    }

    if (!payload.data) {
      throw new Error("AniList returned an empty response.");
    }

    if (cacheKey) {
      writeCache(cacheKey, payload.data);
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
   LIST STATE (AniList list + local, frontend-only edits)
========================================================= */

const mediaIndex = new Map();   // id -> media (every anime we have seen)
let remoteList = new Map();     // id -> { status, progress, score } from AniList
let localEdits = readLocalEdits(); // id -> entry | { removed: true }
let localMedia = readLocalMedia(); // id -> media snapshot (local additions)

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

  if (local) {
    return local.removed ? null : local;
  }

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

function applyWatching(data) {

  const lists = data?.MediaListCollection?.lists || [];

  lists
    .flatMap(list => list.entries || [])
    .forEach(entry => {

      if (!entry.media) return;

      registerMedia(entry.media);

      /* Fallback if the lightweight list query failed */
      if (!remoteList.has(entry.media.id)) {
        remoteList.set(entry.media.id, {
          status: entry.status,
          progress: entry.progress || 0,
          score: 0
        });
      }
    });
}

function getWatchingEntries() {

  const ids = new Set([
    ...remoteList.keys(),
    ...Object.keys(localEdits).map(Number)
  ]);

  const result = [];

  ids.forEach(id => {
    const entry = getListEntry(id);
    const media = mediaIndex.get(id);

    if (entry && media && ACTIVE_STATUSES.includes(entry.status)) {
      result.push({ media, entry });
    }
  });

  return result;
}

/* Updates every "+" / edit button (cards + hero) */

function syncListButtons() {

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
}


/* =========================================================
   ANIME CARD GENERATOR
========================================================= */

function createAnimeCard(media, options = {}) {

  registerMedia(media);

  const title = getTitle(media);
  const image = getImage(media);

  const score = media.averageScore
    ? (media.averageScore / 10).toFixed(1)
    : "";

  const entry = getListEntry(media.id);

  const progress = options.progress ?? null;

  const totalEpisodes = media.episodes;

  const progressPercent =
    progress !== null && totalEpisodes
      ? Math.min(100, (progress / totalEpisodes) * 100)
      : 0;

  const subtitle = options.continueWatching
    ? `EP ${progress}${totalEpisodes ? ` / ${totalEpisodes}` : ""}`
    : [
        media.seasonYear,
        media.format?.replaceAll("_", " ")
      ].filter(Boolean).join(" · ");

  const hasProgress = progress !== null;
  const noAnimation = options.animate === false;

  const listLabel = entry ? "Edit list entry" : "Add to list";

  return `
    <article
      class="anime-card${noAnimation ? " no-anim" : ""}"
      style="animation-delay:${Math.min(options.index || 0, 8) * 55}ms"
    >

      <div class="card-art${hasProgress ? " has-progress" : ""}">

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

          ${
            hasProgress
              ? `<div class="card-progress">
                   <span style="width:${progressPercent}%"></span>
                 </div>`
              : ""
          }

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


/* =========================================================
   EMPTY STATE
========================================================= */

function renderEmptyState(element, heading, description) {

  element.innerHTML = `
    <div class="empty-state">

      <div class="empty-state-icon">✦</div>

      <div>
        <h3>${escapeHTML(heading)}</h3>
        <p>${escapeHTML(description)}</p>
      </div>

    </div>
  `;
}


/* =========================================================
   ROW RENDERING
========================================================= */

function renderAnimeRow(elementId, mediaList, options = {}) {

  const container = document.getElementById(elementId);

  if (!container) return;

  if (!mediaList || mediaList.length === 0) {

    renderEmptyState(
      container,
      options.emptyTitle || "Nothing to show yet",
      options.emptyDescription || "There is currently no anime to display."
    );

    return;
  }

  container.innerHTML = mediaList
    .map((media, index) => createAnimeCard(media, {
      ...options,
      index
    }))
    .join("");
}


/* =========================================================
   CONTINUE WATCHING
========================================================= */

function renderContinue(animate = true) {

  const container = $("#continueRow");

  const watching = getWatchingEntries();

  if (watching.length === 0) {

    renderEmptyState(
      container,
      "Your watching list is empty",
      "Anime you start watching will show up here. Use the + button on any card to add one."
    );

    return;
  }

  container.innerHTML = watching
    .map(({ media, entry }, index) =>
      createAnimeCard(media, {
        index,
        progress: entry.progress,
        continueWatching: true,
        animate
      })
    )
    .join("");
}


/* =========================================================
   HERO — rotating slides (6s, paused while hovered)
========================================================= */

let heroItems = [];
let heroIndex = 0;
let heroElapsed = 0;
let heroTimer = null;
let heroSwapTimer = null;
let heroHovered = false;
let heroFocused = false;

function isHeroPaused() {
  return (
    heroHovered ||
    heroFocused ||
    $("#listModalOverlay").classList.contains("is-open")
  );
}

function buildHero(items) {

  heroItems = items;

  const backdrop = $("#heroBackdrop");

  backdrop.innerHTML = items
    .map((media, index) => {

      const image = escapeHTML(getHeroImage(media));
      const title = escapeHTML(getTitle(media));

      const color = /^#[0-9a-f]{6}$/i.test(media.coverImage?.color || "")
        ? media.coverImage.color
        : "#5B7FD6";

      return `
        <div class="hero-slide" style="--tint:${color}">

          <div class="hero-ambient">
            <img
              src="${image}"
              alt=""
              decoding="async"
              ${index ? 'loading="lazy"' : 'fetchpriority="high"'}
            >
          </div>

          <div class="hero-art">
            <img
              src="${image}"
              alt="${title} artwork"
              decoding="async"
              ${index ? 'loading="lazy"' : 'fetchpriority="high"'}
            >
          </div>

        </div>
      `;
    })
    .join("");

  $("#heroIndicator").innerHTML = items
    .map((_, index) => `
      <button
        type="button"
        class="indicator"
        data-hero-index="${index}"
        aria-label="Show featured anime ${index + 1}"
      >
        <span class="indicator-track"><i></i></span>
      </button>
    `)
    .join("");

  showHero(0, true);
  startHeroTimer();
}

function fillHeroText(media) {

  const title = getTitle(media);
  const native = media.title?.native;

  $("#heroTitle").textContent = title;

  $("#heroNative").textContent =
    native && native !== title ? native : "";

  const description =
    cleanDescription(media.description) ||
    "Explore this anime on AniList.";

  $("#heroDescription").textContent = description;
  $("#heroDescription").title = description;

  const metadata = [];

  if (media.averageScore) {
    metadata.push(`★ ${(media.averageScore / 10).toFixed(1)}`);
  }

  if (media.format) {
    metadata.push(media.format.replaceAll("_", " "));
  }

  if (media.episodes) {
    metadata.push(`${media.episodes} EPISODES`);
  }

  if (media.season && media.seasonYear) {
    metadata.push(`${media.season} ${media.seasonYear}`);
  }

  $("#heroMetadata").innerHTML = metadata
    .map((item, index) => {

      const separator = index
        ? '<span class="metadata-separator"></span>'
        : "";

      return separator + `<span>${escapeHTML(item)}</span>`;

    })
    .join("");

  $("#heroWatch").href = `view.html?id=${encodeURIComponent(media.id)}`;

  $("#heroList").dataset.listId = media.id;

  $("#hero").dataset.animeId = media.id;

  syncListButtons();
}

function updateHeroFill() {

  const percent = Math.min(100, (heroElapsed / HERO_INTERVAL) * 100);

  $$("#heroIndicator i").forEach((bar, index) => {
    bar.style.width = index === heroIndex ? `${percent}%` : "0%";
  });
}

function showHero(index, instant = false) {

  if (!heroItems.length) return;

  heroIndex = (index + heroItems.length) % heroItems.length;
  heroElapsed = 0;

  $$(".hero-slide").forEach((slide, i) => {
    slide.classList.toggle("is-active", i === heroIndex);
  });

  $$("#heroIndicator .indicator").forEach((button, i) => {
    button.classList.toggle("is-active", i === heroIndex);
  });

  updateHeroFill();

  const content = $("#heroContent");
  const media = heroItems[heroIndex];

  const apply = () => {
    fillHeroText(media);
    content.classList.add("is-ready");
  };

  clearTimeout(heroSwapTimer);

  if (instant) {
    apply();
    return;
  }

  content.classList.remove("is-ready");
  heroSwapTimer = setTimeout(apply, 340);
}

function startHeroTimer() {

  clearInterval(heroTimer);

  if (heroItems.length < 2) return;

  heroTimer = setInterval(() => {

    if (isHeroPaused() || document.hidden) return;

    heroElapsed += 100;

    updateHeroFill();

    if (heroElapsed >= HERO_INTERVAL) {
      showHero(heroIndex + 1);
    }

  }, 100);
}

function showHeroMessage(title, description) {

  $("#heroTitle").textContent = title;
  $("#heroDescription").textContent = description;
  $("#heroNative").textContent = "";
  $("#heroMetadata").innerHTML = "";

  $(".hero-actions").style.display = "none";

  $("#heroContent").classList.add("is-ready");
}


/* =========================================================
   FETCH THE CATALOGUE
========================================================= */

async function loadCatalogue() {

  const seasonInfo = getCurrentSeason();

  $("#seasonalHeading").textContent =
    `${formatSeason(seasonInfo.season)} ${seasonInfo.year}`;

  try {

    const data = await requestAniList(
      CATALOGUE_QUERY,

      {
        season: seasonInfo.season,
        seasonYear: seasonInfo.year
      },

      "anime-home-catalogue-v1",
      CACHE_DURATION
    );

    const trending = data.trending?.media || [];
    const popular = data.popular?.media || [];
    const seasonal = data.seasonal?.media || [];

    [...trending, ...popular, ...seasonal].forEach(registerMedia);

    /*
      Hero slides: trending anime that have a wide banner
      (falls back to cover art if none do).
    */

    const withBanner = trending.filter(media => media.bannerImage);

    const heroPool = (withBanner.length ? withBanner : trending)
      .slice(0, HERO_COUNT);

    if (heroPool.length) {
      buildHero(heroPool);
    }

    renderAnimeRow("trendingRow", trending, {
      emptyTitle: "No trending anime available",
      emptyDescription: "AniList returned no trending results."
    });

    renderAnimeRow("popularRow", popular, {
      emptyTitle: "No popular anime available",
      emptyDescription: "Try refreshing the page."
    });

    renderAnimeRow("seasonalRow", seasonal, {
      emptyTitle: "No seasonal anime available",
      emptyDescription: "No results were returned for this season."
    });

  } catch (error) {

    console.error("Catalogue loading failed:", error);

    showHeroMessage(
      "Your anime catalogue is taking a break.",
      error.message
    );

    renderAnimeRow("trendingRow", [], {
      emptyTitle: "Unable to load trending anime",
      emptyDescription: error.message
    });

    renderAnimeRow("popularRow", [], {
      emptyTitle: "Unable to load popular anime",
      emptyDescription: "Check your internet connection."
    });

    renderAnimeRow("seasonalRow", [], {
      emptyTitle: "Unable to load seasonal anime",
      emptyDescription: "AniList could not be reached."
    });

  }

}


/* =========================================================
   FETCH VLAD'S ANILIST LIST
========================================================= */

async function loadWatching() {

  const [stateResult, watchingResult] = await Promise.allSettled([

    requestAniList(
      LIST_STATE_QUERY,
      { userName: ANILIST_USERNAME },
      `anime-list-state-${ANILIST_USERNAME}`,
      LIST_CACHE_DURATION
    ),

    requestAniList(
      WATCHING_QUERY,
      { userName: ANILIST_USERNAME },
      `anime-watching-${ANILIST_USERNAME}`,
      LIST_CACHE_DURATION
    )

  ]);

  if (stateResult.status === "fulfilled") {
    applyListState(stateResult.value);
  } else {
    console.warn("AniList list state failed:", stateResult.reason);
  }

  if (watchingResult.status === "fulfilled") {
    applyWatching(watchingResult.value);
  } else {

    console.error("AniList user list failed:", watchingResult.reason);

    /* Local additions can still be shown */
    if (getWatchingEntries().length) {
      renderContinue();
    } else {
      renderEmptyState(
        $("#continueRow"),
        "Couldn't load your AniList list",
        "Your catalogue still works. Check whether your AniList list is publicly accessible and try again."
      );
    }

    syncListButtons();
    return;
  }

  renderContinue();
  syncListButtons();
}


/* =========================================================
   ADD / EDIT LIST MODAL (frontend only)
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

  function afterListChange() {
    syncListButtons();
    renderContinue(false);
  }

  /* Open from any "+" / edit button (cards and hero) */

  document.addEventListener("click", event => {

    const button = event.target.closest("[data-list-id]");

    if (!button) return;

    event.preventDefault();

    openModal(Number(button.dataset.listId));
  });

  /* Close */

  $("#listModalClose").addEventListener("click", closeModal);
  $("#listModalCancel").addEventListener("click", closeModal);

  overlay.addEventListener("click", event => {
    if (event.target === overlay) closeModal();
  });

  document.addEventListener("keydown", event => {
    if (event.key === "Escape" && overlay.classList.contains("is-open")) {
      closeModal();
    }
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
    afterListChange();
  });

  /* Remove */

  removeButton.addEventListener("click", () => {

    if (!modalMedia) return;

    removeListEntry(modalMedia.id);

    closeModal();
    afterListChange();
  });

}


/* =========================================================
   CAROUSEL CONTROLS
========================================================= */

function setupCarousels() {

  $$("[data-scroll]").forEach(button => {

    button.addEventListener("click", () => {

      const target = document.getElementById(
        button.dataset.scroll
      );

      if (!target) return;

      const direction = Number(button.dataset.direction);

      target.scrollBy({
        left: target.clientWidth * 0.72 * direction,
        behavior: "smooth"
      });

    });

  });

}


/* =========================================================
   THEME SWITCHING
========================================================= */

function setupTheme() {

  const root = document.documentElement;
  const button = $("#themeToggle");

  let savedTheme = "dark";

  try {
    savedTheme =
      localStorage.getItem("anime-theme") || "dark";
  } catch {}

  root.dataset.theme = savedTheme;

  button.addEventListener("click", () => {

    const nextTheme =
      root.dataset.theme === "dark"
        ? "light"
        : "dark";

    root.dataset.theme = nextTheme;

    try {
      localStorage.setItem("anime-theme", nextTheme);
    } catch {}

  });

}


/* =========================================================
   COMPACT SIDEBAR (auto-opens on hover, auto-closes on leave)
========================================================= */

function setupSidebar() {

  const shell = $("#appShell");
  const sidebar = $("#sidebar");
  const button = $("#compactToggle");

  let compact = false;
  let leaveTimer = null;

  try {
    compact =
      localStorage.getItem("anime-sidebar-compact") === "true";
  } catch {}

  shell.classList.toggle("is-compact", compact);

  button.addEventListener("click", () => {

    clearTimeout(leaveTimer);

    shell.classList.remove("is-hover-expanded");
    shell.classList.toggle("is-compact");

    const isCompact =
      shell.classList.contains("is-compact");

    try {
      localStorage.setItem(
        "anime-sidebar-compact",
        String(isCompact)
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
   SECTION REVEAL ANIMATIONS
========================================================= */

function setupSectionAnimations() {

  const sections = $$(".content-section");

  const revealAll = () => {
    sections.forEach(section => {
      section.classList.add("is-visible");
    });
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


/* =========================================================
   SEARCH KEYBOARD SHORTCUT
========================================================= */

function setupKeyboardShortcuts() {

  document.addEventListener("keydown", event => {

    const isSearchShortcut =
      (event.ctrlKey || event.metaKey) &&
      event.key.toLowerCase() === "k";

    if (!isSearchShortcut) return;

    event.preventDefault();

    window.location.href = "search.html";

  });

}


/* =========================================================
   HERO INTERACTION (pause on hover, indicators, parallax)
========================================================= */

function setupHeroInteraction() {

  const hero = $("#hero");

  if (!hero) return;

  /* Pause the 6s rotation while hovered / focused */

  hero.addEventListener("pointerenter", () => {
    heroHovered = true;
  });

  hero.addEventListener("pointerleave", () => {
    heroHovered = false;
  });

  hero.addEventListener("focusin", () => {
    heroFocused = true;
  });

  hero.addEventListener("focusout", () => {
    heroFocused = false;
  });

  /* Indicators jump to a slide */

  $("#heroIndicator").addEventListener("click", event => {

    const button = event.target.closest("[data-hero-index]");

    if (!button) return;

    showHero(Number(button.dataset.heroIndex));

  });

  /* Subtle pointer parallax on the artwork */

  if (window.matchMedia("(pointer: fine)").matches) {

    hero.addEventListener("pointermove", event => {

      const rect = hero.getBoundingClientRect();

      const x = (event.clientX - rect.left) / rect.width;
      const y = (event.clientY - rect.top) / rect.height;

      hero.style.setProperty("--px", `${((x - .5) * -10).toFixed(1)}px`);
      hero.style.setProperty("--py", `${((y - .5) * -5).toFixed(1)}px`);

    });

    hero.addEventListener("pointerleave", () => {

      hero.style.setProperty("--px", "0px");
      hero.style.setProperty("--py", "0px");

    });

  }

}


/* =========================================================
   INITIALIZE APPLICATION
========================================================= */

async function initializeAnimeHome() {

  setupTheme();

  setupSidebar();

  setupCarousels();

  setupSectionAnimations();

  setupKeyboardShortcuts();

  setupHeroInteraction();

  setupListModal();

  /*
    Catalogue and personal list load independently.

    If the user's AniList list is private or unavailable,
    the public anime catalogue still works.
  */

  await Promise.allSettled([
    loadCatalogue(),
    loadWatching()
  ]);

  console.info("Anime homepage initialized.");

}

document.addEventListener("DOMContentLoaded", initializeAnimeHome);