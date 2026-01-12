#!/bin/bash

# Vercel Dynamic DNS
# https://github.com/iam-medvedev/vercel-ddns

source ./dns.config

# Check if jq is installed
if ! command -v jq >/dev/null; then
  echo "Error: 'jq' is not installed. Please install 'jq' to run this script."
  exit 1
fi

# Returns current IP
get_current_ip() {
  local ip
  ip=$(curl -s http://whatismyip.akamai.com/)
  echo $ip
}

# Function to check if subdomain exists for a given domain
check_subdomain_exists() {
  local domain_name="$1"
  local subdomain="$2"
  local response
  response=$(curl -sX GET "https://api.vercel.com/v4/domains/$domain_name/records" \
    -H "Authorization: Bearer $VERCEL_TOKEN" \
    -H "Content-Type: application/json")

  local record_id
  if [[ -z "$subdomain" ]]; then
    record_id=$(echo "$response" | jq -r '.records[] | select((.name == "") or (.name == null)) | .id')
  else
    record_id=$(echo "$response" | jq -r ".records[] | select(.name == \"$subdomain\") | .id")
  fi
  if [[ -n "$record_id" ]]; then
    # Return record ID if exists
    echo "$record_id"
  else
    # Subdomain does not exist
    return 1
  fi
}

# Updates dns record
update_dns_record() {
  local domain_name="$1"
  local subdomain="$2"
  local ip="$3"
  local record_id="$4"
  local host_display="$domain_name"
  if [[ -n "$subdomain" ]]; then
    host_display="$subdomain.$domain_name"
  fi
  local response
  response=$(curl -sX PATCH "https://api.vercel.com/v1/domains/records/$record_id" \
    -H "Authorization: Bearer $VERCEL_TOKEN" \
    -H "Content-Type: application/json" \
    -d '{
      "comment": "vercel-ddns",
      "name": "'$subdomain'",
      "type": "A",
      "value": "'$ip'",
      "ttl": 60
    }')

  # Check for errors in the response
  if [[ "$response" == *"error"* ]]; then
    local error_message
    error_message=$(echo "$response" | jq -r '.error.message')
    echo "⚠️ Error updating DNS record for $host_display: $error_message"
    return 1
  fi
}

# Creates dns record
create_dns_record() {
  local domain_name="$1"
  local subdomain="$2"
  local ip="$3"
  local host_display="$domain_name"
  if [[ -n "$subdomain" ]]; then
    host_display="$subdomain.$domain_name"
  fi
  local response
  response=$(curl -sX POST "https://api.vercel.com/v4/domains/$domain_name/records" \
    -H "Authorization: Bearer $VERCEL_TOKEN" \
    -H "Content-Type: application/json" \
    -d '{
      "comment": "vercel-ddns",
      "name": "'$subdomain'",
      "type": "A",
      "value": "'$ip'",
      "ttl": 60
    }')

  # Check for errors in the response
  if [[ "$response" == *"error"* ]]; then
    local error_message
    error_message=$(echo "$response" | jq -r '.error.message')
    echo "⚠️ Error creating DNS record for $host_display: $error_message"
    return 1
  fi
}

# Split a fully qualified domain into apex and subdomain parts
split_domain() {
  local full_domain="$1"
  local IFS='.'
  read -r -a parts <<< "$full_domain"
  local total_parts=${#parts[@]}
  if (( total_parts < 2 )); then
    echo "⚠️ Invalid domain: $full_domain" >&2
    return 1
  fi

  local apex
  apex="${parts[$((total_parts - 2))]}.${parts[$((total_parts - 1))]}"

  local subdomain_parts=()
  if (( total_parts > 2 )); then
    subdomain_parts=("${parts[@]:0:$((total_parts - 2))}")
  fi

  local subdomain=""
  if (( ${#subdomain_parts[@]} > 0 )); then
    local IFS='.'
    subdomain="${subdomain_parts[*]}"
  fi

  echo "$apex|$subdomain"
}

# Clean and split the DOMAINS list into an array
IFS=',' read -r -a DOMAIN_ENTRIES <<< "$DOMAINS"
IFS=$' \t\n'

# Get current IP once for all domains
ip=$(get_current_ip)
echo "Updating IP: $ip"

for raw_domain in "${DOMAIN_ENTRIES[@]}"; do
  domain_trimmed=$(echo "$raw_domain" | xargs)

  if [[ -z "$domain_trimmed" ]]; then
    continue
  fi

  split_result=$(split_domain "$domain_trimmed") || continue
  domain_name=${split_result%%|*}
  subdomain=${split_result#*|}

  # Log which host we are processing
  if [[ -z "$subdomain" ]]; then
    echo "Processing apex $domain_name"
  else
    echo "Processing $subdomain.$domain_name"
  fi

  record_id=$(check_subdomain_exists "$domain_name" "$subdomain")
  if [[ -n "$record_id" ]]; then
    if [[ -z "$subdomain" ]]; then
      echo "Record for $domain_name already exists (id: $record_id). Updating..."
    else
      echo "Record for $subdomain.$domain_name already exists (id: $record_id). Updating..."
    fi
    update_dns_record "$domain_name" "$subdomain" "$ip" "$record_id"
  else
    if [[ -z "$subdomain" ]]; then
      echo "Record for $domain_name does not exist. Creating..."
    else
      echo "Record for $subdomain.$domain_name does not exist. Creating..."
    fi
    create_dns_record "$domain_name" "$subdomain" "$ip"
  fi
done

echo "🎉 Done!"
