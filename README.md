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
      - uses: iamdxcom/latch-action@<commit-sha> # v0.1.0
        with:
          org: your-org
          env: production
      - run: latch run -- ./deploy.sh
```

## Pin by commit SHA

Pin this action, and every other action in a job with `id-token: write`, by **full commit SHA**,
not by `@v1` or `@v0.1.0`. A tag can be moved to other code. A commit SHA cannot. Keep the
version in a trailing comment so update tools and reviewers can read it.

This repository uses SHA-256 object IDs, so the commit SHA is 64 hex characters. To find the
commit behind a release tag:

```bash
git ls-remote https://github.com/iamdxcom/latch-action 'refs/tags/v0.1.0^{}'
```

`v1` is kept as a moving major tag for convenience. It is not a recommendation.

## Masks and redirects

`latch run` registers every value it injects with the runner, using `::add-mask::` lines, so that
the values are hidden in the job log. The runner only sees those lines if they reach the log.

With the CLI this action pins today (v0.1.0), the mask lines go to **stdout**, mixed with the
command's own output. Until a newer CLI is pinned:

- Do not capture or redirect `latch run`'s stdout: no `OUT=$(latch run -- …)`, no `> file`, no
  `| tee`. The captured data would contain the values, and the runner would not register the masks.
- Redirect inside the command instead: `latch run -- sh -c './build.sh > out.json'`.

Newer CLI versions write the mask lines to stderr, and this section will change when one is
pinned here.

## Inputs

| Input | Required | Default | Meaning |
|---|---|---|---|
| `org` | yes | | latch org slug. Always explicit; never derived from the repository. |
| `env` | no | | Environment for references that do not name one. Without it, such references are refused. |
| `url` | no | `https://latch.iamdx.com` | latch-platform address. Must be an https origin. |
| `version` | no | the pinned release | CLI version. Its checksums must be pinned in this action's `checksums.txt`. |
| `download-url` | no | this repository's releases | https base URL of a mirror. The binary must still match the pinned checksum. |

## What the action guarantees

- The CLI binary is installed only if its SHA-256 matches `checksums.txt`, which ships in this
  action at the commit you pin. Nothing is executed before that check.
- Downloads are https only, and redirects are https only too.
- Inputs reach the shell through `env:`, never through `${{ }}` inside `run:`.
- Only `LATCH_ORG`, `LATCH_URL` and `LATCH_ENV` are written to `GITHUB_ENV`. No secret values are.
