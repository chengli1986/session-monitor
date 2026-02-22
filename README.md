# Session Monitor

Context bloat detector for OpenClaw sessions. Polls every 2 hours and sends an email alert when any session's token usage exceeds 80% of the context window.

## What It Does

- Reads session state from `~/.openclaw/agents/main/sessions/sessions.json`
- Calculates token usage ratio (`total_tokens / context_tokens`) per session
- Sends an HTML email alert if any session breaches the 80% threshold
- Includes session details: model, provider, idle time, token counts

## Usage

```bash
# Manual run
./session-monitor.sh

# Cron (every 2 hours)
0 */2 * * * /home/ubuntu/session-monitor.sh >> ~/logs/session-monitor.log 2>&1
```

## Requirements

- bash, python3, curl
- SMTP credentials in `~/.stock-monitor.env`:
  ```
  SMTP_USER=your@email.com
  SMTP_PASS=your_app_password
  MAIL_TO=recipient@email.com
  ```
