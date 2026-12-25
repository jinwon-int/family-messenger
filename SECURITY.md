# Security policy

## What this repository runs

| Part | Status | Report security problems? |
|---|---|---|
| **Hande** — relay, agent bot, web, iOS, Android and the MLS facade (`archive/native-mls/`, `archive/experiments/openmls-browser/`; the directory name is historical) | **In use** as the family's end-to-end encrypted messenger | Yes, first priority |
| Deployment, backup and CI code (`deploy/`, `scripts/`, `.github/`) | In use | Yes |
| Participation service (`server/`) | Frozen loopback prototype, synthetic data only. Do not expose it to a network or put real conversations in it | Yes, lower priority |
| Matrix web app and homeserver packages (`web/`, `deploy/tuwunel/`) | Not used for conversations any more; retirement pending | Yes, lower priority |

Hande is built for one family and its own agents. It has had no independent security audit.
What it protects, what it does not, and the limits we accept are written down in the
[threat model](docs/THREAT-MODEL.md) (Korean). A report that shows one of its promises is
false is the most useful kind.

## Reporting a vulnerability

Report privately through
[GitHub private vulnerability reporting](https://github.com/jinwon-int/family-messenger/security/advisories/new).
Include the affected commit, a minimal reproduction with synthetic data, the impact and the
expected behaviour. Do not include live credentials, family messages, attachments or recovery keys.
If private reporting is unavailable, do not put exploit details or private data in a public issue;
wait until the repository's private reporting channel is available.

Please test only against your own local copy. The family's running service is not a test target.

## Fixes

Fixes land on the default branch and are deployed from it. There are no versioned releases,
no backports and no guaranteed response time. Third-party components keep their own security policies.
