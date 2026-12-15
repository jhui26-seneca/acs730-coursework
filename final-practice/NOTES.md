# Final Practice -- Notes

## Task 5: the monitoring signal

The alarm watches `HealthzUp`, a metric a probe publishes once a minute (1 when the Service answers `/healthz` on NodePort 30080 with HTTP 200, 0 when it doesn't), and with the broken Task 2 Deployment it would have read 0 from the first minute, because the Pod template's label didn't match the selector and the container port said 8080 while the app listens on 8000, so the Service never had a Ready Pod behind it and the alarm would have notified the SNS topic about two minutes after the deploy.
I chose a threshold of Minimum below 1 for 2 consecutive 60-second periods because the metric only takes the values 0 and 1, so any failed probe marks its minute as down, two minutes in a row ride out one slow answer during a rolling update, and missing data counts as breaching because a health probe that stops reporting is as bad as one that reports 0.

## Environment note

The workflow's `CLUSTER` and `KUBECONFIG` values are set to my own kind cluster (`acs730-lab7`) and my self-hosted runner's user, since the starter's values (`acs730`, `/home/ec2-user/.kube/config`) don't exist on my runner.
