#!/bin/bash
# PostToolUse hook on SendMessage: records the lead's message to one of its workers as a sent-message fact through worker-records.py sent.
# It runs after the send, so it never blocks or delays it. When the fact cannot be written it prints one line saying so.
INPUT=$(cat)
case "$INPUT" in *SendMessage*) ;; *) exit 0 ;; esac
CODE=$(printf '%s' "$INPUT" | python3 -I "$(dirname "$0")/../scripts/worker-records.py" sent --busy-ms 2000 2>/dev/null | head -n 1 | cut -d' ' -f1)
case "$CODE" in
  SENT | SKIPPED) ;;
  *)
    case "$CODE" in BUSY | NEEDS_SETUP | ENV_OLD | ENV | CHAIN_BROKEN | SHAPE) ;; *) CODE="no answer from worker-records.py" ;; esac
    NEXT="A running worker watch records it as observed once the worker reads it."
    case "$CODE" in ENV_OLD | CHAIN_BROKEN) NEXT="The worker watch stops on the same cause, so nothing records it." ;; esac
    printf '{"hookSpecificOutput":{"hookEventName":"PostToolUse","additionalContext":"Toolkit message hook: the message went out and was not recorded (%s). %s"}}\n' "$CODE" "$NEXT" ;;
esac
exit 0
