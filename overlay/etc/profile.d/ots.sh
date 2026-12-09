export EDITOR="${EDITOR:-vi}"
export PAGER="${PAGER:-less}"

if [ -t 1 ]; then
    PS1='\[\e[38;2;0;214;190m\]\u@\h\[\e[0m\] \[\e[38;2;120;140;160m\]\w\[\e[0m\] \$ '
fi

alias ots-desktop='startx'
alias ll='ls -alF'
