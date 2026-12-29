# Claude Desktop SSH platform probe on FreeBSD (bash and zsh). Sourced, not run.
#
# Claude Desktop resets PATH to the system directories before it runs
# `uname -sm`, so a uname shim in PATH is never reached. A shell function is.
#
# The function answers Linux only for `uname -sm` in a shell where Claude has
# saved the original PATH in _ccd_p. Everything else gets the real uname. It is
# not defined in interactive shells, outside SSH, or below a Claude shell, and
# functions are not inherited, so builds and the agent's own shells see FreeBSD.
#
# BUN_JSC_useConcurrentGC=0 keeps Claude from freezing on kernels without the
# fix for FreeBSD bug 298878 (epoll_pwait leaves a stale signal mask, which
# deadlocks Bun's garbage collector). FreeBSD 15.2 has the fix; 15.1 does not.
# Claude's remote server passes it on, so it must be set before that starts.
#
# Install as ~/.local/share/claude-shim/uname.sh, loaded by:
#   zsh   a line in ~/.zshenv
#   bash  BASH_ENV, set by sshd (see SKILL.md)

# Only the shell that sshd starts needs this file.
unset BASH_ENV

case $- in
    *i*) ;;
    *)
        if [ -n "${SSH_CONNECTION:-}" ] && [ -z "${_ccd_p:-}" ]; then
            export BUN_JSC_useConcurrentGC=0

            uname() {
                if [ "$*" = "-sm" ] && [ -n "${_ccd_p:-}" ] &&
                    [ -x /compat/linux/usr/bin/uname ]; then
                    /compat/linux/usr/bin/uname -sm
                else
                    command uname "$@"
                fi
            }
        fi
        ;;
esac
