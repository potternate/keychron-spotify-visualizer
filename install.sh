#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
make
domain="gui/$(id -u)"
agents="$HOME/Library/LaunchAgents"
colors="$HOME/Library/Application Support/Spotify Keychron"
beat="$HOME/Library/Application Support/Keychron Beat"
mkdir -p "$agents" "$colors" "$beat"
if [[ ! -e "$colors/config.json" ]]; then
    install -m 644 config.example.json "$colors/config.json"
fi
build/spotify-keychron --check-config

beat_running=false
if launchctl print "$domain/local.keychron-beat" 2>/dev/null | grep -q 'state = running'; then
    beat_running=true
fi

for name in local.spotify-keychron local.keychron-beat; do
    if launchctl print "$domain/$name" >/dev/null 2>&1; then
        launchctl bootout "$domain/$name"
    fi
done

install -m 755 build/spotify-keychron build/keychron-color "$colors"
install -m 755 build/keychron-beat "$beat"

/usr/bin/osascript -l JavaScript - "$agents" "$colors" "$beat" <<'JXA'
ObjC.import('Foundation');
function run(args) {
    const [agents, colors, beat] = args;
    function save(path, job) {
        const dict = ObjC.deepUnwrap($(job));
        if (!$(dict).writeToFileAtomically(path, true)) throw Error("Cannot write " + path);
    }
    const syncLog = colors + '/sync.log';
    const beatLog = beat + '/visualizer.log';
    save(agents + '/local.spotify-keychron.plist', {
        Label: 'local.spotify-keychron',
        ProgramArguments: [colors + '/spotify-keychron', colors + '/keychron-color'],
        RunAtLoad: true, KeepAlive: true, StandardOutPath: syncLog, StandardErrorPath: syncLog
    });
    save(beat + '/local.keychron-beat.plist', {
        Label: 'local.keychron-beat',
        ProgramArguments: [beat + '/keychron-beat'],
        RunAtLoad: true, ProcessType: 'Interactive', StandardOutPath: beatLog, StandardErrorPath: beatLog
    });
}
JXA

launchctl bootstrap "$domain" "$agents/local.spotify-keychron.plist"
if [[ "$beat_running" == true ]]; then
    launchctl bootstrap "$domain" "$beat/local.keychron-beat.plist"
fi
printf '%s\n' 'Artwork sync installed. Run ./Toggle\ Keychron\ Beat.command to start or stop beat mode.'
