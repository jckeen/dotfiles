## 2026-12-22 — chore: remove the four sme agents

- Removed the sme-context, sme-models, sme-skills and sme-workflows agents. The pack now has 8. For Claude Code questions use the built-in claude-code-guide agent; for models and prices, the bundled claude-api skill.
- check-claude.sh --heal removes their leftover links. setup.sh and the SymlinkRepair hook leave those links in place.
