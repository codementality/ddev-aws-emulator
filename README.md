# ddev-aws-emulator

Version used:  AWS Emulator Version: 1.0.1230

A DDEV add-on that provides the following tools:

*  [AWS Emulator](https://github.com/aws/aws-emulator) — a local emulator of the AWS APIs — as a standalone service in your project.
* Two preconfigured AWS S3 buckets: "private", "public" (see below under "Use")
* `aws cli` installed in the web service, pre-configured with the randomized access credentials so that it "just works" out of the box.

The emulator serves the AWS APIs over HTTPS, on one endpoint for the main services. At runtime, it needs no AWS account and no network. **Everything it keeps lives in memory: stop it and the emulated resources are gone**.

## Why the add-on builds the image itself

AWS publishes no officially supported prebuilt image. Its documentation says so and gives a Dockerfile instead, which installs the Linux package and runs `aws-emulator`. This add-on ships that Dockerfile and the image is built on your machine the first time the project starts. Nothing is pulled from a registry but Amazon Linux itself.

Things to note:

- The first `ddev start` downloads a package of about 250 MB (223 MB on arm64) and takes a few minutes to download and build.
- The emulator release is pinned in `aws-emulator/Dockerfile` in a variable (`AWS_EMULATOR_VERSION`, currently `1.0.1230`). Rebuilds do not pick up new releases, which means you can pin a version and expect consistent responses.
- Amazon's Emulator packages are published under `LTS/` as `aws-emulator-<version>-1-<arch>.rpm`, and `versions.json` there lists them.
- If you would like to move to a newer release before an updated version of this plugin is published, you can change that argument and run `ddev restart -s aws-emulator`, then confirm the new emulator version with `ddev exec -s aws-emulator aws-emulator -v`.

## Requirements

- DDEV v1.24.10 or newer.
- Docker BuildKit (DDEV's default).
- Note:  **The AWS Emulator consumes about 2G of memory.**  If your development environment is memory-constrained, this add-on may cause your docker environment to max out and crash the emulator, and possibly your environment.  Be forewarned.

## Install

```bash
ddev add-on get codementality/ddev-aws-emulator
ddev restart
```

## Use

The endpoint is `https://s3.<project>.ddev.site`. The `s3` label is deliberate: the emulator routes an unsigned request, such as a public file fetch, by the service name in the host.

After starting, you can run the following to check the health state of your installation:

```bash
ddev exec curl -s https://s3.myproject.ddev.site/__admin/health
# Returns ok
```

The internal address for the emulator, reachable from other containers in the project, is `http://aws-emulator:8080`. Callers speak plain HTTP to it; it forwards to the emulator over TLS, so it needs no router and no certificate.

Each run or restart generates a new randomized access key pair and writes it, with its certificate, into `.ddev/.aws/9297/`. The same directory is visible from several places:

| Where | Path |
| --- | --- |
| Host | `.ddev/.aws/9297/` |
| `aws-emulator` container | `/home/emulator/.aws/emulator/9297/` |
| `web` container | `/mnt/ddev_config/.aws/9297/` or `/var/www/html/.ddev/.aws/9297/` |
| Any other container with the project mount | `/var/www/html/.ddev/.aws/9297/` |

The randomized credentials are gitignored by default, and are not part of the image. The files are:

| File | Contents |
| --- | --- |
| `emulator_credentials` | The access key ID and secret access key for this run. |
| `config` | An AWS config profile with `region`, `endpoint_url` and `ca_bundle`. |
| `ca.pem` | The certificate the emulator serves. New on every start. |
| `truststore.p12` | The same certificate as a Java trust store. |

Requests must be signed with this run's keys. These are ordinary files, so read them where they are:

```bash
cat .ddev/.aws/9297/emulator_credentials
```

Use those keys with the router endpoint, and leave `config` and `ca.pem` out of it: they name `127.0.0.1` and the emulator's own certificate, which is not what the router presents.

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

The keys change on every start, so set them again after each restart.

Test that you are communicating with the emulator and not with AWS: `ddev exec aws sts get-caller-identity` answers with account `000000000000` and `arn:aws:iam::000000000000:user/emulator`.

### AWS CLI in the web container

The add-on installs AWS CLI v2 into the web image.

- `~/.aws/credentials` is a symlink to the current run's keys.
- `~/.aws/config` sets `endpoint_url`, `region = us-east-1`, the project CA bundle and path-style S3.

Amazon's `aws` CLI works in `web` out of the box:

```bash
ddev exec aws s3 ls ## Lists created buckets
ddev exec aws s3api list-buckets ## Lists created buckets in raw JSON
ddev exec aws sts get-caller-identity
```

An `~/.aws/config` that the add-on did not write is left alone. Environment variables still override these files for one command or one shell (`AWS_PROFILE`, `AWS_ENDPOINT_URL`, `AWS_ACCESS_KEY_ID`, ...). The CLI version is pinned in `.ddev/web-build/Dockerfile.awscli`.

The add-on also sets the following environment variables in the `web` environment, so application code can read them with `getenv()` (in Drupal, for example in `settings.php`):

| Variable | Value |
| --- | --- |
| `AWS_ENDPOINT_URL` | `https://s3.<project>.ddev.site` |
| `AWS_REGION`, `AWS_DEFAULT_REGION` | `us-east-1` |
| `AWS_SHARED_CREDENTIALS_FILE` | `/mnt/ddev_config/.aws/current/emulator_credentials` |
| `AWS_CA_BUNDLE` | `/etc/ssl/certs/ca-certificates.crt` |
| `AWS_DISABLE_HOST_PREFIX_INJECTION` | `true` |
| `AWS_EC2_METADATA_DISABLED` | `true` |

Please note:  The keys themselves are not environment variables: they change on every start.  This is a feature of the emulator designed as a security feature. The keys live in `.ddev/.aws`, which both the `web` and the `aws-emulator` containers can see, so a restarted emulator needs no `web` restart.

### Default buckets

On every start the add-on creates two S3 buckets in the emulator, set up so they can be used for a Drupal site's public and private file schemes:

| Bucket | Default name | Permissions |
| --- | --- | --- |
| Public | `public` | Anonymous `s3:GetObject` on every object. No listing, no writes. |
| Private | `private` | No public access; signed requests and presigned URLs only. |

The public bucket has its public access block turned off and a bucket policy that grants `s3:GetObject` to `*` on `arn:aws:s3:::<bucket>/*`.  The private bucket keeps the public access block fully on and has no policy.

Both are created by `ddev aws-emulator-buckets`, which the web container runs at start. The emulator keeps everything in memory (it is ephemeral), so:

- `ddev restart` or `ddev start` recreates the default buckets automatically, empty.
- If only the emulator container is restarted, `web` does not notice; run `ddev aws-emulator-buckets` to recreate them.
- **Uploaded objects are lost either way**.  This is a feature of the emulator software.

## Amazon S3

- By default, the bucket name must be in the path, not the host: the emulator rejects requests that carry the bucket in the host name, and the router answers only `s3.<project>.ddev.site`.
- With the PHP SDK (`aws-sdk-php`), a hostname endpoint defaults to host-style and sends requests to `<bucket>.s3.<project>.ddev.site`; pass `use_path_style_endpoint => true` (in Flysystem's AWS adapter, the "Use path-style endpoint" setting).
- The JavaScript SDKs also need path-style enabled.

    ```js
    // v3
    import { S3Client } from "@aws-sdk/client-s3";
    const s3 = new S3Client({
      endpoint: "https://s3.<project>.ddev.site",
      region: "us-east-1",
      forcePathStyle: true,
    });
    ```

    ```js
    // v2
    const s3 = new AWS.S3({ s3ForcePathStyle: true });
    ```
- The AWS CLI and the add-on's `~/.aws/config` already use path-style.
- Requests must be signed with this run's keys. That is the emulator's default and is what its documentation recommends leaving on.

## Settings

Write these into `.ddev/.env.aws-emulator`, for example:

```bash
ddev dotenv set .ddev/.env.aws-emulator --aws-emulator-telemetry=on
```

The values are read when the containers are created, so restart the project after changing them:

```
ddev restart
```

(`ddev restart -s aws-emulator` is not enough: the bucket names and bridge port are also in `web`'s environment.)

| Variable | Default | Meaning |
| --- | --- | --- |
| `AWS_EMULATOR_PORT` | `9297` | The emulator's own port, inside the container. It does not appear in the endpoint. |
| `AWS_EMULATOR_BRIDGE_PORT` | `8080` | The port the router connects to, inside the container. Change it only if 8080 is taken inside this container. |
| `AWS_EMULATOR_PUBLIC_BUCKET` | `public` | Name of the bucket created with anonymous read on its objects. |
| `AWS_EMULATOR_PRIVATE_BUCKET` | `private` | Name of the bucket created without public access. |
| `AWS_EMULATOR_TELEMETRY` | `off` | The emulator reports usage to AWS by default; this add-on turns it off. Set to `on` to report. |

## Key Commands

```bash
ddev logs -s aws-emulator                   # the emulator's own log, as JSON lines
ddev exec -s aws-emulator aws-emulator -v   # which release is installed
ddev aws-emulator-buckets                   # recreate the default buckets after an emulator-only restart
```

## Uninstall

```bash
ddev add-on remove aws-emulator
ddev restart
```

## Limitations

- The keys are generated per run and written into `.ddev/.aws/`, so they live as long as the project directory, not the container. Read them at runtime: a process that caches them keeps the old pair after a restart.
- Amazon S3 Control requests do not reach the emulator at all. S3 Control is the separate API for account-level S3 features such as Access Points, Batch Operations and Storage Lens — ordinary bucket and object calls are unaffected. Its SDK clients always put the account ID at the front of the host name (`000000000000.s3.<project>.ddev.site`); the router answers only `s3.<project>.ddev.site`, and the emulator rejects a host with that prefix. There is no setting to turn it off.
- **The emulator's storage is ephemeral**.  Everything is in memory, so a restart is a clean slate, and there is no route to reset state other than restarting.
- Each emulator run serves one AWS account, `000000000000`, and one region, `us-east-1`.
- The AWS emulator consumes about 2 GB of memory for the container, with no swap. DDEV does not set a limit; if yours dies with exit code 137, that is why.
- How closely each service matches AWS is tracked in the emulator's own releases and its `issues/` directory; see AWS Parity below.

## AWS Parity

Amazon publishes a parity list for each release of the emulator.  You can find more information at the following links:

- [AWS Emulator releases](https://github.com/aws/aws-emulator/releases) — each release names the commit and the fidelity-test version it was scored with; the scores are attached to the release as `scores.json.gz` in its Assets.
- [Fidelity in AWS Emulator](https://docs.aws.amazon.com/emulator/latest/userguide/fidelity.html) — what the scores mean and how they are measured.
- [aws-emulator-evaluation-suite](https://github.com/aws/aws-emulator-evaluation-suite) — the fidelity tests themselves; `manifest.jsonl` lists the services and operations each test calls, including the ones the emulator does not pass yet.

## License

This add-on is licensed under the Apache License 2.0.
