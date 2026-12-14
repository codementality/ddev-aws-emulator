#ddev-generated
# Sourced into the web container's start script. Points the AWS CLI at the
# emulator with no environment variables:
#
#   ~/.aws/credentials -> .ddev/.aws/current/emulator_credentials
#   ~/.aws/config      -> router endpoint, region, CA and path-style S3
#
# The credentials file is a symlink on purpose: the emulator deletes and
# recreates it on every start, so a mounted file would go stale. The `current`
# link is made by the emulator container and follows its port.

aws_emulator_aws_dir="${HOME}/.aws"
aws_emulator_host="${DDEV_HOSTNAME%%,*}"

mkdir -p "${aws_emulator_aws_dir}"

ln -sfn "/mnt/ddev_config/.aws/current/emulator_credentials" \
  "${aws_emulator_aws_dir}/credentials"

if [ ! -f "${aws_emulator_aws_dir}/config" ] ||
  grep -q '^# ddev aws-emulator' "${aws_emulator_aws_dir}/config"; then
  cat > "${aws_emulator_aws_dir}/config" <<EOF
# ddev aws-emulator
[default]
region = us-east-1
endpoint_url = https://s3.${aws_emulator_host}
ca_bundle = /etc/ssl/certs/ca-certificates.crt
s3 =
    addressing_style = path
EOF
fi

# The emulator starts in parallel with this container, and the DDEV router does
# not know this hostname until after the containers are up. Dial the emulator
# through its own bridge, which needs no router, and wait until its health
# route answers and its entrypoint has published the credentials link and file.
# If it never answers, say so and let the web container start anyway.
aws_emulator_internal_url="http://aws-emulator:${AWS_EMULATOR_BRIDGE_PORT:-8080}"
aws_emulator_wait=0
while [ "${aws_emulator_wait}" -lt 20 ]; do
  if [ -r /mnt/ddev_config/.aws/current/emulator_credentials ] &&
    curl -sf --max-time 2 "${aws_emulator_internal_url}/__admin/health" \
      >/dev/null 2>&1; then
    AWS_ENDPOINT_URL="${aws_emulator_internal_url}" \
      bash /mnt/ddev_config/commands/web/aws-emulator-buckets ||
      echo "aws-emulator: could not create the default buckets" >&2
    break
  fi
  sleep 1
  aws_emulator_wait=$((aws_emulator_wait + 1))
done
