# Final practice: report

Mock final exam practical, ACS730, 14 December 2026. This report says what each task asked for, what I changed, and where the proof is. The first commit on this folder is the starter exactly as provided, and `README.md` is still the starter's own file.

## Result

All five tasks are on `main`. The `Final Practice Deploy` workflow is green on both jobs, `security scan` and `deploy to kubernetes`.

| Task | Points | Status | Evidence |
|---|---|---|---|
| 1 Ansible playbook | 20 | Done | `evidence/idempotency-run1.txt`, `evidence/idempotency-run2.txt` |
| 2 Kubernetes manifest | 20 | Done | `evidence/task2-before.txt`, `evidence/task2-output.txt` |
| 3 Rollout verification | 15 | Done | `evidence/task3-output.txt` |
| 4 Security scan gate | 25 | Done | `evidence/tfsec-before.txt`, `evidence/tfsec-after.txt` |
| 5 Health signal | 20 | Done | `terraform/main.tf`, `NOTES.md`, `evidence/task5-output.txt` |

## Task 1: Ansible playbook

**Problem.** `ansible/site.yml` used legacy `key=value` syntax with short module names, and wrote the landing page with a `shell` task. A shell task reports a change on every run, so the playbook was never idempotent.

**Fix.**
- Every task uses a fully qualified module name (`ansible.builtin.dnf`, `file`, `template`, `service`) with YAML-dict arguments.
- The shell task is replaced by `ansible.builtin.template` and `ansible/templates/index.html.j2`, which renders `inventory_hostname` and `release_version`. The variable is defined in the play's `vars`.
- Apache restarts through a `Restart Apache` handler that the template task notifies, so it restarts only when the page changes.

**Proof.** Run 1 shows `changed=5` and the handler running. Run 2 shows `changed=0` and no handler.

## Task 2: Kubernetes manifest

**Problem.** `k8s/deployment.yaml` had two faults. The Pod template label was `app: web` while the selector and the Service use `app: acs730-web`, so the API server rejected the Deployment. The `containerPort` was 8080 while the application listens on 8000, so the probes could never pass.

**Fix.**
- Label and port corrected.
- Container `securityContext`: `runAsNonRoot: true`, `allowPrivilegeEscalation: false`, `readOnlyRootFilesystem: true`, and all capabilities dropped.
- `runAsUser: 10001`, because the image's user is a name and Kubernetes needs a number to verify it isn't root.
- An `emptyDir` volume on `/tmp`, because gunicorn needs a writable temporary directory once the root filesystem is read-only.
- The application and its Dockerfile are unchanged.

**Proof.** `task2-before.txt` has the rejection (`selector does not match template labels`). `task2-output.txt` has the successful rollout, two Pods at `1/1 Running`, and `{"status":"ok"}` from `/healthz`.

## Task 3: rollout verification

**Problem.** The workflow ran `kubectl set image` and a single `curl`. `set image` returns as soon as the API server accepts the change, so a broken deploy still reported success.

**Fix.**
- `kubectl rollout status deployment/acs730-web --timeout=120s` fails the job when the new Pods don't become Ready.
- The smoke test retries `/healthz` for up to 30 seconds.
- `kubectl rollout undo` runs only when the rollout or the smoke test fails. The failed step keeps the job red.
- The Deployment is paused while the manifest and the new image are applied, so each deploy is one revision and `undo` goes back to the last good build.

**Proof.** `task3-output.txt` has the green run on `main` and a rollback drill done by hand with the same commands: a missing image made `rollout status` exit 1, and `rollout undo` restored the previous version with 2 of 2 Pods ready.

## Task 4: security scan gate

**Problem.** The tfsec step had `continue-on-error: true`, so it could never fail the build. The security group allowed every TCP port from `0.0.0.0/0`.

**Fix.**
- `continue-on-error` removed and `--minimum-severity HIGH` added. Any high or critical finding fails `security scan`, and `deploy to kubernetes` needs that job.
- Ingress is port 30080 only, from `var.allowed_ingress_cidr`. The variable has no default, and a validation rule rejects `0.0.0.0/0`.
- No `tfsec:ignore` is used.

**Proof.** `tfsec-before.txt` is the scan of the starter: one critical finding, exit code 1. `tfsec-after.txt` is the scan of the final Terraform: no problems, exit code 0.

## Task 5: health signal

**Problem.** Nothing monitored the deployed application.

**Fix.**
- One `aws_cloudwatch_metric_alarm` on `HealthzUp`, a metric that `scripts/publish-healthz.sh` publishes once a minute: 1 when `/healthz` returns HTTP 200, otherwise 0.
- The period is 60 seconds to match that publishing interval, and the alarm fires after two failed minutes in a row.
- `treat_missing_data = "breaching"`, because a health probe that goes silent is itself a failure.
- The alarm action is an SNS topic encrypted with a customer-managed KMS key, which keeps the Task 4 gate green.
- `NOTES.md` has the two sentences the task asks for.

**Proof.** The alarm, topic and key are in `terraform/main.tf`. `task5-output.txt` shows the probe publishing `HealthzUp=1`. `tfsec-after.txt` covers the final Terraform, including these resources.

## How it was submitted

| Step | What |
|---|---|
| Starting point | Starter committed unchanged as the first commit |
| Pull request 74 | Tasks 1 to 5, merged after the branch protection checks passed |
| Pull request 75 | Task 3 evidence and the closing session stamp |
| Runs on `main` | `Final Practice Deploy` green after each merge |

## Differences from the starter's assumptions

- The workflow's `CLUSTER` and `KUBECONFIG` values point at my own kind cluster (`acs730-lab7`) and my self-hosted runner's user. The starter's values don't exist on my workstation.
- The Terraform is validated and scanned but never applied, so the alarm, topic and key exist in code only.
- The rollback step in the workflow has not fired in CI, because no run on `main` has failed. The drill in `task3-output.txt` covers it by hand.
- The tfsec scan blocks the deploy job. It is not a required status check in branch protection, because this workflow runs only on pushes to `main`.
