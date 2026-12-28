#!/usr/bin/env python3
"""Validate Mac SyncState exports and generate synthetic Codemon fixtures."""

import argparse
import json
import sys
import time
from pathlib import Path

APPLE_REFERENCE_EPOCH = 978307200.0


def apple_now(offset_seconds: float = 0.0) -> float:
    return (time.time() + offset_seconds) - APPLE_REFERENCE_EPOCH


def select_primary_report(devices: dict):
    if not devices:
        return None
    return max(
        devices.values(),
        key=lambda report: (
            report.get("updated", 0) if isinstance(report.get("updated"), (int, float)) else 0,
            report.get("name", ""),
        ),
    )


def summarize_sync_state(path: Path) -> dict:
    raw = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(raw, dict) or not isinstance(raw.get("devices"), dict):
        raise ValueError("Expected top-level JSON object with a 'devices' dictionary")

    devices = raw["devices"]
    primary = select_primary_report(devices)
    if primary is None:
        return {
            "device_count": 0,
            "running": 0,
            "unread": 0,
            "metrics": 0,
            "agents": 0,
            "activities": 0,
        }

    agents = primary.get("agents", [])
    activities = primary.get("activities", [])
    metrics = primary.get("metrics", [])
    running = sum(int(agent.get("running", 0)) for agent in agents)
    unread = sum(bool(activity.get("replies")) for activity in activities)
    return {
        "device_count": len(devices),
        "running": running,
        "unread": unread,
        "metrics": len(metrics),
        "agents": len(agents),
        "activities": len(activities),
    }


def generate_synthetic(path: Path) -> dict:
    """Create a realistic, privacy-safe SyncState fixture for verification screenshots."""
    state = {
        "devices": {
            "studio-mbp-16": {
                "id": "studio-mbp-16",
                "name": "Studio MacBook Pro",
                "updated": apple_now(-18),
                "metrics": [
                    {
                        "label": "CPU",
                        "fraction": 0.42,
                        "detail": "42%",
                    },
                    {
                        "label": "RAM",
                        "fraction": 0.64,
                        "detail": "20.5 / 32.0 GiB",
                    },
                    {
                        "label": "SSD",
                        "fraction": 0.51,
                        "detail": "512 / 1000 GB",
                    },
                ],
                "agents": [
                    {
                        "name": "Codex",
                        "running": 1,
                        "unread": 2,
                    },
                    {
                        "name": "Claude",
                        "running": 1,
                        "unread": 1,
                    },
                    {
                        "name": "Antigravity",
                        "running": 0,
                        "unread": 0,
                    },
                    {
                        "name": "Codex · Mac mini",
                        "running": 0,
                        "unread": 0,
                    },
                    {
                        "name": "Codex · Cloud",
                        "running": 0,
                        "unread": 0,
                    },
                ],
                "agentLimits": [
                    {
                        "id": "primary",
                        "provider": "Codex",
                        "window": "5-hour",
                        "remaining": 20,
                        "reset": apple_now(3600),
                        "observed": apple_now(-18),
                        "windowDuration": 18000,
                    },
                ],
                "quickReplyEnabled": True,
                "activities": [
                    {
                        "id": "Codex/synth-1",
                        "agent": "Codex",
                        "title": "Refactor SQLite connection pool for async readers",
                        "running": True,
                        "contextWarningPercent": 87,
                        "replies": {
                            "Codex/synth-1/r1": apple_now(-145),
                            "Codex/synth-1/r2": apple_now(-32),
                        },
                    },
                    {
                        "id": "Claude/synth-2",
                        "agent": "Claude",
                        "title": "Add retry backoff tests for offline sync recovery",
                        "running": True,
                        "replies": {
                            "Claude/synth-2/r1": apple_now(-210),
                        },
                    },
                ],
            }
        }
    }
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(state, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    return summarize_sync_state(path)


def main() -> int:
    parser = argparse.ArgumentParser(description="Codemon SyncState fixture utility")
    sub = parser.add_subparsers(dest="command", required=True)

    validate_p = sub.add_parser("validate", help="Validate a SyncState JSON file")
    validate_p.add_argument("path", type=Path)
    validate_p.add_argument("--shell", action="store_true", help="Emit shell KEY=VALUE lines")

    synth_p = sub.add_parser("generate-synthetic", help="Generate a realistic synthetic fixture")
    synth_p.add_argument("path", type=Path)

    args = parser.parse_args()
    if args.command == "validate":
        summary = summarize_sync_state(args.path)
        if args.shell:
            for key, value in summary.items():
                print(f"FIXTURE_{key.upper()}={value}")
        else:
            print(json.dumps(summary, sort_keys=True))
        return 0

    if args.command == "generate-synthetic":
        summary = generate_synthetic(args.path)
        print(json.dumps(summary, sort_keys=True))
        return 0

    return 1


if __name__ == "__main__":
    sys.exit(main())
