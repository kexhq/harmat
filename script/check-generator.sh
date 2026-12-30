#!/bin/sh
# Whether `tey generate harmat:migration` works in a package that depends on
# Harmat: the migration is written, follows the newest one and is added to the
# list, and a request it refuses leaves everything as it was.
#
#   sh script/check-generator.sh
#
# TEY_GENERATE_FLAGS is passed on to `tey generate`: --unconfined where Tey has no
# sandbox to run a plugin in, which is everywhere but macOS.
set -eu

harmat=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/harmat-generator.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM
fail() { echo "check-generator: $1" >&2; cat "$work/out" >&2; exit 1; }

mkdir -p "$work/shop/src" "$work/shop/db/migrate"
cd "$work/shop"
cat > package.kex <<PACKAGE
package "shop" do
  version("0.1.0")
  target("shop", entrypoint: "src/main.kex", default: true)
  sources(["db"])
  tey("harmat", path: "$harmat")
end
PACKAGE
printf 'main do\n  IO.printLine(DB.Migrations.all.count)\nend\n' > src/main.kex
cat > db/migrate/N0001_create_users.kex <<'MIGRATION'
module DB.Migrate.N0001CreateUsers

using Harmat.Migration, as: Migration
using Harmat.Migration, only: [createTable]

let change = Migration.define :create_users do
  createTable(:users) do |t| t.text(:id, primaryKey: true) end
end
MIGRATION
cat > db/migrations.kex <<'LISTING'
module DB.Migrations

using Harmat.Migration, as: Migration

let all -> [Migration] = [
  DB.Migrate.N0001CreateUsers.change
]
LISTING
tey install --approve-plugins > "$work/out" 2>&1 || fail "the package does not install"

generate() { tey generate harmat:migration --name "$1" --force ${TEY_GENERATE_FLAGS:-} > "$work/out" 2>&1 < /dev/null; }

generate add_names || fail "the generator failed"
grep -q "follows: :create_users do" db/migrate/N0002_add_names.kex || fail "the migration does not follow the newest one"
grep -q "N0002AddNames.change" db/migrations.kex || fail "the migration is not in the list"
generate add_ages || fail "the generator failed the second time"
grep -q "follows: :add_names do" db/migrate/N0003_add_ages.kex || fail "the second migration does not follow the first"

# What was generated compiles, and the program sees all three.
tey run > "$work/out" 2>&1 < /dev/null || fail "the generated migrations do not compile"
[ "$(tail -n 1 "$work/out")" = 3 ] || fail "the list does not have three migrations"

# A refusal says why, and changes nothing.
refuses() {
  cp -R db "$work/before"
  if generate "$1"; then fail "\`$1\` was not refused"; fi
  grep -q "$2" "$work/out" || fail "refusing \`$1\` does not say why"
  diff -r "$work/before" db > /dev/null || fail "refusing \`$1\` changed files"
  rm -rf "$work/before"
}
refuses add_names "already a migration named"
refuses AddNames "lower-case words"
sed 's/^let all .*/let every = [/' db/migrations.kex > "$work/list"
cp "$work/list" db/migrations.kex
refuses add_more "to add to"

echo "check-generator: passed"
