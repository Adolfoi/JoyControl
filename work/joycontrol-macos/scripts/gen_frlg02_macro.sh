#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
output="$ROOT_DIR/samples/frlg02_sweet_scent_shinyhunt.generated.json"
slot=1
party=6
has_ability=0
ability_time=0
name="FRLG02 Sweet Scent Shiny Hunt (Generated)"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --slot)
      slot="$2"
      shift 2
      ;;
    --party)
      party="$2"
      shift 2
      ;;
    --has-ability)
      has_ability="$2"
      shift 2
      ;;
    --ability-time)
      ability_time="$2"
      shift 2
      ;;
    --name)
      name="$2"
      shift 2
      ;;
    --output)
      output="$2"
      shift 2
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

if [[ "$slot" -lt 1 || "$slot" -gt 6 ]]; then
  echo "--slot must be in 1..6" >&2
  exit 1
fi

if [[ "$party" -lt 1 || "$party" -gt 6 ]]; then
  echo "--party must be in 1..6" >&2
  exit 1
fi

if [[ "$slot" -gt "$party" ]]; then
  echo "--slot must be <= --party" >&2
  exit 1
fi

if [[ "$has_ability" != "0" && "$has_ability" != "1" ]]; then
  echo "--has-ability must be 0 or 1" >&2
  exit 1
fi

if [[ "$ability_time" -lt 0 ]]; then
  echo "--ability-time must be >= 0" >&2
  exit 1
fi

up_repeat=$((party + 2 - slot))
mkdir -p "$(dirname "$output")"

ability_step_one=""
ability_step_two=""
if [[ "$has_ability" == "1" && "$ability_time" -gt 0 ]]; then
  ability_step_one="    { \"duration_ms\": $ability_time },"
  ability_step_two="    { \"duration_ms\": $ability_time },"
fi

cat > "$output" <<EOF
{
  "name": "$name",
  "notes": "Generated from FRLG02 logic. party_count=$party sweet_scent_slot=$slot hasAbility=$has_ability ability_time_ms=$ability_time",
  "steps": [
    { "button": "X", "duration_ms": 95, "wait_ms": 800 },
    { "button": "RIGHT", "duration_ms": 95, "wait_ms": 30 },
    { "button": "A", "duration_ms": 95, "wait_ms": 1600 },
    { "button": "UP", "duration_ms": 95, "wait_ms": 100, "repeat": $up_repeat },
    { "button": "A", "duration_ms": 95, "wait_ms": 500 },
    { "button": "DOWN", "duration_ms": 95, "wait_ms": 400 },
    { "button": "A", "duration_ms": 95, "wait_ms": 10 },

    { "duration_ms": 9300 },
    { "button": "A", "duration_ms": 95, "wait_ms": 10 },

    { "duration_ms": 2800 },
${ability_step_one}
    { "button": "RIGHT", "duration_ms": 95, "wait_ms": 20 },
    { "button": "DOWN", "duration_ms": 95, "wait_ms": 20 },

    { "duration_ms": 2100 },
    { "button": "B", "duration_ms": 95, "wait_ms": 300 },
    { "button": "B", "duration_ms": 95, "wait_ms": 2800 },
${ability_step_two}
    { "button": "A", "duration_ms": 95, "wait_ms": 1100 },
    { "button": "B", "duration_ms": 95, "wait_ms": 2600 }
  ]
}
EOF

echo "Generated: $output"
echo "up_repeat=$up_repeat (party + 2 - slot)"
