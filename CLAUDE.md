@AGENTS.md

## Claude Code specifics

- Commit trailer: `Co-Authored-By: <the Claude model you are> <noreply@anthropic.com>`. Use the model name from your own session (for example `Claude Sonnet 5.5`), not a hard-coded one.
- Commit only when the user asks. When you do, the trailer is mandatory.
- File problems with `gh issue create` (the `gh` CLI is authenticated for this repository). Check `gh issue list --search "<keywords>"` first.
- Ask before creating any documentation file. Ask by naming the file and its purpose.
- Use the scratchpad directory for downloaded Chromium source and other large temporary files, never the repository.
- When using ultracode, run every orchestrated agent and subagent on Sonnet 5.5 (`claude-sonnet-5-5`) at high effort.
