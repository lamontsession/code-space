# IP Lookup Script

`iplookup.sh` retrieves geographical, network, and threat-intelligence information for one IPv4 or IPv6 address. Paste a plain, partially defanged, or fully defanged address: the script refangs it, validates it, and sends the normalized address to the applicable providers in sequence.

Six provider integrations are enabled in the code by default, but not all six run for every target. A seventh, OpenSourceMalware (OSM), is commented out. A missing record, zero reports, or a successful request does not establish that an IP address is safe.

## Installation and quick start

Use Bash, `curl`, and `python3`. Install `jq` only if you want formatted JSON; it is not required for lookups. Run the script directly or with `bash`, not `sh`.

```bash
git clone https://github.com/lamontsession/code-space.git
cd code-space/iplookup
chmod +x iplookup.sh
bash -n ./iplookup.sh
./iplookup.sh --help
```

To look up a defanged indicator without credential prompts:

```bash
./iplookup.sh --no-prompt '8.8.8[.]8'
```

This is a live lookup, not a local validation command. Only submit indicators you are authorized to share with external providers.

## Accepted input

Place options before the address and supply only one target. Quote bracketed addresses on the command line so the shell does not interpret the brackets as filename patterns. At the interactive address prompt, paste the value directly, without surrounding quotes.

| Input | Normalized lookup target |
| --- | --- |
| `8.8.8.8` | `8.8.8.8` |
| `8[.]8[.]8[.]8` | `8.8.8.8` |
| `8.8.8[.]8` | `8.8.8.8` |
| `2001:0DB8:0000::1` | `2001:db8::1` |
| `2001[:]db8[:][:]1` | `2001:db8::1` |

The script trims surrounding whitespace, replaces every literal `[.]` with `.` and `[:]` with `:`, then validates the entire result with Python's `ipaddress.ip_address()`. It does not extract addresses from URLs or logs, strip arbitrary brackets, or interpret spellings such as `[dot]`. Supply a bare IP, not a hostname, URL, address with an explicit port, CIDR range, scoped IPv6 address, or zero-padded IPv4 address. If validation fails, no provider request is made.

## Usage and options

```text
iplookup.sh [OPTIONS] [IP_ADDRESS]
```

| Option | Behavior |
| --- | --- |
| `-q`, `--quiet` | Suppress headings, informational messages, verbose diagnostics, and prompts. Results and errors are still printed. |
| `-v`, `--verbose` | Report the validated family and target, configuration-loading details, and received HTTP statuses on stderr. Quiet takes precedence. |
| `-c FILE`, `--config FILE`, `--config=FILE` | Source a trusted alternate Bash configuration file. |
| `--no-prompt` | Disable address and credential prompts. A target argument is required. |
| `-h`, `--help` | Print help and exit successfully. |
| `--` | End option parsing. |

```bash
./iplookup.sh                                      # Interactive address and optional key prompts
./iplookup.sh --quiet '8[.]8[.]8[.]8'              # Results on stdout; errors on stderr
./iplookup.sh --no-prompt '2001[:]db8[:][:]1'      # IPv6, no prompts
./iplookup.sh -v -c "$HOME/.iplookup.conf" --no-prompt 8.8.8.8
```

When stdin is not a terminal, the script does not prompt or read a piped address. Pass the target as an argument when running from a pipeline, scheduled job, or CI task.

## Providers and lookup order

The table describes requests the script attempts, not a guarantee of provider coverage, subscription access, or a successful response. Without keys and with prompting disabled, an IPv4 target is submitted to SANS, Shodan InternetDB, IPinfo, GreyNoise Community, and Pulsedive. An IPv6 target is submitted only to IPinfo and Pulsedive under those same conditions.

| Order | Provider | Target family | Request behavior |
| --- | --- | --- | --- |
| 1 | SANS ISC/DShield | IPv4 only | Queries the ISC IP summary without a key. HTTP 404 counts as failure. |
| 2 | Shodan InternetDB | IPv4 only | No key used. HTTP 404 is an allowed no-record result. |
| 3 | IPinfo | IPv4 or IPv6 | Uses a Bearer token if supplied; otherwise attempts the same endpoint without authentication. |
| 4 | IPQualityScore (IPQS) | IPv4 or IPv6 | Skipped without a key. Python URL-encodes the key for the request path. |
| 5 | GreyNoise | IPv4 only | With a key, tries authenticated IP lookup, then Community with that key on failure or no record. Without a key, tries Community directly. |
| 6 | OpenSourceMalware (OSM) | IPv4 or IPv6 | **Disabled by default.** Only runs after the code block is enabled and a key is supplied. |
| 7 | Pulsedive | IPv4 or IPv6 | Uses a configured key or attempts an unauthenticated lookup. Does not retry without the key after an authenticated failure. |

### Enable OpenSourceMalware (optional)

Use this integration only if you intend to query OSM and have API access. Setting `OSM_API_KEY` or `OSM_KEY` alone does **not** enable it: the default script does not resolve or validate an OSM key, prompt for one, or contact OSM.

1. Open `iplookup.sh` and find `# BEGIN OPTIONAL OSM` and `# END OPTIONAL OSM`.
2. Remove the leading `# ` from every line **between** the markers. Leave the marker lines commented and preserve the command-continuation backslashes.
3. Set `OSM_API_KEY` (or the older `OSM_KEY`) in the environment or a trusted config file. Alternatively, enter it at the OSM prompt when running interactively.
4. Run `bash -n ./iplookup.sh` to check syntax. This does not test credentials or subscription access.

The enabled block uses Bearer authentication and submits `report_type=ip` and `resource_identifier=<normalized IP>`. Without a key it skips the request. To disable the integration again, re-comment the same lines.

## Credentials and configuration

By default, the script looks for `.iplookup.conf` in the **current working directory**, not the script directory or your home directory. A missing default file is allowed; an explicitly requested config must exist and be a readable regular file.

These names work in the environment or in the config file. When both names are set, the canonical name wins if nonempty after trimming; otherwise the script uses the alias.

| Canonical variable | Alias | Prompt if missing? |
| --- | --- | --- |
| `IPINFO_TOKEN` | None | Yes |
| `IPQS_API_KEY` | `IPQS_KEY` | Yes |
| `GREYNOISE_API_KEY` | `GREYNOISE_KEY` | IPv4 only |
| `PULSEDIVE_API_KEY` | `PULSEDIVE_KEY` | No |
| `OSM_API_KEY` | `OSM_KEY` | Only after the OSM block is enabled |

Prompts require a terminal and can be declined; entered keys are not echoed. Resolved credentials are checked for embedded carriage returns and newlines before being used.

Example `.iplookup.conf` (uncomment only the entries you need):

```bash
# IPINFO_TOKEN="your_ipinfo_token"
# IPQS_API_KEY="your_ipqs_key"
# GREYNOISE_API_KEY="your_greynoise_key"
# PULSEDIVE_API_KEY="your_pulsedive_key"
# OSM_API_KEY="your_osm_key"   # Has no effect unless the OSM block is enabled
```

For environment variables, use the same names with `export`. The config is sourced **after** environment variables are inherited, so its assignments can overwrite them. To preserve a nonempty environment value, use an assignment such as `IPINFO_TOKEN="${IPINFO_TOKEN:-your_default_token}"` in the config.

Config files execute as Bash with the invoking user's privileges. Load only trusted files, restrict permissions with `chmod 600 .iplookup.conf`, and add `.iplookup.conf` to `.gitignore`. Do not assign `IP_VERSION` or `ip_address`: the script makes them read-only after validation.

## Output, failures, and exit codes

Successful response bodies are written consecutively to stdout, without structured provider labels or a combined JSON wrapper. If `jq` is available, the script formats JSON when possible; otherwise it prints raw bodies. Headings, progress, diagnostics, and errors go to stderr. Quiet mode suppresses the Pulsedive missing-key notice and other informational messages, not errors or successful results.

```bash
# Keep provider bodies separate from diagnostics
./iplookup.sh --no-prompt '8.8.8[.]8' > results.txt 2> diagnostics.log

# Or capture one human-readable report
./iplookup.sh --no-prompt '8.8.8[.]8' > lookup-report.txt 2>&1
```

| Request outcome | Handling |
| --- | --- |
| HTTP 2xx, nonempty body | Prints the body and counts the request as successful. Provider-level error objects inside 2xx are **not** interpreted as failures. |
| HTTP 2xx, empty body | Counts as failure. |
| HTTP 404 from Shodan InternetDB, either GreyNoise endpoint, or Pulsedive | Allowed no-record result; no body is written to stdout. |
| Other non-2xx responses, including all other 404s, 429, and 5xx | Counts as failure; reports the HTTP status and prints any body to stderr. |
| Transport failure or missing/malformed HTTP status trailer | Counts as failure; reports the provider and, for transport failures, the curl exit code. |

Lookups continue after individual request failures. GreyNoise Community fallback is a separate request, not a general retry: if the authenticated request fails, that failure remains counted even if Community succeeds. An allowed 404 from the authenticated endpoint can trigger fallback without itself counting as a failure.

| Script exit code | Meaning |
| --- | --- |
| `0` | All attempted requests succeeded or returned allowed no-record responses; also used for `--help`. |
| `1` | At least one attempted request failed. |
| `2` | Invalid input or options, missing required lookup dependency, or explicitly handled configuration/setup error. |

Skipped providers do not count as failures. Unhandled shell or sourced-configuration errors can return another status.

## Request settings and security

Each request requires HTTPS, has a 5-second connection timeout and a 20-second overall timeout, and does not automatically follow redirects. The script places `--disable` first in the curl invocation to ignore the default curl configuration. It sets no custom User-Agent and implements no general retries or exponential backoff.

Providers receive the **refanged** address, even when the input is defanged. Request URLs are not intentionally printed by the script, but some credentials are passed as process arguments and response bodies are not redacted. Avoid `bash -x` with real credentials, and review output before sharing it.

## Troubleshooting

- **Unexpected target or skipped provider:** Run `./iplookup.sh --verbose --no-prompt '8.8.8[.]8'`. Expect `(verbose) Validated target: IP_VERSION=4 ip_address=8.8.8.8`. Compare the family and configured keys with the provider table.
- **OSM does not run despite a configured key:** Check that the entire optional code block, not just the key assignment, has been uncommented. There is no command-line switch to enable OSM.
- **Read-only variable error:** Remove any assignment to `IP_VERSION` or `ip_address` from the sourced config.
- **Test without the normal config file:** Pass an empty regular file created with `mktemp` to `--config`; remove it afterward. This bypasses the usual file but still inherits environment credentials. `/dev/null` is not a regular file.
- **Failed request:** Check stderr for the provider, HTTP status, error body, or curl exit code. Check connectivity, credentials, access level, and rate limits before repeating the lookup.

## License and author

MIT License. See the repository's `LICENSE` file for details.

Author: LaMont Session
Last updated: 2026-12-07