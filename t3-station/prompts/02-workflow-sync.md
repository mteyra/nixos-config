# Prompt: one workflow for Claude and Antigravity in this repo

Run it once per repo (atlas first), in a T3 thread on fau-dev, in a worktree.
Paste everything below the line.

---

Task: make this repo's agent workflow behave the same for Claude Code and
Antigravity inside T3 Code. Stop at each CHECK-IN for my answer.

1. Read only: AGENTS.md, any CLAUDE.md or GEMINI.md, workflow/ (STATE.md and
   the rest), every skills folder (.agents/skills, .agent/skills,
   .gemini/skills, .claude/skills), generate.py, guard.py,
   .claude/settings.json and t3.json if present. Tell me in at most ten lines
   what exists and what each piece does. CHECK-IN.

2. On a new branch `chore/t3-workflow`:
   a. AGENTS.md stays the single rulebook. CLAUDE.md holds one line,
      `@AGENTS.md`, so Claude Code imports it. Do not reword AGENTS.md.
   b. Skills live in one real folder, `.agents/skills/` (Antigravity reads it).
      `.claude/skills` becomes a relative symlink to `../.agents/skills`. Move
      skill files; never edit their wording. If generate.py only copies skills
      between tool folders, delete it and say why in the PR; if it does more,
      keep it and explain what.
   c. If guard.py is a safety hook, wire it into `.claude/settings.json` as a
      PreToolUse hook. Read Claude Code's hooks documentation for the exact
      JSON; do not guess it. Check the Antigravity CLI documentation for an
      equivalent and report what you find; build no workaround.
   d. Add `t3.json` at the repo root with `"defaultThreadEnvMode": "worktree"`
      and, if the repo has dependencies, one Setup script that installs them
      (`runOnWorktreeCreate: true`, `async: false`). No other scripts unless the
      repo already has obvious dev or test commands.
   e. Append to AGENTS.md a short section "Agents on fau-dev" with three rules:
      push your branch at the end of every turn (the VM has no backups); GUI
      apps go on DISPLAY=:1; never type passwords, ask me to take control of
      the browser tab instead.

3. Open a PR with a description of at most five lines. Commits are authored as
   me with no AI attribution lines. CHECK-IN. I review and merge.

You may not: change application code, rename anything beyond the skills move,
reword skills or rules, or merge.
