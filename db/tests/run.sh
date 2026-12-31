#!/usr/bin/env bash
# usage: PGHOST=… PGUSER=… db/tests/run.sh   (makes and drops a database called mati_test)
set -euo pipefail; cd "$(dirname "$0")/.."
psql -qd postgres -c 'drop database if exists mati_test' -c 'create database mati_test'
for f in tests/00_stub.sql tests/05_other_app.sql migrations/*.sql; do psql -qXAt -v ON_ERROR_STOP=1 -d mati_test -f "$f"; done
psql -qXAt -d mati_test -c "update mati.settings set value = 'false' where key = 'shop_kyc_needed'"      # tested on its own in 70
for f in tests/10_money.sql tests/20_shop.sql tests/30_people.sql tests/40_network.sql tests/50_simple.sql tests/60_growth.sql tests/70_news.sql tests/80_trust.sql tests/90_seal.sql tests/92_unions.sql tests/95_other_app.sql; do psql -qXAt -v ON_ERROR_STOP=1 -d mati_test -f "$f"; done
psql -qd postgres -c 'drop database mati_test'
