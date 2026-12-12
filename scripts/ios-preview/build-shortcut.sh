#!/bin/bash
# Regenerate the installable Shortcut. Signing sends the embedded CLI to Apple.
set -euo pipefail
cd "$(dirname "$0")"

name="Preview iOS PR.shortcut"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/unsigned"

# Shortcuts buffers shell output. Run the embedded script in Terminal so the
# download meter and session controls remain visible without a checkout.
{
    cat <<'LAUNCHER'
set -euo pipefail
umask 077
dir=$(mktemp -d "${TMPDIR:-/tmp}/ddg-preview.XXXXXXXX")
file="$dir/Preview iOS PR.command"
cat > "$dir/input"
cat > "$file" <<'PREVIEW_COMMAND'
#!/bin/bash
set -euo pipefail
dir=$(cd "$(dirname "$0")" && pwd)
cd "$HOME"
input=$(<"$dir/input")
rm -- "$dir/input" "$dir/Preview iOS PR.command"
rmdir "$dir"
set -- --shortcut --session -- "$input"

LAUNCHER
    cat ../preview-ios-pr
    cat <<'LAUNCHER'
PREVIEW_COMMAND
chmod 700 "$file"
/usr/bin/open -a Terminal "$file"
LAUNCHER
} > "$work/launcher"

jq -n --rawfile launcher "$work/launcher" '{
    WFWorkflowName: "Preview iOS PR",
    WFWorkflowIcon: {WFWorkflowIconStartColor: 4271458815, WFWorkflowIconGlyphNumber: 59511},
    WFWorkflowTypes: ["ActionExtension"],
    WFWorkflowInputContentItemClasses: ["WFURLContentItem", "WFStringContentItem"],
    WFWorkflowHasShortcutInputVariables: true,
    WFWorkflowActions: [{
        WFWorkflowActionIdentifier: "is.workflow.actions.runshellscript",
        WFWorkflowActionParameters: {
            Shell: "/bin/bash",
            InputMode: "to stdin",
            Input: {Value: {Type: "ExtensionInput"}, WFSerializationType: "WFTextTokenAttachment"},
            Script: $launcher
        }
    }]
}' | plutil -convert binary1 -o "$work/unsigned/$name" -

shortcuts sign --mode anyone --input "$work/unsigned/$name" --output "$work/$name"
mv "$work/$name" "$name"
