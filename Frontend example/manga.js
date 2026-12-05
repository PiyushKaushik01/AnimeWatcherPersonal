/* ANIME — MANGA (manga.html): the page is a single embed; this only runs the shared sidebar + theme. */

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
