#!/bin/bash
# Builds every Windows and Linux download into desktop/dist. Needs only Go.
# Usage: ./build.sh [version]
set -euo pipefail
cd "$(dirname "$0")"
version=${1:-0.0.0}
rm -rf dist && mkdir -p dist
# Gives the .exe its icon and version details.
go run github.com/tc-hib/go-winres@v0.3.3 simply --arch amd64,arm64 --manifest gui --icon assets/tray.ico \
  --product-name TabSaver3000 --file-description TabSaver3000 --product-version "$version" --file-version "$version"
export CGO_ENABLED=0

# The licenses of everything that ends up inside the programs.
{
  echo "TabSaver3000 for Windows and Linux includes the following open source software."
  printf '\n==== Go ====\n\n'; cat "$(go env GOROOT)/LICENSE"
  for os in windows linux; do
    GOOS=$os go list -deps -f '{{with .Module}}{{if not .Main}}{{.Path}} {{.Version}} {{.Dir}}{{end}}{{end}}' .
  done | sort -u | while read -r module version dir; do
    files=$(find "$dir" -maxdepth 1 -type f \( -iname 'LICENSE*' -o -iname 'NOTICE*' -o -iname 'COPYING*' \) | sort)
    [ -n "$files" ] || { echo "no license found for $module" >&2; exit 1; }
    printf '\n==== %s %s ====\n\n' "$module" "$version"
    while read -r f; do cat "$f"; echo; done <<< "$files"
  done
} > dist/THIRD-PARTY.txt

package() { # os arch program flags
  local folder=dist/$1-$2
  mkdir "$folder"
  GOOS=$1 GOARCH=$2 go build -trimpath -ldflags "-s -w $4 -X main.version=$version" -o "$folder/$3" .
  cp ../LICENSE.md dist/THIRD-PARTY.txt "$folder"
  if [ "$1" = windows ]; then
    (cd "$folder" && zip -qX "../TabSaver3000-$1-$2.zip" ./*)
  else
    tar -czf "dist/TabSaver3000-$1-$2.tar.gz" -C "$folder" .
  fi
  rm -r "$folder"
}
pids=()
for arch in amd64 arm64; do
  package windows $arch TabSaver3000.exe "-H windowsgui" & pids+=($!)
  package linux $arch tabsaver3000 "" & pids+=($!)
done
for p in "${pids[@]}"; do wait "$p"; done
rm -f rsrc_windows_*.syso dist/THIRD-PARTY.txt
ls -l dist
