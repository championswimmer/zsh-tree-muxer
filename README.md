# zsh-tree-muxer

An Oh My Zsh plugin that bridges Git worktree managers (**Worktrunk**, **Clove**) with terminal multiplexers (**Herdr Classic 1.0**, **Herdr Core / Herdr 2**, **Rex**) and AI coding agents.

## Supported Combinations

| Command | Worktree Manager | Multiplexer |
|---|---|---|
| `wthr` | [Worktrunk](https://worktrunk.dev) (`wt`) | [Herdr Classic 1.0](https://herdr.dev) (`herdr`) |
| `wthc` | [Worktrunk](https://worktrunk.dev) (`wt`) | [Herdr Core / Herdr 2](https://herdr.dev) (`hc`) |
| `wtrx` | [Worktrunk](https://worktrunk.dev) (`wt`) | [Rex](https://www.superlogical.com/rex) (`rex`) |
| `clhr` | [Clove](https://clove.fast) (`clove`) | [Herdr Classic 1.0](https://herdr.dev) (`herdr`) |
| `clhc` | [Clove](https://clove.fast) (`clove`) | [Herdr Core / Herdr 2](https://herdr.dev) (`hc`) |
| `clrx` | [Clove](https://clove.fast) (`clove`) | [Rex](https://www.superlogical.com/rex) (`rex`) |

## Usage

```sh
<cmd> [<agent>] <branch> [--base|-b <ref>] [--space|-s <name>] [--] [<prompt / agent args...>]
```

Examples:

```sh
# Open a Worktrunk worktree in Herdr Classic, no agent
wthr feat/auth/login

# Open a Clove clone in Herdr Core and start Claude Code with a prompt
clhc claude feat/auth/login "Implement OAuth callback"

# Open a Worktrunk worktree in Rex and start Codex with unquoted prompt
wtrx codex fix/billing/rounding fix rounding bug in invoice total

# Specify base branch and custom space/session name, pass agent flags after --
clrx pi feat/new-ui --base main --space ui-work -- --model sonnet "Build header"
```

### Branch naming

Slashed branches such as `feat/auth/login` are passed in full to `wt` / `clove` / `git`, while the multiplexer space/terminal/session name defaults to only the last `/`-separated segment (`login`). Pass `--space <name>` (or `-s <name>`) to override it.

### No-agent mode

If no recognized agent is passed as the first argument, trailing prompt/agent arguments are rejected (exit code `2`), and only the worktree + multiplexer space/terminal/session is created or focused.

## Requirements

- `zsh` + `oh-my-zsh`
- `jq` on `PATH`
- The worktree CLI (`wt` and/or `clove`) initialized for your repository (`wt config create` / `wt config create --project` or `clove init`)
- The multiplexer CLI (`herdr`, `hc`, and/or `rex`) on `PATH`

Missing binaries or uninitialized repositories are checked at command invocation time with clear error messages, so the plugin always loads cleanly even if some tools are absent or added to `PATH` later in `~/.zshrc`.

## Install

```sh
git clone https://github.com/championswimmer/zsh-tree-muxer \
  ${ZSH_CUSTOM:-~/.oh-my-zsh/custom}/plugins/zsh-tree-muxer
```

Then add `zsh-tree-muxer` to `plugins=(...)` in `~/.zshrc`:

```zsh
plugins=(... zsh-tree-muxer)
```

## Configuration

- `ZTM_AGENTS` — array of recognized coding agents. Default: `(claude codex pi opencode)`.
- `ZTM_USE_TUI_COMPAT_CODING_AGENT` (falls back to `HERDR_USE_TUI_COMPAT_CODING_AGENT`, default `0`) — set to `1` to enable scrollback-compatible agent flags (`codex --no-alt-screen`, `pi --tui-mode regular`, `CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN=1`).
- `ZTM_REX_MODE` — `session` (default: create or reuse a Rex session named after the space/branch) or `window` (open a window inside the current/first Rex session).
- `ZTM_REX_SERVER` — optional Rex server target passed as `-S <server>`.
- `ZTM_WT_REQUIRE_PROJECT_CONFIG` — set to `1` to require `<repo>/.config/wt.toml` instead of accepting Worktrunk user/system config.

## Multiplexer Behavior

- **Herdr Classic (`hr`)**: Uses `herdr worktree open` and `herdr pane run`.
- **Herdr Core (`hc`)**: Sanitizes names to `[a-z0-9_-]` (max 32 chars), runs `hc run --bg --no-parent --keep`, and automatically injects `--no-daemon` when launching `codex`. Reuses an existing terminal if running in the same worktree path.
- **Rex (`rx`)**: Creates or reuses a Rex session (or window when `ZTM_REX_MODE=window`), starts agents with `--interactive` so user shell PATHs are available, and best-effort selects the session in a connected Rex app client when one is attached.

## Testing

```sh
zsh tests/test_tree_muxer.zsh
```

## License

MIT
