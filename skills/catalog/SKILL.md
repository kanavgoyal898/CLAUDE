---
name: catalog
description: Find and use a skill from Anthropic's installed plugins, including the many that are switched off to keep sessions small - legal, finance, investment banking, sales, marketing, customer support, HR, operations, product management, data analysis, small business, life sciences and office work. Use for a task outside software engineering, or when no listed skill fits and one of Anthropic's might, even if the user does not say "catalog" or "plugin".
---

# Catalog

Borrow the method from one of Anthropic's skills without switching its plugin on.

Agents may use this skill. It only reads files.

## 1. Search

Run `find.pl` in this skill's folder with one to three words from the task:

```sh
~/.claude/skills/catalog/find.pl nda
```

Every word must start a word in the plugin name, skill name or description, so begin with one. Each result
shows `plugin:skill`, whether the plugin is on, what the skill does and its file.

## 2. Pick and load

- Choose the one result that fits the task best. If none does, say so and work without one.
- If its plugin is on, load it by name with the Skill tool.
- If it is off, read its `SKILL.md`, then only the files it points to that the task needs. A path
  in it such as `${CLAUDE_PLUGIN_ROOT}` means the plugin's folder.

## 3. Use it within this setup's rules

- The skill supplies the method. The rules in `CLAUDE.md` still
  decide approvals, version control, tests and writing style.
- While its plugin is off, its hooks, commands, agents and connections to outside services do not
  exist. Use what the session has, and name the step you could not do.
- Legal, financial, medical and HR output is a draft for a qualified person to check. Say so.
- If the task needs the whole plugin, or comes back often, give the command that switches it on
  (`claude plugin enable <plugin>@<catalog>`), and name the outside services it connects to.
  Do not run it.
- Name the skill you used in your answer.
