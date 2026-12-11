#!/bin/sh
# Tests every system of the development stack from this machine.
# Prints one line per test and ends with a status of 1 if any failed.
cd "$(dirname "$0")"
fail=0
ok()   { echo "ok    $1"; }
bad()  { echo "FAIL  $1"; fail=1; }
note() { echo "note  $1"; }

S3="--aws-sigv4 aws:amz:us-east-1:s3 --user odin-dev:odin-dev-secret"
CH="http://127.0.0.1:8123/?user=odin-dev&password=odin-dev-secret"
BAO="X-Vault-Token: odin-dev-root"

# rqlite: three nodes, one leader, a write on one node is read on another
n=0
leader=""
while [ "$n" -lt 60 ]; do
  leader=$(curl -s 'http://127.0.0.1:4001/nodes' | grep -o '"leader":true' | head -1)
  if [ -n "$leader" ]; then break; fi
  n=$((n + 1)); sleep 1
done
if [ -n "$leader" ]; then ok "rqlite has a leader"; else bad "rqlite has no leader"; fi
nodes=$(curl -s 'http://127.0.0.1:4001/nodes?nonvoters' | grep -o '"reachable":true' | wc -l | tr -d ' ')
if [ "$nodes" = "3" ]; then ok "rqlite: 3 nodes reachable"; else bad "rqlite: $nodes of 3 nodes reachable"; fi
curl -s -L -XPOST 'http://127.0.0.1:4011/db/execute' -H 'Content-Type: application/json' \
  -d '["CREATE TABLE IF NOT EXISTS dev_selftest (id INTEGER PRIMARY KEY, v TEXT) STRICT", "INSERT OR REPLACE INTO dev_selftest (id, v) VALUES (1, \"hello\")"]' >/dev/null
got=$(curl -s -L -G 'http://127.0.0.1:4021/db/query?level=strong' --data-urlencode 'q=SELECT v FROM dev_selftest WHERE id = 1')
case "$got" in *hello*) ok "rqlite: written on node 2, read on node 3";; *) bad "rqlite write and read: $got";; esac
curl -s -L -XPOST 'http://127.0.0.1:4001/db/execute' -H 'Content-Type: application/json' -d '["DROP TABLE dev_selftest"]' >/dev/null

# key service: every transit key exists; a value sealed is opened; a wrong context fails
for key in odin-odin-settings odin-heimdall-settings odin-huginn-settings odin-saga-settings odin-muninn-settings odin-heimdall-secrets odin-heimdall-signing odin-huginn-providers odin-muninn-spaces odin-mail-address; do
  code=$(curl -s -o /dev/null -w '%{http_code}' -H "$BAO" "http://127.0.0.1:8200/v1/transit/keys/$key")
  if [ "$code" != "200" ]; then bad "key service: key $key missing ($code)"; fi
done
plain=$(printf 'selftest' | base64)
ct=$(curl -s -H "$BAO" -XPOST "http://127.0.0.1:8200/v1/transit/encrypt/odin-odin-settings" -d "{\"plaintext\":\"$plain\"}" | grep -o '"ciphertext":"[^"]*"' | cut -d'"' -f4)
back=$(curl -s -H "$BAO" -XPOST "http://127.0.0.1:8200/v1/transit/decrypt/odin-odin-settings" -d "{\"ciphertext\":\"$ct\"}" | grep -o '"plaintext":"[^"]*"' | cut -d'"' -f4)
if [ -n "$ct" ] && [ "$back" = "$plain" ]; then ok "key service: sealed and opened"; else bad "key service: seal or open failed"; fi
other=$(curl -s -o /dev/null -w '%{http_code}' -H "$BAO" -XPOST "http://127.0.0.1:8200/v1/transit/decrypt/odin-huginn-providers" -d "{\"ciphertext\":\"$ct\"}")
if [ "$other" != "200" ]; then ok "key service: another key cannot open it ($other)"; else bad "key service: another key opened the value"; fi

# cache: cluster mode with every slot; a script over two slots is refused, over one slot works
info=$(docker compose -f compose.yaml exec -T cache valkey-cli cluster info 2>/dev/null)
case "$info" in *cluster_state:ok*) ok "cache: cluster state ok";; *) bad "cache: cluster state is not ok";; esac
case "$info" in *cluster_slots_assigned:16384*) ok "cache: all 16384 slots assigned";; *) bad "cache: slots not assigned";; esac
cross=$(docker compose -f compose.yaml exec -T cache valkey-cli eval "redis.call('SET', KEYS[1], '1'); redis.call('SET', KEYS[2], '1'); return 1" 2 dev:a dev:b 2>&1)
case "$cross" in *CROSSSLOT*|*"same slot"*|*"same hash slot"*) ok "cache: a script over two slots is refused";; *) bad "cache: a script over two slots was not refused: $cross";; esac
same=$(docker compose -f compose.yaml exec -T cache valkey-cli eval "redis.call('SET', KEYS[1], '1'); redis.call('SET', KEYS[2], '1'); return 1" 2 'dev:{m}:a' 'dev:{m}:b' 2>&1)
case "$same" in *1*) ok "cache: a script over one slot works";; *) bad "cache: a script over one slot failed: $same";; esac
docker compose -f compose.yaml exec -T cache valkey-cli del 'dev:{m}:a' >/dev/null 2>&1
docker compose -f compose.yaml exec -T cache valkey-cli del 'dev:{m}:b' >/dev/null 2>&1
announced=$(docker compose -f compose.yaml exec -T cache valkey-cli cluster nodes 2>/dev/null | head -1)
case "$announced" in *127.0.0.1:6379*) ok "cache: announces 127.0.0.1:6379";; *) bad "cache: announces another address: $announced";; esac

# queue: answers, JetStream is on
hz=$(curl -s 'http://127.0.0.1:8222/healthz')
case "$hz" in *ok*) ok "queue: healthy";; *) bad "queue: $hz";; esac
js=$(curl -s 'http://127.0.0.1:8222/jsz')
case "$js" in *'"disabled": true'*|*'"disabled":true'*) bad "queue: JetStream is off";; *config*) ok "queue: JetStream is on";; *) bad "queue: no JetStream answer";; esac

# object store: put, get, conditional put, delete
obj="http://127.0.0.1:9000/odin-dev/selftest/$$"
code=$(curl -s -o /dev/null -w '%{http_code}' $S3 -XPUT "$obj" -d 'one')
if [ "$code" = "200" ]; then ok "object store: put"; else bad "object store: put ($code)"; fi
body=$(curl -s $S3 "$obj")
if [ "$body" = "one" ]; then ok "object store: get"; else bad "object store: get returned '$body'"; fi
cond=$(curl -s -o /dev/null -w '%{http_code}' $S3 -XPUT "$obj" -H 'If-None-Match: *' -d 'two')
body=$(curl -s $S3 "$obj")
if [ "$cond" = "412" ] && [ "$body" = "one" ]; then
  ok "object store: a conditional write on an existing name is refused (412)"
else
  note "object store: conditional writes are NOT honoured (status $cond, body '$body'). Muninn must use the cache lock (muninn.store.conditional_writes = false)"
fi
fresh=$(curl -s -o /dev/null -w '%{http_code}' $S3 -XPUT "$obj-new" -H 'If-None-Match: *' -d 'new')
if [ "$fresh" = "200" ]; then ok "object store: a conditional write on a new name is accepted"; else note "object store: a conditional write on a new name answered $fresh"; fi
rng=$(curl -s $S3 -H 'Range: bytes=1-2' "$obj")
if [ "$rng" = "ne" ]; then ok "object store: byte ranges"; else bad "object store: range returned '$rng'"; fi
curl -s -o /dev/null $S3 -XDELETE "$obj"
curl -s -o /dev/null $S3 -XDELETE "$obj-new"
gone=$(curl -s -o /dev/null -w '%{http_code}' $S3 "$obj")
if [ "$gone" = "404" ]; then ok "object store: delete"; else bad "object store: after delete the status is $gone"; fi

# trace store: the three databases; create, insert, select, drop; the token index
dbs=$(curl -s "$CH" --data-binary 'SHOW DATABASES')
for d in odin huginn saga; do
  case "$dbs" in *"$d"*) ;; *) bad "trace store: database $d missing";; esac
done
curl -s "$CH" --data-binary "CREATE TABLE IF NOT EXISTS odin.dev_selftest (id String, at DateTime64(3,'UTC'), body String, INDEX ix lower(body) TYPE tokenbf_v1(32768, 3, 0) GRANULARITY 4) ENGINE = ReplacingMergeTree ORDER BY id" >/dev/null
curl -s "$CH" --data-binary "INSERT INTO odin.dev_selftest VALUES ('a', now64(3), 'Hello World'), ('a', now64(3), 'Hello World')" >/dev/null
cnt=$(curl -s "$CH" --data-binary "SELECT count() FROM odin.dev_selftest FINAL WHERE hasToken(lower(body), 'world')")
if [ "$cnt" = "1" ]; then ok "trace store: insert, replace a repeat, token search"; else bad "trace store: expected 1 row, got '$cnt'"; fi
curl -s "$CH" --data-binary "DROP TABLE odin.dev_selftest" >/dev/null
native=$(curl -s -m 3 'http://127.0.0.1:19000/')
case "$native" in *clickhouse-client*) native=up;; esac
if [ "$native" = "up" ]; then ok "trace store: native port 19000"; else bad "trace store: native port 19000 closed"; fi

# mail: a message sent by SMTP is in the catcher
curl -s -o /dev/null -XDELETE 'http://127.0.0.1:8025/api/v1/messages'
printf 'From: dev@odin.test\r\nTo: user@odin.test\r\nSubject: selftest %s\r\n\r\nhello\r\n' "$$" > /tmp/odin-dev-mail.txt
curl -s --url 'smtp://127.0.0.1:1025' --mail-from 'dev@odin.test' --mail-rcpt 'user@odin.test' --upload-file /tmp/odin-dev-mail.txt
sleep 1
box=$(curl -s 'http://127.0.0.1:8025/api/v1/messages')
case "$box" in *"selftest $$"*) ok "mail: sent by SMTP and found in the catcher";; *) bad "mail: the message is not in the catcher";; esac

if [ "$fail" = "0" ]; then echo "all checks passed"; else echo "some checks FAILED"; fi
exit "$fail"
