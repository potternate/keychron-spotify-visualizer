#!/bin/zsh
set -eu
domain="gui/$(id -u)"
service="$domain/local.keychron-beat"
runtime="$HOME/Library/Application Support/Keychron Beat"
if launchctl print "$service" 2>/dev/null | /usr/bin/grep -q 'state = running'; then
    launchctl bootout "$service"
    print "Keychron Beat is off."
else
    if launchctl print "$service" >/dev/null 2>&1; then
        launchctl bootout "$service"
    fi
    launchctl bootstrap "$domain" "$runtime/local.keychron-beat.plist"
    print "Keychron Beat started. Play Spotify on this Mac to see it pulse."
fi
