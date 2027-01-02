#!/bin/sh
# ps for Antigravity's connection script: `ps -eo args` lists every process on
# Linux, but on FreeBSD -e shows environments.

if [ "$1" = -eo ] && [ $# -eq 2 ]; then
    exec /bin/ps -axww -o "$2"
fi
exec /bin/ps "$@"
