#!/usr/bin/env bash
# Fast SQL unit tests with an isolated Postgres socket. This exercises real
# privileges, locks and RLS with test claims, not GoTrue, the gateway or PostgREST.
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/check-disk.sh
root=$(mktemp -d /tmp/project-os-sql.XXXXXXXX)
export PGHOST="$root" PGPORT=56841 PGUSER=postgres PGDATABASE=postgres
unset PGSERVICE PGHOSTADDR PGPASSWORD
cleanup() {
  if [[ -e "$root/db/postmaster.pid" ]]; then pg_ctl -D "$root/db" -m immediate -w stop >/dev/null; fi
  rm -rf -- "$root"
}
trap cleanup EXIT
initdb --no-sync --locale-provider=builtin --builtin-locale=C.UTF-8 --encoding=UTF8 --auth=trust --username=postgres --wal-segsize=1 -D "$root/db" >/dev/null
pg_ctl -D "$root/db" -o "-k $root -p $PGPORT -c listen_addresses='' -c shared_buffers=8MB -c min_wal_size=2MB -c max_wal_size=32MB -c fsync=off" -l "$root/server.log" -w start >/dev/null
psql -Xqv ON_ERROR_STOP=1 <<'SQL'
create role anon;
create role authenticated;
create role service_role bypassrls;
create schema auth;
create table auth.users(id uuid primary key);
create function auth.jwt() returns jsonb language sql stable as $$ select current_setting('request.jwt.claims', true)::jsonb $$;
create function auth.uid() returns uuid language sql stable as $$ select (auth.jwt()->>'sub')::uuid $$;
grant usage on schema auth to anon,authenticated;
SQL
for migration in supabase/migrations/*.sql; do
  psql -Xqv ON_ERROR_STOP=1 --single-transaction -f "$migration"
done
case "${1:-test}" in
  test) psql -Xqv ON_ERROR_STOP=1 -f supabase/tests/records.sql -f supabase/tests/recovery.sql ;;
  restore)
    # All operations are confined to the brand new, private Unix socket above.
    psql -Xqv ON_ERROR_STOP=1 -f supabase/tests/restore_fixture.sql
    pg_dump --format=custom --file="$root/fictional.dump"
    createdb restored
    pg_restore --single-transaction --exit-on-error --dbname=restored "$root/fictional.dump"
    for source in postgres restored; do
      psql -XqAtv ON_ERROR_STOP=1 -d "$source" -f supabase/tests/restore_verify.sql > "$root/$source.snapshot"
    done
    test -s "$root/postgres.snapshot"
    cmp "$root/postgres.snapshot" "$root/restored.snapshot"
    echo "Verified a fresh PostgreSQL restore, owner isolation, retry receipts and identical shared records."
    ;;
  types) node scripts/generate.mjs --unit-socket "${2:-}" ;;
  *) exit 2 ;;
esac
