/* =========================================================
   ANIME — HISTORY (history.html)
   Shows what was watched in this app (written by player.js),
   not your AniList activity.
========================================================= */

const HISTORY_KEY = "anime-history-v1";   // { id: { id, ep, t, d, at, title, cover } }

function setupShell() {

  const root = document.documentElement;
  const shell = document.getElementById("appShell");
  const sidebar = document.getElementById("sidebar");

  document.getElementById("themeToggle").addEventListener("click", () => {
    const next = root.dataset.theme === "dark" ? "light" : "dark";
    root.dataset.theme = next;
    try { localStorage.setItem("anime-theme", next); } catch {}
  });

  let compact = false;
  try { compact = localStorage.getItem("anime-sidebar-compact") === "true"; } catch {}
  shell.classList.toggle("is-compact", compact);

  let leaveTimer;

  document.getElementById("compactToggle").addEventListener("click", () => {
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
    leaveTimer = setTimeout(() => shell.classList.remove("is-hover-expanded"), 220);
  });
}

setupShell();


const $ = s => document.querySelector(s);

const esc = s => String(s ?? "").replace(/[&<>"]/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));

function readHistory() {
  try { return JSON.parse(localStorage.getItem(HISTORY_KEY)) || {}; } catch { return {}; }
}

function writeHistory(data) {
  try { localStorage.setItem(HISTORY_KEY, JSON.stringify(data)); } catch {}
}

function titleOf(e) {
  return e.title?.english || e.title?.romaji || e.title?.native || `Anime #${e.id}`;
}

function dayLabel(ts) {
  const d = new Date(ts), now = new Date();
  const start = x => new Date(x.getFullYear(), x.getMonth(), x.getDate()).getTime();
  const diff = Math.round((start(now) - start(d)) / 86400000);

  if (diff === 0) return "Today";
  if (diff === 1) return "Yesterday";
  if (diff < 7) return d.toLocaleDateString(undefined, { weekday: "long" });

  return d.toLocaleDateString(undefined, { day: "numeric", month: "long", year: d.getFullYear() === now.getFullYear() ? undefined : "numeric" });
}

function timeLabel(ts) {
  return new Date(ts).toLocaleTimeString(undefined, { hour: "numeric", minute: "2-digit" });
}

function leftLabel(e) {
  const left = Math.max(0, (e.d || 0) - (e.t || 0));
  if (!e.d) return "";
  if (e.t / e.d >= 0.85) return "Finished";
  const m = Math.round(left / 60);
  return m >= 1 ? `${m} min left` : "Almost done";
}

function render() {

  const entries = Object.values(readHistory()).sort((a, b) => b.at - a.at);

  $("#clearHistory").hidden = !entries.length;
  $("#historySub").textContent = entries.length
    ? `${entries.length} ${entries.length === 1 ? "title" : "titles"} watched here`
    : "";

  if (!entries.length) {
    $("#historyList").innerHTML = `
      <div class="history-empty">
        <div class="empty-state-icon">✦</div>
        <h2>Nothing watched yet</h2>
        <p>Anime you watch in this app shows up here, so you can jump back in.</p>
        <a href="browse.html" class="primary-button"><span>Discover anime</span></a>
      </div>`;
    return;
  }

  const groups = [];
  entries.forEach(e => {
    const label = dayLabel(e.at);
    const last = groups[groups.length - 1];
    if (last && last.label === label) last.items.push(e);
    else groups.push({ label, items: [e] });
  });

  let i = 0;

  $("#historyList").innerHTML = groups.map(g => `
    <h2 class="history-day">${esc(g.label)}</h2>
    <div class="history-grid">
      ${g.items.map(e => {
        const p = e.d ? Math.min(1, e.t / e.d) : 0;
        const img = e.cover?.extraLarge || e.cover?.large || "";
        return `
        <a class="h-card" href="player.html?id=${e.id}&ep=${e.ep}" data-id="${e.id}" style="--i:${i++}">
          ${img ? `<img src="${esc(img)}" alt="" loading="lazy" decoding="async">` : ""}
          <button type="button" class="h-remove" data-remove="${e.id}" aria-label="Remove from history">
            <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6l12 12M18 6 6 18"/></svg>
          </button>
          <div class="h-info">
            <div class="h-title">${esc(titleOf(e))}</div>
            <div class="h-meta"><span>EP ${e.ep} · ${esc(timeLabel(e.at))}</span><span>${esc(leftLabel(e))}</span></div>
            <div class="h-bar"><i style="--p:${p}"></i></div>
          </div>
        </a>`;
      }).join("")}
    </div>`).join("");
}

$("#historyList").addEventListener("click", event => {

  const btn = event.target.closest("[data-remove]");
  if (!btn) return;

  event.preventDefault();

  const card = btn.closest(".h-card");
  card.classList.add("is-leaving");

  setTimeout(() => {
    const data = readHistory();
    delete data[btn.dataset.remove];
    writeHistory(data);
    render();
  }, 300);
});

/* Two-step clear: no popup dialogs */

let armTimer;

$("#clearHistory").addEventListener("click", event => {

  const btn = event.currentTarget;

  if (!btn.classList.contains("is-armed")) {
    btn.classList.add("is-armed");
    btn.textContent = "Click again to clear";
    armTimer = setTimeout(() => { btn.classList.remove("is-armed"); btn.textContent = "Clear history"; }, 3000);
    return;
  }

  clearTimeout(armTimer);
  btn.classList.remove("is-armed");
  btn.textContent = "Clear history";
  writeHistory({});
  render();
});

/* Stay in sync if the player updates it in another tab */
window.addEventListener("storage", e => { if (e.key === HISTORY_KEY) render(); });

render();
