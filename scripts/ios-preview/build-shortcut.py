#!/usr/bin/python3
"""Regenerate the installable Shortcut. Signing sends its contents to Apple."""

from pathlib import Path
import plistlib
import subprocess
import tempfile


HERE = Path(__file__).resolve().parent
NAME = "Preview iOS PR"


def shell_script():
    # Shortcuts buffers shell output. Give the embedded CLI a terminal for the
    # live download meter and session controls, independent of the checkout.
    source = (HERE.parent / "preview-ios-pr").read_text()
    return '''set -eu
umask 077
work=$(mktemp -d "${TMPDIR:-/tmp}/ddg-preview.XXXXXXXX")
command_file="$work/Preview iOS PR.command"
cat > "$work/input"
cat > "$command_file" <<'PREVIEW_COMMAND'
#!/usr/bin/python3
from pathlib import Path
import os
import sys

launcher = Path(__file__).absolute()
os.chdir(Path.home())
request = launcher.with_name("input")
sys.argv = ["preview-ios-pr", "--shortcut", "--session", "--", request.read_text()]
request.unlink()
launcher.unlink()
launcher.parent.rmdir()

''' + source + '''
PREVIEW_COMMAND
chmod 700 "$command_file"
/usr/bin/open -a Terminal "$command_file"
'''


def shortcut():
    return {
        "WFWorkflowName": NAME,
        "WFWorkflowIcon": {"WFWorkflowIconStartColor": 4271458815, "WFWorkflowIconGlyphNumber": 59511},
        "WFWorkflowTypes": ["ActionExtension"],
        "WFWorkflowInputContentItemClasses": ["WFURLContentItem", "WFStringContentItem"],
        "WFWorkflowHasShortcutInputVariables": True,
        "WFWorkflowActions": [{
            "WFWorkflowActionIdentifier": "is.workflow.actions.runshellscript",
            "WFWorkflowActionParameters": {
                "Shell": "/bin/zsh",
                "InputMode": "to stdin",
                "Input": {
                    "Value": {"Type": "ExtensionInput"},
                    "WFSerializationType": "WFTextTokenAttachment",
                },
                "Script": shell_script(),
            },
        }],
    }


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as temp:
        unsigned = Path(temp) / f"{NAME}.shortcut"
        unsigned.write_bytes(plistlib.dumps(shortcut(), fmt=plistlib.FMT_BINARY))
        subprocess.run(["shortcuts", "sign", "--mode", "anyone", "--input", unsigned,
                        "--output", HERE / unsigned.name], check=True)
