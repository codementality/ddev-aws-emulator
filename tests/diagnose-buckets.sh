#!/usr/bin/env bash
# Diagnose the emulator's default public/private buckets.
#
# Run from the root of a DDEV project that has the add-on installed:
#   bash <add-on checkout>/tests/diagnose-buckets.sh

set -u

echo '== buckets =='
ddev exec aws s3api list-buckets --query 'Buckets[].Name' --output text || true

echo
echo '== upload public/probe.txt and fetch it anonymously =='
ddev exec sh -c 'echo hello | aws s3 cp - s3://public/probe.txt --quiet && curl -sS -i "$AWS_ENDPOINT_URL/public/probe.txt"' || true

echo
echo '== signed fetch of the same object =='
ddev exec sh -c 'aws s3 cp s3://public/probe.txt -' || true

echo
echo '== public bucket: public access block =='
ddev exec aws s3api get-public-access-block --bucket public || true

echo
echo '== public bucket: policy =='
ddev exec aws s3api get-bucket-policy --bucket public || true

echo
echo '== public bucket: object ACL =='
ddev exec aws s3api get-object-acl --bucket public --key probe.txt || true

echo
echo '== private bucket: anonymous fetch should fail =='
ddev exec sh -c 'echo secret | aws s3 cp - s3://private/probe.txt --quiet && curl -sS -i "$AWS_ENDPOINT_URL/private/probe.txt"' || true

echo
echo '== emulator log (last 40 lines) =='
ddev logs -s aws-emulator | tail -n 40 || true
