# Elabrava's zsh integration. Elabrava starts zsh with ZDOTDIR set to this
# folder, so zsh reads this file first. It puts the person's own ZDOTDIR
# back (or unsets it, which is $HOME to zsh), reads their own .zshenv, and in
# an interactive shell loads elabrava-integration. zsh then reads .zprofile,
# .zshrc and .zlogin from the person's own folder, as it does in any other
# terminal; nothing in their files needs to change.
#
# ZDOTDIR is put back here, not after .zlogin: /etc/zshrc and other files
# that zsh reads between ours read $ZDOTDIR (macOS keeps HISTFILE there).
#
# The file can be read with aliases on, so every command is quoted.

if [[ -n "${ELABRAVA_ZSH_ZDOTDIR+X}" ]]; then
    'builtin' 'export' ZDOTDIR="$ELABRAVA_ZSH_ZDOTDIR"
    'builtin' 'unset' 'ELABRAVA_ZSH_ZDOTDIR'
else
    'builtin' 'unset' 'ZDOTDIR'
fi

# try-always keeps the exit status of the person's file.
{
    # The person's .zshenv first: it may set fpath and other things that
    # the rest of their startup needs. zsh skips a file it cannot read.
    'builtin' 'typeset' _elabrava_file="${ZDOTDIR-$HOME}/.zshenv"
    [[ ! -r "$_elabrava_file" ]] || 'builtin' 'source' '--' "$_elabrava_file"
} always {
    if [[ -o 'interactive' ]]; then
        # ${(%):-%x} is this file; :A:h is its folder.
        _elabrava_file="${${(%):-%x}:A:h}/elabrava-integration"
        [[ ! -r "$_elabrava_file" ]] || 'builtin' 'source' '--' "$_elabrava_file"
    fi
    'builtin' 'unset' '_elabrava_file'
}
