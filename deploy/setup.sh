#!/bin/sh
# Backward-compatible entry point for checkouts.
exec bash "$(dirname "$0")/../setup.sh" "$@"
