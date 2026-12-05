"""Do one job's slow work: process an upload or a glasses upload, reprocess a recording, rebuild facts, or check goals."""

import sys

from server import db
from server.jobs import jobs


def run(job_id: str) -> None:
    """Do the work a job describes and record how it went."""
    with db.connect() as conn:
        task = db.job_task(conn, job_id)

    if task is None:
        raise SystemExit(f"job {job_id} has nothing to do")

    if task["kind"] == "upload":
        jobs.process_upload(job_id, task)
    elif task["kind"] == "reprocess":
        jobs.reprocess_recording(job_id, task["recording_id"], task["frames_per_minute"])
    elif task["kind"] == "glasses":
        jobs.process_glasses(job_id, task)
    elif task["kind"] == "facts":
        jobs.rebuild_facts(job_id, task["recording_ids"])
    elif task["kind"] == "goals":
        jobs.check_goals_everywhere(job_id, task["goal_ids"])


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: python -m server.jobs.worker <job id>")
        return 2

    run(sys.argv[1])

    return 0


if __name__ == "__main__":
    sys.exit(main())
