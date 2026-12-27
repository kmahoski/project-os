#!/bin/bash
# Xcode copies these build settings into Info.plist. Check the pair before
# compiling app resources. Never echo a value, including in error messages.
set -eu
export LC_ALL=C
endpoint=${SUPABASE_URL:-}
key=${SUPABASE_PUBLISHABLE_KEY:-}
fail() {
  printf 'error: %s\n' "$1" >&2
  exit 1
}

case "${CONFIGURATION:-}" in
  Debug|Testing|Release) ;;
  *) fail 'Expected a Debug, Testing or Release configuration.' ;;
esac

# Keep unconfigured source builds available for previews and offline checks.
if [[ -z "$endpoint" && -z "$key" ]]; then
  if [[ "$CONFIGURATION" == Release && "${ACTION:-}" == install && "${CODE_SIGNING_ALLOWED:-YES}" == YES ]]; then
    fail 'Configure the Release API origin and publishable key before archiving a signed app.'
  fi
  exit 0
fi

if [[ ! "$key" =~ ^sb_publishable_[A-Za-z0-9_-]+$ || "$key" == *replace_me* ]]; then
  fail 'Set the API origin and a publishable client key together, or omit both to build offline.'
fi

if [[ "$CONFIGURATION" == Release ]]; then
  # Accept a hosted project or a custom HTTPS domain with an optional port.
  pattern='^https://([A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+)(:([0-9]{1,5}))?/?$'
  [[ "$endpoint" =~ $pattern ]] || fail 'Release requires an HTTPS origin without a path or credentials.'
  host=${BASH_REMATCH[1]}
  port=${BASH_REMATCH[4]:-443}
  shopt -s nocasematch
  case "$host" in
    your-project.supabase.co|*.localhost|127.*|0.0.0.0) fail 'Replace the placeholder or local Release origin.' ;;
  esac
else
  pattern='^http://(127\.0\.0\.1|localhost|\[::1\])(:([0-9]{1,5}))?/?$'
  [[ "$endpoint" =~ $pattern ]] || fail 'Debug and Testing require the local loopback API.'
  port=${BASH_REMATCH[3]:-80}
fi
(( 10#$port > 0 && 10#$port <= 65535 )) || fail 'Invalid API port.'
