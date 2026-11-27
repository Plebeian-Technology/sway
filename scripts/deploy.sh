#!/usr/bin/env zsh

set -eu

# @lat: [[system-shape#Deployment#Deploy step order]]
exec ruby "$(dirname "$0")/deploy/deploy.rb" "$@"
