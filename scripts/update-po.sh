#!/bin/sh
# Copyright (C) 2026 Oleksiy Yakovenko
# Licensed under the MIT license, see the LICENSE file in the root of this repository.

# Brings po/*.po up to date with the texts in the sources (those in _CRLocalized(...) and
# _CRLocalizedContext(...)). Run it after a text was added or changed, then translate the new texts in the .po files. Needs gettext. A new language:
#
#   scripts/update-po.sh it         makes po/it.po

set -e

cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT

find ApeKitten -name '*.m' | LC_ALL=C sort > "$OUT/files"
xgettext --language=ObjectiveC --from-code=UTF-8 --keyword --keyword=_CRLocalized \
    --keyword=_CRLocalizedContext:1c,2 --package-name=ApeKitten --copyright-holder="Oleksiy Yakovenko" --add-location=file --files-from="$OUT/files" -o - |
    sed 's/charset=CHARSET/charset=UTF-8/' > "$OUT/apekitten.pot"

for language in "$@"; do
    [ -e "po/$language.po" ] ||
        msginit --no-translator --no-wrap -l "$language.UTF-8" -i "$OUT/apekitten.pot" -o "po/$language.po"
done
for po in po/*.po; do
    msgmerge -q --no-fuzzy-matching --no-wrap --add-location=file --update --backup=none "$po" "$OUT/apekitten.pot"
    printf '%s: ' "$po"
    msgfmt -c --statistics -o /dev/null "$po" 2>&1
done
