#!/bin/zsh
# Regenerates Models/Theme/ModernThemePresets.swift from upstream's own theme
# generator. Usage: scripts/upstream/theme_presets/generate.sh [ref] [output]
# The line ranges below fit a7a95ebcb; check them when the ref moves.
set -e
cd "${0:h}/../../.."
REF=${1:-a7a95ebcb}; CORE=Packages/OsaurusCore
OUT=${2:-$CORE/Models/Theme/ModernThemePresets.swift}
HERE=scripts/upstream/theme_presets
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
show() { git show "$REF:$CORE/Models/$1" }
show Theme/Generator/ThemeColorMath.swift > $WORK/ThemeColorMath.swift
show Theme/Generator/ThemeGenerator.swift > $WORK/ThemeGenerator.swift
show Theme/Generator/ThemeTones.swift > $WORK/ThemeTones.swift
show Theme/ThemeDocument.swift > $WORK/ThemeDocument.swift
show Theme/ThemePresets.swift > $WORK/ThemePresets.swift
show Theme/DesignLibrary/LibraryResources/design-library.json > $WORK/design-library.json
{ echo 'import Foundation'; show Theme/DesignLibrary/DesignLibraryDocument.swift | sed -n '5,35p;111,127p'; } > $WORK/document.swift
{ echo 'import Foundation'; show Theme/DesignLibrary/DesignFigmaSync.swift | sed -n '3,10p;73,107p'; } > $WORK/paths.swift
show Theme/DesignLibrary/DesignPrimitiveColors.swift > $WORK/primitives.swift
{ echo 'import Foundation'; show API/OpenAIAPI.swift | sed -n '1642,1689p'; } > $WORK/json.swift
cp $HERE/main.swift $HERE/stubs.swift $WORK/
swiftc -o $WORK/gen $WORK/*.swift
$WORK/gen $WORK/design-library.json > $WORK/table.tsv
python3 -I $HERE/write_presets.py $WORK/table.tsv "$OUT"
