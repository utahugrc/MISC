# Set Google Secret Manager (GSM) secret value
set_gsm_secret() {
  if [ "$#" -ne 1 ]; then
    echo 'Usage: set_gsm_secret PROJECT_SECRET_RESOURCE' >&2
    return 2
  fi

  local secret
  # Prompt so the secret is not recorded in shell history.
  printf 'Secret value: ' >&2
  IFS= read -rs secret || return 1
  printf '\n' >&2
  printf '%s' "$secret" | gcloud secrets versions add "$1" --data-file=-
}

# Pull secret value from GSM and set it in GitHub Actions
sync_gsm_secret_to_gha() (
  if [ "$#" -ne 4 ]; then
    echo 'Usage: sync_gsm_secret PROJECT SECRET OWNER/REPO ENVIRONMENT' >&2
    return 2
  fi

  umask 077
  secret_file=$(mktemp) || return 1
  trap 'rm -f "$secret_file"' EXIT

  gcloud secrets versions access latest \
    --project="$1" --secret="$2" --out-file="$secret_file" &&
    gh secret set "$2" --repo="$3" --env="$4" < "$secret_file"
)

sync_gsm_secret_to_user_secrets() (
  if [ "$#" -ne 3 ]; then
    echo 'Usage: sync_gsm_secret_to_user_secrets PROJECT SECRET USER_SECRET_KEY' >&2
    return 2
  fi

  umask 077
  secret_file=$(mktemp) || return 1
  trap 'rm -f "$secret_file"' EXIT

  gcloud secrets versions access latest \
    --project="$1" --secret="$2" --out-file="$secret_file" || return

  secret_value=$(<"$secret_file") || return 1
  dotnet user-secrets set "$3" "$secret_value" --project "$1"
)
