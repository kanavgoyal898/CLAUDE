#!/bin/sh
# Uninstall this repo's CLAUDE.md, agents, skills, hooks and ask rules in ~/.claude.
# A dry run by default: it prints each change. Run it with --apply to make them.
exec perl "$(dirname "$0")/setup.pl" uninstall "$@"
