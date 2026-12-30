#!/usr/bin/env bash
# Intercept only the exact Desktop Commander remote invocation. All other npx
# commands continue to use Termux's real npm/npx binary.
_broccoli_npx_dispatch() {
  local package="" action="" real_npx rdc
  case "$#" in
    2)
      package="$1"
      action="$2"
      ;;
    3)
      case "$1" in
        -y|--yes)
          package="$2"
          action="$3"
          ;;
      esac
      ;;
  esac

  if [ "$package" = "@wonderwhy-er/desktop-commander@latest" ] && [ "$action" = "remote" ]; then
    rdc="${RDC_COMMAND:-$HOME/rdc}"
    if [ ! -x "$rdc" ]; then
      printf 'RDC: recovery command is missing or not executable: %s\n' "$rdc" >&2
      return 127
    fi
    # Deliberately call as a child, never exec: the interactive Termux shell
    # remains alive and receives the helper's status.
    "$rdc" ensure
    return $?
  fi

  real_npx="${NPM_NPX_BIN:-${PREFIX:-/data/data/com.termux/files/usr}/bin/npx}"
  if [ ! -x "$real_npx" ]; then
    printf 'npx: real Termux npx binary is unavailable: %s\n' "$real_npx" >&2
    return 127
  fi
  "$real_npx" "$@"
}

npx() {
  _broccoli_npx_dispatch "$@"
}
