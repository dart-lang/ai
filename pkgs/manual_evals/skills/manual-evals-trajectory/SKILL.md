---
name: manual-evals-trajectory
description: Summarizes what an agent conversation and its subagents did, turn by turn, with the tools called, which calls failed and why, how long each turn took, and the files modified. Use to review an agent's tool use or to compare trajectories, for example in A/B evaluations.
---

# Trajectory

1. Run the script from this skill's directory. Without a conversation ID, it
   reports on the current conversation:
   ```bash
   dart run scripts/trajectory.dart [conversation-id]
   ```
2. Show the user the Markdown report it prints. In it, ✅ marks a tool call
   that succeeded, ❌ one that failed, ⏳ one that didn't finish (it was still
   running or was canceled), and ❔ a command that didn't report an exit code.

Note: The report lists the slash commands and skills that the user explicitly
triggered. A skill that the agent loaded on its own isn't listed with them. It
appears as a tool call that reads the skill's `SKILL.md` file.
