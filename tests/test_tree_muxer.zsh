#!/usr/bin/env zsh
set -u

PLUGIN_DIR="${0:A:h:h}"
PLUGIN_FILE="$PLUGIN_DIR/zsh-tree-muxer.plugin.zsh"

PASS_COUNT=0
FAIL_COUNT=0

TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/ztm-test.XXXXXX")
cleanup() {
  command rm -rf "$TMP_ROOT"
}
trap cleanup EXIT

fail() {
  print -u2 -r -- "FAIL: $1"
  (( FAIL_COUNT++ ))
}

pass() {
  (( PASS_COUNT++ ))
}

assert_eq() {
  local expected=$1 actual=$2 msg=$3
  if [[ $expected == $actual ]]; then
    pass
  else
    fail "$msg (expected: '$expected', actual: '$actual')"
  fi
}

assert_contains() {
  local haystack=$1 needle=$2 msg=$3
  if [[ $haystack == *"$needle"* ]]; then
    pass
  else
    fail "$msg (expected '$needle' in '$haystack')"
  fi
}

assert_not_contains() {
  local haystack=$1 needle=$2 msg=$3
  if [[ $haystack != *"$needle"* ]]; then
    pass
  else
    fail "$msg (did not expect '$needle' in '$haystack')"
  fi
}

assert_file_contains() {
  local file=$1 needle=$2 msg=$3
  if [[ -f $file ]] && grep -Fq -- "$needle" "$file"; then
    pass
  else
    local body=''
    [[ -f $file ]] && body=$(<"$file")
    fail "$msg (expected '$needle' in $file; content: $body)"
  fi
}

assert_file_empty_or_missing() {
  local file=$1 msg=$2
  if [[ ! -s $file ]]; then
    pass
  else
    fail "$msg (expected $file to be empty/missing, got: $(<"$file"))"
  fi
}

# 1. Syntax check
if zsh -n "$PLUGIN_FILE"; then
  pass
else
  fail "zsh -n syntax check failed"
fi

# 2. Loads cleanly with minimal PATH (no wt, clove, herdr, hc, rex, jq)
MIN_BIN="$TMP_ROOT/minbin"
mkdir -p "$MIN_BIN"
for util in sed grep cat mkdir rm zsh; do
  if (( $+commands[$util] )); then
    ln -sf "${commands[$util]}" "$MIN_BIN/$util"
  fi
done
if PATH="$MIN_BIN" zsh -fc "source '$PLUGIN_FILE' && typeset -f wthr wthc wtrx wtmux clhr clhc clrx clmux worktrunk-herdr worktrunk-hc worktrunk-rex worktrunk-mux clove-herdr clove-hc clove-rex clove-mux >/dev/null"; then
  pass
else
  fail "plugin failed to load with minimal PATH"
fi

# 2b. Plugin does not wrap or define a `wt` shell function even when `wt` is on PATH
WT_INIT_BIN="$TMP_ROOT/wtinitbin"
mkdir -p "$WT_INIT_BIN"
cat > "$WT_INIT_BIN/wt" <<'EOF'
#!/usr/bin/env zsh
print -r -- "vanilla-wt:$*"
EOF
chmod +x "$WT_INIT_BIN/wt"
wt_wrap_out=$(PATH="$WT_INIT_BIN:$MIN_BIN" zsh -fc "source '$PLUGIN_FILE' && ! typeset -f wt >/dev/null 2>&1 && wt hello")
assert_eq 0 $? "plugin does not wrap wt binary"
assert_eq "vanilla-wt:hello" "$wt_wrap_out" "wt resolves directly to vanilla binary"

# Setup fake git repo, fake worktree directory, and stub binaries
REPO_DIR="$TMP_ROOT/repo"
WT_TARGET="$TMP_ROOT/worktrees/my-feature"
CL_TARGET="$TMP_ROOT/clones/feat-team-my-feature"
LOG_DIR="$TMP_ROOT/logs"
FAKE_BIN="$TMP_ROOT/bin"
WT_CFG_DIR="$TMP_ROOT/wtcfg"
mkdir -p "$REPO_DIR" "$WT_TARGET" "$CL_TARGET" "$LOG_DIR" "$FAKE_BIN" "$WT_CFG_DIR"

git -C "$REPO_DIR" init -b main >/dev/null 2>&1
git -C "$REPO_DIR" config user.email "test@example.com"
git -C "$REPO_DIR" config user.name "Test User"
print -r -- "hello" > "$REPO_DIR/README.md"
git -C "$REPO_DIR" add README.md >/dev/null 2>&1
git -C "$REPO_DIR" commit -m "init" >/dev/null 2>&1
git -C "$REPO_DIR" branch existing-branch >/dev/null 2>&1

# Link essential system utilities into FAKE_BIN
for util in jq sed grep cat head mktemp git env zsh mkdir ln rm; do
  if (( $+commands[$util] )); then
    ln -sf "${commands[$util]}" "$FAKE_BIN/$util"
  fi
done

cat > "$WT_CFG_DIR/config.toml" <<'EOF'
worktree-path = "~/.worktrees/{{ repo }}/{{ branch | sanitize }}"
EOF

# Stub wt
cat > "$FAKE_BIN/wt" <<EOF
#!/usr/bin/env zsh
print -r -- "wt:\$*" >> "$LOG_DIR/calls.log"
if [[ \${1-} == switch ]]; then
  print -r -- '{"path":"$WT_TARGET"}'
  exit 0
fi
exit 0
EOF
chmod +x "$FAKE_BIN/wt"

# Stub clove
cat > "$FAKE_BIN/clove" <<EOF
#!/usr/bin/env zsh
print -r -- "clove:\$*" >> "$LOG_DIR/calls.log"
case \${1-} in
  status)
    if [[ \${FAKE_CLOVE_UNINIT:-0} == 1 ]]; then
      print -r -- '{"root":"$REPO_DIR","golden":null}'
      exit 0
    elif [[ \${FAKE_CLOVE_FAIL:-0} == 1 ]]; then
      exit 1
    fi
    print -r -- '{"root":"$REPO_DIR","golden":{"generation":1}}'
    exit 0
    ;;
  ls)
    if [[ \${FAKE_CLOVE_EXISTING:-0} == 1 ]]; then
      print -r -- '[{"name":"feat-team-my-feature","branch":"feat/team/my-feature","path":"$CL_TARGET"}]'
    else
      print -r -- '[]'
    fi
    exit 0
    ;;
  path)
    print -r -- "$CL_TARGET"
    exit 0
    ;;
  new)
    print -r -- '{"path":"$CL_TARGET","branch":"feat/team/my-feature"}'
    exit 0
    ;;
esac
exit 0
EOF
chmod +x "$FAKE_BIN/clove"

# Stub herdr
cat > "$FAKE_BIN/herdr" <<EOF
#!/usr/bin/env zsh
print -r -- "herdr:\$*" >> "$LOG_DIR/calls.log"
if [[ \${1-} == worktree && \${2-} == open ]]; then
  local already=\${FAKE_HERDR_ALREADY:-false}
  print -r -- "{\"result\":{\"already_open\":\$already,\"root_pane\":{\"pane_id\":\"pane-42\"}}}"
  exit 0
elif [[ \${1-} == pane && \${2-} == run ]]; then
  print -r -- '{"ok":true}'
  exit 0
fi
exit 0
EOF
chmod +x "$FAKE_BIN/herdr"

# Stub hc
cat > "$FAKE_BIN/hc" <<EOF
#!/usr/bin/env zsh
print -r -- "hc:\$*" >> "$LOG_DIR/calls.log"
case \${1-} in
  ls)
    if [[ \${FAKE_HC_EXISTING:-0} == 1 ]]; then
      local cwd=\${FAKE_HC_EXISTING_CWD:-$WT_TARGET}
      print -r -- "{\"terminals\":[{\"address\":\"t9\",\"name\":\"my-feature\",\"cwd\":\"\$cwd\"}]}"
    else
      print -r -- '{"terminals":[]}'
    fi
    exit 0
    ;;
  run)
    print -r -- '{"address":"t12"}'
    exit 0
    ;;
esac
exit 0
EOF
chmod +x "$FAKE_BIN/hc"

# Stub rex
cat > "$FAKE_BIN/rex" <<EOF
#!/usr/bin/env zsh
print -r -- "rex:\${(j:|:)@}" >> "$LOG_DIR/calls.log"
local -a args=("\$@")
while (( \$#args )); do
  if [[ \${args[1]} == (-S|-C) ]]; then
    shift 2 args
  else
    break
  fi
done
case \${args[1]-} in
  ls)
    if [[ \${FAKE_REX_EXISTING_SESSION:-0} == 1 ]]; then
      print -r -- '{"sessions":[{"session_id":"session:abc","label":"my-feature"}]}'
    else
      print -r -- '{"sessions":[]}'
    fi
    exit 0
    ;;
  client)
    if [[ \${FAKE_REX_ONE_APP:-0} == 1 ]]; then
      print -r -- '{"clients":[{"client_id":"client:app1","info":{"kind":"app"},"connection_state":"connected"}]}'
    else
      print -r -- '{"clients":[]}'
    fi
    exit 0
    ;;
  whoami)
    print -r -- '{"session_id":"session:abc"}'
    exit 0
    ;;
  window)
    if [[ \${args[2]-} == ls ]]; then
      if [[ \${FAKE_REX_EXISTING_WINDOW:-0} == 1 ]]; then
        print -r -- '{"windows":[{"window_id":"window:w1","label":"my-feature"}]}'
      else
        print -r -- '{"windows":[]}'
      fi
    else
      print -r -- '{"window_id":"window:new","block_ids":["block:b1"]}'
    fi
    exit 0
    ;;
  new)
    print -r -- '{"session_id":"session:new1","initial_windows":[{"block_ids":["block:b1"]}]}'
    exit 0
    ;;
esac
exit 0
EOF
chmod +x "$FAKE_BIN/rex"

reset_logs() {
  : > "$LOG_DIR/calls.log"
}

export PATH="$FAKE_BIN"
export WORKTRUNK_CONFIG_PATH="$WT_CFG_DIR/config.toml"
export WORKTRUNK_SYSTEM_CONFIG_PATH="$WT_CFG_DIR/nonexistent-system.toml"
export WORKTRUNK_PROJECT_CONFIG_PATH="$WT_CFG_DIR/nonexistent-proj.toml"
unset ZTM_USE_TUI_COMPAT_CODING_AGENT HERDR_USE_TUI_COMPAT_CODING_AGENT ZTM_REX_MODE ZTM_REX_SERVER ZTM_WT_REQUIRE_PROJECT_CONFIG REX_CLIENT REX_BLOCK HERDR_ENV HERDR_PANE_ID HC_TERMINAL_ID TERM_PROGRAM ZTM_DEFAULT_MUX ZTM_COLOR NO_COLOR

source "$PLUGIN_FILE"
cd "$REPO_DIR"

# 3. Help flags for all 16 commands (short and expanded)
for cmd in wthr wthc wtrx wtmux clhr clhc clrx clmux worktrunk-herdr worktrunk-hc worktrunk-rex worktrunk-mux clove-herdr clove-hc clove-rex clove-mux; do
  out=$($cmd -h)
  assert_eq 0 $? "$cmd -h exit code"
  assert_contains "$out" "$cmd" "$cmd -h mentions command"
  out=$($cmd --help)
  assert_eq 0 $? "$cmd --help exit code"
  assert_contains "$out" "last '/'-separated segment" "$cmd --help mentions branch naming"
done

# 4. Missing args -> exit 2
for cmd in wthr wthc wtrx wtmux clhr clhc clrx clmux worktrunk-herdr worktrunk-hc worktrunk-rex worktrunk-mux clove-herdr clove-hc clove-rex clove-mux; do
  $cmd >/dev/null 2>&1
  assert_eq 2 $? "$cmd with no args exits 2"
  $cmd claude >/dev/null 2>&1
  assert_eq 2 $? "$cmd with only agent exits 2"
done

# 5. No-agent + prompt -> exits 2 without calling worktree tool
reset_logs
err=$(wthr feat/team/my-feature "unexpected prompt" 2>&1)
assert_eq 2 $? "no agent with prompt exits 2"
assert_contains "$err" "wthr: unexpected arguments without an agent" "no agent prompt error message"
assert_file_empty_or_missing "$LOG_DIR/calls.log" "no worktree tool called on arg error"

reset_logs
err=$(clove-rex feat/team/my-feature "unexpected prompt" 2>&1)
assert_eq 2 $? "clove-rex no agent with prompt exits 2"
assert_contains "$err" "clove-rex: unexpected arguments without an agent" "expanded cmd error reports caller name"
assert_file_empty_or_missing "$LOG_DIR/calls.log" "clove-rex no worktree tool called on arg error"

# 6. All 6 combos: agent + slashed branch + quoted prompt
reset_logs
out=$(wthr claude feat/team/my-feature "Fix auth bug")
assert_eq 0 $? "wthr claude exit 0"
assert_file_contains "$LOG_DIR/calls.log" "wt:switch --create feat/team/my-feature --no-cd --yes --format json" "wthr wt call"
assert_file_contains "$LOG_DIR/calls.log" "herdr:worktree open --cwd $REPO_DIR --path $WT_TARGET --label my-feature --focus" "wthr herdr label"
assert_file_contains "$LOG_DIR/calls.log" "herdr:pane run pane-42 claude 'Fix auth bug'" "wthr pane run"

reset_logs
out=$(wthc claude feat/team/my-feature "Fix auth bug")
assert_eq 0 $? "wthc claude exit 0"
assert_file_contains "$LOG_DIR/calls.log" "hc:run --bg --json --no-parent --keep --name my-feature --cwd $WT_TARGET -- claude Fix auth bug" "wthc hc run"

reset_logs
out=$(wtrx claude feat/team/my-feature "Fix auth bug")
assert_eq 0 $? "wtrx claude exit 0"
assert_file_contains "$LOG_DIR/calls.log" "rex:new|my-feature|-c|$WT_TARGET|--window|my-feature|--interactive|--json|--|claude|Fix auth bug" "wtrx rex new"

reset_logs
out=$(clhr claude feat/team/my-feature "Fix auth bug")
assert_eq 0 $? "clhr claude exit 0"
assert_file_contains "$LOG_DIR/calls.log" "clove:new --no-cd --json feat/team/my-feature" "clhr clove new"
assert_file_contains "$LOG_DIR/calls.log" "herdr:worktree open --cwd $REPO_DIR --path $CL_TARGET --label my-feature --focus" "clhr herdr open"

reset_logs
out=$(clhc claude feat/team/my-feature "Fix auth bug")
assert_eq 0 $? "clhc claude exit 0"
assert_file_contains "$LOG_DIR/calls.log" "hc:run --bg --json --no-parent --keep --name my-feature --cwd $CL_TARGET -- claude Fix auth bug" "clhc hc run"

reset_logs
out=$(clrx claude feat/team/my-feature "Fix auth bug")
assert_eq 0 $? "clrx claude exit 0"
assert_file_contains "$LOG_DIR/calls.log" "rex:new|my-feature|-c|$CL_TARGET|--window|my-feature|--interactive|--json|--|claude|Fix auth bug" "clrx rex new"

# 7. Unquoted multi-word prompt joined for claude/codex, and opencode --prompt
reset_logs
out=$(wthc codex feat/team/my-feature fix the rounding bug)
assert_eq 0 $? "wthc codex unquoted prompt exit 0"
assert_file_contains "$LOG_DIR/calls.log" "hc:run --bg --json --no-parent --keep --name my-feature --cwd $WT_TARGET -- codex --no-daemon fix the rounding bug" "wthc codex injects --no-daemon and joins prompt"

reset_logs
out=$(wtrx opencode feat/team/my-feature "explain this module")
assert_eq 0 $? "wtrx opencode prompt exit 0"
assert_file_contains "$LOG_DIR/calls.log" "rex:new|my-feature|-c|$WT_TARGET|--window|my-feature|--interactive|--json|--|opencode|--prompt|explain this module" "wtrx opencode uses --prompt"

reset_logs
out=$(wtrx opencode feat/team/my-feature -- --continue)
assert_eq 0 $? "wtrx opencode passthrough exit 0"
assert_file_contains "$LOG_DIR/calls.log" "rex:new|my-feature|-c|$WT_TARGET|--window|my-feature|--interactive|--json|--|opencode|--continue" "wtrx opencode passthrough preserves flags"

# 8. Agent flags + -- passthrough
reset_logs
out=$(wthr pi feat/team/my-feature -- --model sonnet "Build header")
assert_eq 0 $? "wthr pi passthrough exit 0"
assert_file_contains "$LOG_DIR/calls.log" "herdr:pane run pane-42 pi --model sonnet 'Build header'" "wthr pi passthrough"

# 9. No agent + slashed branch + trailing slash + --base + --space
reset_logs
out=$(wthr feat/team/my-feature/ --base main)
assert_eq 0 $? "wthr no-agent trailing slash exit 0"
assert_file_contains "$LOG_DIR/calls.log" "wt:switch --create feat/team/my-feature/ --base main --no-cd --yes --format json" "wthr --base"
assert_file_contains "$LOG_DIR/calls.log" "herdr:worktree open --cwd $REPO_DIR --path $WT_TARGET --label my-feature --focus" "trailing slash stripped to my-feature"
assert_not_contains "$(<"$LOG_DIR/calls.log")" "pane run" "no agent does not call pane run"

reset_logs
out=$(clhr feat/team/my-feature -b main -s custom-space)
assert_eq 0 $? "clhr -b -s exit 0"
assert_file_contains "$LOG_DIR/calls.log" "clove:new --no-cd --json --base main feat/team/my-feature" "clhr --base"
assert_file_contains "$LOG_DIR/calls.log" "herdr:worktree open --cwd $REPO_DIR --path $CL_TARGET --label custom-space --focus" "clhr -s custom-space"

# 10. Existing branch / existing clove clone reuse and --base error
reset_logs
out=$(wthr existing-branch)
assert_eq 0 $? "wthr existing branch exit 0"
assert_file_contains "$LOG_DIR/calls.log" "wt:switch existing-branch --no-cd --yes --format json" "wthr reuses existing branch without --create"

reset_logs
err=$(wthr existing-branch --base main 2>&1)
assert_eq 2 $? "wthr existing branch with --base exits 2"
assert_contains "$err" "already exists; --base only applies when creating a branch" "wthr existing branch --base error"

reset_logs
out=$(export FAKE_CLOVE_EXISTING=1; clhr feat/team/my-feature)
assert_eq 0 $? "clhr existing clone exit 0"
assert_file_contains "$LOG_DIR/calls.log" "clove:path feat-team-my-feature" "clhr calls clove path on existing clone"
assert_not_contains "$(<"$LOG_DIR/calls.log")" "clove:new" "clhr does not call clove new on existing clone"

reset_logs
err=$(export FAKE_CLOVE_EXISTING=1; clhr feat/team/my-feature --base main 2>&1)
assert_eq 2 $? "clhr existing clone with --base exits 2"
assert_contains "$err" "already exists; --base only applies when creating a branch" "clhr existing clone --base error"

# 11. hc name sanitization, existing terminal reuse, and conflict
reset_logs
out=$(wthc feat/FEAT/My.Long.Branch_Name_Exceeding_32_Characters)
assert_eq 0 $? "wthc long name sanitization exit 0"
# "My.Long.Branch_Name_Exceeding_32_Characters" -> "my-long-branch_name_exceeding_32" (32 chars)
assert_file_contains "$LOG_DIR/calls.log" "--name my-long-branch_name_exceeding_32" "hc name sanitized and <= 32 chars"

reset_logs
out=$(export FAKE_HC_EXISTING=1 FAKE_HC_EXISTING_CWD="$WT_TARGET"; wthc feat/team/my-feature)
assert_eq 0 $? "wthc existing terminal same cwd exit 0"
assert_contains "$out" "already running ($WT_TARGET)" "wthc reuses same-cwd terminal"
assert_not_contains "$(<"$LOG_DIR/calls.log")" "hc:run" "wthc does not spawn duplicate terminal"

reset_logs
err=$(export FAKE_HC_EXISTING=1 FAKE_HC_EXISTING_CWD="/tmp/other-dir"; wthc feat/team/my-feature 2>&1)
assert_eq 1 $? "wthc existing terminal different cwd exits 1"
assert_contains "$err" "already running in /tmp/other-dir" "wthc conflict message"

# 12. TUI compat flags (HERDR_USE_TUI_COMPAT_CODING_AGENT and ZTM_USE_TUI_COMPAT_CODING_AGENT)
reset_logs
out=$(HERDR_USE_TUI_COMPAT_CODING_AGENT=1 wthr claude feat/team/my-feature "hi")
assert_eq 0 $? "wthr claude compat exit 0"
assert_file_contains "$LOG_DIR/calls.log" "env CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN=1 claude hi" "wthr claude alt screen env"

reset_logs
out=$(ZTM_USE_TUI_COMPAT_CODING_AGENT=1 wthc codex feat/team/my-feature "hi")
assert_eq 0 $? "wthc codex compat exit 0"
assert_file_contains "$LOG_DIR/calls.log" "codex --no-daemon --no-alt-screen hi" "wthc codex compat flags"

reset_logs
out=$(ZTM_USE_TUI_COMPAT_CODING_AGENT=1 wtrx pi feat/team/my-feature "hi")
assert_eq 0 $? "wtrx pi compat exit 0"
assert_file_contains "$LOG_DIR/calls.log" "pi|--tui-mode|regular|hi" "wtrx pi compat flags"

reset_logs
out=$(ZTM_USE_TUI_COMPAT_CODING_AGENT=1 wtrx claude feat/team/my-feature "hi")
assert_eq 0 $? "wtrx claude compat exit 0"
assert_file_contains "$LOG_DIR/calls.log" "--env|CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN=1" "wtrx claude passes --env"

# 13. Rex existing session reuse, client focus, window mode, ZTM_REX_SERVER
reset_logs
out=$(export FAKE_REX_EXISTING_SESSION=1 FAKE_REX_ONE_APP=1; wtrx feat/team/my-feature)
assert_eq 0 $? "wtrx existing session focus exit 0"
assert_contains "$out" "focused feat/team/my-feature in rex session" "wtrx focused message"
assert_file_contains "$LOG_DIR/calls.log" "rex:-C|client:app1|do|session.select|session_id=session:abc" "wtrx selects session in single connected app"

reset_logs
out=$(export FAKE_REX_EXISTING_SESSION=1; wtrx claude feat/team/my-feature "task")
assert_eq 0 $? "wtrx existing session with agent exit 0"
assert_file_contains "$LOG_DIR/calls.log" "rex:window|new|-s|session:abc|claude|-c|$WT_TARGET|--interactive|--json|--|claude|task" "wtrx opens window in existing session"

reset_logs
out=$(export FAKE_REX_EXISTING_SESSION=1; ZTM_REX_MODE=window ZTM_REX_SERVER=devbox wtrx feat/team/my-feature)
assert_eq 0 $? "wtrx window mode + server exit 0"
assert_file_contains "$LOG_DIR/calls.log" "rex:-S|devbox|window|new|-s|session:abc|my-feature|-c|$WT_TARGET|--json" "wtrx window mode uses -S devbox"

# 14. Missing binaries fail BEFORE calling worktree tool
for missing in herdr hc rex wt clove jq; do
  NO_BIN="$TMP_ROOT/nobin_$missing"
  mkdir -p "$NO_BIN"
  for f in "$FAKE_BIN"/*; do
    [[ ${f:t} == $missing ]] && continue
    ln -sf "$f" "$NO_BIN/${f:t}"
  done
  cmd=wthr
  case $missing in
    herdr) cmd=wthr ;;
    hc)    cmd=wthc ;;
    rex)   cmd=wtrx ;;
    wt)    cmd=wthr ;;
    clove) cmd=clhr ;;
    jq)    cmd=wthr ;;
  esac
  reset_logs
  err=$(PATH="$NO_BIN" zsh -fc "source '$PLUGIN_FILE'; cd '$REPO_DIR'; $cmd feat/team/my-feature" 2>&1)
  assert_eq 1 $? "missing $missing exits 1"
  assert_contains "$err" "not found on PATH" "missing $missing message"
  assert_file_empty_or_missing "$LOG_DIR/calls.log" "missing $missing aborts before calling tools"
done

# 15. Uninitialized clove & worktrunk errors
reset_logs
err=$(export FAKE_CLOVE_UNINIT=1; clhr feat/team/my-feature 2>&1)
assert_eq 1 $? "uninitialized clove (golden=null) exits 1"
assert_contains "$err" "clove init" "uninitialized clove mentions clove init"

reset_logs
err=$(export FAKE_CLOVE_FAIL=1; clrx feat/team/my-feature 2>&1)
assert_eq 1 $? "uninitialized clove (status failure) exits 1"
assert_contains "$err" "clove init" "clove status fail mentions clove init"

reset_logs
err=$(WORKTRUNK_CONFIG_PATH="$WT_CFG_DIR/missing.toml" wthr feat/team/my-feature 2>&1)
assert_eq 1 $? "uninitialized worktrunk exits 1"
assert_contains "$err" "wt config create" "uninitialized worktrunk mentions wt config create"
assert_file_empty_or_missing "$LOG_DIR/calls.log" "uninitialized worktrunk does not invoke wt switch"

reset_logs
err=$(ZTM_WT_REQUIRE_PROJECT_CONFIG=1 wthr feat/team/my-feature 2>&1)
assert_eq 1 $? "ZTM_WT_REQUIRE_PROJECT_CONFIG=1 without .config/wt.toml exits 1"
assert_contains "$err" "wt config create --project" "strict project config error message"

# 16. Outside git repo error
reset_logs
err=$(cd "$TMP_ROOT" && wthr feat/team/my-feature 2>&1)
assert_eq 1 $? "outside git repo exits 1"
assert_contains "$err" "not inside a git repository" "outside git repo message"

# 17. All 6 expanded commands dispatch end-to-end
reset_logs
out=$(worktrunk-herdr claude feat/team/my-feature "Fix auth bug")
assert_eq 0 $? "worktrunk-herdr claude exit 0"
assert_file_contains "$LOG_DIR/calls.log" "wt:switch --create feat/team/my-feature --no-cd --yes --format json" "worktrunk-herdr wt call"
assert_file_contains "$LOG_DIR/calls.log" "herdr:worktree open --cwd $REPO_DIR --path $WT_TARGET --label my-feature --focus" "worktrunk-herdr herdr open"
assert_file_contains "$LOG_DIR/calls.log" "herdr:pane run pane-42 claude 'Fix auth bug'" "worktrunk-herdr pane run"

reset_logs
out=$(worktrunk-hc claude feat/team/my-feature "Fix auth bug")
assert_eq 0 $? "worktrunk-hc claude exit 0"
assert_file_contains "$LOG_DIR/calls.log" "wt:switch --create feat/team/my-feature --no-cd --yes --format json" "worktrunk-hc wt call"
assert_file_contains "$LOG_DIR/calls.log" "hc:run --bg --json --no-parent --keep --name my-feature --cwd $WT_TARGET -- claude Fix auth bug" "worktrunk-hc hc run"

reset_logs
out=$(worktrunk-rex claude feat/team/my-feature "Fix auth bug")
assert_eq 0 $? "worktrunk-rex claude exit 0"
assert_file_contains "$LOG_DIR/calls.log" "wt:switch --create feat/team/my-feature --no-cd --yes --format json" "worktrunk-rex wt call"
assert_file_contains "$LOG_DIR/calls.log" "rex:new|my-feature|-c|$WT_TARGET|--window|my-feature|--interactive|--json|--|claude|Fix auth bug" "worktrunk-rex rex new"

reset_logs
out=$(clove-herdr claude feat/team/my-feature "Fix auth bug")
assert_eq 0 $? "clove-herdr claude exit 0"
assert_file_contains "$LOG_DIR/calls.log" "clove:new --no-cd --json feat/team/my-feature" "clove-herdr clove new"
assert_file_contains "$LOG_DIR/calls.log" "herdr:worktree open --cwd $REPO_DIR --path $CL_TARGET --label my-feature --focus" "clove-herdr herdr open"
assert_file_contains "$LOG_DIR/calls.log" "herdr:pane run pane-42 claude 'Fix auth bug'" "clove-herdr pane run"

reset_logs
out=$(clove-hc claude feat/team/my-feature "Fix auth bug")
assert_eq 0 $? "clove-hc claude exit 0"
assert_file_contains "$LOG_DIR/calls.log" "clove:new --no-cd --json feat/team/my-feature" "clove-hc clove new"
assert_file_contains "$LOG_DIR/calls.log" "hc:run --bg --json --no-parent --keep --name my-feature --cwd $CL_TARGET -- claude Fix auth bug" "clove-hc hc run"

reset_logs
out=$(clove-rex claude feat/team/my-feature "Fix auth bug")
assert_eq 0 $? "clove-rex claude exit 0"
assert_file_contains "$LOG_DIR/calls.log" "clove:new --no-cd --json feat/team/my-feature" "clove-rex clove new"
assert_file_contains "$LOG_DIR/calls.log" "rex:new|my-feature|-c|$CL_TARGET|--window|my-feature|--interactive|--json|--|claude|Fix auth bug" "clove-rex rex new"

# 18. Cross-multiplexer blocking and suggested alternatives
# 18a. Inside Rex
for pair in \
  "wthr:wtrx:wtmux" \
  "wthc:wtrx:wtmux" \
  "clhr:clrx:clmux" \
  "clhc:clrx:clmux" \
  "worktrunk-herdr:worktrunk-rex:worktrunk-mux" \
  "clove-hc:clove-rex:clove-mux"; do
  local cmd=${pair%%:*}
  local rest=${pair#*:}
  local alt=${rest%%:*}
  local auto=${rest#*:}
  reset_logs
  err=$(REX_BLOCK=block:test $cmd feat/team/my-feature 2>&1)
  assert_eq 1 $? "inside Rex: $cmd exits 1"
  assert_contains "$err" "warning:" "inside Rex: $cmd prints warning"
  assert_contains "$err" "Rex (rex)" "inside Rex: $cmd mentions Rex"
  assert_contains "$err" "$alt" "inside Rex: $cmd suggests $alt"
  assert_contains "$err" "$auto" "inside Rex: $cmd mentions $auto"
  assert_contains "$err" "--force" "inside Rex: $cmd mentions --force"
  assert_file_empty_or_missing "$LOG_DIR/calls.log" "inside Rex: $cmd does not invoke tools"
done

reset_logs
out=$(REX_BLOCK=block:test wtrx feat/team/my-feature)
assert_eq 0 $? "inside Rex: wtrx allowed"
assert_file_contains "$LOG_DIR/calls.log" "rex:new|my-feature" "inside Rex: wtrx runs rex"

reset_logs
out=$(REX_BLOCK=block:test clrx feat/team/my-feature)
assert_eq 0 $? "inside Rex: clrx allowed"
assert_file_contains "$LOG_DIR/calls.log" "rex:new|my-feature" "inside Rex: clrx runs rex"

# 18b. Inside Herdr Classic (HERDR_ENV=1 and HERDR_PANE_ID)
for cmd in wthc wtrx clhc clrx; do
  reset_logs
  err=$(HERDR_ENV=1 $cmd feat/team/my-feature 2>&1)
  assert_eq 1 $? "inside Herdr (HERDR_ENV=1): $cmd exits 1"
  assert_contains "$err" "Herdr Classic" "inside Herdr: $cmd mentions Herdr Classic"
  assert_file_empty_or_missing "$LOG_DIR/calls.log" "inside Herdr: $cmd does not invoke tools"

  reset_logs
  err=$(HERDR_PANE_ID=w1:p1 $cmd feat/team/my-feature 2>&1)
  assert_eq 1 $? "inside Herdr (HERDR_PANE_ID): $cmd exits 1"
  assert_file_empty_or_missing "$LOG_DIR/calls.log" "inside Herdr (HERDR_PANE_ID): $cmd does not invoke tools"
done

reset_logs
err=$(HERDR_ENV=1 wthc feat/team/my-feature 2>&1)
assert_contains "$err" "wthr" "inside Herdr: wthc suggests wthr"
err=$(HERDR_ENV=1 clrx feat/team/my-feature 2>&1)
assert_contains "$err" "clhr" "inside Herdr: clrx suggests clhr"

reset_logs
out=$(HERDR_ENV=1 wthr feat/team/my-feature)
assert_eq 0 $? "inside Herdr: wthr allowed"
out=$(HERDR_ENV=1 clhr feat/team/my-feature)
assert_eq 0 $? "inside Herdr: clhr allowed"

# 18c. Inside Herdr Core (HC_TERMINAL_ID)
for cmd in wthr wtrx clhr clrx; do
  reset_logs
  err=$(HC_TERMINAL_ID=t5 TERM_PROGRAM=ghostty $cmd feat/team/my-feature 2>&1)
  assert_eq 1 $? "inside Herdr Core: $cmd exits 1"
  assert_contains "$err" "Herdr Core" "inside Herdr Core: $cmd mentions Herdr Core"
  assert_file_empty_or_missing "$LOG_DIR/calls.log" "inside Herdr Core: $cmd does not invoke tools"
done

reset_logs
err=$(HC_TERMINAL_ID=t5 TERM_PROGRAM=ghostty wthr feat/team/my-feature 2>&1)
assert_contains "$err" "wthc" "inside Herdr Core: wthr suggests wthc"
err=$(HC_TERMINAL_ID=t5 TERM_PROGRAM=ghostty clhr feat/team/my-feature 2>&1)
assert_contains "$err" "clhc" "inside Herdr Core: clhr suggests clhc"

reset_logs
out=$(HC_TERMINAL_ID=t5 TERM_PROGRAM=ghostty wthc feat/team/my-feature)
assert_eq 0 $? "inside Herdr Core: wthc allowed"
out=$(HC_TERMINAL_ID=t5 TERM_PROGRAM=ghostty clhc feat/team/my-feature)
assert_eq 0 $? "inside Herdr Core: clhc allowed"

# 18d. False-positive avoidance: plain Ghostty and HERDR_USE_TUI_COMPAT_CODING_AGENT do NOT trigger detection
for cmd in wthr wthc wtrx; do
  reset_logs
  out=$(TERM_PROGRAM=ghostty HERDR_USE_TUI_COMPAT_CODING_AGENT=0 $cmd feat/team/my-feature)
  assert_eq 0 $? "plain ghostty + compat=0: $cmd not blocked"
done

# 19. Multi-marker tie-breaking using TERM_PROGRAM
reset_logs
out=$(REX_BLOCK=block:1 HERDR_ENV=1 TERM_PROGRAM=herdr wthr feat/team/my-feature)
assert_eq 0 $? "tie-break herdr: wthr allowed"
err=$(REX_BLOCK=block:1 HERDR_ENV=1 TERM_PROGRAM=herdr wtrx feat/team/my-feature 2>&1)
assert_eq 1 $? "tie-break herdr: wtrx blocked"

reset_logs
out=$(REX_BLOCK=block:1 HERDR_ENV=1 TERM_PROGRAM=rex wtrx feat/team/my-feature)
assert_eq 0 $? "tie-break rex: wtrx allowed"
err=$(REX_BLOCK=block:1 HERDR_ENV=1 TERM_PROGRAM=rex wthr feat/team/my-feature 2>&1)
assert_eq 1 $? "tie-break rex: wthr blocked"

reset_logs
out=$(REX_BLOCK=block:1 HC_TERMINAL_ID=t5 TERM_PROGRAM=ghostty wthc feat/team/my-feature)
assert_eq 0 $? "tie-break ghostty+hc: wthc allowed"
err=$(REX_BLOCK=block:1 HC_TERMINAL_ID=t5 TERM_PROGRAM=ghostty wtrx feat/team/my-feature 2>&1)
assert_eq 1 $? "tie-break ghostty+hc: wtrx blocked"

# 20. Warning color control (ZTM_COLOR)
err=$(REX_BLOCK=block:1 ZTM_COLOR=always wthr feat/team/my-feature 2>&1)
assert_contains "$err" $'\e[1;33m' "ZTM_COLOR=always emits bold yellow ANSI prefix"
assert_contains "$err" $'\e[0m' "ZTM_COLOR=always emits ANSI reset"

err=$(REX_BLOCK=block:1 ZTM_COLOR=never wthr feat/team/my-feature 2>&1)
assert_contains "$err" "warning: wthr: blocked" "ZTM_COLOR=never emits plain warning"
assert_not_contains "$err" $'\e[' "ZTM_COLOR=never omits ANSI escapes"

err=$(REX_BLOCK=block:1 wthr feat/team/my-feature 2>&1)
assert_not_contains "$err" $'\e[' "non-TTY auto color omits ANSI escapes"

# 21. --force override in all pre-`--` positions & passthrough preservation
reset_logs
out=$(REX_BLOCK=block:1 wthr --force feat/team/my-feature)
assert_eq 0 $? "REX + wthr --force <branch> exits 0"
assert_file_contains "$LOG_DIR/calls.log" "herdr:worktree open" "REX + wthr --force <branch> runs herdr"

reset_logs
out=$(REX_BLOCK=block:1 wthr --force claude feat/team/my-feature "hi")
assert_eq 0 $? "REX + wthr --force <agent> <branch> exits 0"
assert_file_contains "$LOG_DIR/calls.log" "herdr:pane run pane-42 claude hi" "REX + wthr --force <agent> <branch> runs agent"

reset_logs
out=$(REX_BLOCK=block:1 wthr claude --force feat/team/my-feature "hi")
assert_eq 0 $? "REX + wthr <agent> --force <branch> exits 0"
assert_file_contains "$LOG_DIR/calls.log" "herdr:pane run pane-42 claude hi" "REX + wthr <agent> --force <branch> runs agent"

reset_logs
out=$(REX_BLOCK=block:1 wthr feat/team/my-feature --force)
assert_eq 0 $? "REX + wthr <branch> --force exits 0"
assert_file_contains "$LOG_DIR/calls.log" "herdr:worktree open" "REX + wthr <branch> --force runs herdr"

reset_logs
err=$(REX_BLOCK=block:1 wthr claude feat/team/my-feature -- --force 2>&1)
assert_eq 1 $? "REX + wthr ... -- --force is still blocked"
assert_file_empty_or_missing "$LOG_DIR/calls.log" "REX + wthr ... -- --force does not invoke tools"

reset_logs
out=$(REX_BLOCK=block:1 wthr --force claude feat/team/my-feature -- --force)
assert_eq 0 $? "REX + wthr --force claude <branch> -- --force exits 0"
assert_file_contains "$LOG_DIR/calls.log" "herdr:pane run pane-42 claude --force" "outer --force overrides and inner --force passes through"

# 22. Generic mux commands (wtmux, clmux, worktrunk-mux, clove-mux)
reset_logs
out=$(HERDR_ENV=1 wtmux feat/team/my-feature)
assert_eq 0 $? "wtmux inside Herdr exits 0"
assert_file_contains "$LOG_DIR/calls.log" "wt:switch" "wtmux inside Herdr uses wt"
assert_file_contains "$LOG_DIR/calls.log" "herdr:worktree open" "wtmux inside Herdr opens herdr"

reset_logs
out=$(HERDR_ENV=1 clove-mux claude feat/team/my-feature "hi")
assert_eq 0 $? "clove-mux inside Herdr exits 0"
assert_file_contains "$LOG_DIR/calls.log" "clove:new" "clove-mux inside Herdr uses clove"
assert_file_contains "$LOG_DIR/calls.log" "herdr:pane run pane-42 claude hi" "clove-mux inside Herdr opens herdr"

reset_logs
out=$(HC_TERMINAL_ID=t5 wtmux feat/team/my-feature)
assert_eq 0 $? "wtmux inside Herdr Core exits 0"
assert_file_contains "$LOG_DIR/calls.log" "hc:run" "wtmux inside Herdr Core uses hc"

reset_logs
out=$(HC_TERMINAL_ID=t5 clmux feat/team/my-feature)
assert_eq 0 $? "clmux inside Herdr Core exits 0"
assert_file_contains "$LOG_DIR/calls.log" "clove:new" "clmux inside Herdr Core uses clove"
assert_file_contains "$LOG_DIR/calls.log" "hc:run" "clmux inside Herdr Core uses hc"

reset_logs
out=$(REX_BLOCK=block:1 wtmux feat/team/my-feature)
assert_eq 0 $? "wtmux inside Rex exits 0"
assert_file_contains "$LOG_DIR/calls.log" "rex:new|my-feature" "wtmux inside Rex uses rex"

reset_logs
out=$(REX_BLOCK=block:1 worktrunk-mux claude feat/team/my-feature "hi")
assert_eq 0 $? "worktrunk-mux inside Rex exits 0"
assert_file_contains "$LOG_DIR/calls.log" "rex:new|my-feature" "worktrunk-mux inside Rex uses rex"

# 22b. Generic mux commands outside any multiplexer
reset_logs
err=$(wtmux feat/team/my-feature 2>&1)
assert_eq 1 $? "wtmux outside mux without default exits 1"
assert_contains "$err" "warning:" "wtmux outside mux prints warning"
assert_contains "$err" "wthr" "wtmux outside mux suggests wthr"
assert_contains "$err" "wthc" "wtmux outside mux suggests wthc"
assert_contains "$err" "wtrx" "wtmux outside mux suggests wtrx"
assert_contains "$err" "ZTM_DEFAULT_MUX" "wtmux outside mux mentions ZTM_DEFAULT_MUX"
assert_file_empty_or_missing "$LOG_DIR/calls.log" "wtmux outside mux does not invoke tools"

reset_logs
err=$(worktrunk-mux feat/team/my-feature 2>&1)
assert_eq 1 $? "worktrunk-mux outside mux without default exits 1"
assert_contains "$err" "worktrunk-herdr" "worktrunk-mux outside mux suggests worktrunk-herdr"
assert_contains "$err" "worktrunk-hc" "worktrunk-mux outside mux suggests worktrunk-hc"
assert_contains "$err" "worktrunk-rex" "worktrunk-mux outside mux suggests worktrunk-rex"

reset_logs
out=$(ZTM_DEFAULT_MUX=rex wtmux feat/team/my-feature)
assert_eq 0 $? "wtmux outside mux with ZTM_DEFAULT_MUX=rex exits 0"
assert_file_contains "$LOG_DIR/calls.log" "rex:new|my-feature" "wtmux ZTM_DEFAULT_MUX=rex uses rex"

reset_logs
out=$(ZTM_DEFAULT_MUX=herdr clmux feat/team/my-feature)
assert_eq 0 $? "clmux outside mux with ZTM_DEFAULT_MUX=herdr exits 0"
assert_file_contains "$LOG_DIR/calls.log" "herdr:worktree open" "clmux ZTM_DEFAULT_MUX=herdr uses herdr"

reset_logs
out=$(ZTM_DEFAULT_MUX=hc wtmux feat/team/my-feature)
assert_eq 0 $? "wtmux outside mux with ZTM_DEFAULT_MUX=hc exits 0"
assert_file_contains "$LOG_DIR/calls.log" "hc:run" "wtmux ZTM_DEFAULT_MUX=hc uses hc"

reset_logs
err=$(ZTM_DEFAULT_MUX=tmux wtmux feat/team/my-feature 2>&1)
assert_eq 1 $? "wtmux with invalid ZTM_DEFAULT_MUX exits 1"
assert_contains "$err" "invalid ZTM_DEFAULT_MUX" "invalid ZTM_DEFAULT_MUX error message"
assert_file_empty_or_missing "$LOG_DIR/calls.log" "invalid ZTM_DEFAULT_MUX does not invoke tools"

print -r -- "Tests complete: $PASS_COUNT passed, $FAIL_COUNT failed"
(( FAIL_COUNT == 0 ))
