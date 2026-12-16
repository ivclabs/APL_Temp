# APL_Temp – AI-powered temperature monitor

**Live: https://56-228-124-110.sslip.io** · **Full documentation: [docs/DOCUMENTATION.md](docs/DOCUMENTATION.md)**

Final project for the APL practice period. A DS18B20 temperature sensor on an
ESP32-C3 in a freezer sends readings to a web server on AWS. The server checks thresholds,
sends alerts, and uses Generative AI (AWS Bedrock) to explain alerts, summarize
data, and answer questions about it.

```
ESP32 + DS18B20 ─HTTPS─> nginx ──> Flask app (gunicorn) ──> SQLite      <──> Claude Haiku 4.5 (Bedrock, EU)
                          └──────── EC2, Elastic IP ───────┘                  │
                                                                              └──> Email alerts (SNS)
```

## Videos

**Project presentation (6 min):** 


https://github.com/user-attachments/assets/541b793a-027b-4036-884a-93fa2592a1b1



**Hardware:**

https://github.com/user-attachments/assets/3a964745-2a04-45ab-9ac4-16658c5eb5fa

## Status
- [x] Hardware built – sensor reads correct temperatures
- [x] WiFi + send readings (send on change: within 2 s of a 0.3 °C change, otherwise every 30 s)
- [x] Alarm rules on the server: too high, too low, rising too fast (with 15 min cooldown)
- [x] Live web page (updates every 2 s, countdown to next reading)
- [x] Deployed to AWS with Terraform + Ansible
- [x] GenAI with Claude Haiku 4.5 on AWS Bedrock: explains alarms, writes a daily summary, answers questions
- [x] Email alerts with the AI explanation (AWS SNS)
- [x] Dashboard chart (1 h / 6 h / 24 h, limit lines, alarm markers)
- [x] HTTPS with a free Let's Encrypt certificate (ESP32 checks the certificate)
- [x] Static website served directly by nginx at [/about/](https://56-228-124-110.sslip.io/about/) (heading, text, images)
- [x] Documentation: [docs/DOCUMENTATION.md](docs/DOCUMENTATION.md)

## Hardware
- Olimex ESP32-C3-DevKit-Lipo
- DS18B20 waterproof probe (data on GPIO7)
- 4.7 kΩ pull-up resistor between DATA and 3.3 V

## Folders
- `temp-sensor/` – ESP32 firmware (PlatformIO, Arduino framework)
- `server/` – Flask app: API, alarm rules, web page, tests
- `infra/` – Terraform (AWS resources) and Ansible (server setup)
- `site/` – static website (HTML, CSS, images), copied to `/var/www/apl-temp-site` and served by nginx at `/about/`

## Deployment (AWS)

```
terraform apply
   ├── Security group: ports 80 + 443 open, SSH only from home IP
   ├── IAM role: server may only read its own API key (no stored AWS keys)
   ├── Parameter Store: API key (encrypted SecureString)
   ├── Elastic IP: fixed address for the ESP32
   └── EC2 t3.micro, Amazon Linux 2023
          └── first boot (user-data) → installs Ansible → runs infra/ansible/playbook.yml
                 ├── Python venv + app, run by gunicorn as a systemd service (own user, not root)
                 ├── nginx on port 443 (HTTPS) → app;  port 80 only redirects to HTTPS
                 └── certbot: free Let's Encrypt certificate, renewed automatically
```

- Create: `cd infra && cp terraform.tfvars.example terraform.tfvars` (fill in), then `terraform init && terraform apply`
- Update the running server to the newest code: `ssh` in and run `sudo /opt/apl-temp/infra/update.sh`
- Remove everything: `terraform destroy`

Terraform state is kept in an encrypted, versioned S3 bucket.

## HTTPS
- A certificate needs a name, not a bare IP. `56-228-124-110.sslip.io` is a free DNS name that
  always points to the Elastic IP, so no domain has to be bought.
- Ansible gets a **Let's Encrypt** certificate with certbot and a systemd timer renews it before
  it runs out (they last 90 days). Port 80 only redirects to HTTPS.
- The ESP32 has the Let's Encrypt root certificates built in (`temp-sensor/include/root_ca.h`)
  and gets the time from NTP, so it can check it is really talking to this server.
  The API key is encrypted on the way.
- New server only: run `update.sh` once after `terraform apply`, so Ansible sees the HTTPS name.

## AI (Claude on AWS Bedrock)
- **Alarm explanations:** when an alarm fires, Claude gets the last 30 minutes of readings and writes
  what happened and what to check. Runs in the background, so the ESP32 never waits.
- **Daily summary:** "Today, by AI" on the page, rewritten at most every 3 hours.
- **Ask the AI:** visitors ask questions; Claude answers only from the stored data.
- **Cost guard:** max 50 AI calls per day (`AI_DAILY_LIMIT`); usage and tokens at `/api/ai`.
- **No AI key on the server:** Bedrock calls are signed with the EC2 instance's IAM role.
- If AI is off or fails, the app keeps working with the plain alarm messages.

## Email alerts (AWS SNS)
- When an alarm fires, the server sends an email with the alarm, the AI explanation and a dashboard link.
- Alarms from the same reading are combined into one email; max 20 emails per day (`EMAIL_DAILY_LIMIT`).
- The server may only publish to its own SNS topic (IAM `sns:Publish` on that topic).
- The address is set in `infra/terraform.tfvars` (`alert_email`); AWS sends a confirmation link first.

## Tests
```
cd server && python3 -m venv venv && venv/bin/pip install -r requirements.txt
venv/bin/pytest -q
```

## Secrets
Nothing secret is in git:
- ESP32: WiFi password, server URL and API key in `temp-sensor/include/secrets.h` (copy `secrets.h.example`)
- Server (local): `server/.env` (copy `.env.example`)
- Terraform: `infra/terraform.tfvars` (copy `terraform.tfvars.example`)
- On AWS the API key lives in Parameter Store and is read by the server's IAM role
