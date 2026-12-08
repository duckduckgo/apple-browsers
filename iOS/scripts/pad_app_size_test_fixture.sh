#!/usr/bin/env bash
set -euo pipefail

# Use 3 MiB of random bytes encoded as text so the bundled resource stays valid UTF-8.
{
    printf '\n'
    head -c 3145728 /dev/urandom | base64
    printf '\n'
} >> fastlane/metadata/default/release_notes.txt
