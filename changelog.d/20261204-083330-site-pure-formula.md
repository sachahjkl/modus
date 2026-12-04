type: Fixed

**Pure-Formula static site generation restores modus.systems.** Implemented `modustool site [--out=<dir>]` in pure Formula to generate `index.html`, `docs/`, `modules/`, `changelog/`, `roadmap/`, `404.html`, `style.css`, `search-index.json`, and `search.js` with zero broken relative links, and restored `modustool site` in the GitHub Pages workflow.
