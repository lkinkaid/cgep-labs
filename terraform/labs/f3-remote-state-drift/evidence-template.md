# F3 evidence template — not a live result

After a live run, record reviewed observations in `evidence/lab-f3/summary.md`. Mark skipped steps **not run**. Omit credentials, account IDs, bucket names, local paths, raw plans and state.

- Deployed revision and Terraform / AWS provider versions:
- Sandbox identity verified independently, region:
- State backend protections (SC-28, AC-3), versioning and locking checks:
- Migration: same resources before and after, remote state verified, post-migration plan result:

<!-- CM-3: link each check to the reviewed change or run. CM-6: record the
     actual versioning observations. If a check failed, don't fill the gap
     with the expected setting from main.tf or the synthetic fixture. -->
| CM-3 / CM-6 checkpoint | UTC time and run reference | Plan exit / detector result | Saved → observed → proposed versioning |
| --- | --- | --- | --- |
| Clean baseline | | | |
| After deliberate data-bucket drift | | | |
| After reviewed remediation | | | |

- What confirmed the out-of-band change, and what did the reviewer approve?
- What confirmed the live setting returned to baseline? A proposed fix alone isn't proof.
- Any failed checks or gaps in coverage:
- Cleanup verified (schedule stopped, workload removed, backend removed last including retained versions):
