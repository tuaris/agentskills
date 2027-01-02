# Google Antigravity remote SSH on FreeBSD (zsh and bash).
#
# Antigravity runs `sh -s` on the host and sends its connection script on stdin.
# Connections that its SSH host entry marks with ANTIGRAVITY_REMOTE get a Linux
# shell for that. Every other connection and command gets the real sh.
#
# zsh loads this from ~/.zshenv, bash through BASH_ENV set by sshd.

unset BASH_ENV

case $- in
*i*) ;;
*)
    if [ -n "${SSH_CONNECTION:-}" ] && [ -n "${ANTIGRAVITY_REMOTE:-}" ]; then
        sh() {
            if [ "$*" = -s ]; then
                exec "$HOME/.local/share/antigravity-remote/antigravity-sh"
            else
                command sh "$@"
            fi
        }
    fi
    ;;
esac
