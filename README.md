# zsh-tree-muxer

An Oh My Zsh plugin that creates or reuses a Git worktree, opens it in a terminal multiplexer, and optionally launches an AI coding agent there.

## Cheatsheets

### Command Anatomy
![Command Anatomy Cheatsheet](docs/cheatsheet-command-anatomy.png)

### All 6 Combos & Tools
![Six Worktree and Multiplexer Combos Cheatsheet](docs/cheatsheet-six-combos.png)

### Flags & Passthrough Options
![Flags and Passthrough Cheatsheet](docs/cheatsheet-flags-and-options.png)

## Commands

| Short | Full | Worktree Manager | Multiplexer |
|---|---|---|---|
| `wthr` | `worktrunk-herdr` | [Worktrunk](https://worktrunk.dev) (`wt`) | [Herdr Classic](https://herdr.dev) (`herdr`) |
| `wthc` | `worktrunk-hc` | [Worktrunk](https://worktrunk.dev) (`wt`) | [Herdr Core](https://herdr.dev) (`hc`) |
| `wtrx` | `worktrunk-rex` | [Worktrunk](https://worktrunk.dev) (`wt`) | [Rex](https://www.superlogical.com/rex) (`rex`) |
| `wtmux` | `worktrunk-mux` | [Worktrunk](https://worktrunk.dev) (`wt`) | Auto-detected (`herdr` / `hc` / `rex`) |
| `clhr` | `clove-herdr` | [Clove](https://clove.fast) (`clove`) | [Herdr Classic](https://herdr.dev) (`herdr`) |
| `clhc` | `clove-hc` | [Clove](https://clove.fast) (`clove`) | [Herdr Core](https://herdr.dev) (`hc`) |
| `clrx` | `clove-rex` | [Clove](https://clove.fast) (`clove`) | [Rex](https://www.superlogical.com/rex) (`rex`) |
| `clmux` | `clove-mux` | [Clove](https://clove.fast) (`clove`) | Auto-detected (`herdr` / `hc` / `rex`) |

## Syntax

```sh
<cmd> [<agent>] <branch> [--base|-b <ref>] [--space|-s <name>] [--force] [--] [<prompt / agent args...>]
```

- **`<agent>`** (optional): `claude`, `codex`, `pi`, or `opencode` (customizable via `ZTM_AGENTS`).
- **`<branch>`**: full branch name (e.g. `feat/auth/login`), PR/MR ref (`pr:123` / `mr:123` / URL for `wt`), or existing branch/clone.
- **`--base`, `-b <ref>`**: start point when creating a new branch (rejected if the branch or clone already exists).
- **`--space`, `-s <name>`**: override the multiplexer space, terminal, or session name.
- **`--force`**: allow running a different multiplexer from inside an active multiplexer session (overrides the cross-multiplexer guard).
- **`--`**: pass all remaining arguments verbatim to the agent.

### Rules

- **Cross-multiplexer guard**: running a command for one multiplexer from inside another (`HERDR_ENV=1`/`HERDR_PANE_ID` for `herdr`, `HC_TERMINAL_ID` for `hc`, `REX_BLOCK` for `rex`, using `TERM_PROGRAM` as tie-breaker if multiple markers are present) is blocked before touching worktrees with a yellow warning, suggested commands for the current shell, and the `--force` override hint.
- **Generic mux commands**: `wtmux` / `worktrunk-mux` and `clmux` / `clove-mux` auto-detect the current shell's multiplexer (or fall back to `ZTM_DEFAULT_MUX` when run outside a multiplexer).
- **Label naming**: slashed branches keep their full name in Git/`wt`/`clove`, while the multiplexer label defaults to the last `/`-separated segment (`feat/auth/login` → `login`).
- **No-agent safety**: omitting `<agent>` rejects any trailing prompt/arguments (`exit 2`) before touching worktrees.
- **Pre-flight checks**: verifies `jq`, the target multiplexer binary, the target worktree binary, a Git repo, and repo initialization (`wt config create` / `clove init`) before mutating state. Binaries are checked at call time, so `PATH` entries added later in `~/.zshrc` work normally.

## Examples

```sh
# Open a Worktrunk worktree in whichever multiplexer you are currently inside
wtmux feat/auth/login

# Open a Worktrunk worktree in Herdr Classic (shell only)
wthr feat/auth/login

# Create a Clove clone in Herdr Core and start Claude Code
clove-hc claude feat/auth/login "Implement OAuth callback"

# Launch Codex in a Worktrunk + Rex session with an unquoted prompt
wtrx codex fix/billing/rounding fix rounding bug in invoice total

# Create from a base branch, custom space name, and raw agent flags
worktrunk-rex pi feat/new-ui -b main -s ui-work -- --model sonnet "Build header"

# Check out an existing PR in Clove + Herdr Classic
clhr feat/pr-fix -s review

# Force opening in Herdr Classic even when running inside Rex
wthr feat/auth/login --force
```

## Install

### Oh My Zsh (manual or submodule)

```sh
git clone https://github.com/championswimmer/zsh-tree-muxer \
  ${ZSH_CUSTOM:-~/.oh-my-zsh/custom}/plugins/zsh-tree-muxer
```

Or as a submodule inside `~/.oh-my-zsh`:

```sh
git submodule add https://github.com/championswimmer/zsh-tree-muxer.git \
  custom/plugins/zsh-tree-muxer
```

Enable in `~/.zshrc`:

```zsh
plugins=(... zsh-tree-muxer)
```

### Requirements

- `zsh` and `jq`
- Worktrunk (`wt`) and/or Clove (`clove`) initialized for the target repo
- Herdr (`herdr`), Herdr Core (`hc`), and/or Rex (`rex`) on `PATH`

## Configuration

| Variable | Default | Purpose |
|---|---|---|
| `ZTM_AGENTS` | `(claude codex pi opencode)` | Recognized agent names as first argument. |
| `ZTM_USE_TUI_COMPAT_CODING_AGENT` | `HERDR_USE_TUI_COMPAT_CODING_AGENT` or `0` | Set `1` for scrollback-friendly flags (`codex --no-alt-screen`, `pi --tui-mode regular`, `CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN=1`). |
| `ZTM_REX_MODE` | `session` | `session` creates/reuses a Rex session per label; `window` opens a tab in the current/first session. |
| `ZTM_REX_SERVER` | _(unset)_ | Optional Rex server target passed as `-S <server>`. |
| `ZTM_WT_REQUIRE_PROJECT_CONFIG` | `0` | Set `1` to require `<repo>/.config/wt.toml` instead of accepting global Worktrunk config. |
| `ZTM_DEFAULT_MUX` | _(unset)_ | Default multiplexer (`hr`/`herdr`, `hc`/`herdr-core`, `rx`/`rex`) for `wtmux`/`clmux` outside a multiplexer. |
| `ZTM_COLOR` | `auto` | Warning color mode: `auto` (yellow when stderr is a TTY and `NO_COLOR` is unset), `always`, or `never`. |

## Multiplexer Notes

- **`herdr`**: calls `herdr worktree open` and `herdr pane run`.
- **`hc`**: sanitizes names to `[a-z0-9_-]` (max 32 chars), launches with `--bg --no-parent --keep`, reuses matching same-cwd terminals, and adds `--no-daemon` for `codex`.
- **`rex`**: launches agents with `--interactive` (so `~/.zshrc` `PATH` additions are available) and best-effort focuses the session when a single Rex app client is connected.
- **`opencode`**: bare prompt arguments are passed via `--prompt`; use `--` to pass raw flags.

## Testing

```sh
zsh tests/test_tree_muxer.zsh
```

## License

[MIT](LICENSE)
