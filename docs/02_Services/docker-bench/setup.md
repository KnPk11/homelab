# Docker Bench Setup

> [!NOTE]
> #DockerBench #Security #Docker


## 1. Description

Docker Bench for Security audits a Docker host against the CIS Docker Benchmark, flagging common misconfigurations in daemon, containers, and host setup.

## 2. Installation
On each Docker VM, run as root.

   ```bash
   git clone https://github.com/docker/docker-bench-security.git /opt/dev/docker-bench-security
   git -C /opt/dev/docker-bench-security checkout --detach ff26d67f25be60fc2d82a01710ee14570b2cb9db
   ```

## 3. Usage
Run the audit:

   ```bash
   cd /opt/dev/docker-bench-security
   bash docker-bench-security.sh -b
   ```
