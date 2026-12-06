# zsh-tree-muxer — Worktree + Terminal Multiplexer bridge for AI coding agents.
#
# Worktree managers:
#   wt = Worktrunk (https://worktrunk.dev)
#   cl = Clove     (https://clove.fast)
#
# Terminal multiplexers:
#   hr = Herdr Classic 1.0 (https://herdr.dev)
#   hc = Herdr Core / 2    (https://herdr.dev)
#   rx = Rex               (https://www.superlogical.com/rex)
#
# Commands (short and full names):
#   wthr / worktrunk-herdr [<agent>] <branch> [--base|-b <ref>] [--space|-s <name>] [--] [prompt/args...]
#   wthc / worktrunk-hc    [<agent>] <branch> [--base|-b <ref>] [--space|-s <name>] [--] [prompt/args...]
#   wtrx / worktrunk-rex   [<agent>] <branch> [--base|-b <ref>] [--space|-s <name>] [--] [prompt/args...]
#   clhr / clove-herdr     [<agent>] <branch> [--base|-b <ref>] [--space|-s <name>] [--] [prompt/args...]
#   clhc / clove-hc        [<agent>] <branch> [--base|-b <ref>] [--space|-s <name>] [--] [prompt/args...]
#   clrx / clove-rex       [<agent>] <branch> [--base|-b <ref>] [--space|-s <name>] [--] [prompt/args...]

if (( ! $+ZTM_AGENTS )); then
  typeset -ga ZTM_AGENTS=(claude codex pi opencode)
fi

if [[ ${ZTM_INIT_WT_SHELL:-1} == 1 ]] && (( $+commands[wt] && ! $+functions[wt] )); then
  _ztm_wt_init=$(command wt config shell init zsh 2>/dev/null)
  [[ -n $_ztm_wt_init ]] && eval "$_ztm_wt_init"
  unset _ztm_wt_init
fi

_ztm_usage() {
  local caller=$1
  print -r -- "usage: $caller [<agent>] <branch> [--base|-b <ref>] [--space|-s <name>] [--] [<prompt/args...>]"
}

_ztm_help() {
  local caller=$1 tree=$2 mux=$3
  local tree_desc mux_desc
  case $tree in
    wt) tree_desc='Worktrunk (wt)' ;;
    cl) tree_desc='Clove (clove)' ;;
  esac
  case $mux in
    hr) mux_desc='Herdr Classic 1.0 (herdr)' ;;
    hc) mux_desc='Herdr Core (hc)' ;;
    rx) mux_desc='Rex (rex)' ;;
  esac
  print -r -- "$caller — open a $tree_desc worktree in $mux_desc and optionally start an agent
  $caller [<agent>] <branch> [--base|-b <ref>] [--space|-s <name>] [--] [<prompt/args...>]
  name:   --space/-s, else last '/'-separated segment of <branch>
  agents: ${ZTM_AGENTS[*]}"
}

# Build the agent command argv into reply_cmd and set reply_claude_alt_env=0|1.
_ztm_build_agent_cmd() {
  local mux=$1 agent=$2 passthrough=$3; shift 3
  local -a raw_args=("$@")
  local use_compat=${ZTM_USE_TUI_COMPAT_CODING_AGENT:-${HERDR_USE_TUI_COMPAT_CODING_AGENT:-0}}

  reply_cmd=()
  reply_claude_alt_env=0

  local has_flag=0 arg
  for arg in "${raw_args[@]}"; do
    if [[ $arg == -* ]]; then
      has_flag=1
      break
    fi
  done

  local -a norm_args=()
  if (( ! passthrough && ! has_flag && $#raw_args > 0 )); then
    case $agent in
      claude|codex)
        if (( $#raw_args > 1 )); then
          norm_args=("${(j: :)raw_args}")
        else
          norm_args=("${raw_args[@]}")
        fi
        ;;
      opencode)
        norm_args=(--prompt "${(j: :)raw_args}")
        ;;
      *)
        norm_args=("${raw_args[@]}")
        ;;
    esac
  else
    norm_args=("${raw_args[@]}")
  fi

  local -a extra_flags=()

  if [[ $mux == hc && $agent == codex ]]; then
    if (( ! ${norm_args[(Ie)--no-daemon]} )); then
      extra_flags+=(--no-daemon)
    fi
  fi

  if [[ $use_compat == 1 ]]; then
    case $agent in
      codex)
        (( ${norm_args[(Ie)--no-alt-screen]} )) || extra_flags+=(--no-alt-screen)
        ;;
      pi)
        local has_tui_mode=0
        for arg in "${norm_args[@]}"; do
          [[ $arg == -- ]] && break
          if [[ $arg == --tui-mode || $arg == --tui-mode=* ]]; then
            has_tui_mode=1
            break
          fi
        done
        (( has_tui_mode )) || extra_flags+=(--tui-mode regular)
        ;;
      claude)
        reply_claude_alt_env=1
        ;;
    esac
  fi

  reply_cmd=("$agent" "${extra_flags[@]}" "${norm_args[@]}")
}

# Worktree provider: Worktrunk (wt).
# Sets reply_wt_path and reply_repo_root.
_ztm_tree_wt() {
  local caller=$1 branch=$2 base=$3
  reply_wt_path=''
  reply_repo_root=''

  local repo_root
  repo_root=$(command git worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')
  [[ -n $repo_root ]] || repo_root=$(command git rev-parse --show-toplevel 2>/dev/null)

  local user_cfg sys_cfg proj_cfg
  user_cfg=${WORKTRUNK_CONFIG_PATH:-${XDG_CONFIG_HOME:-$HOME/.config}/worktrunk/config.toml}
  sys_cfg=${WORKTRUNK_SYSTEM_CONFIG_PATH:-/etc/xdg/worktrunk/config.toml}
  proj_cfg=${WORKTRUNK_PROJECT_CONFIG_PATH:-$repo_root/.config/wt.toml}
  if [[ $proj_cfg != /* && -n $repo_root ]]; then
    proj_cfg="$repo_root/$proj_cfg"
  fi

  if [[ ${ZTM_WT_REQUIRE_PROJECT_CONFIG:-0} == 1 ]]; then
    if [[ ! -f $proj_cfg ]]; then
      print -u2 "$caller: worktrunk is not initialized for this repository; run 'wt config create --project' first"
      return 1
    fi
  else
    if [[ ! -f $user_cfg && ! -f $sys_cfg && ! -f $proj_cfg ]]; then
      print -u2 "$caller: worktrunk is not initialized; run 'wt config create' (user config) or 'wt config create --project' (repo config) first"
      return 1
    fi
  fi

  local -a wt_switch=()
  if [[ $branch == (pr:*|mr:*|http://*|https://*) ]] || command git show-ref --verify --quiet "refs/heads/$branch"; then
    if [[ -n $base ]]; then
      print -u2 "$caller: $branch already exists; --base only applies when creating a branch"
      return 2
    fi
    wt_switch=("$branch")
  else
    wt_switch=(--create "$branch")
    [[ -z $base ]] || wt_switch+=(--base "$base")
  fi

  local out wt_path
  out=$(command wt switch "${wt_switch[@]}" --no-cd --yes --format json) || return
  wt_path=$(print -r -- "$out" | jq -r '.path // empty')
  if [[ -z $wt_path || ! -d $wt_path ]]; then
    print -u2 "$caller: worktrunk returned no path"
    return 1
  fi

  local refreshed_root
  refreshed_root=$(command git -C "$wt_path" worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')
  [[ -n $refreshed_root ]] && repo_root=$refreshed_root

  reply_wt_path=$wt_path
  reply_repo_root=$repo_root
}

# Worktree provider: Clove (clove).
# Sets reply_wt_path and reply_repo_root.
_ztm_tree_cl() {
  local caller=$1 branch=$2 base=$3
  reply_wt_path=''
  reply_repo_root=''

  local status_json golden repo_root
  if ! status_json=$(command clove status --json 2>/dev/null); then
    print -u2 "$caller: clove is not initialized for this repository; run 'clove init' first"
    return 1
  fi

  golden=$(print -r -- "$status_json" | jq -r '.golden // empty' 2>/dev/null)
  if [[ -z $golden ]]; then
    print -u2 "$caller: clove is not initialized for this repository; run 'clove init' first"
    return 1
  fi
  repo_root=$(print -r -- "$status_json" | jq -r '.root // empty' 2>/dev/null)

  local ls_json existing_name existing_path sanitized cl_path out
  ls_json=$(command clove ls --fast --json 2>/dev/null) || ls_json='[]'
  [[ -n $ls_json ]] || ls_json='[]'
  sanitized=${branch//\//-}

  existing_name=$(print -r -- "$ls_json" | jq -r --arg b "$branch" --arg s "$sanitized" '(.[]? | select(.branch == $b or .name == $b or .name == $s) | .name) // empty' 2>/dev/null | head -n 1)
  existing_path=$(print -r -- "$ls_json" | jq -r --arg b "$branch" --arg s "$sanitized" '(.[]? | select(.branch == $b or .name == $b or .name == $s) | .path) // empty' 2>/dev/null | head -n 1)

  if [[ -n $existing_name ]]; then
    if [[ -n $base ]]; then
      print -u2 "$caller: clone for $branch already exists; --base only applies when creating a branch"
      return 2
    fi
    cl_path=$(command clove path "$existing_name" 2>/dev/null) || true
    [[ -n $cl_path ]] || cl_path=$existing_path
  else
    local -a clove_args=(new --no-cd --json)
    [[ -z $base ]] || clove_args+=(--base "$base")
    clove_args+=("$branch")
    out=$(command clove "${clove_args[@]}") || return
    cl_path=$(print -r -- "$out" | jq -r '.path // empty')
  fi

  if [[ -z $cl_path || ! -d $cl_path ]]; then
    print -u2 "$caller: clove returned no path"
    return 1
  fi

  if [[ -z $repo_root || ! -d $repo_root ]]; then
    repo_root=$(command git -C "$cl_path" worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')
  fi

  reply_wt_path=$cl_path
  reply_repo_root=$repo_root
}

# Multiplexer backend: Herdr Classic 1.0 (herdr).
_ztm_mux_hr() {
  local caller=$1 repo_root=$2 wt_path=$3 branch=$4 label=$5 agent=$6 passthrough=$7
  shift 7
  local -a agent_args=("$@")

  local out already_open pane
  out=$(command herdr worktree open --cwd "$repo_root" --path "$wt_path" --label "$label" --focus) || return
  already_open=$(print -r -- "$out" | jq -r '.result.already_open // false')
  if [[ $already_open == true ]]; then
    print -r -- "focused $branch in herdr space ($label) ($wt_path)"
  else
    print -r -- "opened $branch in new herdr space ($label) ($wt_path)"
  fi
  [[ -n $agent ]] || return 0

  pane=$(print -r -- "$out" | jq -r '.result.root_pane.pane_id // .result.pane.pane_id // empty')
  if [[ -z $pane ]]; then
    print -u2 "$caller: could not find a herdr pane to run the agent in"
    return 1
  fi

  local -a reply_cmd=()
  local reply_claude_alt_env=0
  _ztm_build_agent_cmd hr "$agent" "$passthrough" "${agent_args[@]}"
  if (( reply_claude_alt_env )); then
    reply_cmd=(env CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN=1 "${reply_cmd[@]}")
  fi

  command herdr pane run "$pane" "${(j: :)${(q-)reply_cmd[@]}}" >/dev/null || return
  print -r -- "started $agent in herdr pane $pane"
}

# Sanitize a label for `hc --name` (1-32 chars of [a-z0-9_-]).
_ztm_hc_sanitize_name() {
  local raw=${1:l}
  raw=${raw//[^a-z0-9_-]/-}
  while [[ $raw == *--* ]]; do
    raw=${raw//--/-}
  done
  while [[ $raw == -* ]]; do
    raw=${raw#-}
  done
  while [[ $raw == *- ]]; do
    raw=${raw%-}
  done
  if (( ${#raw} > 32 )); then
    raw=${raw:0:32}
    while [[ $raw == *- ]]; do
      raw=${raw%-}
    done
  fi
  [[ -n $raw ]] || raw='ztm'
  print -r -- "$raw"
}

# Multiplexer backend: Herdr Core / Herdr 2 (hc).
_ztm_mux_hc() {
  local caller=$1 repo_root=$2 wt_path=$3 branch=$4 label=$5 agent=$6 passthrough=$7
  shift 7
  local -a agent_args=("$@")

  local hc_name ls_json existing_addr existing_cwd
  hc_name=$(_ztm_hc_sanitize_name "$label")

  ls_json=$(command hc ls --json 2>/dev/null) || ls_json='{}'
  [[ -n $ls_json ]] || ls_json='{}'
  existing_addr=$(print -r -- "$ls_json" | jq -r --arg n "$hc_name" '(.terminals[]? | select(.name == $n) | .address) // empty' 2>/dev/null | head -n 1)
  existing_cwd=$(print -r -- "$ls_json" | jq -r --arg n "$hc_name" '(.terminals[]? | select(.name == $n) | .cwd) // empty' 2>/dev/null | head -n 1)

  if [[ -n $existing_addr ]]; then
    if [[ -n $existing_cwd && $existing_cwd != $wt_path ]]; then
      print -u2 "$caller: hc terminal '$hc_name' ($existing_addr) is already running in $existing_cwd; pass --space <name> to use a different name"
      return 1
    fi
    print -r -- "hc terminal ($hc_name, $existing_addr) already running ($wt_path); attach with: hc attach $hc_name"
    return 0
  fi

  local -a hc_args=(run --bg --json --no-parent --keep --name "$hc_name" --cwd "$wt_path")
  if [[ -n $agent ]]; then
    local -a reply_cmd=()
    local reply_claude_alt_env=0
    _ztm_build_agent_cmd hc "$agent" "$passthrough" "${agent_args[@]}"
    if (( reply_claude_alt_env )); then
      reply_cmd=(env CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN=1 "${reply_cmd[@]}")
    fi
    hc_args+=(-- "${reply_cmd[@]}")
  fi

  local out addr
  out=$(command hc "${hc_args[@]}") || return
  addr=$(print -r -- "$out" | jq -r '.address // .terminal.address // empty' 2>/dev/null)
  if [[ -n $agent ]]; then
    print -r -- "started $agent in new hc terminal ($hc_name${addr:+, $addr}) ($wt_path)"
  else
    print -r -- "opened $branch in new hc terminal ($hc_name${addr:+, $addr}) ($wt_path)"
  fi
}

# Best-effort focus of a Rex session in a connected Rex app client.
_ztm_rex_focus_session() {
  local session_id=$1
  shift
  local -a rex_base=("$@")
  [[ -n $session_id ]] || return 0

  local target_client=${REX_CLIENT:-}
  if [[ -z $target_client ]]; then
    local clients_json
    clients_json=$(command rex "${rex_base[@]}" client ls --json 2>/dev/null) || return 0
    local -a app_clients=("${(@f)$(print -r -- "$clients_json" | jq -r '.clients[]? | select(.info.kind == "app" and .connection_state == "connected") | .client_id // empty' 2>/dev/null)}")
    if (( $#app_clients == 1 )) && [[ -n ${app_clients[1]} ]]; then
      target_client=${app_clients[1]}
    fi
  fi

  [[ -n $target_client ]] || return 0
  command rex "${rex_base[@]}" -C "$target_client" do session.select "session_id=$session_id" >/dev/null 2>&1 || true
}

# Multiplexer backend: Rex (rex).
_ztm_mux_rx() {
  local caller=$1 repo_root=$2 wt_path=$3 branch=$4 label=$5 agent=$6 passthrough=$7
  shift 7
  local -a agent_args=("$@")

  local -a rex_base=()
  [[ -z ${ZTM_REX_SERVER:-} ]] || rex_base=(-S "$ZTM_REX_SERVER")

  local -a reply_cmd=() rex_env=()
  local reply_claude_alt_env=0
  if [[ -n $agent ]]; then
    _ztm_build_agent_cmd rx "$agent" "$passthrough" "${agent_args[@]}"
    if (( reply_claude_alt_env )); then
      rex_env=(--env CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN=1)
    fi
  fi

  local mode=${ZTM_REX_MODE:-session}
  local session_id='' out

  if [[ $mode == window ]]; then
    if [[ -n ${REX_BLOCK:-} ]]; then
      session_id=$(command rex "${rex_base[@]}" whoami --json 2>/dev/null | jq -r '.session_id // empty')
    fi
    if [[ -z $session_id ]]; then
      session_id=$(command rex "${rex_base[@]}" ls --json 2>/dev/null | jq -r '.sessions[0].session_id // empty')
    fi

    if [[ -n $session_id ]]; then
      local win_json window_id
      win_json=$(command rex "${rex_base[@]}" window ls -s "$session_id" --json 2>/dev/null) || win_json='{}'
      window_id=$(print -r -- "$win_json" | jq -r --arg l "$label" '.windows[]? | select(.label == $l) | .window_id // empty' 2>/dev/null | head -n 1)
      if [[ -n $window_id && -z $agent ]]; then
        command rex "${rex_base[@]}" focus -s "$session_id" "$window_id" >/dev/null 2>&1 || true
        print -r -- "focused $branch in rex window ($label) ($wt_path)"
        return 0
      fi
      if [[ -z $agent ]]; then
        out=$(command rex "${rex_base[@]}" window new -s "$session_id" "$label" -c "$wt_path" --json) || return
        print -r -- "opened $branch in new rex window ($label) ($wt_path)"
      else
        out=$(command rex "${rex_base[@]}" window new -s "$session_id" "$label" -c "$wt_path" --interactive "${rex_env[@]}" --json -- "${reply_cmd[@]}") || return
        print -r -- "started $agent in new rex window ($label) ($wt_path)"
      fi
      return 0
    fi
  fi

  # Session mode (default, or fallback when window mode has no existing session).
  local ls_json
  ls_json=$(command rex "${rex_base[@]}" ls --json 2>/dev/null) || ls_json='{}'
  [[ -n $ls_json ]] || ls_json='{}'
  session_id=$(print -r -- "$ls_json" | jq -r --arg l "$label" '.sessions[]? | select(.label == $l) | .session_id // empty' 2>/dev/null | head -n 1)

  if [[ -n $session_id ]]; then
    _ztm_rex_focus_session "$session_id" "${rex_base[@]}"
    if [[ -z $agent ]]; then
      print -r -- "focused $branch in rex session ($label, $session_id) ($wt_path)"
      return 0
    fi
    out=$(command rex "${rex_base[@]}" window new -s "$session_id" "$agent" -c "$wt_path" --interactive "${rex_env[@]}" --json -- "${reply_cmd[@]}") || return
    print -r -- "started $agent in rex session ($label, $session_id) ($wt_path)"
    return 0
  fi

  if [[ -z $agent ]]; then
    out=$(command rex "${rex_base[@]}" new "$label" -c "$wt_path" --window "$label" --json) || return
    session_id=$(print -r -- "$out" | jq -r '.session_id // empty' 2>/dev/null)
    [[ -n $session_id ]] && _ztm_rex_focus_session "$session_id" "${rex_base[@]}"
    print -r -- "opened $branch in new rex session ($label${session_id:+, $session_id}) ($wt_path)"
  else
    out=$(command rex "${rex_base[@]}" new "$label" -c "$wt_path" --window "$label" --interactive "${rex_env[@]}" --json -- "${reply_cmd[@]}") || return
    session_id=$(print -r -- "$out" | jq -r '.session_id // empty' 2>/dev/null)
    [[ -n $session_id ]] && _ztm_rex_focus_session "$session_id" "${rex_base[@]}"
    print -r -- "started $agent in new rex session ($label${session_id:+, $session_id}) ($wt_path)"
  fi
}

_ztm_dispatch() {
  local caller=$1 tree=$2 mux=$3
  shift 3

  if [[ ${1-} == (-h|--help) ]]; then
    _ztm_help "$caller" "$tree" "$mux"
    return 0
  fi

  local agent=''
  if (( $# >= 1 )) && (( ${ZTM_AGENTS[(Ie)$1]} )); then
    agent=$1
    shift
  fi

  if (( $# < 1 )); then
    print -u2 "$(_ztm_usage "$caller")"
    return 2
  fi

  local branch=$1
  shift

  local base='' label='' passthrough=0
  local -a agent_args=()
  while (( $# )); do
    case $1 in
      -b|--base)
        (( $# >= 2 )) || { print -u2 "$caller: $1 requires a branch"; return 2; }
        base=$2; shift 2 ;;
      --base=*)
        base=${1#--base=}
        [[ -n $base ]] || { print -u2 "$caller: --base requires a branch"; return 2; }
        shift ;;
      -s|--space)
        (( $# >= 2 )) || { print -u2 "$caller: $1 requires a space name"; return 2; }
        label=$2; shift 2 ;;
      --space=*)
        label=${1#--space=}
        [[ -n $label ]] || { print -u2 "$caller: --space requires a space name"; return 2; }
        shift ;;
      --)
        passthrough=1
        shift
        agent_args+=("$@")
        break ;;
      *)
        agent_args+=("$1")
        shift ;;
    esac
  done

  if [[ -z $agent ]] && (( $#agent_args )); then
    print -u2 "$caller: unexpected arguments without an agent: ${agent_args[*]}"
    return 2
  fi

  if [[ -z $label ]]; then
    local stripped=${branch%/}
    label=${stripped##*/}
    [[ -n $label ]] || label=$branch
  fi

  # Pre-flight binary and git repository checks before mutating any worktree/clone.
  if (( ! $+commands[jq] )); then
    print -u2 "$caller: jq not found on PATH; install jq (https://jqlang.org)"
    return 1
  fi

  case $mux in
    hr)
      if (( ! $+commands[herdr] )); then
        print -u2 "$caller: herdr not found on PATH; install Herdr from https://herdr.dev"
        return 1
      fi
      ;;
    hc)
      if (( ! $+commands[hc] )); then
        print -u2 "$caller: hc (herdr-core) not found on PATH; install Herdr Core from https://herdr.dev"
        return 1
      fi
      ;;
    rx)
      if (( ! $+commands[rex] )); then
        print -u2 "$caller: rex not found on PATH; install Rex from https://www.superlogical.com/rex"
        return 1
      fi
      ;;
  esac

  case $tree in
    wt)
      if (( ! $+commands[wt] )); then
        print -u2 "$caller: worktrunk (wt) not found on PATH; install Worktrunk from https://worktrunk.dev"
        return 1
      fi
      ;;
    cl)
      if (( ! $+commands[clove] )); then
        print -u2 "$caller: clove not found on PATH; install Clove from https://clove.fast"
        return 1
      fi
      ;;
  esac

  if ! command git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    print -u2 "$caller: not inside a git repository"
    return 1
  fi

  local reply_wt_path='' reply_repo_root=''
  case $tree in
    wt) _ztm_tree_wt "$caller" "$branch" "$base" || return ;;
    cl) _ztm_tree_cl "$caller" "$branch" "$base" || return ;;
  esac

  case $mux in
    hr) _ztm_mux_hr "$caller" "$reply_repo_root" "$reply_wt_path" "$branch" "$label" "$agent" "$passthrough" "${agent_args[@]}" ;;
    hc) _ztm_mux_hc "$caller" "$reply_repo_root" "$reply_wt_path" "$branch" "$label" "$agent" "$passthrough" "${agent_args[@]}" ;;
    rx) _ztm_mux_rx "$caller" "$reply_repo_root" "$reply_wt_path" "$branch" "$label" "$agent" "$passthrough" "${agent_args[@]}" ;;
  esac
}

wthr()            { _ztm_dispatch wthr            wt hr "$@"; }
wthc()            { _ztm_dispatch wthc            wt hc "$@"; }
wtrx()            { _ztm_dispatch wtrx            wt rx "$@"; }
clhr()            { _ztm_dispatch clhr            cl hr "$@"; }
clhc()            { _ztm_dispatch clhc            cl hc "$@"; }
clrx()            { _ztm_dispatch clrx            cl rx "$@"; }
worktrunk-herdr() { _ztm_dispatch worktrunk-herdr wt hr "$@"; }
worktrunk-hc()    { _ztm_dispatch worktrunk-hc    wt hc "$@"; }
worktrunk-rex()   { _ztm_dispatch worktrunk-rex   wt rx "$@"; }
clove-herdr()     { _ztm_dispatch clove-herdr     cl hr "$@"; }
clove-hc()        { _ztm_dispatch clove-hc        cl hc "$@"; }
clove-rex()       { _ztm_dispatch clove-rex       cl rx "$@"; }

# --- completion ----------------------------------------------------------------
_ztm_complete_local_branch() {
  local -a branches=("${(@f)$(command git for-each-ref --format='%(refname:short)' refs/heads 2>/dev/null)}")
  (( $#branches )) && _describe -t branches 'local branch' branches
}

_ztm_complete() {
  local i=2
  (( ${ZTM_AGENTS[(Ie)${words[2]-}]} )) && i=3
  if (( CURRENT == 2 )); then
    _describe -t agents agent ZTM_AGENTS
    _ztm_complete_local_branch
  elif (( CURRENT == i )); then
    _ztm_complete_local_branch
  elif [[ ${words[CURRENT-1]-} == (-b|--base) ]]; then
    _ztm_complete_local_branch
  elif [[ ${words[CURRENT-1]-} == (-s|--space) ]]; then
    _message 'space or session name'
  elif (( CURRENT > i )); then
    _describe -t options option \
      '--base[base branch]:branch' \
      '-b[base branch]:branch' \
      '--space[space or session name]:name' \
      '-s[space or session name]:name'
  fi
}

if (( $+functions[compdef] )); then
  compdef _ztm_complete \
    wthr wthc wtrx clhr clhc clrx \
    worktrunk-herdr worktrunk-hc worktrunk-rex clove-herdr clove-hc clove-rex
fi
