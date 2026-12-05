#!/bin/sh
set -eu

for file in \
  docs/handoff.md \
  docs/philosophy.md \
  docs/architecture.md \
  docs/decision-log.md \
  docs/plan.md \
  docs/open-questions.md \
  docs/adr/0001-sova-planner.md \
  docs/adr/0002-math-coding.md; do
  test -s "$file" || {
    printf 'missing or empty handoff document: %s\n' "$file" >&2
    exit 1
  }
done

grep -q '^# Handoff — Sova' docs/handoff.md
grep -q 'Sova не второй трекер' docs/handoff.md
grep -q 'advisory-only' docs/handoff.md
grep -q 'D-SOVA-001' docs/decision-log.md
grep -q 'D-SOVA-002' docs/decision-log.md
grep -q 'D-SOVA-003' docs/decision-log.md
grep -q 'D-SOVA-008' docs/decision-log.md
grep -q 'mathc run' docs/handoff.md
grep -q 'DOSKA_URL' docs/handoff.md
printf 'handoff contract ok\n'
