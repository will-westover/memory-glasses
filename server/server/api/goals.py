"""Goals in the wearer's own words, and where each one mattered."""

import psycopg
from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field

from server import db
from server.jobs.jobs import start_goal_check
from server.api.shared import connection, image_url

router = APIRouter()


class GoalText(BaseModel):
    text: str = Field(min_length=1, max_length=300)


class GoalSwitch(BaseModel):
    on: bool


def one_goal(conn: psycopg.Connection, goal_id: int) -> dict:
    found = db.goals(conn, [goal_id])

    if not found:
        raise HTTPException(404, "no such goal")

    return found[0]


@router.get("/goals")
def list_goals(conn: psycopg.Connection = Depends(connection)) -> list[dict]:
    """List every goal, newest first, with how often it was kept and missed."""
    return db.goals(conn)


@router.post("/goals")
def add_goal(body: GoalText, conn: psycopg.Connection = Depends(connection)) -> dict:
    """Add a goal and start checking it over every recording."""
    goal_id = db.add_goal(conn, body.text.strip())
    start_goal_check(conn, goal_id)

    return one_goal(conn, goal_id)


@router.get("/goals/{goal_id}")
def goal(goal_id: int, conn: psycopg.Connection = Depends(connection)) -> dict:
    """Return a goal and its moments, newest first."""
    moments = [{**moment, "image": image_url(moment.pop("image_path"))} for moment in db.goal_moments(conn, goal_id)]

    return {**one_goal(conn, goal_id), "found": moments}


@router.put("/goals/{goal_id}")
def change_goal(goal_id: int, body: GoalText, conn: psycopg.Connection = Depends(connection)) -> dict:
    """Reword a goal and check it again over every recording."""
    if not db.change_goal(conn, goal_id, body.text.strip()):
        raise HTTPException(404, "no such goal")

    start_goal_check(conn, goal_id)

    return one_goal(conn, goal_id)


@router.put("/goals/{goal_id}/on")
def turn_goal(goal_id: int, body: GoalSwitch, conn: psycopg.Connection = Depends(connection)) -> dict:
    """Turn a goal on or off; one turned back on is checked again over every recording."""
    if not db.turn_goal(conn, goal_id, body.on):
        raise HTTPException(404, "no such goal")

    if body.on:
        start_goal_check(conn, goal_id)

    return one_goal(conn, goal_id)


@router.delete("/goals/{goal_id}")
def delete_goal(goal_id: int, conn: psycopg.Connection = Depends(connection)) -> dict:
    """Delete a goal and everything found for it."""
    if not db.delete_goal(conn, goal_id):
        raise HTTPException(404, "no such goal")

    conn.commit()

    return {"deleted": goal_id}
