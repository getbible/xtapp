#!/usr/bin/env bash
# Check the reader, run the offline tests and assemble the source Studio needs.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
export LC_ALL=C
lua="${LUA:-lua}"
manifest=app/manifest.json
fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }

jq -e '
    .display_name == "getBible" and (.app_id | test("^[a-z][a-z0-9_]*-[a-f0-9]{8}$"))
    and (.version | test("^[0-9]+[.][0-9]+[.][0-9]+$"))
    and (.api | test("^2[.][0-9]+$"))
    and (if any(.data_files[]; .name == "fonts.json")
         then (.permissions | sort) == ["folders","net"]
         else .permissions == ["net"] end)
    and (.entry | test("^([A-Za-z0-9_-]+/)*[A-Za-z0-9_-]+[.]lua$"))
    and (.app_icon_s | test("^[A-Za-z0-9_-]{1,23}$"))
    and (.app_icon_l | test("^[A-Za-z0-9_-]{1,23}$"))
    and (.widgets | type == "array" and length > 0 and length <= 8)
    and all(.widgets[].layouts[]; test("^widgets/[A-Za-z0-9_-]+[.]json$"))
    and .lockscreen == {"entry":"lock.lua","interval_sec":3600,"net":true,"net_interval_sec":3600}
    and (.data_files | length == (map(.name) | unique | length))
    and (.data_files | type == "array" and length <= 128)
    and all(.data_files[];
        (.name | test("^[A-Za-z0-9._-]{1,64}$")) and (.name | startswith(".") | not)
        and (.format | IN("txt","tsv","json")) and (. as $f | .name | endswith("." + $f.format))
        and (.max_bytes | type == "number" and . > 0 and floor == .))
' "$manifest" >/dev/null || fail 'Invalid XTApp manifest or unexpected permissions.'
[[ -z $(find app -type l -print -quit) ]] || fail 'Studio sources must be regular files.'
[[ -s app/$(jq -r .entry "$manifest") ]] || fail 'Missing Lua entry.'
icon="assets/$(jq -r .app_icon_s "$manifest").png"
[[ -s app/lock.lua ]] || fail 'Missing sleep screen entry.'
cmp -s LICENSE app/data/apache-2.0.txt || fail "Packaged Apache license differs from LICENSE."
if [[ -f app/data/fonts.json ]]; then
    (cd fonts && sha256sum --check --quiet SHA256SUMS)
    node scripts/fonts.mjs --check >/dev/null
fi

# Package only application files. Exclude test doubles, sessions and local configuration.
large_icon="assets/$(jq -r .app_icon_l "$manifest").xic"
[[ -s app/$large_icon && $(wc -c < "app/$large_icon") -le 2097152 ]] || fail "Missing or oversized $large_icon"
files=(manifest.json "$large_icon")
while IFS= read -r layout; do
    [[ -s app/$layout && $(wc -c < "app/$layout") -le 8192 ]] || fail "Missing or oversized widget layout $layout"
    files+=("$layout")
done < <(jq -r '[.widgets[].layouts[]] | unique[]' "$manifest")
for image in "$icon" assets/{galilee,bethlehem,olives}{,_wide}.png; do
    [[ -s app/$image && $(wc -c < "app/$image") -le 2097152 ]] || fail "Missing or oversized $image"
    [[ $(od -An -j28 -N1 -tu1 "app/$image" | tr -d ' ') == 0 ]] || fail "Interlaced $image"
    files+=("$image")
done
while IFS=$'\t' read -r name format limit; do
    path="app/data/$name"
    [[ -s $path && $(wc -c < "$path") -le $limit ]] || fail "Missing or oversized $path"
    if [[ $format == json ]]; then jq -e -s 'length == 1' "$path" >/dev/null; fi
    files+=("data/$name")
done < <(jq -r '.data_files[] | [.name, .format, .max_bytes] | @tsv' "$manifest")

shopt -s globstar nullglob
sources=(app/**/*.lua)
(( ${#sources[@]} <= 128 )) || fail 'Too many Lua modules.'
for file in "${sources[@]}"; do
    path=${file#app/}
    [[ ${#path} -le 95 && $path =~ ^([A-Za-z0-9_-]+/)*[A-Za-z0-9_-]+\.lua$ ]] || fail "Invalid script path $path"
    files+=("$path")
done
"$lua" - "${sources[@]}" tests/*.lua <<'LUA'
for _, name in ipairs(arg) do assert(loadfile(name, "t")) end
LUA
for test in tests/*.lua; do
    case "$test" in tests/json.lua|tests/support.lua) continue ;; esac
    printf 'Running %s\n' "$test"
    "$lua" "$test"
done

version=$(jq -r .version "$manifest")
archive="getbible-$version-studio.zip"
mkdir -p dist
work=$(mktemp -d "$PWD/dist/.package.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
(cd app && zip -qX "$work/$archive" "${files[@]}")
unzip -tq "$work/$archive"
mv "$work/$archive" "dist/$archive"
(cd dist && sha256sum "$archive" > "$archive.sha256" && sha256sum -c "$archive.sha256")
printf 'Ready for Studio: dist/%s\n' "$archive"
