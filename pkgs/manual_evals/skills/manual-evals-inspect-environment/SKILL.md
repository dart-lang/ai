---
name: manual-evals-inspect-environment
description: Reports the environment that an agent conversation ran in. It shows who started the conversation, its workspaces, the tools its agent was given, whether the agent was isolated from the user's own skills, plugins, and MCP servers, and the Dart and Flutter SDKs in use. Use to record the setup of a run, or to check that the runs of an A/B evaluation differ only in what is being compared.
---

# Inspect environment

1. Run the script from this skill's directory. Without a conversation ID, it
   reports on the current conversation:
   ```bash
   dart run scripts/inspect_environment.dart [conversation-id]
   ```
   The script asks the running agent about the conversation, so run it where
   it can reach the agent. In a sandbox without network access, it reports
   everything about the conversation as unknown.
2. Show the user the Markdown report it prints. Where the report says that
   something is unknown, tell the user the reason it gives. Don't fill it in
   from what you know or can find out yourself.

Note: The agent's tools, and what it inherits from the user's setup, are only
known for a subagent. For a conversation that the user started, the report
says that they are unknown.
