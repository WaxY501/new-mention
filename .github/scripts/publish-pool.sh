
#!/usr/bin/env bash
# Copies planned artifacts into the pool, extracts plugin folders,
# regenerates the index, and pushes the changes.

set -euo pipefail

# shellcheck source=.github/scripts/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

base="$(pages_base_url)"
echo "Serving the pool from ${base}/pool"

count="$(jq 'length' "$PLAN")"
jq -r '.[] | [.zip, .file] | @tsv' "$PLAN" > plan.tsv

# Verify that every planned artifact exists.
while IFS=$'\t' read -r zip _; do
    [ -f "$zip" ] || {
        echo "::error::missing artifact ${zip}"
        exit 1
    }
done < plan.tsv

attempt_publish() {
    mkdir -p "$POOL_CHECKOUT/pool"

    while IFS=$'\t' read -r zip file; do
        # Copy the release ZIP into the published pool.
        cp "$zip" "$POOL_CHECKOUT/pool/${file}" || return 1

        # Extract the plugin into its own directory.
        plugin_id="${file%@*}"
        mkdir -p "$POOL_CHECKOUT/${plugin_id}"
        unzip -oq "$zip" -d "$POOL_CHECKOUT/${plugin_id}" || return 1
    done < plan.tsv

    # Regenerate the repository index.
    bun run generate-index \
        --dist "$POOL_CHECKOUT/pool" \
        --base-url "${base}/pool" \
        --out "$POOL_CHECKOUT/index.json" || return 1

    # Include ZIPs, extracted plugin folders, and index.json.
    git -C "$POOL_CHECKOUT" add -A || return 1

    commit_pool "Pool already holds this plan." "Publish ${count} plugin release(s)"
}

for attempt in 1 2 3; do
    if attempt_publish; then
        exit 0
    fi

    echo "Publish attempt ${attempt} failed. Syncing with ${POOL_BRANCH}."

    git -C "$POOL_CHECKOUT" fetch origin "$POOL_BRANCH" || break
    git -C "$POOL_CHECKOUT" reset --hard "origin/${POOL_BRANCH}" || break
done

echo "::error::could not publish the pool after 3 attempts"
exit 1
