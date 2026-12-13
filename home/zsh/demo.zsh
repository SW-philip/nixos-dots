# demo-mode's shell half (scripts/demo-mode.sh): open shells follow the flag at
# their next prompt. History from before is out of reach, nothing typed is saved.
_demo_flag="${XDG_RUNTIME_DIR:-/run/user/$UID}/demo-mode"

_demo_enter() {
  typeset -g _demo_active=1
  fc -p
  _demo_strategy=("${(@)ZSH_AUTOSUGGEST_STRATEGY}")
  ZSH_AUTOSUGGEST_STRATEGY=()
  _demo_preexec=("${(@)preexec_functions}")
  _demo_precmd=("${(@)precmd_functions}")
  preexec_functions=("${(@)preexec_functions:#_atuin*}")
  precmd_functions=("${(@)precmd_functions:#_atuin*}")
  _demo_binds=("${(@f)$(bindkey -L | grep atuin)}")
  bindkey '^R' history-incremental-search-backward
  bindkey '^[[A' up-line-or-history
  bindkey '^[OA' up-line-or-history
  if (( $+functions[p10k] )); then
    _demo_left=("${(@)POWERLEVEL9K_LEFT_PROMPT_ELEMENTS}")
    _demo_right=("${(@)POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS}")
    typeset -g POWERLEVEL9K_LEFT_PROMPT_ELEMENTS=(dir prompt_char)
    typeset -g POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS=()
    p10k reload
  fi
  ff() { command fastfetch --config none -s os:kernel:uptime:packages:shell:wm:terminal:cpu:gpu:memory "$@" }
}

_demo_leave() {
  unset _demo_active
  fc -P
  ZSH_AUTOSUGGEST_STRATEGY=("${(@)_demo_strategy}")
  preexec_functions=("${(@)_demo_preexec}")
  precmd_functions=("${(@)_demo_precmd}")
  local b
  for b in "${(@)_demo_binds}"; do [[ -n $b ]] && eval "$b"; done
  if (( $+functions[p10k] )); then
    typeset -g POWERLEVEL9K_LEFT_PROMPT_ELEMENTS=("${(@)_demo_left}")
    typeset -g POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS=("${(@)_demo_right}")
    p10k reload
  fi
  unfunction ff 2>/dev/null
}

_demo_precmd_check() {
  if [[ -e $_demo_flag ]]; then
    (( ${+_demo_active} )) || _demo_enter
  elif (( ${+_demo_active} )); then
    _demo_leave
  fi
}
typeset -ga precmd_functions
precmd_functions+=(_demo_precmd_check)
