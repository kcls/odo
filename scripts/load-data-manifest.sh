#!/bin/bash
# Apply one or more app registration manifests to the odo platform.
#
# The odo-registration machine account holds write permissions across
# auth, notify and asset, so it ships disabled with an unknowable
# password (002_odo_seed / 004_registration_account_lockdown). This
# script is the supported way to use it: it activates the account, sets a
# password it generates here, runs odo-register, and switches the account
# back off -- including on failure or interrupt.
#
# Hosted apps therefore never hold registration credentials. Manifests
# still ship with the app that owns them (this repo stays platform-only);
# point this script at the app's manifest, as a local path or an https
# URL. A GitHub blob URL (the one the browser shows) is rewritten to its
# raw equivalent, since the blob URL serves an HTML page rather than the
# file.
#
# Usage: ./load-data-manifest.sh [--force] <manifest.json|url> [more...]
#
# Prints the target and any manifest warnings, then runs `odo-register --plan`
# against the target: what would be created, what is already there, and
# what is registered with values other than the manifest's. The plan gets
# its own short activation of the account, which is switched off again
# while you read it; only on confirmation is it switched back on to
# apply. --force skips the prompt for unattended runs (the plan still
# runs and is printed, as a record). When the plan has nothing to create,
# the script stops there: an apply would change nothing.
#
# Environment variables:
#   ODO_URL=url               Gateway base URL (default: http://localhost:30080)
#   ODO_REGISTER_NO_BUILD=1   do not rebuild odo-register before running.
#                             By default it is rebuilt from this checkout
#                             (a fraction of a second when unchanged), so
#                             the binary cannot trail the manifest keys
#                             the checkout supports. Hosts without cargo
#                             fetch the released binary instead with
#                             scripts/fetch-odo-register.sh; a fetched
#                             binary is checked against the checkout's tag.
#   ODO_REGISTER_SKIP_VERSION_CHECK=1
#                             run a fetched binary whose release tag
#                             differs from this checkout's.
#   ODO_REGISTER=path         odo-register binary (default: looked up on PATH,
#                             then src/rust/odo-register/target/release|debug)
#   GITHUB_TOKEN=token        Sent as a bearer token when fetching from
#                             github.com / raw.githubusercontent.com, for
#                             manifests in a private repo
#   ODO_ALLOW_INSECURE_URL=1  Permit plaintext http:// manifest URLs
#   PGHOST/PGPORT/PGDATABASE/PGUSER/PGPASSWORD
#                             Override the database connection (default: from
#                             the postgres-credentials secret)
#   NAMESPACE=name            Kubernetes namespace for secrets (default: odo-pub)
#
# On a dev box: this leaves the account disabled when it finishes, which
# is what the integration and e2e suites do not expect. Re-run
# ./scripts/manage-database.sh deploy-test to put the dev password back.
#
# A note on the exposure window: odo-auth does not re-check account status
# when validating a token (odo-service require_auth verifies the
# signature only), so the access token minted during the run stays valid
# until it expires -- ACCESS_TOKEN_EXPIRE_MINUTES, 10 by default -- even
# after this script disables the account again. Disabling closes the
# login path, not outstanding tokens.

# No -u: common.sh reads optional PG* overrides that are normally unset.
set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

source "$SCRIPT_DIR/common.sh"

REGISTRATION_USER="odo-registration"

usage() {
    echo -e "${BLUE}Usage: $0 [--force] <manifest.json> [more-manifests...]${NC}"
    echo
    echo "Applies app registration manifests using the odo-registration machine"
    echo "account, which is activated for the duration of the run and disabled"
    echo "again afterwards."
    echo
    echo "Prints the target, plans the run against it (read only), and waits"
    echo "for confirmation. Stops after the plan when it has nothing to create."
    echo
    echo "Options:"
    echo "  -f, --force               Skip the confirmation prompt"
    echo
    echo "Environment variables:"
    echo "  ODO_URL=url               Gateway base URL (default: http://localhost:30080)"
    echo "  ODO_REGISTER=path         odo-register binary to run"
    echo "  ODO_REGISTER_NO_BUILD=1   skip rebuilding odo-register first"
    echo "  ODO_REGISTER_SKIP_VERSION_CHECK=1"
    echo "                            run a fetched binary from another release"
    echo "  PGHOST/PGPORT/PGDATABASE/PGUSER/PGPASSWORD"
    echo "                            Override the database connection"
    echo "  NAMESPACE=name            Kubernetes namespace for secrets (default: odo-pub)"
    echo
    echo "Examples:"
    echo "  $0 ../current/src/registration/current-manifest.json"
    echo "  $0 https://github.com/kcls/current/blob/main/src/registration/current-manifest.json"
    exit 1
}

FORCE=0
ARGS=()
while [ $# -gt 0 ]; do
    case "$1" in
        -f|--force|--yes|-y) FORCE=1; shift ;;
        -h|--help)           usage ;;
        --)                  shift; ARGS+=("$@"); break ;;
        -*)                  echo -e "${RED}Unknown option: $1${NC}" >&2; usage ;;
        *)                   ARGS+=("$1"); shift ;;
    esac
done
set -- "${ARGS[@]+"${ARGS[@]}"}"

[ $# -ge 1 ] || usage

# Build odo-register from this checkout when it is the one we will run.
#
# The binary lives outside git, so it can trail the source it was built
# from by any amount. That failure is nasty: a manifest using a key the
# checkout supports is rejected as invalid by a binary that predates it,
# which reads as a broken manifest rather than a stale build. Rebuilding
# costs a fraction of a second when nothing changed.
#
# Skipped for ODO_REGISTER or a binary on PATH: those are deliberate
# choices to run something other than this checkout, and rebuilding
# would not affect them anyway.
build_odo_register() {
    local crate="$PROJECT_ROOT/src/rust/odo-register"
    [ -f "$crate/Cargo.toml" ] || return 0
    [ "${ODO_REGISTER_NO_BUILD:-}" != "1" ] || return 0

    if ! command -v cargo &>/dev/null; then
        # Only worth mentioning if there is also nothing to fall back on.
        [ -x "$crate/target/release/odo-register" ] || \
        [ -x "$crate/target/debug/odo-register" ] || \
            echo -e "${YELLOW}cargo not found and no odo-register built yet.${NC}" >&2
        return 0
    fi

    # Match whichever profile is already built, so the rebuild replaces
    # the binary that would otherwise be selected below. A release build
    # present and a debug build refreshed would mean running the stale
    # one, since release is preferred.
    local profile=() what=debug
    if [ -x "$crate/target/release/odo-register" ]; then
        profile=(--release); what=release
    fi

    echo -e "${BLUE}Building odo-register ($what)${NC}" >&2
    if ! ( cd "$crate" && cargo build "${profile[@]}" 2>&1 | sed 's/^/  /' >&2 ); then
        # A build failure with a usable binary present is a choice: run
        # the old one and risk the mismatch, or stop. Stopping is right --
        # the source is broken, and what the old binary does with a new
        # manifest is not something to find out mid-deployment.
        echo -e "${RED}odo-register failed to build.${NC}" >&2
        echo "Fix the build, or set ODO_REGISTER_NO_BUILD=1 to run the" >&2
        echo "existing binary anyway, or ODO_REGISTER=/path/to/binary." >&2
        exit 1
    fi
}

# Locate odo-register: an explicit override, then PATH, then a local build.
find_odo_register() {
    if [ -n "${ODO_REGISTER:-}" ]; then
        echo "$ODO_REGISTER"; return 0
    fi
    if command -v odo-register &>/dev/null; then
        command -v odo-register; return 0
    fi
    local target="$PROJECT_ROOT/src/rust/odo-register/target"
    for build in release debug; do
        if [ -x "$target/$build/odo-register" ]; then
            echo "$target/$build/odo-register"; return 0
        fi
    done
    return 1
}

# Before the lookup, and outside the command substitution it runs in:
# build_odo_register exits on failure, and an exit inside $(...) would
# only end the subshell and let the run continue.
if [ -z "${ODO_REGISTER:-}" ] && ! command -v odo-register &>/dev/null; then
    build_odo_register
fi

if ! ODO_REGISTER_BIN="$(find_odo_register)"; then
    echo -e "${RED}odo-register not found.${NC}" >&2
    echo "Fetch the released binary:  scripts/fetch-odo-register.sh" >&2
    echo "or build it:                (cd src/rust/odo-register && cargo build --release)" >&2
    echo "or set ODO_REGISTER=/path/to/odo-register" >&2
    exit 1
fi

# A fetched binary is stamped with its release tag. When this checkout is
# on a tag too, the two have to agree -- the manifests here are written
# for this release's odo-register. A local cargo build reports the crate
# version instead, and a binary older than --version prints usage; both
# are left alone, since there is nothing to compare.
check_odo_register_version() {
    local tag reported
    tag="$(git -C "$PROJECT_ROOT" describe --tags --exact-match HEAD 2>/dev/null)" || return 0
    reported="$("$ODO_REGISTER_BIN" --version 2>/dev/null | awk '{print $2}')" || return 0
    [[ "$reported" == v* ]] || return 0
    [ "$reported" = "$tag" ] && return 0

    echo -e "${RED}odo-register is $reported but this checkout is $tag.${NC}" >&2
    echo "Fetch the matching one with scripts/fetch-odo-register.sh, or set" >&2
    echo "ODO_REGISTER_SKIP_VERSION_CHECK=1 to run it anyway." >&2
    [ "${ODO_REGISTER_SKIP_VERSION_CHECK:-}" = "1" ] || exit 1
}
check_odo_register_version

# Anything downloaded lands here and is removed on the way out. Created
# lazily so a run with only local paths touches no temp storage.
FETCH_DIR=""
# Tracks whether the machine account still needs switching back off, so
# one trap can cover both jobs (bash allows only one handler per signal).
ACCOUNT_ACTIVATED=0

# Fetch a remote manifest, echoing the local path it landed at.
fetch_manifest() {
    local url="$1"

    # The URL a browser shows for a file on GitHub renders an HTML page;
    # the file itself lives on raw.githubusercontent.com.
    if [[ "$url" =~ ^https://github\.com/([^/]+)/([^/]+)/blob/(.+)$ ]]; then
        url="https://raw.githubusercontent.com/${BASH_REMATCH[1]}/${BASH_REMATCH[2]}/${BASH_REMATCH[3]}"
        echo -e "${BLUE}  -> $url${NC}" >&2
    fi

    # A manifest defines permissions and roles and is applied with a
    # privileged account, so it is not something to accept over a channel
    # anyone can rewrite in flight.
    if [[ "$url" != https://* ]] && [ "${ODO_ALLOW_INSECURE_URL:-}" != "1" ]; then
        echo -e "${RED}Refusing to fetch a manifest over plaintext http: $url${NC}" >&2
        echo "Manifests grant permissions and roles; use https." >&2
        echo "Set ODO_ALLOW_INSECURE_URL=1 if you really mean it." >&2
        return 1
    fi

    local out="$FETCH_DIR/$(printf '%s' "$url" | md5sum | cut -c1-12).json"

    local ok=0
    if [ -n "${GITHUB_TOKEN:-}" ] && [[ "$url" == https://raw.githubusercontent.com/* ]]; then
        # The token goes in via a config file on stdin: as -H it would sit
        # in the process table for the life of the transfer.
        printf 'header = "Authorization: Bearer %s"\n' "$GITHUB_TOKEN" \
            | curl -fsSL --max-time 60 --config - -o "$out" "$url" || ok=$?
    else
        curl -fsSL --max-time 60 -o "$out" "$url" || ok=$?
    fi
    if [ "$ok" -ne 0 ]; then
        echo -e "${RED}Could not fetch $url (curl exit $ok)${NC}" >&2
        [ -n "${GITHUB_TOKEN:-}" ] || echo "Private repo? Set GITHUB_TOKEN." >&2
        return 1
    fi

    # Catches the usual mistake of fetching an HTML login or 404 page that
    # came back with a 200, which would otherwise surface as an opaque
    # JSON parse error from odo-register.
    if [ "$(tr -d '[:space:]' < "$out" | head -c 1)" != "{" ]; then
        echo -e "${RED}$url did not return a JSON object.${NC}" >&2
        echo "First bytes: $(head -c 120 "$out" | tr -d '\n')" >&2
        return 1
    fi

    echo "$out"
}

init_pg_connection || exit 1

# Send SQL over stdin rather than psql -c, so nothing we run shows up in
# the process table. run_sql_query passes the result rows back on stdout;
# run_sql is the same thing where the rows are of no interest.
run_sql_query() {
    PGPASSWORD="$PGPASSWORD" psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" \
        -d "$PGDATABASE" -v ON_ERROR_STOP=1 -qtA --no-psqlrc -f -
}

run_sql() {
    run_sql_query >/dev/null
}

if [ "$(PGPASSWORD="$PGPASSWORD" psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" \
        -d "$PGDATABASE" -qtA --no-psqlrc \
        -c "SELECT COUNT(*) FROM auth.usr WHERE username = '$REGISTRATION_USER'")" != "1" ]; then
    echo -e "${RED}No '$REGISTRATION_USER' account in $PGDATABASE.${NC}" >&2
    echo "Deploy the schema first: ./scripts/manage-database.sh deploy" >&2
    exit 1
fi

# Switch the account off with a password nobody holds. Returns non-zero
# (after saying how to do it by hand) when that fails.
deactivate_account() {
    if ! run_sql <<'SQL'
BEGIN;
UPDATE auth.usr
   SET status = 'inactive', updated_at = CURRENT_TIMESTAMP
 WHERE username = 'odo-registration';
UPDATE auth.local_account
   SET password_hash = crypt(gen_random_uuid()::text || gen_random_uuid()::text,
                             gen_salt('bf', 10)),
       failed_login_attempts = 0,
       locked_until = NULL,
       updated_at = CURRENT_TIMESTAMP
 WHERE usr = (SELECT id FROM auth.usr WHERE username = 'odo-registration');
COMMIT;
SQL
    then
        echo -e "${RED}WARNING: failed to disable $REGISTRATION_USER.${NC}" >&2
        echo -e "${RED}Disable it by hand before leaving this install:${NC}" >&2
        echo "  UPDATE auth.usr SET status = 'inactive' WHERE username = '$REGISTRATION_USER';" >&2
        return 1
    fi
    ACCOUNT_ACTIVATED=0
    echo -e "${GREEN}$REGISTRATION_USER disabled${NC}"
}

# Leave the account disabled with a password nobody holds, and drop any
# fetched manifests, whatever happens from here -- success, a failed
# manifest, or Ctrl-C.
cleanup() {
    local rc=$?
    trap - EXIT INT TERM

    [ -z "$FETCH_DIR" ] || rm -rf "$FETCH_DIR"

    if [ "$ACCOUNT_ACTIVATED" -eq 1 ]; then
        deactivate_account || exit 1
    fi
    exit $rc
}
trap cleanup EXIT INT TERM

# Resolve every argument to a readable local path before the account is
# activated, so a bad path or URL fails while it is still switched off.
# After the trap, so a fetch that fails partway still cleans up.
MANIFESTS=()
for arg in "$@"; do
    case "$arg" in
        http://*|https://*)
            echo -e "${YELLOW}Fetching $arg${NC}"
            # Created here rather than in fetch_manifest: that runs inside
            # a command substitution, so an assignment there would be lost
            # with the subshell and cleanup would never remove the dir.
            [ -n "$FETCH_DIR" ] || FETCH_DIR="$(mktemp -d)"
            resolved="$(fetch_manifest "$arg")" || exit 1
            MANIFESTS+=("$resolved")
            ;;
        *)
            if [ ! -r "$arg" ]; then
                echo -e "${RED}Manifest not readable: $arg${NC}" >&2
                exit 1
            fi
            MANIFESTS+=("$arg")
            ;;
    esac
done

# --- what is about to happen -------------------------------------------------
# Everything below is upsert-only, but "upsert-only" is not "harmless": these
# manifests create org structure, accounts and role grants on whichever
# install this happens to be pointed at. Show the target, and anything in the
# manifests worth a warning, before the account is switched on. What each
# manifest would install is left to the plan below, which says it against
# the live install.

# Top-level keys odo-register understands. Anything else in a manifest is
# silently ignored by the deserializer, so a typo'd key is a section that
# quietly does nothing -- worth catching here rather than after the fact.
KNOWN_KEYS='["org_unit_types","org_units","permissions","roles","role_permissions","notification_templates","asset_directories","saml_idps","saml_sps","saml_idp_attributes","saml_attr_role_maps","saml_default_roles","users","user_role_assignments"]'
# Keys manifests carry for humans. Not warned about, so the typo warning
# above stays worth reading.
META_KEYS='["app","description","comment","version","$schema"]'

# Print a manifest's warnings, if any. Fails when it is not valid JSON.
warnings() {
    jq -r --argjson known "$KNOWN_KEYS" --argjson meta "$META_KEYS" '
        . as $m
        | ( [ ($m.users // [])[] | select(.password) ] | length ) as $pw
        | ( if $pw > 0 then "    ! \($pw) user(s) carry a cleartext password" else empty end ),

          ( if ((($m.org_units // []) | length) + (($m.org_unit_types // []) | length)) > 0
            then "    ! creates or extends org structure" else empty end ),

          ( $m | keys_unsorted[]
            | select(. as $k | ($known + $meta) | index($k) | not)
            | "    ? unknown key \"\(.)\" - odo-register will ignore it" )
    ' "$1"
}

echo
echo -e "${BLUE}=== Target ===${NC}"
echo -e "  Gateway:  ${YELLOW}${ODO_URL:-http://localhost:30080}${NC}"
echo -e "  Database: ${YELLOW}${PGDATABASE}${NC} on ${YELLOW}${PGHOST}:${PGPORT}${NC}"
echo -e "  Account:  ${REGISTRATION_USER} (enabled for each step, disabled in between)"
echo
# Show what the operator typed, not the temp file a URL landed in; the plan
# below names manifests by the path odo-register was given.
ORIGINALS=("$@")
for i in "${!MANIFESTS[@]}"; do
    echo -e "  ${BLUE}$(( i + 1 )). ${ORIGINALS[$i]}${NC}"
    if ! warnings "${MANIFESTS[$i]}"; then
        echo -e "${RED}Could not parse ${MANIFESTS[$i]} as JSON.${NC}" >&2
        exit 1
    fi
done
echo

# Switch the account on with a fresh password, exported for odo-register.
activate_account() {
    echo -e "${YELLOW}Activating $REGISTRATION_USER${NC}"
    ACCOUNT_ACTIVATED=1
    # The password is generated inside the database and comes back in the
    # result set, so it appears in no statement text: a server running with
    # log_statement = 'all' records this SQL and no secret.
    # auth.update_user_password() hashes it in place, so the client never
    # handles a hash either.
    #
    # It used to travel the other way, as a PGOPTIONS custom GUC. That fails
    # through a connection pooler -- pgbouncer rejects any startup parameter
    # in `options` outside its known set ("unsupported startup parameter in
    # options: odo.reg_pw") -- and DATABASE_URL may well point at one.
    #
    # MATERIALIZED keeps the planner from evaluating gen_random_bytes() once
    # per reference, which would hash one string and hand us another. Hex so
    # the value needs no quoting as a shell word. No row comes back if the
    # account has no auth.local_account row, which the length check catches.
    REGISTRATION_PASSWORD="$(run_sql_query <<SQL
BEGIN;
UPDATE auth.usr
   SET status = 'active', updated_at = CURRENT_TIMESTAMP
 WHERE username = '${REGISTRATION_USER}';
WITH pw AS MATERIALIZED (
    SELECT encode(public.gen_random_bytes(32), 'hex') AS secret
)
SELECT pw.secret
  FROM pw
 WHERE auth.update_user_password(
           (SELECT id FROM auth.usr WHERE username = '${REGISTRATION_USER}'),
           pw.secret);
COMMIT;
SQL
    )"

    if [ "${#REGISTRATION_PASSWORD}" -ne 64 ]; then
        echo -e "${RED}Could not set a password for $REGISTRATION_USER.${NC}" >&2
        echo "The account has no auth.local_account row; re-deploy the schema." >&2
        exit 1
    fi
    export REGISTRATION_PASSWORD
}

run_odo_register() {
    REGISTRATION_USERNAME="$REGISTRATION_USER" \
    ODO_URL="${ODO_URL:-http://localhost:30080}" \
        "$ODO_REGISTER_BIN" "$@"
}

# --- plan -----------------------------------------------------------------------
# Read only: what the run would create, what is already registered, and
# what is registered with other values. Needs a login, so the account is
# switched on for it -- and off again before the prompt, so it is not
# left enabled while someone reads. The plan's access token outlives that
# (see the exposure note at the top), but only odo-register held it, and
# it has exited.
# Nobody to confirm means nothing to plan for: refuse before the account
# is switched on at all.
if [ "$FORCE" -ne 1 ] && [ ! -t 0 ]; then
    echo -e "${RED}Not running on a terminal, so there is nobody to confirm.${NC}" >&2
    echo "Re-run with --force if this is meant to be unattended." >&2
    exit 1
fi

activate_account
echo -e "${YELLOW}Planning ${#MANIFESTS[@]} manifest(s) via ${ODO_REGISTER_BIN}${NC}"
# --detailed-exitcode: 0 means nothing to create, 3 means something to
# create; anything else is a failure. `|| plan_rc=$?` keeps set -e from
# treating 3 as one.
plan_rc=0
run_odo_register --plan --detailed-exitcode "${MANIFESTS[@]}" || plan_rc=$?
deactivate_account || exit 1
echo
case "$plan_rc" in
    0)
        # Items that differ are not changed by an apply either, so with
        # nothing to create there is nothing for one to do.
        echo -e "${GREEN}Nothing to create; not applying.${NC}"
        exit 0
        ;;
    3) ;;
    *) exit "$plan_rc" ;;
esac

if [ "$FORCE" -eq 1 ]; then
    echo -e "${YELLOW}--force: applying without confirmation${NC}"
else
    read -r -p "Apply to ${PGDATABASE} on ${PGHOST}? [y/N] " reply
    case "$reply" in
        y|Y|yes|YES) ;;
        *) echo "Aborted; nothing was changed."; exit 1 ;;
    esac
fi

activate_account
echo -e "${YELLOW}Applying ${#MANIFESTS[@]} manifest(s) via ${ODO_REGISTER_BIN}${NC}"
run_odo_register "${MANIFESTS[@]}"

echo -e "${GREEN}Registration complete${NC}"
