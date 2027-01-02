# Google Antigravity remote SSH on FreeBSD (fish).
#
# Antigravity runs `sh -s` on the host and sends its connection script on stdin.
# Connections that its SSH host entry marks with ANTIGRAVITY_REMOTE get a Linux
# shell for that. Every other connection and command gets the real sh.
#
# Install as ~/.config/fish/conf.d/13-antigravity-remote.fish

if not status is-interactive; and set -q SSH_CONNECTION; and set -q ANTIGRAVITY_REMOTE
    function sh
        if test "$argv" = -s
            exec $HOME/.local/share/antigravity-remote/antigravity-sh
        else
            command sh $argv
        end
    end
end
