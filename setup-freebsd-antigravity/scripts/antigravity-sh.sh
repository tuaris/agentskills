#!/bin/sh
# Runs Antigravity's connection script (on stdin) in a Linux shell.
#
# The script needs Linux throughout: uname, GNU stat and getconf, and /proc,
# which the shell itself reads. Linux programs find these under /compat/linux.
# AGY_HOST_PATH keeps the host's PATH for the login shell and the server (see
# bin/setsid).

dir=$(dirname "$(realpath "$0")")

unset ANTIGRAVITY_REMOTE BASH_ENV ENV
AGY_HOST_PATH=$PATH
PATH=${dir}/bin:/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin
export AGY_HOST_PATH PATH

exec "${dir}/bin/sh" -s
