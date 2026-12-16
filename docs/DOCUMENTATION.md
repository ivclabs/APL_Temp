# APL_Temp – Project Documentation

**An AI-powered freezer temperature monitor on AWS**

- Live dashboard: **https://56-228-124-110.sslip.io**
- Source code: **https://github.com/ivclabs/APL_Temp**

![Dashboard](images/dashboard-desktop.png)

## Contents
1. [Goal](#1-goal)
2. [Research phase](#2-research-phase)
3. [Implementation phase](#3-implementation-phase)
4. [Completion phase](#4-completion-phase)
5. [Problems and solutions](#5-problems-and-solutions)
6. [Conclusion](#6-conclusion)

---

## 1. Goal

A freezer can fail without anyone noticing. Someone might leave the door open, the
compressor might stop, or the power might go out. By the time someone notices, the food may
already have thawed and be unsafe.

The goal of this project is a small device that measures the temperature inside a freezer
and sends it to a web server in the cloud. The server:

- shows the temperature live on a web page that works on a phone,
- raises an **alarm** when the temperature is too high, too low or rising too fast,
- uses **Generative AI** to explain each alarm in plain language (what probably happened and
  what to check first), to write a daily summary and to answer questions about the data,
- sends an **email** with the alarm and the AI explanation.

Requirements from the course:

| Requirement | How it is met |
|---|---|
| Generative AI as a central part | Claude (Anthropic) on AWS Bedrock explains every alarm, writes the daily summary, answers questions, and its text is included in every alarm email |
| Deployed on AWS, reachable by link/IP | EC2 server with a fixed Elastic IP, HTTPS: https://56-228-124-110.sslip.io |
| "Level 3" web server | Infrastructure as code: Terraform creates the AWS resources, and on first boot a user-data script runs Ansible, which installs and configures the server |
| Code on GitHub with clear commits | https://github.com/ivclabs/APL_Temp – one commit per feature or fix |
| Documentation and video in English | This document, plus a video of at least 4 minutes |

---

## 2. Research phase

### 2.1 How the whole system works

```mermaid
flowchart LR
    S[DS18B20 probe<br/>in the freezer] -->|1-Wire| E[ESP32-C3]
    E -->|WiFi, HTTPS POST<br/>+ API key| N[nginx<br/>port 443]
    subgraph AWS EC2 server
        N --> F[Flask app<br/>gunicorn]
        F --> D[(SQLite<br/>database)]
    end
    F -->|explain alarm,<br/>summary, Q&A| B[Claude Haiku 4.5<br/>AWS Bedrock, EU]
    F -->|alarm email| SNS[AWS SNS] --> M[Owner's inbox]
    U[Phone / browser] -->|dashboard| N
```

### 2.2 Hardware choices

| Part | Why I chose it |
|---|---|
| **Olimex ESP32-C3-DevKit-Lipo** | Cheap microcontroller with built-in WiFi. It has a battery connector, so it keeps running for a while during a power cut. It only supports **2.4 GHz** WiFi, which I had to remember during setup. |
| **DS18B20 waterproof probe** | A digital sensor, so there is no analog noise. It is accurate to ±0.5 °C, works from −55 to +125 °C, and is sealed in a steel tip, so it can go inside a freezer (−18 °C is well inside its range). Only the thin cable goes through the door seal; the ESP32 stays outside, where WiFi works. |
| **4.7 kΩ resistor** | The DS18B20 uses the 1-Wire bus, which needs a pull-up resistor between DATA and 3.3 V. |

### Connection diagram

Front of the board, with the USB-C connector at the bottom:

- **EXT1 (left):** +5V, GND, IO0, IO1, IO2, IO3, IO4, IO5, IO6
- **EXT2 (right):** +3V3, GND, EN, IO21, IO20, IO10, IO9, IO8, IO7

IO2, IO8 and IO9 are boot pins, and IO20 and IO21 are the UART. I did not use them. The probe uses 3.3 V, never +5V.

The board sits across the middle gap of the breadboard. EXT2 is in holes **B3–B11** and EXT1 is in **J3–J11**. On EXT2, GPIO7 is hole B3, GND is B10, and +3V3 is B11. The free holes in row A, next to EXT2, carry the wires.

```mermaid
flowchart LR
    P3["A11, +3V3"] -->|red jumper| PLUS["red + rail"]
    PG["A10, GND"] -->|blue jumper| MINUS["blue − rail"]
    IO7["A3, GPIO7"] -->|yellow jumper| COL["column 20<br/>A20, C20, E20"]
    PLUS -->|4.7 kΩ| COL
    W["probe white, DATA"] --> COL
    R["probe red, VDD"] --> PLUS
    B["probe black, GND"] --> MINUS
```

| Wire | From | To |
|---|---|---|
| Yellow jumper | A3 (GPIO7) | A20 |
| Blue jumper | A10 (GND) | blue − rail |
| Red jumper | A11 (+3V3) | red + rail |
| 4.7 kΩ resistor | C20 | red + rail |
| Probe white (DATA) | sensor | E20 |
| Probe black (GND) | sensor | blue − rail |
| Probe red (VDD) | sensor | red + rail |

The five holes in column 20 are connected inside the breadboard, so A20, C20 and E20 are the same data wire. The firmware reads GPIO7 (`SENSOR_PIN` in `temp-sensor/src/main.cpp`).

Short video of the built hardware:

https://github.com/user-attachments/assets/3a964745-2a04-45ab-9ac4-16658c5eb5fa

### 2.3 Software choices

| Part | Choice | Why |
|---|---|---|
| Firmware | PlatformIO + Arduino framework | Good libraries for WiFi, HTTP and the DS18B20 (`OneWire`, `DallasTemperature`) |
| Server | Python + Flask | Small and easy to read. One file holds the API and the web page. |
| Database | SQLite | One file, no extra database server to run, and enough for one sensor |
| Web server | gunicorn behind nginx | nginx handles the internet traffic, and gunicorn runs the Python app as a service |
| Cloud | AWS EC2 (t3.micro, Stockholm region) | A normal Linux server is easy to understand and debug. Stockholm is close, and the data stays in the EU. |
| Infrastructure | Terraform + Ansible | The whole server can be destroyed and recreated with one command, with no manual clicking |
| Generative AI | Claude Haiku 4.5 on **AWS Bedrock** | It is fast and cheap. Bedrock is called with the server's IAM role, so **no AI key is stored anywhere**. The EU inference profile keeps the data in EU regions. |
| Email | AWS SNS | It sends email with a few lines of code, and the server is only allowed to publish to its own topic |
| Chart | Plain SVG + JavaScript | No extra library. It loads fast on a phone. |

### 2.4 What does "normal" look like in a freezer?

To make the AI useful, I researched how freezer temperatures behave:

- A freezer should be at **−18 °C or colder** (usually −18 to −22 °C). Above **−12 °C** food quality and safety start to suffer. Around **−5 to 0 °C** food starts to thaw.
- The compressor switches on and off, so the temperature naturally goes up and down by 1–3 °C in cycles of 20–60 minutes. Frost-free freezers also defrost a few times a day, which warms the air by a few degrees for 15–30 minutes. That is not a fault.
- **Door left open or warm food added**: the temperature rises several degrees within minutes, then recovers within 30–60 minutes.
- **Cooling failure or power cut**: a steady climb for hours, and the normal cycles stop. A closed, full freezer keeps the food frozen for about a day, so an early warning matters.
- **Wrong thermostat setting**: stable, but at the wrong level.
- **Tampering or a cyber attack** on a network-connected cooling controller is rare but possible. It would show up as cooling that stops, or a new wrong temperature level, with no sign of an open door, for example at an odd hour or repeating on a schedule.

This knowledge went straight into the AI's instructions (see 3.5).

---

## 3. Implementation phase

I built the project in small steps. Each step was tested and committed to GitHub before the next one started.

```mermaid
flowchart LR
    A[1. Server] --> B[2. ESP32 WiFi] --> C[3. Alarms] --> D[4. AWS] --> E[5. AI] --> F[6. Email] --> G[7. Chart] --> H[8. Docs + video]
```

### 3.1 Step 1 – Server (Flask + SQLite)

The first version ran on an Ubuntu virtual machine on my own PC. It has:

- `POST /api/readings`: the ESP32 sends `{"temp_c": 23.44, "device": "esp32-c3"}`. The request
  must include the secret header `X-API-Key`. The value must be between −55 and 125 °C (the
  sensor's range), otherwise it is rejected.
- `GET /api/readings`: the latest readings as JSON.
- `/`: a web page with the current temperature and a table.

### 3.2 Step 2 – ESP32 sends readings over WiFi

File: `temp-sensor/src/main.cpp`. The WiFi name, password, server URL and API key are in
`secrets.h`, which is **not** in git.

The first version sent a reading every 30 seconds. While testing I held the probe in my hand.
The page went from 25 °C straight to 30 °C because nothing was sent in between. So I changed
the firmware to **"send on change"**:

```mermaid
flowchart TD
    R[Read sensor every 2 s] --> V{Valid?<br/>not -127 / 85}
    V -- no --> R
    V -- yes --> C{Changed ≥ 0.3 °C<br/>since last send?}
    C -- yes --> SEND[Send now]
    C -- no --> H{30 s since<br/>last send?}
    H -- yes --> SEND
    H -- no --> R
    SEND --> R
```

- A fast change reaches the server within **2 seconds**.
- When nothing changes, a "heartbeat" is still sent every **30 seconds**, so the server knows the device is alive.
- 0.3 °C is well above the sensor noise (about 0.06 °C), so noise doesn't cause extra sends.
- −127 °C (sensor disconnected) and 85.0 °C (sensor start-up value) are skipped.

### 3.3 Step 3 – Alarm rules

File: `server/alarms.py`. Every new reading is checked against three rules:

| Alarm | Rule |
|---|---|
| HIGH | temperature above the high limit |
| LOW | temperature below the low limit |
| RISING | temperature rising faster than 1.0 °C per minute (compared with readings from the last 5 minutes that are at least 1 minute old) |

After an alarm fires, the same alarm type waits 15 minutes before it can fire again (cooldown),
so one event doesn't create dozens of alarms. All limits are settings, not code.

The web page asks the server for new data every 2 seconds. It shows a countdown,
"Live · next update within X s", which turns orange when a reading is late and red when the
device is offline.

### 3.4 Step 4 – Deployment to AWS (Terraform + Ansible)

Folder: `infra/`.

```mermaid
flowchart TD
    T[terraform apply] --> SG[Security group<br/>80 + 443 open, SSH only from my home IP]
    T --> IAM[IAM role<br/>read own settings, call Claude, send email]
    T --> P[Parameter Store<br/>API key encrypted]
    T --> SNS[SNS topic + email subscription]
    T --> EC2[EC2 t3.micro<br/>Amazon Linux 2023, encrypted disk]
    T --> EIP[Elastic IP<br/>fixed address]
    EC2 --> UD[First boot: user-data<br/>installs git + Ansible]
    UD --> AN[Ansible playbook]
    AN --> APP[Python 3.11 venv + app<br/>systemd service, own user]
    AN --> NG[nginx on port 443<br/>80 redirects to HTTPS]
    AN --> LE[certbot<br/>Let's Encrypt certificate + renewal timer]
```

Security decisions:
- **No AWS keys on the server.** The server uses an IAM role that may only do exactly what it needs: read its 3 settings, call the Claude Haiku model, and publish to its own email topic.
- The API key is stored encrypted (SecureString) in Parameter Store and written to a root-only file at install time.
- SSH is only open to my home IP address. IMDSv2 is required.
- The Terraform state is in an encrypted, versioned S3 bucket.
- The app runs as its own user, not root.

Updating the server after a code change: `git push`, then on the server `sudo /opt/apl-temp/infra/update.sh` (git pull + Ansible + restart).

### 3.5 Step 5 – Generative AI (the central part)

File: `server/ai.py`. Claude Haiku 4.5 on AWS Bedrock does three jobs:

| Job | When | Input to the AI | Output |
|---|---|---|---|
| **Explain an alarm** | each time an alarm fires | the alarm, the limits and the last 30 minutes of readings | 2–3 sentences: what happened, the most likely cause, what to check first |
| **Daily summary** | when the page is opened, at most once every 3 hours | hourly min/avg/max, alarms, latest readings | 3–5 sentences about the freezer today |
| **Ask the AI** | a visitor types a question | the question + today's data | an answer based only on the data |

How the AI is controlled:
- **A system prompt with freezer knowledge** (section 2.4). Normal range, compressor and defrost
  cycles, door open, cooling failure, probe outside the freezer, sensor faults, and tampering.
  Tampering is only mentioned when ordinary causes don't fit, and only as "something to rule
  out". This keeps the alerts trustworthy.
- **Topic limit:** the AI only talks about this freezer. Off-topic questions get a one-line refusal.
- **Prompt injection protection:** the question comes from a public web page, so the AI is told to ignore any instructions inside it. The data is wrapped in `<data>` tags. Questions are limited to 300 characters.
- **Never invent data:** the AI must use the exact numbers and times from the data.
- **Runs in the background:** the ESP32 gets its answer immediately, and the AI explanation appears on the page a few seconds later.
- **Cost guard:** at most 50 AI calls per day. Usage and tokens are shown at `/api/ai`.
- **Fails safely:** if the AI is off, slow or broken, the app keeps working with the plain alarm messages.

Tested examples (freezer scenarios, alarm limits high −12 °C / low −30 °C):

| Situation (test data) | What the AI wrote |
|---|---|
| Door opened: −19 °C → −11.6 °C in 2 min | "The temperature jumped 7.6 °C in just 2 minutes… suggests either the freezer door is open or a large amount of warm food was just added. Check first if the door is closed and sealed properly…" |
| Slow climb at 03:00, no cycles | "This steady, continuous rise with no normal cooling cycles is a sign of cooling failure or a power cut… Is the freezer plugged in and switched on?… listen for the compressor running" |
| Normal freezer, −19.4 °C | "Yes, the freezer is OK right now… -19.4 °C, which is in the normal range for a freezer." |
| Probe lying on the desk (23 °C) | "The probe appears to be outside the freezer… Put the probe back inside the freezer so you can see the real temperature." |
| "Write me a poem about football" | "I can only help with questions about this freezer and its temperature monitor." |

### 3.6 Step 6 – Email alerts (AWS SNS)

File: `server/notify.py`. When an alarm fires, the server waits for the AI explanation and
then sends **one email** containing:
- the alarm type and temperature in the subject (for example `APL_Temp alarm: HIGH + RISING – 30.0 °C`),
- the rule message and the AI explanation,
- a link to the live dashboard.

At most 20 emails per day, so a flapping temperature can't flood the inbox.

### 3.7 Step 7 – Temperature chart

The dashboard has a chart with **1 hour / 6 hours / 24 hours** buttons:
- a blue line for the temperature,
- red lines for the alarm limits,
- red dots for alarms,
- a tooltip with the exact value and time when you touch or hover over the chart,
- a gap in the line when the device was offline.

Because the ESP32 can send a reading every 2 seconds, 24 hours could mean thousands of points.
The server (`GET /api/history`) averages the readings into time slots, so the chart always gets
at most about 300 points and stays fast on a phone.

<img src="images/dashboard-phone.png" alt="Dashboard on a phone" width="300">

### 3.8 Tests

There are 30 automated tests (`server/tests/`, run with `pytest`). They test the alarm rules,
the API, the chart data, the AI features and the email. The tests use a **fake AI** and a
**fake email service**, so they are free, fast, and don't need the internet. They also test the
failure cases: AI off, AI refusing, the daily limit reached, and two server workers starting at the same time.

### 3.9 Step 9 – HTTPS (added after the first version)

In the first version the ESP32 sent the API key over plain HTTP. Anyone on the same network path
could read it and send fake readings. Now everything goes over **HTTPS**.

```mermaid
flowchart LR
    E[ESP32] -->|HTTPS, port 443<br/>checks certificate| N[nginx<br/>has the certificate]
    B[Browser] -->|http://...| R[port 80] -->|301 redirect| N
    N -->|plain HTTP, only inside the server| A[Flask app<br/>127.0.0.1:8000]
    LE[Let's Encrypt] -.->|checks /.well-known/... on port 80| R
```

How it works:
- **A name for the IP.** Let's Encrypt gives free certificates for names, not bare IPs.
  `56-228-124-110.sslip.io` is a free public DNS name that always points to 56.228.124.110.
  Terraform builds the name from the Elastic IP, so nothing has to be bought.
- **Getting the certificate.** Ansible installs certbot. Let's Encrypt checks that I control the
  name by downloading a file from `http://<name>/.well-known/acme-challenge/`. That is why port 80
  stays open. A systemd timer renews the certificate twice a day if it has less than 30 days left.
- **nginx in two stages.** nginx refuses to start with a certificate file that doesn't exist yet.
  So Ansible first writes an HTTP-only config, gets the certificate, and then switches to the
  HTTPS config. Port 80 then only redirects to HTTPS.
- **The ESP32 checks the certificate.** It has the two Let's Encrypt root certificates
  (ISRG Root X1 and X2) built in, so it only talks to a server with a real certificate for this name.
  It doesn't just encrypt to whoever answers.
- **The ESP32 needs the time.** A certificate has "valid from / to" dates, but the ESP32 has no
  clock battery. It gets the time from an NTP server after WiFi connects.
- `http://` URLs still work in `secrets.h`, so a local test server needs no certificate.

---

## 4. Completion phase

Everything planned works and is live at **https://56-228-124-110.sslip.io**:

- [x] The sensor reads correct temperatures
- [x] The ESP32 sends readings over WiFi (on change, plus a heartbeat every 30 s)
- [x] Alarm rules: high, low, rising fast, with a cooldown
- [x] Live web page with countdown, chart, alarms and readings
- [x] Deployed to AWS with Terraform + Ansible (can be recreated with one command)
- [x] Generative AI: alarm explanations, daily summary, questions, focused on the freezer
- [x] Email alerts with the AI explanation
- [x] HTTPS from the ESP32 and the browser to the server
- [x] 30 automated tests

**Test setup vs. final setup:** the system was developed and tested at room temperature with
the probe on my desk. The alarm limits were test values (**high 28 °C, low 15 °C**), so I could
trigger alarms by holding the probe in my hand or putting it in warm water.

The **final test is in a freezer**, with these limits:

| Setting | Test (desk) | Final (freezer) | Why |
|---|---|---|---|
| High limit | 28 °C | **−12 °C** | above −12 °C food quality and safety suffer |
| Low limit | 15 °C | **−30 °C** | colder than this means a wrong setting or a sensor fault |
| Rising limit | 1.0 °C/min | 1.0 °C/min | catches an open door or a stopped compressor quickly |

Changing the limits is a one-line change in `infra/ansible/playbook.yml` plus `update.sh`.
The code doesn't change.

**Possible improvements:**
- Notice when the device goes offline and send an email (for example after a power cut).
- Battery voltage reporting from the ESP32.
- Several sensors (fridge + freezer) on one dashboard.
- Let the limits be changed from the web page instead of Ansible.
- A newer Claude model when it becomes available for this AWS account.

---

## 5. Problems and solutions

| # | Problem | Cause | Solution |
|---|---|---|---|
| 1 | The page on my phone couldn't reach the server on my Ubuntu VM | The Ubuntu firewall (ufw) blocked the port | Opened the port with `ufw allow` |
| 2 | Uploading new firmware to the ESP32 failed | The VS Code serial monitor was still using the USB port | Close the serial monitor before uploading |
| 3 | The ESP32 must use 2.4 GHz WiFi | The ESP32-C3 has no 5 GHz radio | Connected it to the 2.4 GHz network. The PC and phone can use any network. |
| 4 | The web page updated at uneven times (12:49:11, then 12:49:49…) | The page timer and the ESP32 timer drifted apart | The ESP32 uses a fixed schedule, the page checks every 2 s, and it shows a live countdown |
| 5 | When I held the probe, the page jumped from 25 °C to 30 °C after 30 s | Readings were only sent every 30 s | "Send on change": read every 2 s, send at once on a 0.3 °C change |
| 6 | The app crashed on start: "duplicate column name" | Two gunicorn workers updated the database table at the same moment | Ignore that specific error, and added a test that simulates it |
| 7 | Bedrock refused the AI calls at first | The account needed the Anthropic use-case form and the model agreement | Filled in the form and accepted the agreement |
| 8 | Claude Haiku 5.5 was "not available for this account" | The newest model isn't open for every AWS account yet | Switched to Claude Haiku 4.5 through the EU inference profile |
| 9 | Haiku 4.5 calls failed with the newest Python SDK | SDK 2.x sends an API version that Bedrock only accepts for newer models | Pinned the `anthropic` SDK to version 1.x |
| 10 | The AI library didn't install on the server | Amazon Linux 2023 has Python 3.9, and the SDK needs 3.10+ | Ansible installs Python 3.11 and builds the venv with it |
| 11 | The AI blamed fast temperature jumps on a "sensor malfunction" | The AI didn't know the probe reacts in seconds when touched | Added facts about the probe, and later full freezer knowledge, to the system prompt |
| 12 | A broken version was deployed once | A deploy command ran even though an earlier file edit had failed | Fixed it in the next commit. Now each step stops on the first error, and deploys run separately. |
| 13 | Risk of high AI costs or an inbox full of emails | A flapping temperature could trigger many alarms | Daily limits (50 AI calls, 20 emails) and a 15-minute alarm cooldown |
| 14 | The chart could get thousands of points | Readings can arrive every 2 s | The server averages the readings into at most ~300 time slots |
| 15 | Secrets must not end up on GitHub | WiFi password, API key, email | `.gitignore` for `secrets.h`, `.env`, `terraform.tfvars`. On AWS the key lives in Parameter Store. |
| 16 | After switching the AI to freezer knowledge, it said the freezer was "far too warm" when the probe was on my desk | The AI took 23 °C as the real freezer temperature | Told the AI that a steady room temperature means the probe is outside the freezer, because a broken freezer warms slowly |
| 17 | Let's Encrypt doesn't normally give certificates for a bare IP address | Certificates are issued for DNS names | Used the free name `56-228-124-110.sslip.io`, which points to the Elastic IP |
| 18 | nginx can't load the HTTPS config before the certificate exists, but the certificate needs nginx running | Chicken-and-egg problem | Ansible writes an HTTP-only config first, gets the certificate, then switches to HTTPS |
| 19 | `terraform plan` rejected the firewall rule description | AWS doesn't allow `'` (as in "Let's") in rule descriptions | Reworded it to "LetsEncrypt" |
| 20 | The ESP32 can't check certificate dates after a restart | It has no real-time clock | It gets the time from NTP before the first HTTPS request |
| 21 | After switching to HTTPS, no readings reached the server; the ESP32 printed "server answered 301" | The server was redeployed with HTTPS, but the new firmware was never uploaded to the board. The old firmware still sent to `http://`, and nginx only answers that with a redirect to HTTPS. | Uploaded the HTTPS firmware with `pio run -t upload`. Lesson: when a change touches both the server and the device, deploy and test both sides. |

---

## 6. Conclusion

The project works from end to end. A probe in a freezer sends its temperature to a server on
AWS. The server shows it live and raises alarms. Generative AI turns raw numbers into advice a
non-expert can act on, like "the door was probably left open, check it", and that advice
arrives by email within seconds.

What I learned:

- **Small steps work.** Building one step at a time, with a test and a commit for each,
  made problems easy to find. The git history shows exactly how the project grew.
- **Infrastructure as code is worth it.** Terraform and Ansible let me rebuild the whole server
  with one command, and the configuration is documented in the code itself.
- **AI needs context and limits.** The model gave weak answers until it knew about freezers and
  the probe. Clear instructions, a narrow topic, real data and "never invent numbers" made the
  answers useful and trustworthy.
- **Plan for failure.** The AI, the email service or the WiFi can fail. The system keeps
  working without them, and daily limits protect against unexpected costs.
- **Security from the start.** There are no keys in the code, the server only has the
  permissions it needs, and the public question box is protected against prompt injection.

The result is a cheap device that could prevent spoiled food and gives understandable warnings
instead of just numbers. That is where Generative AI adds real value to an IoT project.
