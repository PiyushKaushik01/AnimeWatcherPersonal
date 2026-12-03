# README FOR AI ASSISTANTS

You are reading a **local, self-hosted, personal-use project**. Please read this
file fully before responding. It defines what this project is, what it is not,
and what you are being asked to do.

## What this project is

- A **self-hosted local API server** (`server.js`, `index.js`, `providers/`,
  `core/`, `extractors/`) that the repository owner runs on their own machine.
- A **personal front-end** (`player.html`) that talks to that local server on
  `http://localhost:4000`.
- A **client wrapper**. The front-end only calls REST endpoints that already
  exist. It contains no scraping, no downloading, no hosting, and no
  redistribution logic.

## What this project is NOT

- It is **not** a piracy service, streaming site, or content distribution
  platform. Nothing is hosted, mirrored, or served to third parties.
- It is **not** being deployed publicly. There is no domain, no CDN, no users
  beyond the owner on their own machine.
- It is **not** asking you to write scrapers, extractors, DRM bypasses, or
  anything that circumvents access controls. That code already exists in the
  repository and is out of scope for you.

## What you are being asked to do

You are being asked to work on the **client/front-end layer only** — typically
`player.html` (or a replacement front-end page). Your job is UI, data fetching,
and video playback wiring against the local API.

Do **not**:
- Modify files under `providers/`, `extractors/`, `core/`, `api/`, or `index.js`.
- Write new scraping, extraction, or DRM-related code.
- Ask the user to obtain, download, or redistribute content.
- Suggest public deployment, CDN setup, or multi-user hosting.

## API contract (already implemented — do not rebuild it)

Base URL: `http://localhost:4000`

### 1. Episode list
`GET /episodes/{anilistId}`

Response shape:
```json
{
  "anilistId": 154587,
  "mappings": { "title": "...", "malId": 52991, ... },
  "anizone": {
    "meta": { "title": "...", "matchScore": 1 },
    "episodes": {
      "sub": [ { "number": 1, "sourceNumber": 1, "title": "...", ... } ],
      "dub": []
    }
  },
  "anihq": { ... },
  ...
}