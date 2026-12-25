# Logging

## Format

<!-- For example: one JSON object per line, with time (ISO 8601, UTC), level, message, and context fields. -->

## Levels

| Level | Use it for |
| --- | --- |
| error | A failure that needs action. Include what failed and what to do next. |
| warn | Something unexpected that the app recovered from. |
| info | Main events: start, stop, requests handled, jobs done. |
| debug | Detail for diagnosing a problem. Off by default. |

## Where logs go

<!-- For example: stderr locally; the hosting provider's log store in production. -->

## Changing the level

<!-- For example: set LOG_LEVEL=debug. -->

## Never log

- Secrets: passwords, tokens, API keys, session cookies.
- Personal data: names, emails, addresses, IP addresses where avoidable.
- Full request or response bodies that may hold either.
