#!/bin/bash
set -euo pipefail # Fail the image build if any step fails

DIR="/var/www/html"
cd $DIR # Make sure we are set in the correct wd

# Extension branch for the MediaWiki version in the base image, e.g. 1.47 -> REL1_47
# MEDIAWIKI_MAJOR_VERSION is set by the official mediawiki image
MW_BRANCH="REL${MEDIAWIKI_MAJOR_VERSION//./_}"

# All extensions to add, [GIT URL]="REF [DIRECTORY]", REF is a branch, tag or full commit hash
# Use $MW_BRANCH if the extension has REL1_xx branches, otherwise pin a tag or commit
# DIRECTORY defaults to the repo name, set it when the repo name differs from the extension name
# Wikimedia extensions use their GitHub mirrors, Gerrit is unreliable from CI runners
# TemplateStyles is bundled with MediaWiki 1.46+, don't clone it here
declare -A repos=(
    ["https://github.com/jayktaylor/mw-discord"]="$MW_BRANCH"
    ["https://github.com/edwardspec/mediawiki-aws-s3"]="v0.15.0"
    ["https://github.com/wikimedia/mediawiki-extensions-Disambiguator"]="$MW_BRANCH Disambiguator"
    ["https://github.com/wikimedia/mediawiki-extensions-MobileFrontend"]="$MW_BRANCH MobileFrontend"
    ["https://github.com/wikimedia/mediawiki-extensions-OpenIDConnect"]="$MW_BRANCH OpenIDConnect"
    ["https://github.com/wikimedia/mediawiki-extensions-PluggableAuth"]="$MW_BRANCH PluggableAuth"
)

# Go into extensions directory
cd $DIR/extensions/
for repo in "${!repos[@]}"; do
    read -r ref name <<< "${repos[$repo]}"

    if [ -z "$name" ]; then
        IFS='/' read -ra VAL <<< "$repo"
        name=${VAL[-1]}
    fi

    # Retry clones in case of transient network failures
    for attempt in 1 2 3; do
        echo "Cloning $repo into $name (ref: $ref, attempt $attempt)"
        # Fetch instead of clone, since clone --branch doesn't accept commit hashes
        if git init -q $name && git -C $name remote add origin $repo &&
            git -C $name fetch -q --depth 1 origin $ref && git -C $name checkout -q --detach FETCH_HEAD; then
            break
        fi
        rm -rf $name
        if [ $attempt -eq 3 ]; then
            echo "Failed to clone $repo" >&2
            exit 1
        fi
        sleep 10
    done

    chown -R www-data:www-data $name
done

## Update/Install extension dependencies
# Delete problem child composer files
IGNORE_COMPOSER=()
for ext in "${IGNORE_COMPOSER[@]}"; do
    rm $DIR/extensions/$ext/composer.json
done

# Run the actual composer command
cd $DIR
echo "Running composer update in $DIR"
COMPOSER_ALLOW_SUPERUSER=1 composer update --prefer-dist --no-dev
rm -rf /root/.composer # Remove composer cache
