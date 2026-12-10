#!/bin/sh
xsetroot -solid "#0b1220" 2>/dev/null &
[ -e /etc/ots/activate.off ] || /usr/local/bin/activate &
exec jwm
