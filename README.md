# latch action

Installs the `latch` CLI on a GitHub Actions runner and points it at latch-platform. The action
itself touches no secrets and requests no token. Each `latch run -- <command>` step exchanges the
job's GitHub OIDC token for the secrets its rules allow and passes them to that command only.

```yaml
permissions:
  id-token: write   # GitHub OIDC token for latch
  contents: read
jobs:
  deploy:
    runs-on: ubuntu-latest
    environment: production
    steps:
      - uses: actions/checkout@<commit-sha> # vX.Y.Z
        with:
          persist-credentials: false
      - uses: iamdxcom/latch-action@<commit-sha> # v0.3.2
        with:
          org: your-org
          env: production
      - run: |
          exec 3>&2                 # the masks' own channel: required, see LATCH_MASK_FD below
          export LATCH_MASK_FD=3
          latch run -- ./deploy.sh
```

> [!WARNING]
> **Never run a fork's code with `latch run` under `pull_request_target` or `workflow_run`.**
> These triggers run in your repository's context, with your OIDC token and secrets. If such a
> workflow checks out the pull request's head and runs `latch run`, the fork's code gets the job's
> OIDC token and every value latch gives it. This is the "Pwn Request" attack.
>
> - **Use `pull_request` for fork pull requests.** GitHub gives a fork's workflow no OIDC token and
>   no secrets there.
> - **latch limits these triggers:** no `pull_request_target`, `workflow_run` or other
>   default-branch event ever reaches production. Outside production, an allow rule matches them
>   only if it names the event. Don't rely on that alone; keep fork code away from the token.
>
> ```yaml
> # Wrong: the fork's code runs with your token
> on: pull_request_target
> jobs:
>   test:
>     permissions: { id-token: write }
>     steps:
>       - uses: actions/checkout@<commit-sha>
>         with: { ref: "${{ github.event.pull_request.head.sha }}" }
>       - run: latch run -- make test
>
> # Right: a fork's run gets no OIDC token, so latch gives it nothing
> on: pull_request
> ```

## Pin by commit SHA

Pin this action, and every other action in a job with `id-token: write`, by **full commit SHA**,
not by `@v1` or `@v0.3.2`. A tag can be moved to other code. A commit SHA cannot. Keep the
version in a trailing comment so update tools and reviewers can read it.

This repository uses SHA-256 object IDs, so the commit SHA is 64 hex characters. To find the
commit behind a release tag:

```bash
git ls-remote https://github.com/iamdxcom/latch-action 'refs/tags/v0.3.2^{}'
```

`v1` is kept as a moving major tag for convenience. It is not a recommendation.

## Masks and redirects

`latch run` registers every value it injects with the runner, using `::add-mask::` lines, so that
the values are hidden in the job log. The runner reads these lines from a step's stdout and stderr
alike.

The CLI this action pins (v0.3.2; since v0.2.0) writes them to **stderr**, so stdout carries only the command's
own output:

- Capturing or redirecting stdout is safe: `OUT=$(latch run -- ./script.sh)`,
  `latch run -- terraform output -json > out.json`, `latch run -- … | tee log`.
- Leave `latch run`'s own stderr to the runner. In GitHub Actions it refuses to start, before
  fetching anything, when its stderr goes to a file or a device such as `/dev/null`: the file would
  hold the values, and the runner would not register the masks.
- Never merge its stderr into captured output (`OUT=$(latch run -- … 2>&1)`): that captures the
  mask lines, and with them the values.
- To redirect the command's own stderr, do it inside: `latch run -- sh -c './build.sh 2> err.log'`.

CLI v0.1.0 (this action before v0.2.0) wrote the mask lines to stdout. With it, do not capture or
redirect `latch run`'s stdout.

### A channel of its own for the masks: `LATCH_MASK_FD` (CLI v0.3.0 and later)

**Required in every step that runs `latch run`.** With `LATCH_MASK_FD=<n>`, `latch run` writes the
mask lines to file descriptor `n` instead of stderr, and closes it before the command starts. Then
even `OUT=$(latch run -- … 2>&1)` and a pipe on stderr carry no mask. Without it the masks go to
stderr, and a `2>&1` anywhere around `latch run` carries every value in plain text (Mythos round
3, O26). Every example in this README opens it.

Open the descriptor at the top of the step, while the step's stderr still goes to the runner:

```yaml
      - run: |
          exec 3>&2                 # fd 3: the runner, as stderr is now
          export LATCH_MASK_FD=3
          OUT=$(latch run -- ./script.sh 2>&1)
```

- **Why the step opens it.** This action cannot open it for you: the runner starts every step with
  stdin, stdout and stderr only, so nothing an earlier step opens reaches a later one. A wrapper
  around `latch` would start too late, because inside `OUT=$(… 2>&1)` its stderr is already the
  capture.
- **Safe if forgotten.** `n` must be 3 or more and a pipe to the runner. If fd 3 is not open, or is
  a file, `latch run` refuses before it fetches anything.
- **Platforms:** Linux and macOS runners. On Windows the CLI refuses `LATCH_MASK_FD`, so leave it
  unset there; the action itself does not set it on any runner.

The GitHub OIDC token is requested with `audience` = the `url` input's origin
(`https://latch.iamdx.com` by default). latch accepts only its own address as the audience, so a
token sent anywhere else, for example after an earlier step rewrote `LATCH_URL` through
`GITHUB_ENV`, is worthless at latch.

## Inputs

| Input | Required | Default | Meaning |
|---|---|---|---|
| `org` | yes | | latch org slug. Always explicit; never derived from the repository. |
| `env` | no | | Environment for references that do not name one. Without it, such references are refused. |
| `url` | no | `https://latch.iamdx.com` | latch-platform address. Must be an https origin. |
| `version` | no | the pinned release | CLI version. Its checksums must be pinned in this action's `checksums.txt`. |
| `download-url` | no | this repository's releases | https base URL of a mirror. The binary must still match the pinned checksum. |

## Outputs

| Output | Meaning |
|---|---|
| `attestation-path` | Where `latch run` writes a signed release approval, when the values of a step were given under one. The file exists only after such a step. |

## Release approvals

An org can require that some releases are approved by several people first: each approves on
their own Mac with Touch ID, and the person who started the run cannot approve it.

- **Waiting:** under such a rule, `latch run` waits. It asks again as the server's `Retry-After`
  says, for no longer than the time left to decide. The job log names who it is waiting for and
  links to the org's panel.
- **Approved:** the step gets its values and runs its command, and the signed approval is written
  to `attestation-path`.
- **Refused or out of time:** `latch run` stops with the reason and does not run the command.

Name the file the job built with `--artifact`; its SHA-256 goes into what the approvers sign.
latch never sees the file, so this is recorded as the job's word, not as verified.

```yaml
      - uses: iamdxcom/latch-action@<commit-sha> # vX.Y.Z
        id: latch
        with:
          org: your-org
          env: production
      - run: |
          exec 3>&2
          export LATCH_MASK_FD=3
          latch run --artifact dist/app.tar.gz -- ./publish.sh dist/app.tar.gz
      - uses: actions/upload-artifact@<commit-sha> # vX.Y.Z
        with:
          name: release-approval
          path: ${{ steps.latch.outputs.attestation-path }}
```

### Checking it before a deploy: `latch verify` (CLI v0.3.0 and later)

`latch verify` checks the attestation offline, against latch's root key built into the CLI.

- **Strict:** `--sha` (the commit you deploy), `--project` and `--env` (the Latch project and
  environment the approval opened), `--repository-id` (this repository's numeric ID, which survives
  a rename; `--repo owner/name` also counts) and `--min-approvers` are required. Without them it
  exits 2. `--project` and the repository are required from CLI v0.3.2 on: without them an attestation
  from another repository of the same org would pass.
- **Signed values only:** the project, environment, rule and quorum are compared with what every
  approver signed.

```yaml
      - uses: actions/download-artifact@<commit-sha> # vX.Y.Z
        with:
          name: release-approval
      - run: |
          latch verify \
            --org-id "$LATCH_ORG_ID" \
            --sha "$GITHUB_SHA" \
            --env production \
            --min-approvers 2 \
            --project app \
            --repository-id "$GITHUB_REPOSITORY_ID" \
            --rule "app production release" \
            --file dist/app.tar.gz \
            latch-attestation.json
        env:
          LATCH_ORG_ID: ${{ vars.LATCH_ORG_ID }}   # the org's ID, never its name
```

- **Exit codes:** 0 accepted; 1 refused, naming the step and the field that differs; 2 a usage
  error.
- **Releases:** CLI v0.2.0 has no `latch verify`.

## What the action guarantees

- The CLI binary is installed only if its SHA-256 matches `checksums.txt`, which ships in this
  action at the commit you pin. Nothing is executed before that check.
- Once the action carries `release-key.pem`, latch's release key: the release's `SHA256SUMS`
  must be signed with it (`SHA256SUMS.sig`, checked with the runner's `openssl`), and must list
  the same checksum this action pins. An unsigned or differently signed release is refused. The
  key is an AWS KMS key only latch-platform's release workflow, from a `v*` tag, may sign with.
- Downloads are https only, and redirects are https only too.
- Inputs reach the shell through `env:`, never through `${{ }}` inside `run:`.
- Only `LATCH_ORG`, `LATCH_URL`, `LATCH_ENV` and `LATCH_ATTESTATION_PATH` are written to
  `GITHUB_ENV`. No secret values are.
