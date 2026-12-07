#!/usr/bin/env bash
# Author: LaMont Session
# Date Created: 2025-10-28
# Last Modified: 2026-12-07
# Retrieve geographical, threat intelligence, and network data for one IP.
# Dependencies: bash, curl, python3. Optional: jq.
set -euo pipefail

QUIET=0
VERBOSE=0
NO_PROMPT=0
CONFIG_EXPLICIT=0
CONFIG_FILE_OVERRIDE=""
FAILURES=0

show_help() {
    cat <<EOF
Usage: ${0##*/} [OPTIONS] [IP_ADDRESS]

Look up one IPv4 or IPv6 address. Literal [.] and [:] separators are
refanged before validation. Quote bracketed inputs on the command line:
  ${0##*/} --no-prompt '8[.]8[.]8[.]8'
  ${0##*/} --no-prompt '8.8.8[.]8'
  ${0##*/} --no-prompt '2001[:]db8[:][:]1'

  -q, --quiet        Suppress headings, prompts, and informational messages
  -v, --verbose      Print additional diagnostics to stderr
  -c, --config FILE  Source a trusted alternate Bash configuration file
      --no-prompt    Never prompt for an address or API tokens
  -h, --help         Show help

Default configuration: .iplookup.conf in the current directory.
Only use trusted config files: these are executed as Bash code.
Do not assign IP_VERSION or ip_address in configuration files.

Providers: SANS ISC/DShield, Shodan InternetDB, IPinfo, IPQualityScore,
GreyNoise, and Pulsedive. OpenSourceMalware (OSM) is commented out;
to enable it, follow the OSM OPT-IN instructions in the script.
Keys: IPINFO_TOKEN, IPQS_API_KEY, GREYNOISE_API_KEY, PULSEDIVE_API_KEY.
Aliases: IPQS_KEY, GREYNOISE_KEY, PULSEDIVE_KEY. For OSM opt-in only:
OSM_API_KEY or OSM_KEY. The first nonempty canonical name wins.

Exit codes: 0 = success or allowed no-record; 1 = lookup failure;
2 = invalid input, configuration, or missing dependency.
HTTP 2xx error objects are displayed, not interpreted as failures.
A missing record does not establish that an IP is safe.
EOF
}

die() { printf 'Error: %s\n' "$*" >&2; exit 2; }
info() { if (( ! QUIET )); then printf '%s\n' "$*" >&2; fi; }
debug() { if (( VERBOSE && ! QUIET )); then printf '(verbose) %s\n' "$*" >&2; fi; }
heading() { if (( ! QUIET )); then printf '\n--- %s ---\n' "$*" >&2; fi; }
trim_whitespace() {
    local value=${1-}
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    printf '%s' "$value"
}

while (( $# )); do
    case "$1" in
        -h|--help) show_help; exit 0 ;;
        -q|--quiet) QUIET=1; NO_PROMPT=1; shift ;;
        -v|--verbose) VERBOSE=1; shift ;;
        -c|--config)
            (( $# >= 2 )) || die "$1 requires a filename."
            [[ -n "$2" ]] || die "Configuration filename cannot be empty."
            CONFIG_FILE_OVERRIDE=$2; CONFIG_EXPLICIT=1; shift 2 ;;
        --config=*)
            CONFIG_FILE_OVERRIDE=${1#*=}
            [[ -n "$CONFIG_FILE_OVERRIDE" ]] || die "Configuration filename cannot be empty."
            CONFIG_EXPLICIT=1; shift ;;
        --no-prompt) NO_PROMPT=1; shift ;;
        --) shift; break ;;
        -*) die "Unknown option: $1" ;;
        *) break ;;
    esac
done
(( $# <= 1 )) || die "Expected at most one IP address."
if (( $# == 1 )); then
    ip_address=$1
else
    if (( NO_PROMPT )) || [[ ! -t 0 ]]; then
        die "IP address required in non-interactive mode."
    fi
    read -r -p 'Enter an IP address (plain or defanged): ' ip_address ||
        die "Unable to read an IP address."
fi
ip_address=$(trim_whitespace "$ip_address")
[[ -n "$ip_address" ]] || die "IP address cannot be empty."
for dependency in curl python3; do
    command -v "$dependency" >/dev/null 2>&1 || die "'$dependency' is required but not installed."
done
HAS_JQ=0
if command -v jq >/dev/null 2>&1; then
    HAS_JQ=1
else
    info "Note: jq not found; responses will be printed without formatting."
fi

# Only undo literal separator tokens. Never extract an IP from a URL,
# strip arbitrary brackets, resolve hostnames, or accept a CIDR or scope.
if ! parsed_ip=$(python3 - "$ip_address" <<'PY'
import ipaddress
import sys

value = sys.argv[1].replace("[.]", ".").replace("[:]", ":")
try:
    if "%" in value:
        raise ValueError("Scoped IPv6 addresses are not supported")
    address = ipaddress.ip_address(value)
except ValueError as exc:
    print(f"IP validation failed: {exc}", file=sys.stderr)
    sys.exit(1)
print(f"{address.version}\t{address.compressed}")
PY
); then
    die "Invalid IP address: $ip_address"
fi
parsed_ip=${parsed_ip%$'\r'}
case "$parsed_ip" in
    4$'\t'*|6$'\t'*)
        IP_VERSION=${parsed_ip%%$'\t'*}
        ip_address=${parsed_ip#*$'\t'} ;;
    *) die "Unexpected IP validator output." ;;
esac
[[ -n "$ip_address" && "$ip_address" != *$'\t'* && "$ip_address" != *$'\n'* ]] ||
    die "IP validation returned malformed output."
readonly IP_VERSION ip_address
debug "Validated target: IP_VERSION=$IP_VERSION ip_address=$ip_address"
unset parsed_ip

CONFIG_FILE=${CONFIG_FILE_OVERRIDE:-"${PWD}/.iplookup.conf"}
case "$CONFIG_FILE" in /*) ;; *) CONFIG_FILE="${PWD}/$CONFIG_FILE" ;; esac
if [[ -e "$CONFIG_FILE" ]]; then
    [[ -f "$CONFIG_FILE" && -r "$CONFIG_FILE" ]] ||
        die "Configuration is not a readable regular file: $CONFIG_FILE"
    debug "Loading trusted configuration: $CONFIG_FILE"
    # shellcheck source=/dev/null
    source "$CONFIG_FILE"
elif (( CONFIG_EXPLICIT )); then
    die "Configuration file not found: $CONFIG_FILE"
else
    debug "No configuration found at $CONFIG_FILE; using environment variables or prompts."
fi

resolve_api_key() {
    local var result
    for var in "$@"; do
        result=$(trim_whitespace "${!var:-}")
        if [[ -n "$result" ]]; then printf '%s' "$result"; return 0; fi
    done
    return 0
}
IPINFO_TOKEN=$(resolve_api_key IPINFO_TOKEN)
IPQS_API_KEY=$(resolve_api_key IPQS_API_KEY IPQS_KEY)
GREYNOISE_API_KEY=$(resolve_api_key GREYNOISE_API_KEY GREYNOISE_KEY)
PULSEDIVE_API_KEY=$(resolve_api_key PULSEDIVE_API_KEY PULSEDIVE_KEY)

prompt_for_token() {
    local variable=$1 label=$2 answer="" value=""
    [[ "$variable" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]] || die "Invalid variable name: $variable"
    [[ -z "${!variable:-}" && -t 0 ]] || return 0
    (( NO_PROMPT == 0 )) || return 0
    if ! read -r -p "Enter a ${label} token/key? [y/N]: " answer; then
        printf '\n' >&2; return 0
    fi
    case "$answer" in
        y|Y|yes|YES)
            if ! read -r -s -p "${label} token/key: " value; then
                printf '\n' >&2; return 0
            fi
            printf '\n' >&2
            value=$(trim_whitespace "$value")
            printf -v "$variable" '%s' "$value" ;;
    esac
    return 0
}
validate_api_credentials() {
    local token_name token_value
    for token_name in "$@"; do
        token_value=${!token_name:-}
        if [[ "$token_value" == *$'\r'* || "$token_value" == *$'\n'* ]]; then
            die "$token_name contains an embedded newline."
        fi
    done
}
active_keys=(IPINFO_TOKEN IPQS_API_KEY GREYNOISE_API_KEY PULSEDIVE_API_KEY)
validate_api_credentials "${active_keys[@]}"
prompt_for_token IPINFO_TOKEN "IPinfo"
prompt_for_token IPQS_API_KEY "IPQualityScore"
if [[ "$IP_VERSION" == 4 ]]; then prompt_for_token GREYNOISE_API_KEY "GreyNoise"; fi
validate_api_credentials "${active_keys[@]}"

format_response() {
    local body=$1
    if (( HAS_JQ )) && printf '%s\n' "$body" | jq . 2>/dev/null; then return 0; fi
    printf '%s\n' "$body"
}
HTTP_STATUS=""
HTTP_BODY=""
http_get() {
    local provider=$1 url=$2 response="" curl_status=0
    shift 2
    HTTP_STATUS=""
    HTTP_BODY=""
    # Disable curlrc, require HTTPS, and don't log URLs containing keys.
    response=$(curl --disable --silent --show-error --globoff \
        --connect-timeout 5 --max-time 20 --proto '=https' \
        --header 'Accept: application/json' --write-out $'\n%{http_code}' \
        "$@" --url "$url") || curl_status=$?
    if (( curl_status )); then
        printf 'Error: %s transport failure (curl exit %s).\n' "$provider" "$curl_status" >&2
        return 1
    fi
    if [[ "$response" != *$'\n'* ]]; then
        printf 'Error: %s returned no HTTP status trailer.\n' "$provider" >&2; return 1
    fi
    HTTP_STATUS=${response##*$'\n'}
    HTTP_BODY=${response%$'\n'*}
    HTTP_STATUS=${HTTP_STATUS%$'\r'}
    if [[ ! "$HTTP_STATUS" =~ ^[0-9]{3}$ ]]; then
        printf 'Error: %s returned an invalid HTTP status.\n' "$provider" >&2; return 1
    fi
    debug "$provider: HTTP $HTTP_STATUS"
}
lookup() {
    local provider=$1 url=$2 allow_no_record=$3
    shift 3
    http_get "$provider" "$url" "$@" || return 1
    case "$HTTP_STATUS" in
        2??)
            if [[ -z "$HTTP_BODY" ]]; then
                printf 'Error: %s returned an empty response.\n' "$provider" >&2; return 1
            fi
            format_response "$HTTP_BODY"; return 0 ;;
        404)
            if [[ "$allow_no_record" == yes ]]; then
                info "$provider: no record found for $ip_address; this does not establish that the IP is safe."
                return 2
            fi ;;
    esac
    printf 'Error: %s returned HTTP %s.\n' "$provider" "$HTTP_STATUS" >&2
    if [[ -n "$HTTP_BODY" ]]; then format_response "$HTTP_BODY" >&2; fi
    return 1
}
run_lookup() {
    local result=0
    lookup "$@" || result=$?
    if (( result == 1 )); then FAILURES=$((FAILURES + 1)); fi
    return 0
}

if [[ "$IP_VERSION" == 4 ]]; then
    heading "SANS Internet Storm Center / DShield Results"
    run_lookup "SANS ISC/DShield" "https://isc.sans.edu/api/ip/$ip_address?json" no
    heading "Shodan InternetDB Results"
    run_lookup "Shodan InternetDB" "https://internetdb.shodan.io/$ip_address" yes
else
    info "Skipping SANS ISC/DShield and Shodan InternetDB: these integrations are IPv4-only."
fi

heading "IPinfo Results"
if [[ -n "$IPINFO_TOKEN" ]]; then
    run_lookup "IPinfo" "https://ipinfo.io/$ip_address/json" no --header "Authorization: Bearer $IPINFO_TOKEN"
else
    run_lookup "IPinfo" "https://ipinfo.io/$ip_address/json" no
fi
if [[ -n "$IPQS_API_KEY" ]]; then
    heading "IPQualityScore Results"
    encoded_ipqs_key=$(python3 -c 'import sys; from urllib.parse import quote; print(quote(sys.argv[1], safe=""))' "$IPQS_API_KEY") ||
        die "Unable to encode the IPQualityScore API key."
    run_lookup "IPQualityScore" "https://www.ipqualityscore.com/api/json/ip/$encoded_ipqs_key/$ip_address" no
    unset encoded_ipqs_key
else
    info "IPQualityScore API key not provided; skipping lookup."
fi

if [[ "$IP_VERSION" == 4 ]]; then
    heading "GreyNoise Results"
    if [[ -n "$GREYNOISE_API_KEY" ]]; then
        greynoise_result=0
        lookup "GreyNoise IP Lookup" "https://api.greynoise.io/v3/ip/$ip_address" yes \
            --header "key: $GREYNOISE_API_KEY" || greynoise_result=$?
        if (( greynoise_result != 0 )); then
            if (( greynoise_result == 1 )); then FAILURES=$((FAILURES + 1)); fi
            info "Trying GreyNoise Community with the configured key..."
            run_lookup "GreyNoise Community" "https://api.greynoise.io/v3/community/$ip_address" yes \
                --header "key: $GREYNOISE_API_KEY"
        fi
    else
        info "No GreyNoise key provided; trying Community without authentication."
        run_lookup "GreyNoise Community" "https://api.greynoise.io/v3/community/$ip_address" yes
    fi
else
    info "Skipping GreyNoise: this integration is IPv4-only."
fi

# OSM OPT-IN: To enable OpenSourceMalware, remove the leading "# " from
# every line BETWEEN the markers. Set OSM_API_KEY (or OSM_KEY) in your
# environment or trusted config, or enter the key at the interactive prompt.
# BEGIN OPTIONAL OSM
# OSM_API_KEY=$(resolve_api_key OSM_API_KEY OSM_KEY)
# prompt_for_token OSM_API_KEY "OpenSourceMalware"
# validate_api_credentials OSM_API_KEY
# if [[ -n "$OSM_API_KEY" ]]; then
#     heading "OSM IP Reputation Results"
#     run_lookup "OpenSourceMalware" \
#         "https://api.opensourcemalware.com/functions/v1/check-malicious" no \
#         --header "Authorization: Bearer $OSM_API_KEY" \
#         --get --data-urlencode "report_type=ip" \
#         --data-urlencode "resource_identifier=$ip_address"
# else
#     info "OSM API key not provided; skipping lookup."
# fi
# END OPTIONAL OSM

heading "Pulsedive Indicator Results"
pulsedive_options=(--get --data-urlencode "indicator=$ip_address" --data-urlencode "pretty=1")
if [[ -n "$PULSEDIVE_API_KEY" ]]; then
    pulsedive_options+=(--data-urlencode "key=$PULSEDIVE_API_KEY")
else
    info "No Pulsedive key provided; attempting a rate-limited unauthenticated lookup."
fi
run_lookup "Pulsedive" "https://pulsedive.com/api/indicator.php" yes "${pulsedive_options[@]}"

if (( FAILURES > 0 )); then
    info "IPLookup complete with $FAILURES failed lookup attempt(s)."
    exit 1
fi
info "IPLookup complete."
exit 0