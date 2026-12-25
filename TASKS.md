# Tasks

The backlog for this repo. Add new tasks at the end. Mark a task done in the same PR as the work, with the PR number.

- [x] PR and issue templates (#10)
- [x] Project doc templates (#11)
- [x] Git, CI and config templates: `.gitmessage`, `.gitignore`, `.gitattributes`, `dependabot.yml`, CI workflow, release-please config, `.env.example` (#12)
- [x] More detailed PR template and issue forms (#13)
- [x] CLAUDE.md rule and README section that point to `templates/` (#14)
- [x] Turn on private vulnerability reporting, which SECURITY.md relies on (#11)
- [x] Claude Code hooks, starting with a guard against commits on `main` (#15)
- [x] Branch protection on `main`: PR and both checks required, admins included, no force pushes (#15)
- [x] Documentation issue form (#16)
- [x] Emoji check hook (#17)
- [x] Secrets check hook (#18)
- [x] Commit message hook: conventional prefix and Co-Authored-By trailer (#19)
- [x] Ask-first permission rules for force pushes, repo changes, releases and publishing (#20)
- [x] Subagents for product, architecture, engineering roles, research, QA, review and security (#21)
- [x] Fix the delete-push ask rule, which never matched (#22)
- [ ] Skills inventory: a SessionStart hook that compares installed skills (skills tool lock file, `~/.claude/skills`, plugin manifests) with a committed `skills.json`, offers a PR for new Anthropic skills and warns about third-party ones. Open: whether to list skills synced from claude.ai, and whether to warn or block on a third-party skill
- [x] Skills folder, skill check, `handoff` skill and SessionStart hook; owners in each workflow step; decision record on rules, workflows, hooks, skills and agents (#27)
- [x] `bootstrap` skill: new repo from templates, private remote, CI, Dependabot, branch protection, squash-only merges and branch auto-delete (#29)
- [x] `scope` skill, replacing the `product-manager` agent (#30)
- [x] `pr` skill and `pr-log.pl` hook that blocks `gh pr create` without a `LOG.md` change (#31)
- [x] `merge` skill: review, security review when needed, CI, stacked PR retarget, squash merge (#32)
- [x] `release` skill: SemVer, ask before tagging, install and run the published release (#34)
- [x] `upgrade` skill: one dependency per PR, changelog, pin, full check (#35)
- [x] README inventory of every hook, skill, agent and template, with definitions (#28)
- [x] `maintenance-engineer` agent: a read-only, repo-wide audit that finds dead code, duplication and stale files and reports them ranked, with fixes in later PRs. It may load the bundled `engineering:tech-debt` skill for the method (#33)
- [x] Bash parser: a here-string or an arithmetic shift no longer hides later lines from the hooks (#36)
- [x] Bash parser: a `cd` inside `( ... )` must not change the folder for later commands (#37)
- [x] Content hooks: scan `gh api` body fields and `gh release` notes, which the merge skill's fallback uses (#38)
- [x] `CLAUDE.md`: list `test:`, which the commit hook and `.gitmessage` allow (#39)
- [ ] Bash parser: a `cd` inside a pipeline part or a `&` job carries over to later commands, as `( )` did before #37
- [ ] Content hooks: a `--body-file` or `-F` path from `$( )`, such as `F=$(mktemp)`, is skipped without a check. Open: block it, which also blocks that common pattern, or read the file some other way
- [ ] Content hooks: scan files that `gh release create` assets, `gh release upload` and `gh gist create` publish, with the secret-file check. Open: is this in scope for the hooks
- [ ] Content hooks: read a `<` redirected or piped body (`--input - < f.json`, `--body-file - < f.md`); only a heredoc body is read now
- [ ] no-secrets: detect an AWS secret access key, not only the `AKIA` key ID
- [x] `LOG.md`: restore 8 `Failed:` lines that the #30 commit overwrote with its own (#40)
