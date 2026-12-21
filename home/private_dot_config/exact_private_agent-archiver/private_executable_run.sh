#!/usr/bin/env bash
set -euo pipefail
umask 077

ARCHIVE_SCRIPT="${HOME}/Documents/content/scripts/archive.sh"
SUPPORT="${HOME}/Library/Application Support/agent-archiver"
SECRET_ID="apps/agent-archiver/production"

# Use the local OpenAI build until the Homebrew cask includes the migration.
bin=agent-archiver
if [[ -x "$SUPPORT/agent-archiver" ]]; then
  bin="$SUPPORT/agent-archiver"
fi

if [[ ! -r "$ARCHIVE_SCRIPT" ]]; then
  echo "agent-archiver: cannot read $ARCHIVE_SCRIPT. Check iCloud and Documents access for Homebrew bash." >&2
  exit 1
fi

echo "[$(date)] agent-archiver $("$bin" -version)"
if [[ "${1:-}" == --dry-run ]]; then
  exec bash "$ARCHIVE_SCRIPT" --bin "$bin" "$@"
fi

# The existing IAM identity can only read the archiver secret. Read its keys
# in a subshell so neither AWS nor 1Password credentials reach the workers.
read_secret() (
  if [[ -r "$HOME/.config/agent-archiver/aws.env" ]]; then
    # shellcheck source=/dev/null
    source "$HOME/.config/agent-archiver/aws.env" || return 1
  else
    OP_SERVICE_ACCOUNT_TOKEN=$(<"$HOME/.config/op/service-account-token") || return 1
    export OP_SERVICE_ACCOUNT_TOKEN
    AWS_ACCESS_KEY_ID=$(op read 'op://dotfiles/aws-mini/AWS_ACCESS_KEY_ID') || return 1
    AWS_SECRET_ACCESS_KEY=$(op read 'op://dotfiles/aws-mini/AWS_SECRET_ACCESS_KEY') || return 1
    unset OP_SERVICE_ACCOUNT_TOKEN
  fi
  export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY
  unset AWS_PROFILE AWS_SESSION_TOKEN
  aws secretsmanager get-secret-value --region us-west-2 --secret-id "$SECRET_ID" \
    --query SecretString --output text
)

# Networking can lag behind a wake from sleep. Retry before starting workers.
for delay in 0 10 30 60; do
  sleep "$delay"
  if secret_json=$(read_secret); then
    break
  fi
  secret_json=""
done
if [[ -z "${secret_json:-}" || "$secret_json" == None ]]; then
  echo "agent-archiver: could not read $SECRET_ID" >&2
  exit 1
fi

# Only pass the application's known settings. Never evaluate secret contents.
for key in AA_OPENAI_API_KEY AA_CLOUDFLARE_ACCOUNT_ID AA_CLOUDFLARE_API_TOKEN \
  AA_FIRECRAWL_API_KEY AA_REDUCTO_API_KEY AA_ELEVENLABS_API_KEY AA_X_BEARER_TOKEN \
  AA_EXA_API_KEY AA_MODEL AA_CLEANUP_MODEL; do
  value=$(jq -r --arg key "$key" '.[$key] // empty' <<<"$secret_json")
  if [[ -n "$value" ]]; then
    export "$key=$value"
  fi
done
unset secret_json value

# Check once before the entire batch. An old cask or missing key must fail
# here instead of failing twice for every outstanding URL.
"$bin" -check-config
if [[ "${1:-}" == --check-config ]]; then
  exit 0
fi

# Hold off idle sleep only for the duration of this run. Stay on Homebrew
# bash so archive.sh and its workers use the same Documents permission.
caffeinate -i -w "$$" &
exec bash "$ARCHIVE_SCRIPT" --bin "$bin" "$@"
