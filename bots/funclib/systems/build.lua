-- OHA v2 build stamp, used by the update check (funclib/systems/update_check.lua and `install/oha-v2.sh check`).
-- Bumped automatically by tools/git-hooks/pre-commit whenever something under bots/ is committed
-- (enable once per clone: git config core.hooksPath tools/git-hooks).
-- Keep the two assignments below on their own lines: the hook, installer and in-game check parse them.
return {
	build = 7,
	date = '2026-12-23',
}
