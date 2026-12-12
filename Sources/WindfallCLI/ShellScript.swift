// Generated from shell/windfall.zsh. Keep the two identical: a test compares them.

/// The zsh integration script printed by `windfall init zsh`.
public enum ShellScript {
    /// Exactly the contents of shell/windfall.zsh.
    public static let zsh = #"""
# windfall zsh integration.
# Source this file from .zshrc, or use: eval "$(windfall init zsh)"
#
# Settings, read when this file is sourced unless noted:
#   WINDFALL_KEY       the widget key (default Ctrl-G)
#   WINDFALL_BIN       a windfall binary that is not on PATH (read on every call)
#   WINDFALL_HINTS=0   no "Ctrl-G to fix" line after a failed command (read on every prompt)
#   WINDFALL_PREWARM=0 do not load the model in the background when the shell starts

# zsh only. Plain POSIX syntax here so other shells reach the return.
if [ -z "${ZSH_VERSION-}" ]; then
  echo "windfall.zsh: this file is for zsh only" >&2
  return 1 2>/dev/null || exit 1
fi

autoload -Uz add-zsh-hook add-zle-hook-widget

# State shared by the hooks, the wf function and the widgets.
unset WINDFALL_LAST_COMMAND WINDFALL_LAST_STATUS
typeset -g _windfall_pending_command=""  # the line preexec saw, until precmd
typeset -g _windfall_ran_command=""      # the command wf ran with eval for that line
typeset -g _windfall_mark_open=0         # 1 between a C mark and its D mark
typeset -g _windfall_line_private=0      # 1 when that line starts with a space
typeset -g _windfall_zle_line=""         # the line zle accepted, until preexec reads it
typeset -g _windfall_line_init_ran=0     # 1 once _windfall_line_init ran for this prompt
typeset -g _windfall_autorun=""          # an approved command wf left in the next prompt
typeset -ga _windfall_autorun_words      # the wf words to save it under when it works
typeset -g _windfall_learn_command=""    # that command, while it runs
typeset -ga _windfall_learn_words
typeset -g _windfall_widget_buffer=""    # what Ctrl-G was given, until windfall answers
# The outcome log (windfall outcomes on), see _windfall_outcome_precmd.
typeset -g _windfall_outcomes_on=0       # 1 while its marker file exists, as the last prompt saw it
typeset -g _windfall_outcome_id=""       # the record of a command windfall left in the prompt
typeset -g _windfall_outcome_proposal="" # that command as windfall proposed it
typeset -g _windfall_outcome_placed=""   # the command placed there, an edit in wf's editor included
typeset -g _windfall_outcome_state=""    # placed, waiting, then ran
typeset -g _windfall_outcome_line=""     # the line that ran, until precmd reports it
typeset -gi _windfall_outcome_replaced=0 # 1 once the prompt was emptied or taken from history
typeset -g _windfall_widget_id=""        # the record id Ctrl-G gives windfall

# True when a command line is a call to windfall itself: wf or windfall as
# its first word (after any noglob/command precommand). Those lines are not
# "the last command", get no failure hint, and are not captured by windfall shell.
_windfall_is_own() {
  emulate -L zsh
  local -a words
  words=(${(z)1})
  while [[ ${words[1]-} == (noglob|command|builtin|nocorrect) ]]; do
    shift words
  done
  [[ ${words[1]-} == (wf|windfall|${WINDFALL_BIN:-windfall}) ]]
}

# True when a line is one simple direct call to the windfall binary, with no
# pipeline, list, redirection or command substitution, so preexec can export
# WINDFALL_LAST_COMMAND for that call alone.
_windfall_is_simple_windfall() {
  emulate -L zsh
  setopt extended_glob
  local -a words
  words=(${(z)1})
  while [[ ${words[1]-} == (noglob|command|builtin|nocorrect) ]]; do
    shift words
  done
  [[ ${words[1]-} == (windfall|${WINDFALL_BIN:-windfall}) ]] || return 1
  [[ -z ${(M)words:#(\;|\&\&|\|\||\||\|\&|\&|\&\!|\&\||(|[0-9]##)[\<\>]*|\&\>*|*\$\(*|*\`*|*\<\(*|*\>\(*)} ]]
}

# windfall shell marks (only inside it, where WINDFALL_PTY is set): the
# command line, then the start of its output. Each ends with the session's
# token, so windfall shell can tell them from marks in a command's output.
_windfall_mark_command() {
  emulate -L zsh
  [[ -n ${WINDFALL_PTY-} ]] || return 0
  local encoded tag=${WINDFALL_PTY_TOKEN:+;wf=$WINDFALL_PTY_TOKEN}
  encoded=${(j::)${(f)"$(print -rn -- "$1" | command base64)"}}
  print -rn -- $'\e]6973;windfall;cmd;'"$encoded$tag"$'\a\e]133;C'"$tag"$'\a'
  _windfall_mark_open=1
}

# Last command and its exit status, for windfall's context, the fix and the
# hint. preexec only remembers the line; precmd exports both once it has
# finished, so a running wf sees the command before it, not itself.
_windfall_preexec() {
  emulate -L zsh
  # The line as typed, from zle (_windfall_line_finish): hist_reduce_blanks
  # takes the leading space and doubled blanks out of $1. $1 stands in when
  # no zle hook saw the line.
  local typed=${_windfall_zle_line:-$1}
  _windfall_zle_line=""
  _windfall_pending_command=$1
  _windfall_ran_command=""
  if [[ $typed == [[:space:]]* || $1 == [[:space:]]* ]]; then _windfall_line_private=1; else _windfall_line_private=0; fi
  if [[ $1 != "$_windfall_learn_command" ]]; then
    _windfall_learn_command=""
    _windfall_learn_words=()
  fi
  # The line that runs after windfall left a command in the prompt.
  if [[ $_windfall_outcome_state == waiting ]]; then _windfall_outcome_preexec "$typed" $_windfall_line_private; fi
  # A private line keeps a windfall "request" it starts out of the outcome
  # log too, even when the last prompt saw the log off: it may be on by now.
  if (( _windfall_line_private )); then export WINDFALL_OUTCOME_ID=private; fi
  # A direct `windfall '?'` or `windfall "request"` line gets the last command
  # in its environment; Runner/Rerun strip it from any child windfall starts,
  # and precmd turns export off again before the next prompt.
  if (( ! _windfall_line_private )) && [[ -n ${WINDFALL_LAST_COMMAND-} ]] && _windfall_is_simple_windfall "$1"; then
    export WINDFALL_LAST_COMMAND WINDFALL_LAST_STATUS
  fi
  # The mark keeps a private line's leading space, so windfall shell skips it.
  if ! _windfall_is_own "$1"; then
    if (( _windfall_line_private )) && [[ $1 != [[:space:]]* ]]; then
      _windfall_mark_command " $1"
    else
      _windfall_mark_command "$1"
    fi
  fi
}

_windfall_precmd() {
  local last_status=$?
  emulate -L zsh
  local line=${_windfall_ran_command:-$_windfall_pending_command}
  local own=0 tag=${WINDFALL_PTY_TOKEN:+;wf=$WINDFALL_PTY_TOKEN}
  [[ -z $_windfall_ran_command && -n $line ]] && _windfall_is_own "$line" && own=1
  _windfall_pending_command=""
  _windfall_ran_command=""
  _windfall_zle_line=""
  _windfall_line_init_ran=0
  if (( _windfall_mark_open )); then
    print -rn -- $'\e]133;D;'"$last_status$tag"$'\a'
    _windfall_mark_open=0
  fi
  # A line that starts with a space is private: windfall does not see it.
  # Kept unexported (+x) so arbitrary child processes do not inherit it;
  # wf, windfall-widget and simple direct windfall calls pass it to windfall only.
  (( ${+WINDFALL_LAST_COMMAND} )) && typeset -g +x WINDFALL_LAST_COMMAND
  (( ${+WINDFALL_LAST_STATUS} )) && typeset -g +x WINDFALL_LAST_STATUS
  if [[ -n $line ]] && (( ! own && ! _windfall_line_private )); then
    typeset -g +x WINDFALL_LAST_COMMAND=$line
    typeset -g +x WINDFALL_LAST_STATUS=$last_status
    _windfall_hint $last_status "$line"
  fi
  # A command wf left in the prompt goes to personal history once it worked.
  if [[ -n $_windfall_learn_command ]]; then
    if (( last_status == 0 )) && [[ $line == "$_windfall_learn_command" ]]; then
      _windfall_learn "$line" "${_windfall_learn_words[@]}"
    fi
    _windfall_learn_command=""
    _windfall_learn_words=()
  fi
  # windfall outcomes on or off: one file test per prompt, and nothing else while off.
  local home=${WINDFALL_HOME:-$HOME/.windfall}
  [[ $home == '~'(|/*) ]] && home=$HOME${home#'~'}
  if [[ -f $home/outcomes-on ]]; then _windfall_outcomes_on=1; else _windfall_outcomes_on=0; fi
  [[ ${WINDFALL_OUTCOME_ID-} == private ]] && unset WINDFALL_OUTCOME_ID
  [[ -n $_windfall_outcome_id ]] && _windfall_outcome_precmd $last_status
  if [[ -n ${WINDFALL_PTY-} ]]; then
    local dir=${PWD//\%/%25}
    dir=${${dir// /%20}//[[:cntrl:]]/}
    print -rn -- $'\e]7;file://'"${HOST-}$dir"$'\a\e]133;A'"$tag"$'\a'
  fi
  return $last_status
}

# True when an exit status says the command failed. Not for Ctrl-C (130), a
# closed pipe (141) or a stopped job, as after Ctrl-Z (145 to 150), nor for
# exit 1 from grep, diff or test, where it is an answer: no match, the files
# differ, false. $2 is the command line.
_windfall_failed() {
  emulate -L zsh
  case $1 in
    (0|130|141|14[5-9]|150) return 1 ;;
  esac
  if [[ $1 == 1 ]]; then
    local -a words
    words=(${(z)2})
    # The status is the last pipeline stage's: its first word after assignments and precommands.
    local -i last=${words[(I)(\||\|\&)]}
    words=(${words[last+1,-1]})
    while [[ ${words[1]-} == (*=*|command|builtin|noglob|nocorrect|exec|time|nice|\!) ]]; do
      shift words
    done
    [[ ${${words[1]-}:t} == (grep|egrep|fgrep|rg|ag|pgrep|diff|cmp|test|\[|\[\[) ]] && return 1
  fi
  return 0
}

# One dim line after a command fails, once per failure. Not for windfall's
# own calls, not in scripts, shorter on a narrow terminal.
_windfall_hint() {
  emulate -L zsh
  _windfall_failed "$1" "$2" || return 0
  [[ ${WINDFALL_HINTS-1} == 0 ]] && return 0
  [[ -o interactive && -t 2 ]] || return 0
  _windfall_key_name
  local text="  wf: exit $1, $REPLY to fix, wf ? to explain"
  local -i width=${COLUMNS:-80}
  (( ${#text} < width )) || text="  wf: exit $1, $REPLY to fix"
  (( ${#text} < width )) || text="wf: exit $1"
  if [[ -n ${NO_COLOR-} ]]; then
    print -u2 -r -- "$text"
  else
    print -u2 -r -- $'\e[2m'"$text"$'\e[0m'
  fi
}

# Sets REPLY to the widget key as people say it: ^G is Ctrl-G.
_windfall_key_name() {
  emulate -L zsh
  REPLY=${WINDFALL_KEY:-^G}
  [[ $REPLY == '^'? ]] && REPLY="Ctrl-${REPLY[2]}"
  return 0
}

# Saves a command wf ran that exited 0 to personal history, as windfall
# "request" does. In a subshell so no job notice appears. $1 is the command,
# the rest the wf words.
_windfall_learn() {
  emulate -L zsh
  ( command "${WINDFALL_BIN:-windfall}" --learn "$1" "${@[2,-1]}" </dev/null >/dev/null 2>&1 & )
}

# The outcome log (windfall outcomes on) learns what became of a command wf
# or Ctrl-G left in the prompt. The first prompt after wf placed it only
# starts the wait. preexec then decides what the next line means for it
# (_windfall_outcome_preexec), and the prompt after that line reports its
# exit status. A prompt with no line run since (Ctrl-C, an emptied line)
# reports a cancel. $1 is the exit status.
_windfall_outcome_precmd() {
  emulate -L zsh
  case $_windfall_outcome_state in
    (placed)
      _windfall_outcome_state=waiting _windfall_outcome_replaced=0
      return 0 ;;
    (waiting)
      if (( _windfall_outcomes_on )); then _windfall_outcome_cancel "$_windfall_outcome_id"; fi ;;
    (ran)
      if (( _windfall_outcomes_on )); then
        _windfall_outcome_report "$_windfall_outcome_id" "$1" "$_windfall_outcome_line" "$_windfall_outcome_proposal"
      fi ;;
  esac
  _windfall_outcome_clear
  return 0
}

# What the line that runs means for the command windfall left in the prompt:
# $1 the line as typed (see _windfall_preexec), $2 1 when it is private. A
# private line drops the report, and so does a line with a --no-history
# word, whose request stays out of the log: neither an edit that pipes into
# `wf --no-history` nor a cancel that would date it is sent. The proposal,
# the command placed (which an edit in wf's editor may have changed), or an
# edit of either (its command word is still there, and the prompt was
# neither emptied nor taken from history), waits for its exit status. Any
# other line means the command did not run: a cancel, without the line. For
# a line that calls windfall the cancel goes before windfall starts, so the
# new request sees it.
_windfall_outcome_preexec() {
  emulate -L zsh
  local line=$1
  if (( $2 )) || _windfall_names_no_history "$line"; then
    _windfall_outcome_clear
  elif [[ $line == "$_windfall_outcome_proposal" || $line == "$_windfall_outcome_placed" ]]; then
    _windfall_outcome_state=ran _windfall_outcome_line=$line
  elif _windfall_is_own "$line"; then
    if (( _windfall_outcomes_on )); then _windfall_outcome_cancel "$_windfall_outcome_id" now; fi
    _windfall_outcome_clear
  elif (( ! _windfall_outcome_replaced )) && { _windfall_outcome_edits "$line" "$_windfall_outcome_proposal" ||
      _windfall_outcome_edits "$line" "$_windfall_outcome_placed"; }; then
    _windfall_outcome_state=ran _windfall_outcome_line=$line
  else
    if (( _windfall_outcomes_on )); then _windfall_outcome_cancel "$_windfall_outcome_id"; fi
    _windfall_outcome_clear
  fi
  return 0
}

# True when the line $1 has --no-history as a word of its own: alone, quoted,
# or next to ; & | ( ) < > or a backquote. `ls --no-history-notes` does not count.
_windfall_names_no_history() {
  emulate -L zsh
  [[ $1 == (|*[[:space:]\;\&\|\(\)\<\>\`\'\"])--no-history(|[[:space:]\;\&\|\(\)\<\>\`\'\"]*) ]]
}

# True when the line $1 reads as an edit of the proposal $2: the proposal's
# command word, after assignments and precommands, is one of its words.
_windfall_outcome_edits() {
  emulate -L zsh
  local -a words proposal
  words=(${(z)1})
  proposal=(${(z)2})
  while [[ ${proposal[1]-} == (*=*|command|builtin|noglob|nocorrect|exec|time|nice|nohup|sudo|doas|env|\!) ]]; do
    shift proposal
  done
  [[ -n ${proposal[1]-} ]] && (( ${words[(Ie)${proposal[1]}]} ))
}

# Forgets the command windfall left in the prompt.
_windfall_outcome_clear() {
  _windfall_outcome_id="" _windfall_outcome_proposal="" _windfall_outcome_placed="" _windfall_outcome_line=""
  _windfall_outcome_state=""
  _windfall_outcome_replaced=0
}

# Starts the wait for a command windfall left in the prompt: $1 the record's
# id, $2 the proposal, $3 placed (wf, whose own line's prompt comes first) or
# waiting (Ctrl-G, already at the prompt), $4 the command placed when an edit
# in wf's editor changed it (the proposal when not given).
_windfall_outcome_wait() {
  emulate -L zsh
  [[ ${#1} == 16 && $1 != *[^0-9a-f]* ]] || return 0
  _windfall_outcome_id=$1 _windfall_outcome_proposal=$2 _windfall_outcome_state=$3 _windfall_outcome_line=""
  _windfall_outcome_placed=${4-$2}
  _windfall_outcome_replaced=0
}

# Tells the outcome log how a command windfall proposed ended: $1 the
# record's id, $2 the exit status, $3 the line that ran, $4 the proposal. In
# the background, so no prompt waits; a line that is not the proposal goes on
# stdin, never in the arguments. A job stopped with Ctrl-Z (145 to 150, with
# a stopped job) has not ended, so its status is left out.
_windfall_outcome_report() {
  emulate -L zsh
  [[ ${#1} == 16 && $1 != *[^0-9a-f]* ]] || return 0
  local bin=${WINDFALL_BIN:-windfall}
  local -a exit_status
  exit_status=(--exit "$2")
  if [[ $2 == (14[5-9]|150) && -n ${(M)jobstates:#suspended:*} ]]; then exit_status=(); fi
  if [[ $3 == "$4" ]]; then
    command "$bin" outcomes record --id "$1" "${exit_status[@]}" </dev/null >/dev/null 2>&1 &!
  else
    print -r -- "$3" | command "$bin" outcomes record --id "$1" "${exit_status[@]}" --changed >/dev/null 2>&1 &!
  fi
  return 0
}

# Tells the outcome log that the command with id $1 did not run. In the
# background, or with $2 = now at once, before the caller starts windfall.
_windfall_outcome_cancel() {
  emulate -L zsh
  [[ ${#1} == 16 && $1 != *[^0-9a-f]* ]] || return 0
  if [[ ${2-} == now ]]; then
    command "${WINDFALL_BIN:-windfall}" outcomes record --id "$1" --cancelled </dev/null >/dev/null 2>&1
  else
    command "${WINDFALL_BIN:-windfall}" outcomes record --id "$1" --cancelled </dev/null >/dev/null 2>&1 &!
  fi
  return 0
}

# Sets REPLY to a new outcome record id: 16 hex digits from $RANDOM, the pid
# and the clock's microseconds. A subshell keeps $RANDOM's state and $$, so
# without the clock two subshells would make the same id.
_windfall_outcome_new_id() {
  emulate -L zsh
  local -i usec=10#${(%):-%D{%6.}}
  printf -v REPLY '%04x%04x%04x%04x' $RANDOM $(( (RANDOM ^ usec) & 0xffff )) \
    $(( (RANDOM ^ (usec >> 16)) & 0xffff )) $(( (RANDOM ^ $$) & 0xffff ))
}

# Sets _windfall_widget_id for a Ctrl-G call on the typed line $1: a new id
# while the outcome log is on, "private" for a line that starts with a space.
_windfall_outcome_widget_id() {
  emulate -L zsh
  _windfall_widget_id=""
  if [[ $1 == [[:space:]]* ]]; then
    _windfall_widget_id=private
  elif (( _windfall_outcomes_on )); then
    _windfall_outcome_new_id
    _windfall_widget_id=$REPLY
  fi
}

() {
  emulate -L zsh
  add-zsh-hook preexec _windfall_preexec
  # Run first among precmd hooks so $? is still the command's status.
  precmd_functions=(_windfall_precmd ${precmd_functions:#_windfall_precmd})
}

# wf: ask for a command, approve it in windfall's panel, and run it here, in
# this shell, so cd, export, aliases and functions work and the command goes
# into history. windfall --emit prints only the approved command; its exit
# status says what to do with it (see EmitAction in the Swift sources):
#   0  run it        10  edit it with vared, then check it again
#   11 put it in the next prompt with print -rz
#   130 cancelled    anything else: windfall failed and said why
# Typed as a line of its own, wf leaves the approved command in the next
# prompt, which runs it at once (_windfall_line_init): exactly as if typed,
# so typeset makes globals, traps and source behave as usual, and zsh puts it
# in history. In a function or a script, or when history expansion (!) could
# change the command, wf runs it in place with eval.
# windfall's own subcommands, and piped input, go to windfall as they are;
# `windfall "request"` still runs commands in a child process. Everything
# else, `wf ?` and `wf explain` included, goes through --emit, whose stdout
# carries only an approved command, so a command an answer suggests runs here too.
# No emulate here: the command must run with your own shell options. Each
# status is taken with ||, so err_return and err_exit do not cut wf short.
_windfall_wf() {
  local __wf_bin=${WINDFALL_BIN:-windfall}
  if (( ! $# )) || _windfall_wf_direct "$@" || [[ ! -t 0 ]]; then
    WINDFALL_LAST_COMMAND=${WINDFALL_LAST_COMMAND-} WINDFALL_LAST_STATUS=${WINDFALL_LAST_STATUS-} command "$__wf_bin" "$@"
    return
  fi

  local -a __wf_args
  __wf_args=("$@")
  local __wf_cmd="" __wf_before="" __wf_status=0 __wf_top=0 __wf_private=$_windfall_line_private
  local __wf_id="" __wf_proposed=""
  local WINDFALL_SHELL_NAMES
  _windfall_shell_names
  if _windfall_at_prompt; then __wf_top=1; fi
  # The outcome log's record for this request, so the shell can report how
  # its command ends. A private line stays out of the log.
  if (( __wf_private )); then
    __wf_id=private
  elif (( _windfall_outcomes_on )); then
    _windfall_outcome_new_id
    __wf_id=$REPLY
  fi
  __wf_cmd=$(WINDFALL_LAST_COMMAND=${WINDFALL_LAST_COMMAND-} WINDFALL_LAST_STATUS=${WINDFALL_LAST_STATUS-} WINDFALL_SHELL_NAMES=$WINDFALL_SHELL_NAMES WINDFALL_RUN_AT_PROMPT=$__wf_top WINDFALL_OUTCOME_ID=$__wf_id command "$__wf_bin" --emit "$@") || __wf_status=$?
  __wf_proposed=$__wf_cmd
  while :; do
    case $__wf_status in
      (0) [[ -n $__wf_cmd ]] || return 0; break ;;
      (10)
        __wf_before=$__wf_cmd
        # Ctrl-C in vared ends wf right here; the always block still tells
        # the outcome log the command was cancelled, as for an emptied line.
        __wf_status=130
        {
          vared -e -h -p '  %B$%b ' __wf_cmd && [[ -n ${__wf_cmd//[[:space:]]/} ]] && __wf_status=0
        } always {
          if (( __wf_status )); then _windfall_outcome_cancel "$__wf_id"; fi
        }
        if (( __wf_status )); then return 130; fi
        # The next prompt shows the command, so the edit line goes.
        if (( __wf_top )); then _windfall_erase_edit_line "$__wf_cmd"; fi
        __wf_status=0
        if [[ $__wf_cmd == "$__wf_before" ]]; then
          __wf_cmd=$(WINDFALL_LAST_COMMAND=${WINDFALL_LAST_COMMAND-} WINDFALL_LAST_STATUS=${WINDFALL_LAST_STATUS-} WINDFALL_SHELL_NAMES=$WINDFALL_SHELL_NAMES WINDFALL_RUN_AT_PROMPT=$__wf_top WINDFALL_OUTCOME_ID=$__wf_id command "$__wf_bin" --emit --edited --unchanged -- "$__wf_cmd") || __wf_status=$?
        else
          __wf_cmd=$(WINDFALL_LAST_COMMAND=${WINDFALL_LAST_COMMAND-} WINDFALL_LAST_STATUS=${WINDFALL_LAST_STATUS-} WINDFALL_RUN_AT_PROMPT=$__wf_top WINDFALL_OUTCOME_ID=$__wf_id command "$__wf_bin" --emit --edited --proposed "$__wf_before" -- "$__wf_cmd") || __wf_status=$?
        fi ;;
      (11) print -rz -- "$__wf_cmd"; _windfall_outcome_wait "$__wf_id" "$__wf_proposed" placed "$__wf_cmd"; return 0 ;;
      (*) return $__wf_status ;;
    esac
  done

  if (( __wf_top )) && _windfall_reads_as_typed "$__wf_cmd"; then
    # A private line stays private: zsh and windfall shell skip a leading space.
    if (( __wf_private )); then
      __wf_cmd=" $__wf_cmd"
      _windfall_autorun_words=()
    else
      _windfall_autorun_words=("${__wf_args[@]}")
    fi
    _windfall_autorun=$__wf_cmd
    # -r: the prompt gets the command as approved, its backslashes as they are.
    print -rz -- "$__wf_cmd"
    _windfall_outcome_wait "$__wf_id" "$__wf_proposed" placed "$__wf_cmd"
    return 0
  fi

  # The panel left no line for it, expecting the next prompt to show it.
  # (V) shows control characters as ^[ and the like; eval still gets the exact command.
  if (( __wf_top )) && [[ -t 1 ]]; then print -r -- "  \$ ${(V)__wf_cmd}"; fi
  if (( ! __wf_private )) || [[ ! -o hist_ignore_space ]]; then print -rs -- "$__wf_cmd"; fi
  _windfall_ran_command=$__wf_cmd
  if (( __wf_private )); then _windfall_mark_command " $__wf_cmd"; else _windfall_mark_command "$__wf_cmd"; fi
  set --
  # Ctrl-C in the command ends this function after eval; the always block
  # still reports its status.
  {
    eval "$__wf_cmd"
  } always {
    __wf_status=$?
    if (( ${TRY_BLOCK_INTERRUPT:-0} )); then __wf_status=130; fi
    _windfall_outcome_report "$__wf_id" $__wf_status "$__wf_cmd" "$__wf_proposed"
  }
  if (( __wf_status == 0 && ! __wf_private )); then _windfall_learn "$__wf_cmd" "${__wf_args[@]}"; fi
  return $__wf_status
}

# True when the wf running now was typed as a whole line at the prompt, and
# the next prompt will run what it leaves there: _windfall_line_init ran for
# this line, so no other zle-line-init took its place.
_windfall_at_prompt() {
  emulate -L zsh
  setopt extended_glob
  [[ -o interactive && -o zle ]] && (( _windfall_line_init_ran )) || return 1
  # This function, _windfall_wf and wf: called from the command line itself.
  (( ${#funcstack} == 3 )) || return 1
  local -a words
  words=(${(z)_windfall_pending_command})
  [[ ${words[1]-} == wf ]] || return 1
  # One simple command: no ; && || | & and no redirection.
  [[ -z ${(M)words:#(\;|\&\&|\|\||\||\|\&|\&|\&\!|\&\||(|[0-9]##)[\<\>]*|\&\>*)} ]]
}

# True when the shell runs `$1` typed at the prompt exactly as eval would:
# history expansion (! and ^) cannot change it. Otherwise wf uses eval, so
# what runs is what you approved.
_windfall_reads_as_typed() {
  emulate -L zsh
  [[ -o bang_hist ]] || return 0
  [[ $1 != *"${histchars[1]}"* && $1 != "${histchars[2]}"* ]]
}

# Clears the vared line above the cursor, when it took one row.
_windfall_erase_edit_line() {
  emulate -L zsh
  [[ -t 1 && $1 != *$'\n'* ]] && (( ${#1} + 4 < ${COLUMNS:-80} )) || return 0
  print -rn -- $'\e[1A\r\e[2K'
}

# zle-line-finish hook: keeps the line about to run as typed, for preexec,
# whose $1 hist_reduce_blanks changes. While a command windfall left in the
# prompt waits, it also notes a line taken from history (HISTNO is not the
# new line's), and _windfall_line_redraw (line-pre-redraw) a prompt that
# was emptied, for _windfall_outcome_preexec. Both run often, so no emulate,
# and both return 0, which lets the next hook run.
_windfall_line_finish() {
  [[ $CONTEXT == start || $CONTEXT == cont ]] || return 0
  _windfall_zle_line=$PREBUFFER$BUFFER
  if [[ $_windfall_outcome_state == waiting ]] && (( HISTNO != HISTCMD )); then _windfall_outcome_replaced=1; fi
  return 0
}

_windfall_line_redraw() {
  [[ $_windfall_outcome_state == waiting ]] || return 0
  if [[ -z ${BUFFER//[[:space:]]/} ]]; then _windfall_outcome_replaced=1; fi
  return 0
}

# zle-line-init hook: notes that it ran (see _windfall_at_prompt), puts back
# a request Ctrl-C took from Ctrl-G, and runs the approved command wf left in
# this prompt.
_windfall_line_init() {
  [[ $CONTEXT == start ]] || return 0
  _windfall_line_init_ran=1
  if [[ -n $_windfall_widget_buffer ]]; then
    BUFFER=$_windfall_widget_buffer
    CURSOR=${#BUFFER}
    _windfall_widget_buffer=""
    zle -M "windfall: stopped"
    return 0
  fi
  [[ -n $_windfall_autorun ]] || return 0
  local command=$_windfall_autorun
  _windfall_autorun=""
  [[ $BUFFER == "$command" ]] || return 0
  if (( ${#_windfall_autorun_words} )); then
    _windfall_learn_command=$command
    _windfall_learn_words=("${_windfall_autorun_words[@]}")
  fi
  _windfall_autorun_words=()
  zle .accept-line
}

# Enter on a `wf request` line quotes the request when the shell would read
# something in it, so an apostrophe, > or ; is part of the request and not
# shell syntax: `wf ? why didn't it work` and `wf -v find files > 100mb` reach
# windfall as typed. A --no-history word anywhere in the line, and leading
# global wf flags (-v, --verbose, --remote, --cloud, --brief), stay outside
# the quotes as real flags. windfall's subcommands, `wf explain COMMAND`,
# unknown flags and a request you quoted yourself are left as they are.
_windfall_accept_line() {
  emulate -L zsh
  setopt extended_glob
  if [[ $CONTEXT == start ]] && (( ${+_windfall_owns_wf} )); then
    local lead=${(M)BUFFER##[[:space:]]#}
    local rest=${BUFFER#$lead} flag=""
    if [[ $rest == wf[[:space:]]##[^[:space:]]* && $rest != *$'\n'* ]]; then
      rest=" ${rest##wf[[:space:]]##} "
      while [[ $rest == *[[:space:]]--no-history[[:space:]]* ]]; do
        rest=${rest/[[:space:]]--no-history[[:space:]]/ }
        flag="--no-history "
      done
      rest=${${rest##[[:space:]]##}%%[[:space:]]##}
      while [[ $rest == (-v|--verbose|--remote|--cloud|--brief)[[:space:]]##[^[:space:]]* ]]; do
        local f=${rest%%[[:space:]]*}
        flag+="$f "
        rest=${${rest#$f}##[[:space:]]##}
      done
      local -a words
      words=(${(z)rest})
      if [[ $rest == [^-\'\"]* && $rest == *[\'\"\\\;\&\|\$\`\<\>\(\)\{\}#\!]* && ${words[1]} != explain ]] &&
          ! _windfall_wf_direct "${(@)words}"; then
        BUFFER="${lead}wf ${flag}${(q-)rest}"
      fi
    fi
  fi
  zle _windfall_orig_accept_line -- "$@"
}

# True when a wf line goes to windfall as it is: help, version and windfall's
# own subcommands. The first word that is not a flag decides, so `wf -v
# doctor` is doctor too. forget counts only with nothing but flags after it,
# so `wf forget the last commit` is a request, and shell and outcomes only
# alone or with one of their own words or flags after them.
_windfall_wf_direct() {
  emulate -L zsh
  local word
  local -i i
  for (( i = 1; i <= $#; i++ )); do
    word=${@[i]}
    case $word in
      (--) return 1 ;;
      (-h|--help|--version) return 0 ;;
      (-?*) ;;
      (init|doctor|eval|suite|prewarm) return 0 ;;
      (forget) [[ -z ${${@[i+1,-1]}:#-*} ]]; return ;;
      (shell) [[ -z ${@[i+1]-} || ${@[i+1]} == (status|check|forget|login|help|-*) ]]; return ;;
      (outcomes) [[ -z ${@[i+1]-} || ${@[i+1]} == (on|off|status|show|summary|export|forget|record|help|-*) ]]; return ;;
      (*) return 1 ;;
    esac
  done
  return 1
}

# Define wf unless it already means something else (an old `alias wf=windfall`
# counts as windfall's own). The function keyword keeps an existing alias from
# expanding in the definition. The noglob alias keeps ? and * in a request
# from being expanded as file patterns.
if ! whence -w wf >/dev/null 2>&1 || [[ ${aliases[wf]-} == (windfall|noglob wf) ]] || (( ${+_windfall_owns_wf} )); then
  typeset -g _windfall_owns_wf=1
  function wf { _windfall_wf "$@" }
  alias wf='noglob wf'
fi

# Sets WINDFALL_SHELL_NAMES to this shell's aliases and functions (not the
# _private ones), which windfall must not call "not installed": the command
# runs here, where they work.
_windfall_shell_names() {
  emulate -L zsh
  WINDFALL_SHELL_NAMES="${(j: :)${(@k)aliases}} ${(j: :)${(@k)functions:#_*}}"
}

# Runs windfall for the widget. Sets the globals _windfall_out (stdout),
# _windfall_note (stderr) and returns windfall's exit status. The temporary
# file goes even when Ctrl-C stops windfall. _windfall_widget_id names the
# outcome record, if any.
_windfall_widget_call() {
  emulate -L zsh
  local errfile exit_status=0
  errfile=$(mktemp "${TMPDIR:-/tmp}/windfall.XXXXXX") || {
    _windfall_note="could not create a temp file"
    return 1
  }
  {
    local WINDFALL_SHELL_NAMES
    _windfall_shell_names
    _windfall_out=$(WINDFALL_LAST_COMMAND=${WINDFALL_LAST_COMMAND-} WINDFALL_LAST_STATUS=${WINDFALL_LAST_STATUS-} WINDFALL_SHELL_NAMES=$WINDFALL_SHELL_NAMES WINDFALL_OUTCOME_ID=$_windfall_widget_id command "${WINDFALL_BIN:-windfall}" "$@" </dev/null 2>"$errfile") || exit_status=$?
    _windfall_note=$(<"$errfile")
  } always {
    command rm -f -- "$errfile"
  }
  return $exit_status
}

# ZLE widget, by what is in the prompt:
# - a request: replaces it with a command, with a one-line note when the
#   command is not safe;
# - a question about the last output ("? why", "which of these is biggest"):
#   asks it with wf, as if you had typed wf first (windfall exits 12 for this,
#   without asking the model);
# - nothing, after a failed command: puts a fix for it in the prompt;
# - nothing, after a command that worked: explains that command above the prompt.
# Nothing runs until you press Enter yourself. Ctrl-C while windfall works
# stops it, and the next prompt gets back what was typed (_windfall_line_init).
# In vared or at a continuation prompt, Ctrl-G keeps its usual meaning and aborts.
windfall-widget() {
  emulate -L zsh
  if [[ $CONTEXT != start ]]; then
    [[ ${WINDFALL_KEY:-^G} == '^G' ]] && zle send-break
    return 0
  fi
  typeset -g _windfall_out="" _windfall_note=""
  local last_status=${WINDFALL_LAST_STATUS:-0}
  # A command an earlier Ctrl-G or wf left in the prompt did not run: Ctrl-G
  # asks, fixes or explains instead. The cancel goes before windfall starts.
  # A private line leaves the record as it is, as a private line run in its
  # place does, so the log does not show when that request was made.
  if [[ $_windfall_outcome_state == waiting ]] && (( _windfall_outcomes_on )) &&
      ! [[ $BUFFER == [[:space:]]* && -n ${BUFFER//[[:space:]]/} ]]; then
    _windfall_outcome_cancel "$_windfall_outcome_id" now
  fi
  _windfall_outcome_clear

  if [[ -n ${BUFFER//[[:space:]]/} ]]; then
    _windfall_widget_buffer=$BUFFER
    zle -M "windfall: thinking..."
    zle -R
    _windfall_outcome_widget_id "$BUFFER"
    _windfall_widget_call --widget -- "$BUFFER"
    local call_status=$?
    _windfall_widget_buffer=""
    if (( call_status == 0 )) && [[ -n $_windfall_out ]]; then
      BUFFER=$_windfall_out
      CURSOR=${#BUFFER}
      _windfall_outcome_wait "$_windfall_widget_id" "$_windfall_out" waiting
      zle -R
      zle -M "$_windfall_note"
    elif (( call_status == 12 )); then
      # A question about the last output: ask it with wf. All of it is
      # quoted, so nothing in it runs, a pasted second line included. A
      # leading space stays, to keep the line private.
      local lead=${BUFFER%%[^[:space:]]*}
      local question=${BUFFER#$lead}
      if (( ${+_windfall_owns_wf} )); then
        BUFFER="${lead:+ }wf ${(q-)question}"
      else
        BUFFER="${lead:+ }noglob ${(q-)${WINDFALL_BIN:-windfall}} ${(q-)question}"
      fi
      zle -M ""
      zle accept-line
    else
      zle -M "windfall: ${_windfall_note:-failed}"
    fi
  elif [[ -n ${WINDFALL_LAST_COMMAND-} ]] && _windfall_failed "$last_status" "$WINDFALL_LAST_COMMAND"; then
    zle -M "windfall: fixing your last command..."
    zle -R
    _windfall_outcome_widget_id ""
    if _windfall_widget_call --widget --fix && [[ -n $_windfall_out ]]; then
      BUFFER=$_windfall_out
      CURSOR=${#BUFFER}
      _windfall_outcome_wait "$_windfall_widget_id" "$_windfall_out" waiting
      zle -R
      zle -M "$_windfall_note"
    else
      zle -M "windfall: ${_windfall_note:-failed}"
    fi
  elif [[ -n ${WINDFALL_LAST_COMMAND-} ]]; then
    zle -M "windfall: explaining your last command..."
    zle -R
    _windfall_widget_id=""
    if _windfall_widget_call explain --brief && [[ -n $_windfall_out ]]; then
      # -I clears the "explaining" message and redraws the prompt under the text.
      zle -I
      print -r -- "$_windfall_out"
    else
      zle -M "windfall: ${_windfall_note:-failed}"
    fi
  else
    _windfall_key_name
    zle -M "windfall: type a request, then press $REPLY"
  fi
  return 0
}

zle -N windfall-widget
bindkey -M emacs "${WINDFALL_KEY:-^G}" windfall-widget
bindkey -M viins "${WINDFALL_KEY:-^G}" windfall-widget
bindkey -M vicmd "${WINDFALL_KEY:-^G}" windfall-widget
# Ctrl-G still leaves a history search (Ctrl-R), as it does without windfall.
if [[ ${WINDFALL_KEY:-^G} == '^G' ]]; then bindkey -M isearch '^G' send-break; fi

add-zle-hook-widget line-init _windfall_line_init
add-zle-hook-widget line-finish _windfall_line_finish
add-zle-hook-widget line-pre-redraw _windfall_line_redraw
# Wrap accept-line once, keeping what it was (zle's own, or another plugin's).
if [[ ${widgets[accept-line]-} != user:_windfall_accept_line ]]; then
  zle -A accept-line _windfall_orig_accept_line
  zle -N accept-line _windfall_accept_line
fi

# Tab completion for windfall and wf when zsh's completion system is loaded.
# Completes flags after -, subcommands and their words where they apply, and
# local files everywhere else so requests like `wf compress rep<Tab>` complete.
_windfall_complete() {
  emulate -L zsh
  local cur=${words[CURRENT]-} cmd=${words[2]-} sub=${words[3]-} prev=${words[CURRENT-1]-}
  if [[ $cur == -* ]]; then
    case $cmd in
      (suite)
        compadd -- --json --out --verbose -v --root --file --known-failures --recipes \
          --dev --test --threshold --k --min-recall1 --min-recall-k --features \
          --candidates --write --no-path-check --strict-path --recipes-only --help
        return ;;
      (outcomes)
        case $sub in
          (show) compadd -- --last --help; return ;;
          (export) compadd -- --out --dry-run --since --mode --decision --help; return ;;
        esac
        compadd -- --help -h
        return ;;
      (shell)
        compadd -- --status --check --forget --login -l --help -h
        return ;;
      (eval)
        compadd -- --file --split --slice --category --limit --config --perturb \
          --samples --temperature --top-p --seeds --oracle-report --cache --trace \
          --label --max-p90 --compare --allow-subset --json --retrieval --grader \
          --regrade --grader-check --case-check --against --gates --tldr --vm --help -h
        return ;;
    esac
    compadd -- --remote --cloud --no-history --verbose -v --brief --version --help -h
    return
  fi
  if (( CURRENT == 2 )); then
    compadd -- explain shell outcomes doctor init prewarm suite eval forget '?'
    (( $+functions[_files] )) && _files
    return
  fi
  if (( CURRENT == 3 )); then
    case $cmd in
      (outcomes) compadd -- on off status show summary export forget help; return ;;
      (shell) compadd -- status check forget login help; return ;;
      (suite) compadd -- all risk retrieval lint contamination tldr sandbox help; return ;;
      (init) compadd -- zsh; return ;;
      (explain)
        (( $+functions[_command_names] )) && _command_names -e
        (( $+functions[_files] )) && _files
        return ;;
    esac
  fi
  if [[ $cmd == outcomes && $sub == export ]]; then
    case $prev in
      (--mode) compadd -- panel widget direct next fix; return ;;
      (--decision) compadd -- run edit; return ;;
    esac
  fi
  (( $+functions[_files] )) && _files
}
if (( $+functions[compdef] )); then
  compdef _windfall_complete windfall
  (( ${+_windfall_owns_wf} )) && compdef _windfall_complete wf
fi

# Load the model in the background so the first request is not a cold start.
# windfall prewarm runs one at a time and skips a model warmed recently.
if [[ -o interactive && ${WINDFALL_PREWARM-1} != 0 ]]; then
  ( command "${WINDFALL_BIN:-windfall}" prewarm </dev/null >/dev/null 2>&1 & ) 2>/dev/null
fi

"""#
}
