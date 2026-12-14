# ddev-aws-emulator

A DDEV add-on that runs [AWS Emulator](https://github.com/aws/aws-emulator) — a
local emulator of the AWS APIs — as a standalone service in your project.

The emulator serves the AWS APIs over HTTPS, on one endpoint for the main
services. It needs no AWS account and no network. Everything it keeps lives in
memory: stop it and the emulated resources are gone.

## Why the add-on builds the image itself

AWS publishes no prebuilt image. Its documentation says so and gives a
Dockerfile instead, which installs the Linux package and runs `aws-emulator`.
This add-on ships that Dockerfile, made architecture-aware, so the image is
built on your machine the first time the project starts. Nothing is pulled from
a registry but Amazon Linux itself.

Consequences worth knowing:

- The first `ddev start` downloads a package of about 250 MB (223 MB on arm64)
  and takes a few minutes.
- The emulator release is pinned in `aws-emulator/Dockerfile`
  (`AWS_EMULATOR_VERSION`, currently `1.0.1230`), so a rebuild does not pick up
  a new release on its own. Packages are published under `LTS/` as
  `aws-emulator-<version>-1-<arch>.rpm`, and `versions.json` there lists them.
  To move to a newer release, change that argument and run
  `ddev restart -s aws-emulator`, then confirm with
  `ddev exec -s aws-emulator aws-emulator -v`.

## Requirements

- DDEV v1.24.10 or newer.
- Docker BuildKit (DDEV's default).

## Install

```bash
ddev add-on get codementality/ddev-aws-emulator
ddev restart
```

## Use

The endpoint is `https://s3.<project>.ddev.site`. DDEV's router serves it with
DDEV's own certificate, so code in any container of the project can call it
without being given a CA. The `s3` label is deliberate: the emulator routes an
unsigned request, such as a public file fetch, by the service name in the host.

```bash
ddev exec curl -s https://s3.myproject.ddev.site/__admin/health
# ok
```

Nothing is published on a host port, so several projects can run the add-on at
the same time. The emulator itself listens on loopback inside its container and
serves HTTPS only; because the router speaks HTTP to the containers of a
project, a one-process bridge (`socat`, port 8080) forwards to it over TLS. Both
ports are internal, and the router is the only way in.

Each run generates a new access key pair and writes it, with its certificate,
into `.ddev/.aws/9297/`. Three views of the same directory:

| Where | Path |
| --- | --- |
| Host | `.ddev/.aws/9297/` |
| `aws-emulator` container | `/home/emulator/.aws/emulator/9297/` |
| `web` container | `/mnt/ddev_config/.aws/9297/` or `/var/www/html/.ddev/.aws/9297/` |
| Any other container with the project mount | `/var/www/html/.ddev/.aws/9297/` |

It is gitignored, and it is not part of the image. The files are:

| File | Contents |
| --- | --- |
| `emulator_credentials` | The access key ID and secret access key for this run. |
| `config` | An AWS config profile with `region`, `endpoint_url` and `ca_bundle`. |
| `ca.pem` | The certificate the emulator serves. New on every start. |
| `truststore.p12` | The same certificate as a Java trust store. |

Requests must be signed with this run's keys. They are ordinary files, so read
them where they are:

```bash
cat .ddev/.aws/9297/emulator_credentials
# in web: /mnt/ddev_config/.aws/9297/emulator_credentials
# any container with the project mount:
#   /var/www/html/.ddev/.aws/9297/emulator_credentials
```

Use those keys with the router endpoint, and leave `config` and `ca.pem` out of
it: they name `127.0.0.1` and the emulator's own certificate, which is not what
the router presents.

```bash
export AWS_ENDPOINT_URL=https://s3.myproject.ddev.site
export AWS_REGION=us-east-1
export AWS_DEFAULT_REGION=us-east-1
export AWS_EC2_METADATA_DISABLED=true
export AWS_DISABLE_HOST_PREFIX_INJECTION=true
export AWS_ACCESS_KEY_ID=...        # aws_access_key_id from emulator_credentials
export AWS_SECRET_ACCESS_KEY=...    # aws_secret_access_key from emulator_credentials
unset AWS_PROFILE AWS_SESSION_TOKEN
```

The keys change on every start, so read them again after each restart.

Test that you are talking to the emulator, not to AWS: `aws sts
get-caller-identity` answers with account `000000000000` and
`arn:aws:iam::000000000000:user/emulator`.

### AWS CLI in the web container

The add-on installs AWS CLI v2 into the web image and, every time the web
container starts, points the CLI's default files at the emulator:

- `~/.aws/credentials` is a symlink to the current run's keys.
- `~/.aws/config` sets `endpoint_url`, `region = us-east-1`, the project CA
  bundle and path-style S3.

So the CLI works in `web` out of the box:

```bash
ddev exec aws s3 ls
ddev exec aws sts get-caller-identity
```

A `~/.aws/config` that the add-on did not write is left alone. Environment
variables still override these files for one command or one shell
(`AWS_PROFILE`, `AWS_ENDPOINT_URL`, `AWS_ACCESS_KEY_ID`, ...). The CLI version is
pinned in `.ddev/web-build/Dockerfile.awscli`.

The add-on also sets these in `web`'s environment, so application code can read
them with `getenv()` (in Drupal, for example in `settings.php`):

| Variable | Value |
| --- | --- |
| `AWS_ENDPOINT_URL` | `https://s3.<project>.ddev.site` |
| `AWS_REGION`, `AWS_DEFAULT_REGION` | `us-east-1` |
| `AWS_SHARED_CREDENTIALS_FILE` | `/mnt/ddev_config/.aws/current/emulator_credentials` |
| `AWS_CA_BUNDLE` | `/etc/ssl/certs/ca-certificates.crt` |
| `AWS_DISABLE_HOST_PREFIX_INJECTION` | `true` |
| `AWS_EC2_METADATA_DISABLED` | `true` |

The keys themselves are not environment variables: they change on every start.
The credentials file they live in stays the source, so a restarted emulator
needs no `web` restart.

### Default buckets

On every start the add-on creates two S3 buckets in the emulator, set up for a
Drupal site's public and private file schemes:

| Bucket | Default name | Permissions |
| --- | --- | --- |
| Public | `public` | Anonymous `s3:GetObject` on every object. No listing, no writes. |
| Private | `private` | No public access; signed requests and presigned URLs only. |

The public bucket has its public access block turned off for policies and a
bucket policy that grants `s3:GetObject` to `*` on `arn:aws:s3:::<bucket>/*`.
The private bucket keeps the public access block fully on and has no policy.

Both are created by `ddev aws-emulator-buckets`, which the web container runs
at start. The emulator keeps everything in memory, so:

- `ddev restart` or `ddev start` recreates the buckets automatically, empty.
- If only the emulator container is restarted, `web` does not notice; run
  `ddev aws-emulator-buckets` to recreate them.
- Uploaded objects are lost either way.

The names can be changed in `.ddev/.env.aws-emulator`:

```bash
ddev dotenv set .ddev/.env.aws-emulator --aws-emulator-public-bucket=my-public
ddev dotenv set .ddev/.env.aws-emulator --aws-emulator-private-bucket=my-private
```

## Amazon S3

- The emulator rejects requests that carry the bucket name in the host name,
  and the router answers only `s3.<project>.ddev.site`. Turn on
  path-style addressing, or the SDKs for Go, Java and JavaScript will put the
  bucket in the host and the request will not arrive.
- Requests must be signed with this run's keys. That is the emulator's default
  and is what its documentation recommends leaving on.

## Settings

Write these into `.ddev/.env.aws-emulator`, for example:

```bash
ddev dotenv set .ddev/.env.aws-emulator --aws-emulator-telemetry=on
```

The values are read when the container is created, so restart the service after
changing them: `ddev restart -s aws-emulator`.

| Variable | Default | Meaning |
| --- | --- | --- |
| `AWS_EMULATOR_PORT` | `9297` | The emulator's own port, inside the container. It does not appear in the endpoint. |
| `AWS_EMULATOR_BRIDGE_PORT` | `8080` | The port the router connects to, inside the container. Change it only if 8080 is taken inside this container. |
| `AWS_EMULATOR_PUBLIC_BUCKET` | `public` | Name of the bucket created with anonymous read on its objects. |
| `AWS_EMULATOR_PRIVATE_BUCKET` | `private` | Name of the bucket created without public access. |
| `AWS_EMULATOR_TELEMETRY` | `off` | The emulator reports usage to AWS by default; this add-on turns it off. Set to `on` to report. |

## Commands

```bash
ddev describe                      # shows the endpoint and the config directory
ddev logs -s aws-emulator          # the emulator's own log, as JSON lines
ddev exec -s aws-emulator aws-emulator -v   # which release is installed
```

## Uninstall

```bash
ddev add-on remove aws-emulator
ddev restart
```

## Limitations

- The endpoint is behind DDEV's router, so a client must trust DDEV's
  certificate authority and resolve `s3.<project>.ddev.site`. The
  project's containers do both; a shell on the host may not resolve the name.
- The keys are generated per run and written into `.ddev/.aws/`,
  so they live as long as the project directory, not the container. Read them at
  runtime: a process that caches them keeps the old pair after a restart.
- `.ddev` sits inside the project directory, so any container that mounts the
  project sees the keys at `/var/www/html/.ddev/.aws/`; `web` also
  has the dedicated `.ddev` mount at `/mnt/ddev_config`.
- Some resources, such as databases, get an endpoint of their own on another
  port inside the emulator's container. Only the main port is routed, so those
  endpoints are not reachable through this add-on.
- Amazon S3 Control requests do not reach the emulator at all: the SDK always
  puts the account ID in the host name, and the emulator rejects that.
- Everything is in memory, so a restart is a clean slate, and there is no route
  to reset state other than restarting.
- Each emulator run serves one AWS account, `000000000000`, and one region,
  `us-east-1`.
- AWS asks for about 2 GB of memory for the container, with no swap. DDEV does
  not set a limit; if yours dies with exit code 137, that is why.
- How closely each service matches AWS is tracked in the emulator's own
  releases and its `issues/` directory.
