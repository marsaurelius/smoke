#!/bin/bash
# smoke-launch.sh: starts a macOS game with smoke injected (smoke's hook mode).
# Steam launch option:  "<this file>" %command%
DIR="$(cd "$(dirname "$0")" && pwd)"
LIB="$DIR/libsmoke.dylib"
if [ "$#" -lt 1 ]; then echo "smoke-launch: Steam did not pass %command%" >&2; exit 64; fi
TARGET="$1"; shift
VALUE="${DYLD_INSERT_LIBRARIES:-}"
if [ -f "$LIB" ]; then VALUE="$LIB${VALUE:+:$VALUE}"; fi
printf '%s target=%s\n' "$(date '+%F %T')" "$TARGET" >> "$DIR/smoke-launch.log" 2>/dev/null || true
# Start an app bundle through LaunchServices, as a normal start does.
if [ -d "$TARGET" ] && [[ "$TARGET" == *.app ]]; then
    exec /usr/bin/open -W --env "DYLD_INSERT_LIBRARIES=$VALUE" "$TARGET" --args "$@"
fi
case "$TARGET" in
    *.app/Contents/MacOS/*)
        exec /usr/bin/open -W --env "DYLD_INSERT_LIBRARIES=$VALUE" "${TARGET%%.app/*}.app" --args "$@" ;;
esac
export DYLD_INSERT_LIBRARIES="$VALUE"
cd "$(dirname "$TARGET")" || exit 66
exec "$TARGET" "$@"
