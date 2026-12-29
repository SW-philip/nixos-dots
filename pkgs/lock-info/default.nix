# `lock-info battery|weather`: the greeter's own readouts, for the lock screens.
{ writeShellScriptBin, python3 }:
writeShellScriptBin "lock-info" ''
  PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=${../greeter} exec ${python3}/bin/python3 -m greeter.info "$1"
''
