# Log

One entry for each PR a session opens, newest at the end.

## 2026-12-25: Project doc templates (#11)

- Done: added doc templates to `templates/`, and this repo's own `CHANGELOG.md`, `TASKS.md`, `LOG.md` and `SECURITY.md`. Earlier PRs in this session: #5-#10.
- Learned: `/code-review` found real problems in most PRs, mostly rules that contradicted other rules or did not cover every case. GitHub detects a license only when LICENSE is the plain template text.
- Failed: `gh pr view` errors on this repo (Projects classic deprecation), so PR bodies are read and edited through `gh api`.
