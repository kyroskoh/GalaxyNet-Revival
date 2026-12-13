#!/bin/sh
# render-conf.sh FILE...  - replaces every {{NAME}} in the files (in place) with
# the environment variable NAME. Fails if a variable is not set. Used for the
# Anope configs, which cannot read environment variables themselves.
set -e
for f in "$@"; do
	awk '{
		line = $0; out = ""
		while (match(line, /\{\{[A-Z0-9_]+\}\}/)) {
			name = substr(line, RSTART + 2, RLENGTH - 4)
			if (!(name in ENVIRON)) { print FILENAME ": " name " is not set" > "/dev/stderr"; exit 1 }
			out = out substr(line, 1, RSTART - 1) ENVIRON[name]
			line = substr(line, RSTART + RLENGTH)
		}
		print out line
	}' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
done
