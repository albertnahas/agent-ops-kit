#!/usr/bin/env bash
# Runs the heartbeat once, a built-in loop written by new-loop; launchd or cron points at this file. No model.
# A chief's runner also runs it first, so the chief reads a fresh ALERTS.md whatever time either runs.
export AGENT_OPS_DIR={{ops}}
mkdir -p "$AGENT_OPS_DIR/logs"
exec {{kit}}/bin/heartbeat.py >> {{log}} 2>&1
