# CLAUDE

My global instructions for [Claude Code](https://claude.com/claude-code). It follows these defaults in every repository, unless that repo's own `AGENTS.md`, `CLAUDE.md` or `CONTRIBUTING.md` says otherwise.

## What's in CLAUDE.md

| Section | What it covers |
| --- | --- |
| 1-4. Principles | Think before coding, simplicity first, surgical changes, goal-driven execution |
| Workflows | New feature, bug fix, performance, code review, questions and explanations |
| Git and GitHub | Repo setup, branches, conventional commits, PR format, review-then-squash-merge, releases |
| Ask me first | Actions that need explicit approval |
| Testing | Test-first, unit / integration / system scope, deterministic tests |
| Code design | Pure core, thin edges, untrusted input, atomic writes, readable CLI output |
| Documentation | README and CI in every repo, `AGENTS.md` as the source of project instructions |
| Writing style | No emoji, results first, real numbers, no unverified claims |
| Long sessions | Task lists, subagents, `HANDOFF.md` between sessions |
| Environment | macOS and zsh gotchas, `gh` setup |

## Install

Claude Code reads user-level instructions from `~/.claude/CLAUDE.md`. Symlink this repo's file there so edits here take effect everywhere. The repo is private, so cloning needs `gh auth login` first.

```sh
git clone https://github.com/kanavgoyal898/CLAUDE.git ~/Desktop/CLAUDE
mkdir -p ~/.claude
mv ~/.claude/CLAUDE.md ~/.claude/CLAUDE.md.bak 2>/dev/null  # back up any existing file
ln -s ~/Desktop/CLAUDE/CLAUDE.md ~/.claude/CLAUDE.md
ls -l ~/.claude/CLAUDE.md  # should show -> ~/Desktop/CLAUDE/CLAUDE.md
```

Keep the clone at `~/Desktop/CLAUDE`. If you move or delete it, the link breaks without any warning and sessions run without these instructions. To uninstall, run `rm ~/.claude/CLAUDE.md`.

## Editing

- Keep `CLAUDE.md` under 200 lines, because the whole file loads into every session.
- Update an existing line before adding a new one.
- Put rules that apply to only one project in that repo's `AGENTS.md`, not here.

## Credits

The four principles are adapted from [andrej-karpathy-skills](https://github.com/multica-ai/andrej-karpathy-skills) (licensed MIT per its README), which draws on Andrej Karpathy's observations about common LLM coding mistakes.

## Checks

CI runs `scripts/check.sh` on every pull request and push to `main`. It fails if `CLAUDE.md` reaches 200 lines or any tracked text file contains an emoji. Text symbols such as check marks, arrows and bullets are allowed. Run the tests and the check locally before pushing:

```sh
tests/check_test.sh
scripts/check.sh
```
