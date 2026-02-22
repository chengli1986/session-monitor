#!/bin/bash
# Session Size Monitor - Alerts when context gets bloated
# Checks every 2 hours, sends email alert if any session exceeds threshold
# Reads sessions.json directly for reliable JSON parsing (no fragile text parsing)

THRESHOLD_PERCENT=80
LOG_FILE="/home/ubuntu/logs/session-monitor.log"
SESSIONS_FILE="$HOME/.openclaw/agents/main/sessions/sessions.json"
mkdir -p /home/ubuntu/logs

source ~/.stock-monitor.env

NOW=$(TZ="Asia/Shanghai" date '+%Y-%m-%d %H:%M:%S')

# Check sessions.json exists
if [ ! -f "$SESSIONS_FILE" ]; then
    echo "[$NOW] sessions.json not found: $SESSIONS_FILE" >> "$LOG_FILE"
    exit 0
fi

# Use Python to reliably parse JSON and check thresholds
RESULT=$(python3 << 'PYEOF'
import json, sys, os
from datetime import datetime, timezone, timedelta

threshold = int(os.environ.get("THRESHOLD_PERCENT", "80"))
sessions_file = os.environ["SESSIONS_FILE"]

try:
    with open(sessions_file, "r") as f:
        data = json.load(f)
except Exception as e:
    print(f"ERROR:sessions.json parse failed: {e}", file=sys.stderr)
    sys.exit(1)

now_ms = int(datetime.now(timezone.utc).timestamp() * 1000)
alerts = []
log_lines = []

for key, sess in data.items():
    total_tokens = sess.get("totalTokens", 0)
    context_tokens = sess.get("contextTokens", 0)

    # Skip sessions without token tracking
    if not context_tokens:
        continue

    pct = round(total_tokens / context_tokens * 100, 1)
    model = sess.get("model", "unknown")
    display = sess.get("displayName", key.replace("agent:main:", ""))
    provider = sess.get("modelProvider", "")

    # Calculate idle time
    updated_at = sess.get("updatedAt", 0)
    if updated_at:
        idle_ms = now_ms - updated_at
        idle_min = idle_ms // 60000
        if idle_min < 60:
            idle_str = f"{idle_min}m"
        elif idle_min < 1440:
            idle_str = f"{idle_min // 60}h{idle_min % 60}m"
        else:
            idle_str = f"{idle_min // 1440}d"
    else:
        idle_str = "?"

    log_lines.append(f"LOG:{display}: {total_tokens}/{context_tokens} ({pct}%) model={model} idle={idle_str}")

    if pct >= threshold:
        alerts.append(f"ALERT:{display}|{model}({provider})|{total_tokens}/{context_tokens} ({pct}%)|idle {idle_str}")

for line in log_lines:
    print(line)
for alert in alerts:
    print(alert)
PYEOF
)

PARSE_EXIT=$?
if [ $PARSE_EXIT -ne 0 ]; then
    echo "[$NOW] Python parsing failed (exit=$PARSE_EXIT)" >> "$LOG_FILE"
    exit 1
fi

# Process log lines
while IFS= read -r line; do
    if [[ "$line" == LOG:* ]]; then
        echo "[$NOW] ${line#LOG:}" >> "$LOG_FILE"
    fi
done <<< "$RESULT"

# Collect alerts
ALERTS=""
while IFS= read -r line; do
    if [[ "$line" == ALERT:* ]]; then
        IFS='|' read -r session model tokens idle <<< "${line#ALERT:}"
        ALERTS="${ALERTS}⚠️ 会话: ${session}\n   模型: ${model}\n   上下文: ${tokens}\n   空闲: ${idle}\n\n"
    fi
done <<< "$RESULT"

# Send alert if any session exceeds threshold
if [ -n "$ALERTS" ]; then
    echo "[$NOW] THRESHOLD EXCEEDED - Sending alert" >> "$LOG_FILE"

    ALERT_BODY="🦞 OpenClaw 会话告警

以下会话上下文使用率超过 ${THRESHOLD_PERCENT}%：

$(echo -e "$ALERTS")
💡 建议：
运行 /reset 开始新会话以获得更快的响应速度。

---
此告警由 session-monitor 自动发送
北京时间: $NOW"

    MAIL_FILE=$(mktemp)
    trap "rm -f '$MAIL_FILE'" EXIT

    SUBJECT=$(printf "⚠️ OpenClaw会话告警 - 上下文超%s%%" "$THRESHOLD_PERCENT" | base64 -w 0)
    cat > "$MAIL_FILE" <<EOF
From: "Session Monitor" <$SMTP_USER>
To: $MAIL_TO
Subject: =?UTF-8?B?${SUBJECT}?=
Content-Type: text/plain; charset=UTF-8
MIME-Version: 1.0

$ALERT_BODY
EOF

    curl --silent --ssl-reqd \
        --max-time 30 \
        --url "smtps://smtp.163.com:465" \
        --user "$SMTP_USER:$SMTP_PASS" \
        --mail-from "$SMTP_USER" \
        --mail-rcpt "$MAIL_TO" \
        --upload-file "$MAIL_FILE" 2>&1

    RESULT=$?

    if [ $RESULT -eq 0 ]; then
        echo "[$NOW] Alert email sent successfully" >> "$LOG_FILE"
    else
        echo "[$NOW] Alert email failed (exit: $RESULT)" >> "$LOG_FILE"
    fi
else
    echo "[$NOW] All sessions OK (threshold: ${THRESHOLD_PERCENT}%)" >> "$LOG_FILE"
fi
