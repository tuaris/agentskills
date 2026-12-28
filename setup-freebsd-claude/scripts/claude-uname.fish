# Claude Desktop SSH platform probe on FreeBSD (fish).
#
# Claude Desktop resets PATH to the system directories before it runs
# `uname -sm`, so a uname shim in PATH is never reached. A shell function is.
#
# The function answers Linux only for `uname -sm` in a shell where Claude has
# saved the original PATH in _ccd_p. Everything else gets the real uname. It is
# not defined in interactive shells, outside SSH, or below a Claude shell, and
# functions are not inherited, so builds and the agent's own shells see FreeBSD.
#
# Install as ~/.config/fish/conf.d/12-claude-remote.fish

if not status is-interactive; and set -q SSH_CONNECTION; and not set -q _ccd_p
    function uname
        if test "$argv" = -sm; and set -q _ccd_p; and test -x /compat/linux/usr/bin/uname
            /compat/linux/usr/bin/uname -sm
        else
            command uname $argv
        end
    end
end
