#!/bin/sh
# Development only. Makes the bucket odin-dev in the object store.
n=0
while [ "$n" -lt 60 ]; do
  code=$(curl -s -o /dev/null -w '%{http_code}' --aws-sigv4 'aws:amz:us-east-1:s3' --user odin-dev:odin-dev-secret -X PUT http://rustfs:9000/odin-dev)
  if [ "$code" = "200" ] || [ "$code" = "409" ]; then echo "bucket ready ($code)"; exit 0; fi
  n=$((n + 1))
  sleep 1
done
echo "bucket not made, last status $code"
exit 1
