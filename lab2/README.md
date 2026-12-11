# Lab 2 - Linux Administration and Deploying a Web App to EC2

This lab deploys a small static web application to a dedicated Amazon Linux 2023 test instance (`acs730-lab2-web`), entirely by script from my acs730-workstation, and proves with a reboot test that systemd brings it back with nobody logging in.

## Architecture

![Architecture: from my workstation, the create scripts make the key pair acs730-lab2-key (public half only), the security group acs730-lab2-sg (tcp/22 from the workstation /32, tcp/80 from 0.0.0.0/0) and the EC2 t3.micro acs730-lab2-web on Amazon Linux 2023 in the default VPC of us-east-1, plus the admin user. deploy-web.sh connects over SSH as acs730-lab2-admin, port 22 from the /32 only. On the instance, the systemd service acs730-web is enabled and starts at boot, and runs python3 http.server on port 80 as acs730-lab2-svc with no login, serving /opt/acs730-lab2-web/index.html. A browser reaches it over HTTP on port 80.](images/architecture.png)

Everything is created by scripts on my workstation. SSH is open only to the workstation's /32 and HTTP to everyone, and systemd brings the service back after a reboot.

## Deployment steps (what deploy-web.sh does, in order)

1. Installs `python3` with `dnf` (safe to repeat: dnf does nothing if it is already installed).
2. Creates the no-login service user `acs730-lab2-svc`, only if it does not already exist.
3. Writes `index.html` into `/opt/acs730-lab2-web` and makes `acs730-lab2-svc` its owner.
4. Copies `acs730-web.service` into `/etc/systemd/system/` and reloads systemd.
5. Enables and restarts the `acs730-web` service, then checks the page locally.

## systemctl start vs enable

`systemctl start` runs a service now but is forgotten at the next boot, while `systemctl enable` links it into the boot sequence so systemd starts it automatically after every reboot, so a real service needs both.

## Why SSH is a /32 but HTTP is 0.0.0.0/0

SSH is administrative access, so only the one machine I administer from (the workstation's public IP, a /32) may reach port 22. HTTP is the service the public is meant to reach, so port 80 is open to everyone. Least privilege means each port is open to exactly the audience that needs it, and no wider.

## Which user runs the application, and why not root

The web server runs as `acs730-lab2-svc`, a system account with no home directory, no password and `/sbin/nologin` as its shell. If someone found a bug in Python's web server, they would get only what that account can do: read the web files, with no shell and no sudo. The unit grants the one privilege it needs, binding port 80, through `AmbientCapabilities=CAP_NET_BIND_SERVICE`, and `NoNewPrivileges=true` stops it gaining more. I did the admin work as my own named sudo user, `acs730-lab2-admin`, so actions are attributable to a person rather than to the shared `ec2-user`.

## Scripts and files

| File | Creates | Deletes | Arguments | Run on |
|---|---|---|---|---|
| `scripts/create-key-pair.sh` | Local ed25519 key `~/.ssh/acs730-lab2-key` (if missing) and AWS key pair `acs730-lab2-key` (public half only) | - | none | workstation |
| `scripts/delete-key-pair.sh` | - | AWS key pair `acs730-lab2-key` (local file kept) | none | workstation |
| `scripts/create-security-group.sh` | Security group `acs730-lab2-sg`: tcp/22 from the workstation's /32, tcp/80 from 0.0.0.0/0 | - | none | workstation |
| `scripts/create-instance.sh` | AL2023 t3.micro `acs730-lab2-web` with that key and group, no instance profile | - | none | workstation |
| `scripts/create-admin-user.sh` | Admin user `acs730-lab2-admin` (wheel, SSH key, sudoers rule); the only step that logs in as `ec2-user` | - | none | workstation |
| `scripts/deploy-web.sh` | `python3` package, service user `acs730-lab2-svc`, `/opt/acs730-lab2-web/index.html`, the `acs730-web` unit (enabled and started) | - | none | test instance, as `acs730-lab2-admin` |
| `scripts/capture-evidence.sh` | `evidence/security-group-rules.json`, `service-<label>-reboot.txt`, `http-<label>-reboot.txt` | - | `before` or `after` | workstation |
| `scripts/delete-instance.sh` | - | Instance `acs730-lab2-web` (waits for instance-terminated) | none | workstation |
| `scripts/delete-security-group.sh` | - | Security group `acs730-lab2-sg` | none | workstation |
| `acs730-web.service` | systemd unit: runs `python3 -m http.server 80` as `acs730-lab2-svc`, restarts on failure, starts at boot | - | - | installed by deploy-web.sh |

## Evidence

- `evidence/caller-identity.png` - my workstation's AWS identity (assumed-role/LabRole)
- `evidence/security-group-rules.json` - exactly two ingress rules: tcp/22 from the workstation's /32 and tcp/80 from 0.0.0.0/0
- `evidence/service-before-reboot.txt` and `evidence/service-after-reboot.txt` - the service enabled and active, the process owned by `acs730-lab2-svc`, and a later boot time after the reboot
- `evidence/http-before-reboot.txt` and `evidence/http-after-reboot.txt` - `HTTP/1.0 200 OK` and the page, fetched from the workstation

## Experiments

For each experiment I made the change on the test instance from my workstation, observed the result, and undid the change before moving on to the next one.

### 1. Start without enable

**What happened:** After I disabled the service, the website kept working, because disabling only removes the instruction to start the service at boot; it does not stop a service that is already running. After the reboot the instance came back up but the website did not: my request from the workstation was refused immediately, and systemd reported the service as disabled and inactive, with no error recorded.

**Why:** Enabling a service is what tells systemd to start it during boot, while starting it only affects the machine as it is running right now. Because I had disabled it, nothing asked for the web application at boot, so it simply never started, which is exactly why a production service needs to be both enabled and started.

### 2. Drop the capability

**What happened:** Without the extra permission, the service crashed as soon as it started, with a "Permission denied" error at the exact moment Python tried to claim port 80. Systemd kept restarting it every few seconds, but every attempt failed the same way, and the website stayed unreachable until I restored the original unit file.

**Why:** On Linux only root may listen on ports below 1024, and my service account deliberately has no special rights, so the capability line is the single exception that lets it use port 80 and nothing more. Before capabilities existed, being root was the only way to get a low port, which is why web servers such as Apache and nginx traditionally start as root, open port 80, and then hand the real work to an unprivileged user.

### 3. Tighten HTTP

**What happened:** Once port 80 was limited to my laptop's address, the page still loaded in my laptop's browser, but the request from my workstation hung for ten seconds and then timed out. When I put the rule back to allow everyone, the workstation could reach the page again.

**Why:** A security group decides based on where a request comes from, so the new rule let in my laptop and silently blocked everyone else, including my workstation, even though it sits inside AWS and is still allowed in for SSH. Blocked traffic is dropped without any reply, so the failure showed up as a long timeout; that is different from the instant refusal in Experiments 1 and 2, where traffic did reach the instance but nothing was listening.

### 4. Run it as root

**What happened:** With the service set to run as root it worked exactly as before, and nothing visible from the outside changed. Only the process list on the instance showed the difference: the web server was now owned by root, while the website files were still owned by my service account.

**Why:** If an attacker found a bug in the web server while it ran as root, they would control the whole machine: they could read or change any file, create accounts, plant their own SSH key and leave a backdoor that survives reboots. Running as my no-login service account, the same bug would give them only that account's limited rights, with no shell, no sudo and a read-only system, so the worst they could realistically do is change the web page itself.

### 5. Break the idempotency

**What happened:** Without the check for an existing user, the deploy script failed every time I ran it, because the service account had already been created by my real deployment, and the script stopped at that point so none of the remaining steps ran. My real deploy script, which checks first, ran twice in a row with no errors.

**Why:** Because the script is set to stop at the first error, one step that cannot be repeated blocks everything after it, including installing and starting the service. A deploy script gets rerun all the time, to release a new version, repair a server or finish an interrupted run, so it has to work just as well on a server that is already set up as on a brand-new one.
