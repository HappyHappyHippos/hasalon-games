#!/bin/bash
# Keeps each environment running the tip of its branch. Run every minute by
# hasalon-deploy.timer; run it by hand (`sudo hasalon-deploy`) to deploy now.
#
#   main -> hasalon-main on 127.0.0.1:3001 (production, for the family)
#   dev  -> hasalon-dev  on 127.0.0.1:3002 (playtesting)
#
# Pull, not push: the box asks GitHub what each branch points at, which needs
# no secrets anywhere and keeps "merging is the deploy" true. A cheap
# `ls-remote` decides whether anything moved; only then does it fetch and build.
#
# The commit a container runs is recorded as its `hasalon.commit` label, so
# `docker ps --format '{{.Names}} {{.Label "hasalon.commit"}}'` answers "which
# build is live" — /healthz cannot.
#
# A failed build is remembered and not retried until the branch moves again;
# the previous container keeps serving throughout.
set -euo pipefail

exec 9>/run/hasalon-deploy.lock
flock -n 9 || exit 0

REPO=https://github.com/HappyHappyHippos/hasalon-games.git
STATE=/var/lib/hasalon
MIRROR=$STATE/repo.git

mkdir -p "$STATE"
[ -d "$MIRROR" ] || git init --quiet --bare "$MIRROR"

deploy() {
  local branch=$1 port=$2
  local name=hasalon-$branch
  local sha running failed

  sha=$(git ls-remote "$REPO" "refs/heads/$branch" | cut -f1)
  if [ -z "$sha" ]; then
    echo "$branch: not on GitHub, skipping"
    return 0
  fi

  running=$(docker inspect -f '{{ index .Config.Labels "hasalon.commit" }}' "$name" 2>/dev/null || true)
  failed=$(cat "$STATE/failed-$branch" 2>/dev/null || true)
  if [ "$sha" = "$running" ] || [ "$sha" = "$failed" ]; then
    return 0
  fi

  echo "$branch: building $sha"
  git --git-dir="$MIRROR" fetch --quiet "$REPO" "+refs/heads/$branch:refs/heads/$branch"
  if ! git --git-dir="$MIRROR" archive --format=tar "$sha" \
      | docker build --label "hasalon.commit=$sha" -t "hasalon:$branch" -; then
    echo "$sha" > "$STATE/failed-$branch"
    echo "$branch: build of $sha FAILED, still serving ${running:-nothing}"
    return 0
  fi
  rm -f "$STATE/failed-$branch"

  # In-memory rooms die with the old container either way, so a plain swap is
  # as good as anything cleverer. ~1s of 502 from Caddy in between.
  docker rm -f "$name" >/dev/null 2>&1 || true
  docker run -d --name "$name" --restart unless-stopped \
    -p "127.0.0.1:$port:3000" \
    --env-file "/etc/hasalon/$branch.env" \
    -v "$name-data:/app/data" \
    "hasalon:$branch" >/dev/null
  echo "$branch: now serving $sha"
  docker image prune -f >/dev/null
}

deploy main 3001
deploy dev 3002

docker builder prune -f --filter until=168h >/dev/null 2>&1 || true
